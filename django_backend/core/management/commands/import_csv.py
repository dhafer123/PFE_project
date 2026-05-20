"""
Management command to seed the database from the existing CSV files.

Usage (run from django_backend/):
    python manage.py import_csv
    python manage.py import_csv --content ../content_enhanced.csv --interactions ../interactions_enhanced.csv

Steps performed:
    1. Pass 1 — import all Content rows (no prerequisites yet).
    2. Pass 2 — wire up the prerequisites M2M using the CSV IDs collected in pass 1.
    3. Import interactions file:
           - Create a placeholder User per unique user_id if one does not exist.
           - Create / update a UserInteraction per (user, content) pair.
"""

import csv
import os

from django.contrib.auth import get_user_model
from django.core.management.base import BaseCommand, CommandError

from core.models import Content, UserInteraction

User = get_user_model()

# Default paths are relative to the manage.py location (django_backend/).
DEFAULT_CONTENT_PATH = os.path.join(
    os.path.dirname(__file__), "..", "..", "..", "..", "content_enhanced.csv"
)
DEFAULT_INTERACTIONS_PATH = os.path.join(
    os.path.dirname(__file__), "..", "..", "..", "..", "interactions_enhanced.csv"
)


class Command(BaseCommand):
    help = "Import content and interactions from CSV files into the database."

    def add_arguments(self, parser):
        parser.add_argument(
            "--content",
            default=DEFAULT_CONTENT_PATH,
            help="Path to content CSV (default: ../../../../content_enhanced.csv relative to this file)",
        )
        parser.add_argument(
            "--interactions",
            default=DEFAULT_INTERACTIONS_PATH,
            help="Path to interactions CSV (default: ../../../../interactions_enhanced.csv relative to this file)",
        )

    def handle(self, *args, **options):
        content_path = os.path.normpath(options["content"])
        interactions_path = os.path.normpath(options["interactions"])

        if not os.path.exists(content_path):
            raise CommandError(f"Content CSV not found: {content_path}")
        if not os.path.exists(interactions_path):
            raise CommandError(f"Interactions CSV not found: {interactions_path}")

        csv_to_django = self._import_content(content_path)
        self._import_interactions(interactions_path, csv_to_django)
        self.stdout.write(self.style.SUCCESS("✓ Import complete."))

    # ------------------------------------------------------------------
    # Private helpers
    # ------------------------------------------------------------------

    def _import_content(self, path: str) -> dict[int, int]:
        """
        Returns a dict mapping  csv_content_id  →  django_pk  so that
        _import_interactions can resolve references without extra queries.
        """
        self.stdout.write(f"Importing content from {path} …")

        # ------ Pass 1: create Content objects without prerequisites ------
        csv_to_django: dict[int, int] = {}   # {csv_id: django_pk}
        prereq_map: dict[int, str] = {}      # {csv_id: "1;2;3" string}
        created_count = 0

        with open(path, newline="", encoding="utf-8") as fh:
            reader = csv.DictReader(fh)
            for row in reader:
                csv_id = int(row["content_id"].strip())
                prereq_map[csv_id] = row.get("prerequisites", "none").strip()

                obj, created = Content.objects.update_or_create(
                    title=row["title"].strip(),
                    defaults={
                        "description": row["description"].strip(),
                        "topic": row["topic"].strip(),
                        "difficulty": row["difficulty"].strip(),
                        "tags": row["tags"].strip(),
                        "duration_mins": int(row["duration_mins"].strip()),
                    },
                )
                csv_to_django[csv_id] = obj.pk
                if created:
                    created_count += 1

        self.stdout.write(f"  Created {created_count} new content items.")

        # ------ Pass 2: wire prerequisites --------------------------------
        linked = 0
        for csv_id, prereq_str in prereq_map.items():
            if prereq_str in ("none", "", "null"):
                continue
            try:
                obj = Content.objects.get(pk=csv_to_django[csv_id])
            except (KeyError, Content.DoesNotExist):
                continue

            obj.prerequisites.clear()
            for raw in prereq_str.split(";"):
                raw = raw.strip()
                if not raw.isdigit():
                    continue
                pid = int(raw)
                if pid in csv_to_django:
                    prereq_obj = Content.objects.get(pk=csv_to_django[pid])
                    obj.prerequisites.add(prereq_obj)
                    linked += 1

        self.stdout.write(f"  Linked {linked} prerequisite relationships.")
        self.stdout.write(self.style.SUCCESS(f"  Content done. {len(csv_to_django)} rows processed."))
        return csv_to_django

    def _import_interactions(self, path: str, csv_to_django: dict[int, int]) -> None:
        self.stdout.write(f"Importing interactions from {path} …")

        count = 0
        skipped = 0

        with open(path, newline="", encoding="utf-8") as fh:
            reader = csv.DictReader(fh)
            for row in reader:
                csv_content_id = int(row["content_id"].strip())
                django_pk = csv_to_django.get(csv_content_id)

                if django_pk is None:
                    self.stderr.write(
                        f"  Skipping row: content_id {csv_content_id} not found in import map."
                    )
                    skipped += 1
                    continue

                # Get-or-create a placeholder user for each CSV user_id.
                # In production these will be replaced by real registered users.
                csv_user_id = row["user_id"].strip()
                user, _ = User.objects.get_or_create(
                    username=f"csv_user_{csv_user_id}",
                    defaults={"email": f"csv_user_{csv_user_id}@placeholder.local"},
                )

                content = Content.objects.get(pk=django_pk)

                quiz_raw = row.get("quiz_score", "").strip()
                quiz_score = float(quiz_raw) if quiz_raw else None

                UserInteraction.objects.update_or_create(
                    user=user,
                    content=content,
                    defaults={
                        "time_spent_seconds": int(row.get("time_spent", 0) or 0),
                        "quiz_score": quiz_score,
                        "completed": row.get("completed", "0").strip() == "1",
                        "liked": row.get("liked", "0").strip() == "1",
                        "video_watched": row.get("video_watched", "0").strip() == "1",
                        "notes_taken": row.get("notes_taken", "0").strip() == "1",
                        "interactions_count": int(row.get("interactions_count", 1) or 1),
                    },
                )
                count += 1

        if skipped:
            self.stdout.write(self.style.WARNING(f"  Skipped {skipped} rows with unresolved content_id."))
        self.stdout.write(self.style.SUCCESS(f"  Interactions done. {count} records processed."))
