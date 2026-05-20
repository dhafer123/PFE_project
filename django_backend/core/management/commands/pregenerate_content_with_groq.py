"""
Pre-generate rich course body + quizzes for an existing Content row.

Examples:
    python manage.py pregenerate_content_with_groq --title "Python Basics"
    python manage.py pregenerate_content_with_groq --content-id 1 --quiz-count 3

API key resolution order:
    1) --api-key
    2) NVIDIA_API_KEY env var
    3) GROQ_API_KEY env var (backward-compatible fallback)
"""

from __future__ import annotations

import json
import os
import re
from typing import Any

import requests
from django.core.management.base import BaseCommand, CommandError
from django.db import transaction

from core.models import Content, Question


NVIDIA_CHAT_COMPLETIONS_URL = "https://integrate.api.nvidia.com/v1/chat/completions"
DEFAULT_MODEL = "qwen/qwen3-next-80b-a3b-instruct"


def _extract_json_blob(text: str) -> str:
    fenced = re.search(r"```(?:json)?\s*(\{[\s\S]*\})\s*```", text)
    if fenced:
        return fenced.group(1)
    start = text.find("{")
    end = text.rfind("}")
    if start == -1 or end == -1 or end <= start:
        raise ValueError("No JSON object found in model output.")
    return text[start : end + 1]


def _normalize_difficulty(value: str) -> str:
    v = (value or "").strip().lower()
    return v if v in {"beginner", "intermediate", "advanced"} else "beginner"


def _normalize_correct_answer(raw: str, options: dict[str, str]) -> str:
    selected = [x.strip().upper() for x in str(raw or "A").split(",") if x.strip()]
    valid = {k for k, v in options.items() if v}
    selected = [k for k in selected if k in valid]
    if not selected:
        for key in ["A", "B", "C", "D"]:
            if options.get(key):
                return key
        return "A"
    return ",".join(selected)


def _render_course_body(course_body: Any) -> str:
    """Convert structured JSON course body to readable app text."""
    if isinstance(course_body, str):
        return course_body.strip()

    if not isinstance(course_body, dict):
        return ""

    lines: list[str] = []

    def add_heading(title: str):
        if lines:
            lines.append("")
        lines.append(title)

    def add_list(items: list[str]):
        for item in items:
            if str(item).strip():
                lines.append(f"- {str(item).strip()}")

    add_heading("Overview")
    lines.append(str(course_body.get("overview", "")).strip())

    add_heading("Learning Objectives")
    add_list(course_body.get("learning_objectives") or [])

    add_heading("Core Concepts")
    for concept in course_body.get("core_concepts") or []:
        if not isinstance(concept, dict):
            continue
        concept_name = str(concept.get("concept", "")).strip()
        explanation = str(concept.get("explanation", "")).strip()
        code_example = str(concept.get("code_example", "")).strip()

        if concept_name:
            lines.append(f"{concept_name}:")
        if explanation:
            lines.append(explanation)
        if code_example:
            lines.append("Code example:")
            lines.append(code_example)
        lines.append("")

    while lines and not lines[-1].strip():
        lines.pop()

    add_heading("Worked Example")
    worked = course_body.get("worked_example") or {}
    if isinstance(worked, dict):
        scenario = str(worked.get("scenario", "")).strip()
        if scenario:
            lines.append(scenario)
        steps = worked.get("steps") or []
        if isinstance(steps, list) and steps:
            lines.append("Steps:")
            add_list(steps)
        code = str(worked.get("code", "")).strip()
        if code:
            lines.append("Code:")
            lines.append(code)

    add_heading("Common Mistakes")
    for item in course_body.get("common_mistakes") or []:
        if not isinstance(item, dict):
            continue
        mistake = str(item.get("mistake", "")).strip()
        fix = str(item.get("fix", "")).strip()
        if mistake:
            lines.append(f"- {mistake}")
        if fix:
            lines.append(f"  Fix: {fix}")

    add_heading("Summary")
    lines.append(str(course_body.get("summary", "")).strip())

    add_heading("Practice Tasks")
    add_list(course_body.get("practice_tasks") or [])

    return "\n".join(line for line in lines if line is not None).strip()


class Command(BaseCommand):
    help = "Generate a structured reading course and quizzes for an existing content item"

    def add_arguments(self, parser):
        group = parser.add_mutually_exclusive_group(required=True)
        group.add_argument("--title", type=str, help="Existing content title")
        group.add_argument("--content-id", type=int, help="Existing content ID")

        parser.add_argument("--quiz-count", type=int, default=3, help="Number of quizzes (default: 3)")
        parser.add_argument("--model", type=str, default=DEFAULT_MODEL, help="Model ID")
        parser.add_argument("--max-tokens", type=int, default=4096, help="Max completion tokens")
        parser.add_argument("--temperature", type=float, default=0.6, help="Sampling temperature")
        parser.add_argument("--top-p", type=float, default=0.7, help="Top-p nucleus sampling")
        parser.add_argument("--api-key", type=str, default=None, help="NVIDIA API key")
        parser.add_argument("--dry-run", action="store_true", help="Generate and print JSON only")

    def handle(self, *args, **options):
        quiz_count = max(1, int(options["quiz_count"]))
        model = options["model"].strip()
        max_tokens = max(1024, int(options["max_tokens"]))
        temperature = min(2.0, max(0.0, float(options["temperature"])))
        top_p = min(1.0, max(0.0, float(options["top_p"])))
        dry_run = bool(options["dry_run"])

        api_key = (
            options.get("api_key")
            or os.getenv("NVIDIA_API_KEY")
            or os.getenv("GROQ_API_KEY")
        )
        if not api_key:
            raise CommandError("Missing API key. Use --api-key or NVIDIA_API_KEY.")

        if options.get("content_id"):
            content = Content.objects.filter(pk=options["content_id"], is_active=True).first()
            if not content:
                raise CommandError(f"Content not found with id={options['content_id']}")
        else:
            title = options["title"].strip()
            matches = Content.objects.filter(title=title, is_active=True)
            if not matches.exists():
                raise CommandError(f"Content not found: {title}")
            if matches.count() > 1:
                ids = list(matches.values_list("id", flat=True))
                raise CommandError(f"Multiple active rows for title '{title}'. Use --content-id one of: {ids}")
            content = matches.first()

        req = self._build_prompt(
            content=content,
            quiz_count=quiz_count,
            max_tokens=max_tokens,
            temperature=temperature,
            top_p=top_p,
        )
        raw = self._call_nvidia(api_key=api_key, model=model, payload=req)
        parsed = self._validate_payload(raw, expected_quizzes=quiz_count)

        if dry_run:
            self.stdout.write(json.dumps(parsed, indent=2, ensure_ascii=False))
            return

        self._apply_to_db(content=content, payload=parsed, quiz_count=quiz_count)
        self.stdout.write(self.style.SUCCESS(f"Updated '{content.title}' with generated course body and {quiz_count} quizzes."))

    def _build_prompt(
        self,
        content: Content,
        quiz_count: int,
        max_tokens: int,
        temperature: float,
        top_p: float,
    ) -> dict[str, Any]:
        style_guide = {
            "beginner": "Use simple language and define terms briefly.",
            "intermediate": "Use practical language and include clear trade-offs.",
            "advanced": "Assume prior knowledge and discuss edge cases.",
        }.get(content.difficulty, "Use clear practical language.")

        system = (
            "You are a curriculum writer. Return strict JSON only. "
            "Write concise but rich educational content."
        )
        user = f"""
Generate learning material for this existing course:
- title: {content.title}
- topic: {content.topic}
- difficulty: {content.difficulty}
- current_duration_mins: {content.duration_mins}
- current_description: {str(content.description or '').strip()}

Requirements:
1) Keep writing style aligned with this guidance: {style_guide}
2) Return structured course text in JSON sections.
3) Generate exactly {quiz_count} quiz questions.
4) Quiz format: multiple_choice or true_false.
5) For true_false use option_a=True and option_b=False.
6) correct_answer should be A/B/C/D only.
7) Do not include markdown fences.

Return JSON schema exactly:
{{
  "course_title": "string",
  "topic": "string",
  "difficulty": "beginner|intermediate|advanced",
  "duration_mins": 45,
  "tags": ["string", "string"],
  "course_body": {{
    "overview": "string",
    "learning_objectives": ["string", "string", "string"],
    "core_concepts": [
      {{"concept": "string", "explanation": "string", "code_example": "string"}}
    ],
    "worked_example": {{
      "scenario": "string",
      "steps": ["string", "string"],
      "code": "string"
    }},
    "common_mistakes": [
      {{"mistake": "string", "fix": "string"}}
    ],
    "summary": "string",
    "practice_tasks": ["string", "string", "string"]
  }},
  "quizzes": [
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
""".strip()

        return {
            "messages": [
                {"role": "system", "content": system},
                {"role": "user", "content": user},
            ],
            "temperature": temperature,
            "top_p": top_p,
            "max_tokens": max_tokens,
        }

    def _call_nvidia(self, api_key: str, model: str, payload: dict[str, Any]) -> dict[str, Any]:
        response = requests.post(
            NVIDIA_CHAT_COMPLETIONS_URL,
            headers={
                "Authorization": f"Bearer {api_key}",
                "Content-Type": "application/json",
            },
            json={"model": model, **payload},
            timeout=120,
        )

        if response.status_code >= 400:
            try:
                err = response.json().get("error", {}).get("message", response.text)
            except Exception:
                err = response.text
            raise CommandError(f"NVIDIA API failed ({response.status_code}): {err}")

        try:
            llm_content = response.json()["choices"][0]["message"]["content"]
            blob = _extract_json_blob(llm_content)
            return json.loads(blob)
        except Exception as exc:
            raise CommandError(f"Failed to parse model output: {exc}")

    def _validate_payload(self, payload: dict[str, Any], expected_quizzes: int) -> dict[str, Any]:
        if not isinstance(payload, dict):
            raise CommandError("Model output must be a JSON object.")

        for key in ["course_title", "topic", "difficulty", "course_body", "quizzes"]:
            if key not in payload:
                raise CommandError(f"Missing key in model output: {key}")

        body = payload.get("course_body")
        if not isinstance(body, (str, dict)):
            raise CommandError("course_body must be a string or object.")
        if isinstance(body, dict):
            for section in [
                "overview",
                "learning_objectives",
                "core_concepts",
                "worked_example",
                "common_mistakes",
                "summary",
                "practice_tasks",
            ]:
                if section not in body:
                    raise CommandError(f"course_body missing section: {section}")

        quizzes = payload.get("quizzes")
        if not isinstance(quizzes, list) or len(quizzes) < expected_quizzes:
            raise CommandError(
                f"Expected at least {expected_quizzes} quizzes, got {0 if not isinstance(quizzes, list) else len(quizzes)}"
            )

        for idx, quiz in enumerate(quizzes[:expected_quizzes], start=1):
            for field in ["question_text", "question_type", "option_a", "option_b", "correct_answer"]:
                if not str(quiz.get(field, "")).strip():
                    raise CommandError(f"Quiz {idx} missing field: {field}")

            q_type = str(quiz.get("question_type", "")).strip().lower()
            if q_type == "multiple_choice":
                if not str(quiz.get("option_c", "")).strip() or not str(quiz.get("option_d", "")).strip():
                    raise CommandError(f"Quiz {idx} multiple_choice requires non-empty option_c and option_d")

        payload["difficulty"] = _normalize_difficulty(str(payload.get("difficulty", "beginner")))
        try:
            payload["duration_mins"] = max(20, min(240, int(payload.get("duration_mins", 45))))
        except Exception:
            payload["duration_mins"] = 45

        return payload

    @transaction.atomic
    def _apply_to_db(self, content: Content, payload: dict[str, Any], quiz_count: int):
        tags = payload.get("tags") or []
        if isinstance(tags, list):
            tags_str = ", ".join(str(t).strip().lower() for t in tags if str(t).strip())
        else:
            tags_str = str(tags)

        generated_course_body = payload.get("course_body", "")
        content.description = _render_course_body(generated_course_body)
        content.course_body = generated_course_body if isinstance(generated_course_body, (dict, str)) else None
        content.topic = str(payload.get("topic", content.topic)).strip().lower() or content.topic
        content.difficulty = _normalize_difficulty(str(payload.get("difficulty", content.difficulty)))
        content.duration_mins = int(payload.get("duration_mins", content.duration_mins))
        if tags_str:
            content.tags = tags_str
        content.save()

        Question.objects.filter(content=content).delete()

        for idx, q in enumerate(payload["quizzes"][:quiz_count], start=1):
            q_type = str(q.get("question_type", "multiple_choice")).strip().lower()
            if q_type not in {"multiple_choice", "true_false"}:
                q_type = "multiple_choice"

            option_map = {
                "A": str(q.get("option_a", "")).strip(),
                "B": str(q.get("option_b", "")).strip(),
                "C": str(q.get("option_c", "")).strip(),
                "D": str(q.get("option_d", "")).strip(),
            }
            if q_type == "true_false":
                option_map["A"] = "True"
                option_map["B"] = "False"
                option_map["C"] = ""
                option_map["D"] = ""

            Question.objects.create(
                content=content,
                question_text=str(q.get("question_text", "")).strip(),
                question_type=q_type,
                option_a=option_map["A"],
                option_b=option_map["B"],
                option_c=option_map["C"],
                option_d=option_map["D"],
                correct_answer=_normalize_correct_answer(str(q.get("correct_answer", "A")), option_map),
                explanation=str(q.get("explanation", "")).strip(),
                difficulty=_normalize_difficulty(str(payload.get("difficulty", content.difficulty))),
                order=idx,
                is_required=True,
                points=max(1, int(q.get("points") or 1)),
            )
