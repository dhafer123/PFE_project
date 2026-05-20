"""
Generate course content and quizzes using Groq Chat Completions, then upsert
into Content and Question models.

Example:
  python manage.py generate_course_with_groq --topic "Python Basics"

API key resolution order:
  1) --api-key argument
  2) GROQ_API_KEY environment variable
"""
from __future__ import annotations

import json
import os
import re
from dataclasses import dataclass
from typing import Any

import requests
from django.core.management.base import BaseCommand, CommandError
from django.db import transaction

from core.models import Content, Question


GROQ_CHAT_COMPLETIONS_URL = "https://api.groq.com/openai/v1/chat/completions"
MODEL_FALLBACKS = [
    "llama3-8b-8192",
    "llama-3.1-8b-instant",
]


def _extract_json_blob(text: str) -> str:
    """Extract first JSON object from model output, handling fenced blocks."""
    fenced = re.search(r"```(?:json)?\s*(\{[\s\S]*\})\s*```", text)
    if fenced:
        return fenced.group(1)

    start = text.find("{")
    end = text.rfind("}")
    if start == -1 or end == -1 or end <= start:
        raise ValueError("Model response does not contain a JSON object.")
    return text[start : end + 1]


def _normalize_difficulty(value: str) -> str:
    normalized = (value or "").strip().lower()
    if normalized in {"beginner", "intermediate", "advanced"}:
        return normalized
    return "beginner"


def _normalize_correct_answer(raw: str, options: dict[str, str]) -> str:
    """Convert answers like 'A' or 'A,C' to sanitized canonical form."""
    if not raw:
        return "A"
    selected = [x.strip().upper() for x in str(raw).split(",") if x.strip()]
    valid_keys = {k for k, v in options.items() if v}
    selected = [k for k in selected if k in valid_keys]
    if not selected:
        # fallback to first populated option
        for key in ["A", "B", "C", "D"]:
            if options.get(key):
                return key
        return "A"
    return ",".join(selected)


@dataclass
class CourseStats:
    created_content: int = 0
    updated_content: int = 0
    created_questions: int = 0
    updated_questions: int = 0


class Command(BaseCommand):
    help = "Generate a structured course + quizzes using Groq and save into DB"

    def add_arguments(self, parser):
        parser.add_argument(
            "--topic",
            type=str,
            default="Python Basics",
            help="Course topic to generate (default: Python Basics)",
        )
        parser.add_argument(
            "--lessons",
            type=int,
            default=6,
            help="Number of lessons/content items to generate (default: 6)",
        )
        parser.add_argument(
            "--questions-per-lesson",
            type=int,
            default=5,
            help="Quiz questions per lesson (default: 5)",
        )
        parser.add_argument(
            "--model",
            type=str,
            default="llama3-8b-8192",
            help="Groq model name (default: llama3-8b-8192)",
        )
        parser.add_argument(
            "--max-tokens",
            type=int,
            default=2200,
            help="Max completion tokens for Groq response (default: 2200)",
        )
        parser.add_argument(
            "--api-key",
            type=str,
            default=None,
            help="Groq API key. Prefer setting GROQ_API_KEY env var.",
        )
        parser.add_argument(
            "--dry-run",
            action="store_true",
            help="Generate and validate JSON without writing to DB.",
        )

    def handle(self, *args, **options):
        topic = options["topic"].strip()
        lessons = max(1, int(options["lessons"]))
        questions_per_lesson = max(1, int(options["questions_per_lesson"]))
        model = options["model"].strip()
        max_tokens = max(512, int(options["max_tokens"]))
        dry_run = bool(options["dry_run"])

        api_key = options.get("api_key") or os.getenv("GROQ_API_KEY")
        if not api_key:
            raise CommandError(
                "Groq API key missing. Pass --api-key or set GROQ_API_KEY."
            )

        self.stdout.write(
            self.style.NOTICE(
                f"Generating course via Groq model={model}, topic='{topic}', "
                f"lessons={lessons}, questions_per_lesson={questions_per_lesson}"
            )
        )

        payload = self._build_prompt(
            topic,
            lessons,
            questions_per_lesson,
            max_tokens=max_tokens,
        )
        response_json = self._call_groq(api_key=api_key, model=model, payload=payload)
        course_data = self._validate_course_json(response_json, questions_per_lesson)

        if dry_run:
            self.stdout.write(self.style.SUCCESS("Dry-run OK: response JSON validated."))
            self.stdout.write(json.dumps(course_data, indent=2))
            return

        stats = self._upsert_course(course_data)
        self.stdout.write(self.style.SUCCESS("\nGeneration complete."))
        self.stdout.write(
            self.style.SUCCESS(
                f"Content created={stats.created_content}, updated={stats.updated_content}; "
                f"Questions created={stats.created_questions}, updated={stats.updated_questions}"
            )
        )

    def _build_prompt(
        self,
        topic: str,
        lessons: int,
        questions_per_lesson: int,
        max_tokens: int,
    ) -> dict[str, Any]:
        system_prompt = (
            "You are an instructional designer for software courses. "
            "Return only valid JSON with no markdown."
        )

        user_prompt = f"""
Create a complete structured course for topic: {topic}.

Rules:
- Produce exactly {lessons} lessons.
- Intended audience: beginners transitioning to intermediate.
- Keep lesson sequence pedagogical and progressive.
- For each lesson, include exactly {questions_per_lesson} quiz questions.
- Questions should be practical and unambiguous.
- Question types allowed: multiple_choice, true_false.
- For true_false use options A=True, B=False.
- correct_answer must be a letter string like A or A,C (if multi-correct).
- difficulty must be one of: beginner, intermediate, advanced.
- duration_mins should be an integer between 20 and 180.

Return JSON with this schema exactly:
{{
  "course_title": "string",
  "topic": "string",
  "lessons": [
    {{
      "title": "string",
      "description": "string",
      "difficulty": "beginner|intermediate|advanced",
      "tags": ["string", "string"],
      "duration_mins": 60,
      "quiz": [
        {{
          "question_text": "string",
          "question_type": "multiple_choice|true_false",
          "option_a": "string",
          "option_b": "string",
          "option_c": "string",
          "option_d": "string",
          "correct_answer": "A",
          "explanation": "string",
          "points": 1
        }}
      ]
    }}
  ]
}}
""".strip()

        return {
            "messages": [
                {"role": "system", "content": system_prompt},
                {"role": "user", "content": user_prompt},
            ],
            "response_format": {"type": "json_object"},
            "temperature": 0.2,
            "max_tokens": max_tokens,
        }

    def _call_groq(self, api_key: str, model: str, payload: dict[str, Any]) -> dict[str, Any]:
        req_body = {"model": model, **payload}
        headers = {
            "Authorization": f"Bearer {api_key}",
            "Content-Type": "application/json",
        }
        active_model = model
        resp = requests.post(
            GROQ_CHAT_COMPLETIONS_URL,
            json=req_body,
            headers=headers,
            timeout=90,
        )

        if resp.status_code >= 400:
            detail = ""
            code = ""
            try:
                err_obj = resp.json().get("error", {})
                detail = str(err_obj.get("message", ""))
                code = str(err_obj.get("code", ""))
            except Exception:
                detail = resp.text[:300]

            if code == "model_decommissioned" and model in MODEL_FALLBACKS:
                for candidate in MODEL_FALLBACKS:
                    if candidate == model:
                        continue
                    retry_body = {**req_body, "model": candidate}
                    retry_resp = requests.post(
                        GROQ_CHAT_COMPLETIONS_URL,
                        json=retry_body,
                        headers=headers,
                        timeout=90,
                    )
                    if retry_resp.status_code < 400:
                        resp = retry_resp
                        active_model = candidate
                        self.stdout.write(
                            self.style.WARNING(
                                f"Model '{model}' is unavailable. Switched to '{candidate}'."
                            )
                        )
                        break

            if resp.status_code >= 400:
                raise CommandError(
                    f"Groq API call failed ({resp.status_code}): {detail or resp.text[:300]}"
                )

        # Keep command output explicit about the model that produced content.
        if active_model != model:
            self.stdout.write(self.style.NOTICE(f"Using model: {active_model}"))

        data = resp.json()
        try:
            content = data["choices"][0]["message"]["content"]
        except (KeyError, IndexError, TypeError) as exc:
            raise CommandError(f"Unexpected Groq response shape: {exc}")

        try:
            blob = _extract_json_blob(content)
            return json.loads(blob)
        except Exception as exc:
            raise CommandError(f"Failed to parse model JSON output: {exc}")

    def _validate_course_json(
        self,
        payload: dict[str, Any],
        expected_questions_per_lesson: int,
    ) -> dict[str, Any]:
        if not isinstance(payload, dict):
            raise CommandError("Response payload must be a JSON object.")

        lessons = payload.get("lessons")
        if not isinstance(lessons, list) or not lessons:
            raise CommandError("Payload must include non-empty lessons array.")

        for lesson_idx, lesson in enumerate(lessons, start=1):
            if not isinstance(lesson, dict):
                raise CommandError(f"Lesson {lesson_idx} must be an object.")

            for key in ["title", "description", "difficulty", "duration_mins", "quiz"]:
                if key not in lesson:
                    raise CommandError(f"Lesson {lesson_idx} missing '{key}'.")

            if not isinstance(lesson["quiz"], list) or len(lesson["quiz"]) == 0:
                raise CommandError(
                    f"Lesson {lesson_idx} must have at least 1 quiz item."
                )
            if len(lesson["quiz"]) < expected_questions_per_lesson:
                self.stdout.write(
                    self.style.WARNING(
                        f"Lesson {lesson_idx} returned {len(lesson['quiz'])} questions; "
                        f"requested {expected_questions_per_lesson}. Proceeding with available items."
                    )
                )

            for q_idx, q in enumerate(lesson["quiz"], start=1):
                if not isinstance(q, dict):
                    raise CommandError(f"Lesson {lesson_idx} question {q_idx} must be an object.")
                for qk in [
                    "question_text",
                    "question_type",
                    "correct_answer",
                ]:
                    if qk not in q:
                        raise CommandError(
                            f"Lesson {lesson_idx} question {q_idx} missing '{qk}'."
                        )

        return payload

    @transaction.atomic
    def _upsert_course(self, payload: dict[str, Any]) -> CourseStats:
        stats = CourseStats()
        lessons: list[dict[str, Any]] = payload["lessons"]

        created_content_ids: list[int] = []
        content_objects: list[Content] = []

        for i, lesson in enumerate(lessons, start=1):
            title = str(lesson.get("title", "")).strip() or f"Lesson {i}"
            description = str(lesson.get("description", "")).strip()
            difficulty = _normalize_difficulty(str(lesson.get("difficulty", "beginner")))
            topic = str(payload.get("topic") or "python").strip().lower()
            raw_tags = lesson.get("tags") or []
            if isinstance(raw_tags, list):
                tags = ", ".join(str(t).strip().lower() for t in raw_tags if str(t).strip())
            else:
                tags = str(raw_tags).strip()
            duration_mins = int(lesson.get("duration_mins") or 60)
            duration_mins = max(20, min(duration_mins, 180))

            content, created = Content.objects.update_or_create(
                title=title,
                defaults={
                    "description": description,
                    "topic": topic,
                    "difficulty": difficulty,
                    "tags": tags,
                    "duration_mins": duration_mins,
                    "is_active": True,
                },
            )
            if created:
                stats.created_content += 1
            else:
                stats.updated_content += 1

            created_content_ids.append(content.id)
            content_objects.append(content)

        # Link prerequisites in a simple linear learning path: lesson N depends on N-1.
        for idx, content in enumerate(content_objects):
            content.prerequisites.clear()
            if idx > 0:
                content.prerequisites.add(content_objects[idx - 1])

        for lesson_idx, lesson in enumerate(lessons, start=1):
            content = content_objects[lesson_idx - 1]
            quiz_items = lesson.get("quiz", [])

            for q_order, q in enumerate(quiz_items, start=1):
                q_type = str(q.get("question_type", "multiple_choice")).strip().lower()
                if q_type not in {"multiple_choice", "true_false"}:
                    q_type = "multiple_choice"

                option_map = {
                    "A": str(q.get("option_a", "")).strip(),
                    "B": str(q.get("option_b", "")).strip(),
                    "C": str(q.get("option_c", "")).strip(),
                    "D": str(q.get("option_d", "")).strip(),
                }

                # Ensure true_false options are canonical.
                if q_type == "true_false":
                    option_map["A"] = "True"
                    option_map["B"] = "False"
                    option_map["C"] = ""
                    option_map["D"] = ""

                correct_answer = _normalize_correct_answer(
                    str(q.get("correct_answer", "A")),
                    option_map,
                )

                defaults = {
                    "question_text": str(q.get("question_text", "")).strip(),
                    "question_type": q_type,
                    "option_a": option_map["A"],
                    "option_b": option_map["B"],
                    "option_c": option_map["C"],
                    "option_d": option_map["D"],
                    "correct_answer": correct_answer,
                    "explanation": str(q.get("explanation", "")).strip(),
                    "difficulty": _normalize_difficulty(str(lesson.get("difficulty", "beginner"))),
                    "is_required": True,
                    "points": max(1, int(q.get("points") or 1)),
                }

                question, created = Question.objects.update_or_create(
                    content=content,
                    order=q_order,
                    defaults=defaults,
                )
                if created:
                    stats.created_questions += 1
                else:
                    stats.updated_questions += 1

        return stats
