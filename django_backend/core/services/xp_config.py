from __future__ import annotations

from bisect import bisect_right


# XP granted per user action.
XP_ACTION_VALUES = {
    "course_read": 20,
    "video_watched": 15,
    "notes_saved": 10,
    "quiz_completed": 30,
    "quiz_perfect": 50,
    "daily_login": 12,
    "streak_bonus": 25,
}


# Level thresholds and optional unlocks.
LEVELS = [
    {
        "level": 1,
        "required_xp": 0,
        "theme_unlock": "default",
        "avatar_unlock": "adventurer_avatar",
    },
    {"level": 2, "required_xp": 80},
    {"level": 3, "required_xp": 180},
    {"level": 4, "required_xp": 320},
    {"level": 5, "required_xp": 500, "theme_unlock": "aurora"},
    {"level": 6, "required_xp": 720},
    {"level": 7, "required_xp": 980},
    {"level": 8, "required_xp": 1280},
    {"level": 9, "required_xp": 1620},
    {
        "level": 10,
        "required_xp": 2000,
        "theme_unlock": "ember",
        "avatar_unlock": "astronaut_avatar",
    },
    {"level": 11, "required_xp": 2440},
    {"level": 12, "required_xp": 2920},
    {"level": 13, "required_xp": 3440},
    {"level": 14, "required_xp": 4020},
    {
        "level": 15,
        "required_xp": 4660,
        "theme_unlock": "midnight",
        "avatar_unlock": "wizard_avatar",
    },
    {"level": 16, "required_xp": 5360},
    {"level": 17, "required_xp": 6120},
    {"level": 18, "required_xp": 6940, "avatar_unlock": "legend_avatar"},
    {"level": 19, "required_xp": 7820},
    {"level": 20, "required_xp": 8760, "theme_unlock": "frost"},
]

_LEVEL_THRESHOLDS = [entry["required_xp"] for entry in LEVELS]


def get_level_for_xp(total_xp: int) -> int:
    """Return the current level for a given total XP value."""
    xp = max(0, int(total_xp))
    index = bisect_right(_LEVEL_THRESHOLDS, xp) - 1
    return LEVELS[max(index, 0)]["level"]


def get_next_level_threshold(current_level: int) -> int | None:
    """Return the XP required for the next level, or None at max level."""
    level = max(1, int(current_level))
    for entry in LEVELS:
        if entry["level"] > level:
            return entry["required_xp"]
    return None
