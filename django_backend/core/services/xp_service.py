from __future__ import annotations

from datetime import timedelta
import time
from math import ceil
from typing import Any

from django.db.models import Count
from django.db import OperationalError, transaction
from django.utils import timezone

from core.models import UserAchievement, UserProfile, XPEvent

from .xp_config import LEVELS, XP_ACTION_VALUES, get_level_for_xp, get_next_level_threshold


COOLDOWN_WINDOWS = {
    "course_read": timedelta(minutes=10),
    "notes_saved": timedelta(minutes=10),
    "video_watched": timedelta(minutes=10),
    "daily_login": timedelta(hours=20),
}


ACHIEVEMENTS = [
    {
        "key": "first_step",
        "name": "First Step",
        "description": "Complete your first quiz",
        "hex": "#4FC3F7",
    },
    {
        "key": "on_a_roll",
        "name": "On a Roll",
        "description": "Reach a 3-day login streak",
        "hex": "#80DEEA",
    },
    {
        "key": "perfectionist",
        "name": "Perfectionist",
        "description": "Get a perfect score on any quiz",
        "hex": "#FF6D00",
    },
    {
        "key": "bookworm",
        "name": "Bookworm",
        "description": "Read 10 courses",
        "hex": "#8BA3C5",
    },
    {
        "key": "cinephile",
        "name": "Cinephile",
        "description": "Watch 20 videos",
        "hex": "#4FC3F7",
    },
    {
        "key": "notekeeper",
        "name": "Notekeeper",
        "description": "Save notes 15 times",
        "hex": "#7C4DFF",
    },
    {
        "key": "dedicated",
        "name": "Dedicated",
        "description": "Reach a 7-day login streak",
        "hex": "#FF6D00",
    },
    {
        "key": "scholar",
        "name": "Scholar",
        "description": "Reach level 5",
        "hex": "#8BA3C5",
    },
    {
        "key": "expert",
        "name": "Expert",
        "description": "Reach level 10",
        "hex": "#7C4DFF",
    },
    {
        "key": "legend",
        "name": "Legend",
        "description": "Reach level 18",
        "hex": "#80DEEA",
    },
]


def _compute_login_streak(user) -> int:
    """Compute current consecutive-day streak from daily_login XP events."""
    raw_rows = (
        XPEvent.objects.filter(user=user, action_name="daily_login")
        .order_by("-created_at")
        .values_list("created_at", flat=True)
    )

    unique_days = []
    seen_days = set()
    for ts in raw_rows:
        local_day = timezone.localtime(ts).date() if timezone.is_aware(ts) else ts.date()
        if local_day in seen_days:
            continue
        seen_days.add(local_day)
        unique_days.append(local_day)

    if not unique_days:
        return 0

    streak = 1
    expected_previous_day = unique_days[0] - timedelta(days=1)
    for day in unique_days[1:]:
        if day == expected_previous_day:
            streak += 1
            expected_previous_day = day - timedelta(days=1)
            continue
        break

    return streak


def get_login_streak(user) -> int:
    return _compute_login_streak(user)


def _has_perfect_quiz(user) -> bool:
    return XPEvent.objects.filter(user=user, action_name="quiz_perfect").exists()


def check_achievements(user, profile: UserProfile) -> list[dict[str, str]]:
    """Evaluate and persist newly earned achievements for the user."""
    existing_keys = set(
        UserAchievement.objects.filter(user=user).values_list("achievement_key", flat=True)
    )

    event_counts = {
        row["action_name"]: int(row["total"])
        for row in XPEvent.objects.filter(user=user)
        .values("action_name")
        .annotate(total=Count("id"))
    }

    current_login_streak = _compute_login_streak(user)
    has_any_quiz = (
        event_counts.get("quiz_completed", 0) + event_counts.get("quiz_perfect", 0)
    ) > 0

    conditions = {
        "first_step": has_any_quiz,
        "on_a_roll": current_login_streak >= 3,
        "perfectionist": _has_perfect_quiz(user),
        "bookworm": event_counts.get("course_read", 0) >= 10,
        "cinephile": event_counts.get("video_watched", 0) >= 20,
        "notekeeper": event_counts.get("notes_saved", 0) >= 15,
        "dedicated": current_login_streak >= 7,
        "scholar": int(profile.current_level) >= 5,
        "expert": int(profile.current_level) >= 10,
        "legend": int(profile.current_level) >= 18,
    }

    newly_earned = []
    for achievement in ACHIEVEMENTS:
        key = achievement["key"]
        if key in existing_keys:
            continue
        if not conditions.get(key, False):
            continue

        UserAchievement.objects.create(user=user, achievement_key=key)
        newly_earned.append(
            {
                "key": key,
                "name": achievement["name"],
                "description": achievement["description"],
                "hex": achievement["hex"],
            }
        )
        existing_keys.add(key)

    if newly_earned:
        profile.active_achievement_accent_color = newly_earned[-1]["hex"]
        profile.save(update_fields=["active_achievement_accent_color"])

    return newly_earned


def _collect_unlocks(old_level: int, new_level: int) -> list[dict[str, str]]:
    """Collect any theme/avatar unlocks crossed between old and new levels."""
    if new_level <= old_level:
        return []

    unlocks: list[dict[str, str]] = []
    for entry in LEVELS:
        level = int(entry["level"])
        if not (old_level < level <= new_level):
            continue

        theme_key = entry.get("theme_unlock")
        avatar_key = entry.get("avatar_unlock")

        if theme_key:
            unlocks.append({"type": "theme", "key": str(theme_key)})
        if avatar_key:
            unlocks.append({"type": "avatar", "key": str(avatar_key)})

    return unlocks


def _build_unknown_action_error(action_name: str) -> dict[str, Any]:
    return {
        "ok": False,
        "error_code": "unknown_action",
        "error": f"Unknown action name: {action_name}",
        "allowed_actions": sorted(XP_ACTION_VALUES.keys()),
    }


def _build_cooldown_error(action_name: str, seconds_remaining: int) -> dict[str, Any]:
    return {
        "ok": False,
        "error_code": "cooldown_active",
        "error": f"Action '{action_name}' is on cooldown.",
        "seconds_remaining": int(seconds_remaining),
    }


def award_xp(user, action_name: str, metadata: Any | None = None) -> dict[str, Any]:
    """
    Award XP for a user action and return the updated progression payload.

    Returns an error dict for invalid actions or active cooldown windows.
    """
    normalized_action = str(action_name or "").strip().lower()
    if normalized_action not in XP_ACTION_VALUES:
        return _build_unknown_action_error(normalized_action)

    metadata_payload = metadata if metadata is not None else {}
    xp_gained = int(XP_ACTION_VALUES[normalized_action])
    now = timezone.now()

    max_attempts = 3
    for attempt in range(1, max_attempts + 1):
        try:
            with transaction.atomic():
                profile, _ = UserProfile.objects.select_for_update().get_or_create(user=user)

                cooldown_window = COOLDOWN_WINDOWS.get(normalized_action)
                if cooldown_window:
                    last_event = (
                        XPEvent.objects.filter(user=user, action_name=normalized_action)
                        .only("created_at")
                        .order_by("-created_at")
                        .first()
                    )
                    if last_event is not None:
                        next_allowed_at = last_event.created_at + cooldown_window
                        if next_allowed_at > now:
                            seconds_remaining = max(
                                1,
                                ceil((next_allowed_at - now).total_seconds()),
                            )
                            return _build_cooldown_error(normalized_action, seconds_remaining)

                old_total_xp = max(0, int(profile.total_xp))
                old_level = get_level_for_xp(old_total_xp)

                new_total_xp = old_total_xp + xp_gained
                new_level = get_level_for_xp(new_total_xp)
                leveled_up = new_level > old_level

                profile.total_xp = new_total_xp
                profile.current_level = new_level
                profile.save(update_fields=["total_xp", "current_level"])

                XPEvent.objects.create(
                    user=user,
                    action_name=normalized_action,
                    xp_amount=xp_gained,
                    metadata=metadata_payload,
                )

                new_achievements = check_achievements(user=user, profile=profile)
            break
        except OperationalError as exc:
            if "database is locked" not in str(exc).lower() or attempt >= max_attempts:
                raise
            time.sleep(0.1 * (2 ** (attempt - 1)))

    unlocks = _collect_unlocks(old_level=old_level, new_level=new_level)

    return {
        "ok": True,
        "action_name": normalized_action,
        "xp_gained": xp_gained,
        "total_xp": new_total_xp,
        "level": new_level,
        "leveled_up": leveled_up,
        "new_unlocks": unlocks,
        "new_achievements": new_achievements,
        "next_level_threshold": get_next_level_threshold(new_level),
    }
