from django.contrib import admin
from django.contrib.auth.admin import UserAdmin as BaseUserAdmin

from .models import (
    Content,
    ContentProgress,
    User,
    UserInteraction,
    UserProfile,
    UserAchievement,
    XPEvent,
)


# ---------------------------------------------------------------------------
# User
# ---------------------------------------------------------------------------

@admin.register(User)
class UserAdmin(BaseUserAdmin):
    list_display = ["username", "email", "get_level", "get_skill_score", "is_staff", "date_joined"]
    list_filter = ["is_staff", "is_superuser", "is_active"]
    search_fields = ["username", "email", "first_name", "last_name"]

    @admin.display(description="Level")
    def get_level(self, obj):
        return obj.get_level()

    @admin.display(description="Skill Score")
    def get_skill_score(self, obj):
        return obj.get_skill_score()


# ---------------------------------------------------------------------------
# Content
# ---------------------------------------------------------------------------

@admin.register(Content)
class ContentAdmin(admin.ModelAdmin):
    list_display = ["id", "title", "topic", "difficulty", "duration_mins", "is_active", "created_at"]
    list_filter = ["topic", "difficulty", "is_active"]
    search_fields = ["title", "description", "tags"]
    list_editable = ["is_active"]
    filter_horizontal = ["prerequisites"]
    readonly_fields = ["created_at", "updated_at"]
    ordering = ["topic", "difficulty", "title"]

    fieldsets = [
        (None, {"fields": ["title", "description", "topic", "difficulty", "is_active"]}),
        ("Details", {"fields": ["tags", "duration_mins", "prerequisites"]}),
        ("Timestamps", {"fields": ["created_at", "updated_at"], "classes": ["collapse"]}),
    ]


# ---------------------------------------------------------------------------
# UserInteraction
# ---------------------------------------------------------------------------

@admin.register(UserInteraction)
class UserInteractionAdmin(admin.ModelAdmin):
    list_display = [
        "user", "content", "quiz_score", "completed",
        "liked", "interactions_count", "last_accessed_at",
    ]
    list_filter = ["completed", "liked", "video_watched"]
    search_fields = ["user__username", "content__title"]
    raw_id_fields = ["user", "content"]
    readonly_fields = ["completed_at", "first_accessed_at", "last_accessed_at"]
    date_hierarchy = "last_accessed_at"

    fieldsets = [
        ("Relationship", {"fields": ["user", "content"]}),
        ("Engagement", {"fields": ["time_spent_seconds", "quiz_score", "interactions_count"]}),
        ("Flags", {"fields": ["liked", "video_watched", "notes_taken", "completed"]}),
        ("Timestamps", {"fields": ["completed_at", "first_accessed_at", "last_accessed_at"], "classes": ["collapse"]}),
    ]


# ---------------------------------------------------------------------------
# ContentProgress
# ---------------------------------------------------------------------------

@admin.register(ContentProgress)
class ContentProgressAdmin(admin.ModelAdmin):
    list_display = ["user", "content", "status", "progress_percent", "last_updated"]
    list_filter = ["status"]
    search_fields = ["user__username", "content__title"]
    raw_id_fields = ["user", "content"]
    readonly_fields = ["started_at", "completed_at", "last_updated"]
    date_hierarchy = "last_updated"


# ---------------------------------------------------------------------------
# UserProfile
# ---------------------------------------------------------------------------

@admin.register(UserProfile)
class UserProfileAdmin(admin.ModelAdmin):
    list_display = [
        "user",
        "total_xp",
        "current_level",
        "active_theme",
        "active_avatar",
        "active_achievement_accent_color",
    ]
    search_fields = ["user__username", "user__email"]
    raw_id_fields = ["user"]


# ---------------------------------------------------------------------------
# XPEvent
# ---------------------------------------------------------------------------

@admin.register(XPEvent)
class XPEventAdmin(admin.ModelAdmin):
    list_display = ["user", "action_name", "xp_amount", "created_at"]
    list_filter = ["action_name", "created_at"]
    search_fields = ["user__username", "user__email", "action_name"]
    raw_id_fields = ["user"]
    readonly_fields = ["created_at"]
    date_hierarchy = "created_at"


# ---------------------------------------------------------------------------
# UserAchievement
# ---------------------------------------------------------------------------

@admin.register(UserAchievement)
class UserAchievementAdmin(admin.ModelAdmin):
    list_display = ["user", "achievement_key", "earned_at"]
    list_filter = ["achievement_key", "earned_at"]
    search_fields = ["user__username", "user__email", "achievement_key"]
    raw_id_fields = ["user"]
    readonly_fields = ["earned_at"]
    date_hierarchy = "earned_at"
