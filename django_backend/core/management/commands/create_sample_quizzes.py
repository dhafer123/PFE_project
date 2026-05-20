"""
Django management command to create sample quiz questions for content items.

Usage: python manage.py create_sample_quizzes
"""

from django.core.management.base import BaseCommand
from core.models import Content, Question


class Command(BaseCommand):
    help = "Create sample quiz questions for content items"

    def handle(self, *args, **options):
        # Sample quizzes for popular courses
        quizzes_data = [
            {
                "content_title": "Python Basics",
                "questions": [
                    {
                        "text": "What is the correct syntax to declare a variable in Python?",
                        "type": "multiple_choice",
                        "options": {"A": "var x = 5", "B": "x = 5", "C": "x := 5", "D": "int x = 5"},
                        "correct": "B",
                        "explanation": "Python uses simple assignment syntax without variable type declaration.",
                        "difficulty": "beginner",
                        "points": 1,
                    },
                    {
                        "text": "Python is a dynamically typed language.",
                        "type": "true_false",
                        "options": {"A": "True", "B": "False"},
                        "correct": "A",
                        "explanation": "Python determines variable types at runtime, making it dynamically typed.",
                        "difficulty": "beginner",
                        "points": 1,
                    },
                ]
            },
            {
                "content_title": "Loops in Python",
                "questions": [
                    {
                        "text": "What is the output of: for i in range(3): print(i)",
                        "type": "multiple_choice",
                        "options": {
                            "A": "0 1 2 3",
                            "B": "1 2 3",
                            "C": "0 1 2",
                            "D": "Error"
                        },
                        "correct": "C",
                        "explanation": "range(3) produces [0, 1, 2]. The loop exits before reaching 3.",
                        "difficulty": "beginner",
                        "points": 1,
                    },
                ]
            },
            {
                "content_title": "Python Functions",
                "questions": [
                    {
                        "text": "What is a lambda function in Python?",
                        "type": "multiple_choice",
                        "options": {
                            "A": "A regular named function",
                            "B": "An anonymous one-line function",
                            "C": "A function that returns a list",
                            "D": "A function in the math module"
                        },
                        "correct": "B",
                        "explanation": "Lambda functions are anonymous functions defined in a single line using the lambda keyword.",
                        "difficulty": "intermediate",
                        "points": 1,
                    },
                ]
            },
        ]

        created_count = 0
        skipped_count = 0

        for quiz in quizzes_data:
            try:
                content = Content.objects.get(title=quiz["content_title"])
                for idx, q in enumerate(quiz["questions"]):
                    existing = Question.objects.filter(
                        content=content,
                        order=idx + 1
                    ).exists()

                    if existing:
                        skipped_count += 1
                        continue

                    # Prepare options
                    options = q.get("options", {})
                    question = Question.objects.create(
                        content=content,
                        question_text=q["text"],
                        question_type=q["type"],
                        option_a=options.get("A", ""),
                        option_b=options.get("B", ""),
                        option_c=options.get("C", ""),
                        option_d=options.get("D", ""),
                        correct_answer=q["correct"],
                        explanation=q.get("explanation", ""),
                        difficulty=q.get("difficulty", "beginner"),
                        order=idx + 1,
                        is_required=True,
                        points=q.get("points", 1),
                    )
                    created_count += 1
                    self.stdout.write(
                        self.style.SUCCESS(f"✓ Created: {content.title} → Q{idx + 1}")
                    )
            except Content.DoesNotExist:
                self.stdout.write(
                    self.style.WARNING(f"⚠ Content '{quiz['content_title']}' not found, skipping quizzes")
                )

        self.stdout.write(
            self.style.SUCCESS(f"\n✓ Created {created_count} quiz questions (skipped {skipped_count} existing)")
        )
