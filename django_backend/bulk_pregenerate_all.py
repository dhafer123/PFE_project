import os
from django.core.management import call_command
from core.models import Content


def main() -> None:
    api_key = os.getenv("NVIDIA_API_KEY")
    if not api_key:
        raise RuntimeError("NVIDIA_API_KEY is not set.")

    ids = list(
        Content.objects.filter(is_active=True)
        .order_by("id")
        .values_list("id", flat=True)
    )
    total = len(ids)
    failed: list[int] = []

    print(f"BULK_START total={total}")

    for idx, content_id in enumerate(ids, start=1):
        print(f"[{idx}/{total}] generating id={content_id}")
        try:
            call_command(
                "pregenerate_content_with_nvidia",
                content_id=content_id,
                quiz_count=3,
                api_key=api_key,
            )
        except Exception as exc:
            print(f"[{idx}/{total}] FAILED id={content_id}: {exc}")
            failed.append(content_id)

    print(f"BULK_DONE total={total} failed={len(failed)}")
    if failed:
        print("FAILED_IDS=" + ",".join(str(x) for x in failed))


main()
