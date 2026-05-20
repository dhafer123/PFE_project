from django.contrib.auth import get_user_model
from django.contrib.auth.password_validation import validate_password
from django.db.models import Avg, Sum
from rest_framework import serializers

from .models import (
    Content, ContentProgress, RecommendationFeedback, UserInteraction,
    Question, QuizAttempt
)

User = get_user_model()


# ---------------------------------------------------------------------------
# Auth / User
# ---------------------------------------------------------------------------

class UserRegistrationSerializer(serializers.ModelSerializer):
    """Used by POST /api/auth/register/ — public endpoint."""

    password = serializers.CharField(
        write_only=True, validators=[validate_password]
    )
    password2 = serializers.CharField(write_only=True, label="Confirm password")

    class Meta:
        model = User
        fields = ["username", "email", "password", "password2", "first_name", "last_name"]

    def validate(self, attrs):
        if attrs["password"] != attrs["password2"]:
            raise serializers.ValidationError({"password": "Passwords do not match."})
        return attrs

    def create(self, validated_data):
        validated_data.pop("password2")
        return User.objects.create_user(**validated_data)


class UserProfileSerializer(serializers.ModelSerializer):
    """
    Read-heavy profile serializer.  Computed fields (skill_score, level,
    completed_content_ids) are derived from UserInteraction rows on the fly.
    """

    skill_score = serializers.FloatField(source="get_skill_score", read_only=True)
    level = serializers.CharField(source="get_level", read_only=True)
    completed_content_ids = serializers.SerializerMethodField()
    total_interactions = serializers.SerializerMethodField()
    avg_quiz_score = serializers.SerializerMethodField()
    preferred_topics_list = serializers.SerializerMethodField()

    class Meta:
        model = User
        fields = [
            "id",
            "username",
            "email",
            "first_name",
            "last_name",
            "skill_score",
            "level",
            "preferred_level",
            "preferred_topics",
            "preferred_topics_list",
            "onboarding_completed",
            "total_interactions",
            "avg_quiz_score",
            "completed_content_ids",
            "date_joined",
        ]
        read_only_fields = ["date_joined"]

    def get_completed_content_ids(self, obj) -> list[int]:
        return obj.get_completed_content_ids()

    def get_total_interactions(self, obj) -> int:
        return (
            obj.interactions.aggregate(total=Sum("interactions_count"))["total"]
            or 0
        )

    def get_avg_quiz_score(self, obj) -> float:
        return float(
            obj.interactions.filter(quiz_score__isnull=False)
            .aggregate(avg=Avg("quiz_score"))["avg"]
            or 0.0
        )

    def get_preferred_topics_list(self, obj) -> list[str]:
        return obj.get_preferred_topics_list()


# ---------------------------------------------------------------------------
# Content
# ---------------------------------------------------------------------------

class ContentSerializer(serializers.ModelSerializer):
    """
    Full content serializer.  prerequisites_ids exposes the M2M as a flat
    list of PKs so the client can request prerequisite details separately.
    tags_list parses the comma-separated tags string into a Python list.
    """

    prerequisites_ids = serializers.PrimaryKeyRelatedField(
        source="prerequisites",
        many=True,
        queryset=Content.objects.all(),
        required=False,
    )
    tags_list = serializers.SerializerMethodField(read_only=True)

    class Meta:
        model = Content
        fields = [
            "id",
            "title",
            "description",
            "course_body",
            "topic",
            "difficulty",
            "tags",
            "tags_list",
            "duration_mins",
            "prerequisites_ids",
            "is_active",
            "created_at",
            "updated_at",
        ]
        read_only_fields = ["created_at", "updated_at"]

    def get_tags_list(self, obj) -> list[str]:
        return obj.get_tags_list()


# ---------------------------------------------------------------------------
# UserInteraction
# ---------------------------------------------------------------------------

class UserInteractionSerializer(serializers.ModelSerializer):
    """
    Serializer for logging and reading user–content engagement.

    content_title and days_since_last are read-only conveniences for the
    Flutter UI so it does not need a separate content fetch.
    """

    content_title = serializers.CharField(source="content.title", read_only=True)
    days_since_last = serializers.IntegerField(read_only=True)

    class Meta:
        model = UserInteraction
        fields = [
            "id",
            "content",
            "content_title",
            "time_spent_seconds",
            "quiz_score",
            "liked",
            "video_watched",
            "notes_taken",
            "interactions_count",
            "completed",
            "completed_at",
            "first_accessed_at",
            "last_accessed_at",
            "days_since_last",
        ]
        read_only_fields = ["completed_at", "first_accessed_at", "last_accessed_at"]


# ---------------------------------------------------------------------------
# ContentProgress
# ---------------------------------------------------------------------------

class ContentProgressSerializer(serializers.ModelSerializer):
    """
    Serializer for creating, reading, and updating progress entries.

    content_title and content_difficulty are read-only fields added so the
    Flutter UI can render them without an extra Content fetch.
    """

    content_title = serializers.CharField(source="content.title", read_only=True)
    content_difficulty = serializers.CharField(source="content.difficulty", read_only=True)

    class Meta:
        model = ContentProgress
        fields = [
            "id",
            "content",
            "content_title",
            "content_difficulty",
            "status",
            "progress_percent",
            "section_index",
            "notes_text",
            "started_at",
            "completed_at",
            "last_updated",
        ]
        read_only_fields = ["started_at", "completed_at", "last_updated"]


# ---------------------------------------------------------------------------
# Recommendation feedback
# ---------------------------------------------------------------------------

class RecommendationFeedbackSerializer(serializers.ModelSerializer):
    """Serializer for logging recommendation feedback events."""

    content_title = serializers.CharField(source="content.title", read_only=True)

    class Meta:
        model = RecommendationFeedback
        fields = [
            "id",
            "content",
            "content_title",
            "request_id",
            "rank_position",
            "event_type",
            "dwell_seconds",
            "source",
            "metadata",
            "created_at",
        ]
        read_only_fields = ["created_at"]

    def validate_rank_position(self, value):
        if value is not None and value < 1:
            raise serializers.ValidationError("rank_position must be >= 1.")
        return value


# ---------------------------------------------------------------------------
# Question
# ---------------------------------------------------------------------------

class QuestionSerializer(serializers.ModelSerializer):
    """Serializer for quiz questions with options and correct answers."""

    correct_answer_list = serializers.SerializerMethodField(read_only=True)

    class Meta:
        model = Question
        fields = [
            "id",
            "content",
            "question_text",
            "question_type",
            "option_a",
            "option_b",
            "option_c",
            "option_d",
            "correct_answer",
            "correct_answer_list",
            "explanation",
            "difficulty",
            "order",
            "is_required",
            "points",
            "created_at",
            "updated_at",
        ]
        read_only_fields = ["created_at", "updated_at", "correct_answer_list"]

    def get_correct_answer_list(self, obj) -> list[str]:
        return obj.get_correct_answers()


# ---------------------------------------------------------------------------
# QuizAttempt
# ---------------------------------------------------------------------------

class QuizAttemptSerializer(serializers.ModelSerializer):
    """Serializer for quiz attempt records."""

    question_text = serializers.CharField(source="question.question_text", read_only=True)
    content_title = serializers.CharField(source="content.title", read_only=True)

    class Meta:
        model = QuizAttempt
        fields = [
            "id",
            "user",
            "content",
            "content_title",
            "question",
            "question_text",
            "user_answer",
            "is_correct",
            "points_earned",
            "attempt_number",
            "time_spent_seconds",
            "attempted_at",
        ]
        read_only_fields = ["attempted_at", "is_correct", "points_earned"]

    def validate(self, attrs):
        """Validate answer and compute points earned."""
        question = attrs.get("question")
        user_answer = attrs.get("user_answer", "")
        is_correct = question.check_answer(user_answer)
        attrs["is_correct"] = is_correct
        attrs["points_earned"] = question.points if is_correct else 0
        return attrs
