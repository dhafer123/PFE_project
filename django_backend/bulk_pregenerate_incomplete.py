import os
from django.core.management import call_command
from django.db.models import Count

from core.models import Content


def main() -> None:
    api_key = os.getenv("NVIDIA_API_KEY")
    if not api_key:
        raise RuntimeError("NVIDIA_API_KEY is not set.")

    rows = (
        Content.objects.filter(is_active=True)
        .annotate(qc=Count("questions"))
        .filter(qc__lt=3)
        .order_by("id")
    )
    ids = list(rows.values_list("id", flat=True))
    total = len(ids)

    failed: list[int] = []
    print(f"RESUME_START incomplete_total={total}")

    for idx, content_id in enumerate(ids, start=1):
        print(f"[{idx}/{total}] generating id={content_id}")
        success = False

        for attempt in range(1, 4):
            try:
                call_command(
                    "pregenerate_content_with_nvidia",
                    content_id=content_id,
                    quiz_count=3,
                    api_key=api_key,
                )
                success = True
                if attempt > 1:
                    print(f"[{idx}/{total}] id={content_id} succeeded on retry {attempt}")
                break
            except Exception as exc:
                print(f"[{idx}/{total}] id={content_id} attempt={attempt} failed: {exc}")

        if not success:
            failed.append(content_id)

    print(f"RESUME_DONE incomplete_total={total} failed={len(failed)}")
    if failed:
        print("FAILED_IDS=" + ",".join(str(x) for x in failed))


main()
