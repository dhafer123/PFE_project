"""
Django management command to load content from content_enhanced.csv into the Content model.

Usage: python manage.py load_content
"""

import csv
from pathlib import Path
from django.core.management.base import BaseCommand
from django.utils import timezone
from core.models import Content


class Command(BaseCommand):
    help = "Load content from content_enhanced.csv into the Content model"

    def add_arguments(self, parser):
        parser.add_argument(
            "--csv-path",
            type=str,
            default=None,
            help="Path to content CSV file. If not provided, uses content_enhanced.csv in workspace root.",
        )

    def handle(self, *args, **options):
        csv_path = options.get("csv_path")
        
        if not csv_path:
            # Default: look in the workspace root (parent of django_backend)
            current_dir = Path(__file__).resolve().parent
            workspace_root = current_dir.parent.parent.parent.parent  # core/management/commands/.. -> core -> .. -> django_backend -> .. (workspace)
            csv_path = workspace_root / "content_enhanced.csv"
        else:
            csv_path = Path(csv_path)

        if not csv_path.exists():
            self.stdout.write(
                self.style.ERROR(f"CSV file not found at {csv_path}")
            )
            return

        self.stdout.write(f"Loading content from {csv_path}")

        # Track content items for linking prerequisites
        content_by_id = {}
        rows_to_create = []

        # First pass: read CSV and prepare data
        with open(csv_path, "r", encoding="utf-8") as f:
            reader = csv.DictReader(f)
            for row in reader:
                content_id = int(row["content_id"])
                title = row["title"]
                description = row["description"]
                topic = row["topic"]
                difficulty = row["difficulty"].lower()  # Ensure lowercase for choices
                tags = row["tags"]
                duration_mins = int(row["duration_mins"])
                prerequisites_str = row["prerequisites"]

                # Check if content already exists
                if Content.objects.filter(title=title).exists():
                    self.stdout.write(
                        self.style.WARNING(f"Content '{title}' already exists, skipping")
                    )
                    continue

                rows_to_create.append(
                    {
                        "content_id": content_id,
                        "title": title,
                        "description": description,
                        "topic": topic,
                        "difficulty": difficulty,
                        "tags": tags,
                        "duration_mins": duration_mins,
                        "prerequisites_str": prerequisites_str,
                    }
                )

        # Second pass: create Content objects (without prerequisites first)
        for row in rows_to_create:
            content_id = row["content_id"]
            
            content = Content.objects.create(
                title=row["title"],
                description=row["description"],
                topic=row["topic"],
                difficulty=row["difficulty"],
                tags=row["tags"],
                duration_mins=row["duration_mins"],
                is_active=True,
            )
            content_by_id[content_id] = content
            self.stdout.write(
                self.style.SUCCESS(f"Created: {content.title} (ID: {content.id})")
            )

        # Third pass: link prerequisites
        for row in rows_to_create:
            content_id = row["content_id"]
            prerequisites_str = row["prerequisites_str"]
            content = content_by_id[content_id]

            if prerequisites_str.lower() != "none" and prerequisites_str:
                # Parse prerequisite IDs (comma or semicolon separated)
                prereq_ids = [
                    int(p.strip())
                    for p in prerequisites_str.replace(";", ",").split(",")
                    if p.strip()
                ]
                
                for prereq_id in prereq_ids:
                    if prereq_id in content_by_id:
                        content.prerequisites.add(content_by_id[prereq_id])
                        self.stdout.write(
                            self.style.SUCCESS(
                                f"  Linked prerequisite: {content_by_id[prereq_id].title} → {content.title}"
                            )
                        )

        total = len(content_by_id)
        self.stdout.write(
            self.style.SUCCESS(f"\n✓ Successfully loaded {total} content items")
        )
