from django.contrib.auth.models import AbstractUser
from django.db import models
from django.db.models import Avg, Sum
from django.utils import timezone

from .services.xp_config import XP_ACTION_VALUES


# ---------------------------------------------------------------------------
# User
# ---------------------------------------------------------------------------

class User(AbstractUser):
    """
    Custom user model that extends Django's AbstractUser.

    Level and skill score are computed dynamically from UserInteraction
    records — no redundant stored fields.  Adding extra profile columns
    here (avatar, bio, …) is easy in the future without a JOIN.
    """

    # Skill-score thresholds must match the FastAPI recommender formula exactly.
    LEVEL_BEGINNER = "beginner"
    LEVEL_INTERMEDIATE = "intermediate"
    LEVEL_ADVANCED = "advanced"

    SKILL_THRESH_INTERMEDIATE = 40
    SKILL_THRESH_ADVANCED = 70

    preferred_level = models.CharField(max_length=20, blank=True, default="")
    preferred_topics = models.TextField(blank=True, default="")
    onboarding_completed = models.BooleanField(default=False)

    class Meta:
        verbose_name = "User"
        verbose_name_plural = "Users"

    # ------------------------------------------------------------------
    # Computed properties (mirror recommender_api.py formula)
    # ------------------------------------------------------------------

    def get_skill_score(self) -> float:
        """
        Compute the same skill score used by the FastAPI recommender.

        Formula:
            skill = (0.6 × avg_quiz_score)
                  + (20  × has_completed_content)
                  + min(4 × total_interactions, 20)
        """
        interactions = self.interactions.all()

        has_completed_content = 1 if interactions.filter(completed=True).exists() else 0

        total_interactions = (
            interactions.aggregate(total=Sum("interactions_count"))["total"] or 0
        )

        avg_quiz = (
            interactions.filter(quiz_score__isnull=False)
            .aggregate(avg=Avg("quiz_score"))["avg"]
            or 0
        )

        skill = (
            (0.6 * avg_quiz)
            + (20 * has_completed_content)
            + min(4 * total_interactions, 20)
        )
        return round(skill, 2)

    def get_level(self) -> str:
        if not self.interactions.exists() and self.onboarding_completed:
            preferred = (self.preferred_level or "").strip().lower()
            if preferred in {
                self.LEVEL_BEGINNER,
                self.LEVEL_INTERMEDIATE,
                self.LEVEL_ADVANCED,
            }:
                return preferred

        score = self.get_skill_score()
        if score >= self.SKILL_THRESH_ADVANCED:
            return self.LEVEL_ADVANCED
        if score >= self.SKILL_THRESH_INTERMEDIATE:
            return self.LEVEL_INTERMEDIATE
        return self.LEVEL_BEGINNER

    def get_completed_content_ids(self) -> list[int]:
        return list(
            self.interactions.filter(completed=True).values_list("content_id", flat=True)
        )

    def get_preferred_topics_list(self) -> list[str]:
        return [
            topic.strip()
            for topic in self.preferred_topics.split(",")
            if topic.strip()
        ]


# ---------------------------------------------------------------------------
# UserProfile (XP progression state)
# ---------------------------------------------------------------------------

class UserProfile(models.Model):
    """Persistent XP/theme/avatar state associated with a user."""

    user = models.OneToOneField(
        User,
        on_delete=models.CASCADE,
        related_name="profile",
    )
    total_xp = models.IntegerField(default=0)
    current_level = models.IntegerField(default=1)
    active_theme = models.CharField(max_length=50, default="default")
    active_avatar = models.CharField(max_length=50, default="scholar")
    active_achievement_accent_color = models.CharField(
        max_length=7,
        default="#8BA3C5",
    )

    class Meta:
        verbose_name = "User Profile"
        verbose_name_plural = "User Profiles"

    def __str__(self) -> str:
        return f"{self.user.username} | L{self.current_level} | XP {self.total_xp}"


# ---------------------------------------------------------------------------
# XPEvent (XP grant log)
# ---------------------------------------------------------------------------

class XPEvent(models.Model):
    """Append-only log of XP awarding events per user."""

    ACTION_CHOICES = tuple((key, key) for key in XP_ACTION_VALUES.keys())

    user = models.ForeignKey(
        User,
        on_delete=models.CASCADE,
        related_name="xp_events",
    )
    action_name = models.CharField(max_length=50, choices=ACTION_CHOICES)
    xp_amount = models.IntegerField()
    metadata = models.JSONField(default=dict, blank=True)
    created_at = models.DateTimeField(auto_now_add=True)

    class Meta:
        ordering = ["-created_at"]
        verbose_name = "XP Event"
        verbose_name_plural = "XP Events"
        indexes = [
            models.Index(fields=["user", "created_at"]),
            models.Index(fields=["action_name", "created_at"]),
        ]

    def __str__(self) -> str:
        return (
            f"{self.user.username} | {self.action_name} | +{self.xp_amount} XP"
        )


# ---------------------------------------------------------------------------
# UserAchievement (earned achievement tracking)
# ---------------------------------------------------------------------------

class UserAchievement(models.Model):
    """Achievements earned by a user, stored as an append-only history."""

    user = models.ForeignKey(
        User,
        on_delete=models.CASCADE,
        related_name="achievements",
    )
    achievement_key = models.CharField(max_length=50)
    earned_at = models.DateTimeField(auto_now_add=True)

    class Meta:
        verbose_name = "User Achievement"
        verbose_name_plural = "User Achievements"
        ordering = ["-earned_at"]
        unique_together = ("user", "achievement_key")
        indexes = [
            models.Index(fields=["user", "earned_at"]),
            models.Index(fields=["achievement_key", "earned_at"]),
        ]

    def __str__(self) -> str:
        return f"{self.user.username} | {self.achievement_key}"


# ---------------------------------------------------------------------------
# Content
# ---------------------------------------------------------------------------

class Content(models.Model):
    """
    A single piece of learning content (video, article, exercise, etc.).

    Mirrors the columns in content.csv plus lifecycle fields (is_active,
    created_at, updated_at).

    prerequisites is a self-referential M2M so we can traverse "what must
    the learner finish before this item?" without raw string parsing.
    """

    BEGINNER = "beginner"
    INTERMEDIATE = "intermediate"
    ADVANCED = "advanced"

    DIFFICULTY_CHOICES = [
        (BEGINNER, "Beginner"),
        (INTERMEDIATE, "Intermediate"),
        (ADVANCED, "Advanced"),
    ]

    title = models.CharField(max_length=255, unique=True)
    description = models.TextField()
    topic = models.CharField(max_length=100, db_index=True)
    difficulty = models.CharField(
        max_length=20, choices=DIFFICULTY_CHOICES, db_index=True
    )
    # Comma-separated string to stay compatible with the CSV and the TF-IDF
    # vectoriser.  Use get_tags_list() for a Python list.
    tags = models.CharField(max_length=500, blank=True, default="")
    # Structured course sections generated by NVIDIA Qwen.
    course_body = models.JSONField(null=True, blank=True)
    duration_mins = models.PositiveIntegerField()
    prerequisites = models.ManyToManyField(
        "self",
        symmetrical=False,
        blank=True,
        related_name="required_for",
    )
    is_active = models.BooleanField(default=True, db_index=True)
    created_at = models.DateTimeField(auto_now_add=True)
    updated_at = models.DateTimeField(auto_now=True)

    class Meta:
        verbose_name = "Content"
        verbose_name_plural = "Content"
        ordering = ["topic", "difficulty", "title"]

    def __str__(self) -> str:
        return f"[{self.difficulty}] {self.title}"

    def get_tags_list(self) -> list[str]:
        return [t.strip() for t in self.tags.split(",") if t.strip()]


# ---------------------------------------------------------------------------
# UserInteraction
# ---------------------------------------------------------------------------

class UserInteraction(models.Model):
    """
    Records a user's engagement with one piece of content.

    One row per (user, content) pair — updated in-place as the user
    revisits the item.  This table directly feeds the FastAPI recommender:
    the proxy view in views.py aggregates these rows into the payload the
    recommender expects (avg_quiz_score, completed_count, etc.).

    Columns mirror interactions.csv:
        time_spent_seconds  ← time_spent  (renamed for clarity)
        quiz_score          ← quiz_score
        completed           ← completed
        liked               ← liked
        video_watched       ← video_watched
        notes_taken         ← notes_taken
        interactions_count  ← interactions_count
    """

    user = models.ForeignKey(
        User, on_delete=models.CASCADE, related_name="interactions"
    )
    content = models.ForeignKey(
        Content, on_delete=models.CASCADE, related_name="interactions"
    )

    # Engagement metrics
    time_spent_seconds = models.PositiveIntegerField(
        default=0, help_text="Total seconds the user spent on this content."
    )
    quiz_score = models.FloatField(
        null=True, blank=True, help_text="Most recent quiz score, 0–100."
    )
    liked = models.BooleanField(default=False)
    video_watched = models.BooleanField(default=False)
    notes_taken = models.BooleanField(default=False)
    interactions_count = models.PositiveIntegerField(
        default=1, help_text="How many times the user has opened this content."
    )

    # Completion
    completed = models.BooleanField(default=False, db_index=True)
    completed_at = models.DateTimeField(null=True, blank=True)

    # Timestamps
    first_accessed_at = models.DateTimeField(auto_now_add=True)
    last_accessed_at = models.DateTimeField(auto_now=True)

    class Meta:
        unique_together = ("user", "content")
        ordering = ["-last_accessed_at"]
        verbose_name = "User Interaction"
        verbose_name_plural = "User Interactions"

    def __str__(self) -> str:
        status = "✓" if self.completed else "…"
        return f"{self.user.username} → {self.content.title} [{status}]"

    def save(self, *args, **kwargs):
        # Auto-stamp completion time when flipped to True.
        if self.completed and not self.completed_at:
            self.completed_at = timezone.now()
        super().save(*args, **kwargs)

    @property
    def days_since_last(self) -> int:
        return (timezone.now() - self.last_accessed_at).days


# ---------------------------------------------------------------------------
# ContentProgress
# ---------------------------------------------------------------------------

class ContentProgress(models.Model):
    """
    Fine-grained progress tracking within a content item.

    Complements UserInteraction with richer status semantics (not_started /
    in_progress / completed) and a progress percentage, which is useful for
    the Flutter UI (progress bars, resume buttons, etc.).

    When status transitions to 'completed', the save() method automatically
    syncs UserInteraction.completed = True so that both models stay
    consistent without extra API calls from the client.
    """

    NOT_STARTED = "not_started"
    IN_PROGRESS = "in_progress"
    COMPLETED = "completed"

    STATUS_CHOICES = [
        (NOT_STARTED, "Not Started"),
        (IN_PROGRESS, "In Progress"),
        (COMPLETED, "Completed"),
    ]

    user = models.ForeignKey(
        User, on_delete=models.CASCADE, related_name="progress"
    )
    content = models.ForeignKey(
        Content, on_delete=models.CASCADE, related_name="progress"
    )
    status = models.CharField(
        max_length=20, choices=STATUS_CHOICES, default=NOT_STARTED, db_index=True
    )
    progress_percent = models.PositiveSmallIntegerField(
        default=0, help_text="0–100 percent of the content consumed."
    )
    section_index = models.PositiveSmallIntegerField(
        default=0, help_text="Zero-based course section index for resume."
    )
    notes_text = models.TextField(blank=True, default="")

    # Timestamps
    started_at = models.DateTimeField(null=True, blank=True)
    completed_at = models.DateTimeField(null=True, blank=True)
    last_updated = models.DateTimeField(auto_now=True)

    class Meta:
        unique_together = ("user", "content")
        ordering = ["-last_updated"]
        verbose_name = "Content Progress"
        verbose_name_plural = "Content Progress"

    def __str__(self) -> str:
        return (
            f"{self.user.username} | {self.content.title} "
            f"| {self.status} ({self.progress_percent}%)"
        )

    def save(self, *args, **kwargs):
        now = timezone.now()

        if self.status == self.IN_PROGRESS and not self.started_at:
            self.started_at = now

        if self.status == self.COMPLETED:
            self.progress_percent = 100
            if not self.completed_at:
                self.completed_at = now
            # Keep UserInteraction in sync — marks completed=True
            UserInteraction.objects.filter(
                user=self.user, content=self.content
            ).update(completed=True, completed_at=self.completed_at)

        super().save(*args, **kwargs)


# ---------------------------------------------------------------------------
# RecommendationFeedback
# ---------------------------------------------------------------------------

class RecommendationFeedback(models.Model):
    """
    Event-level feedback for recommendations shown to a user.

    This table is intentionally append-only so we can reconstruct full
    recommendation sessions and train ranking models on real behaviour.
    """

    EVENT_SHOWN = "shown"
    EVENT_CLICKED = "clicked"
    EVENT_COMPLETED = "completed"
    EVENT_DISMISSED = "dismissed"

    EVENT_CHOICES = [
        (EVENT_SHOWN, "Shown"),
        (EVENT_CLICKED, "Clicked"),
        (EVENT_COMPLETED, "Completed"),
        (EVENT_DISMISSED, "Dismissed"),
    ]

    user = models.ForeignKey(
        User, on_delete=models.CASCADE, related_name="recommendation_feedback"
    )
    content = models.ForeignKey(
        Content, on_delete=models.CASCADE, related_name="recommendation_feedback"
    )

    # Correlation fields for grouping events from a single recommendation response.
    request_id = models.CharField(max_length=64, db_index=True)
    rank_position = models.PositiveSmallIntegerField(
        null=True,
        blank=True,
        help_text="1-based rank in recommendation list shown to the user.",
    )
    event_type = models.CharField(max_length=20, choices=EVENT_CHOICES, db_index=True)

    # Optional context to measure engagement depth.
    dwell_seconds = models.PositiveIntegerField(default=0)
    source = models.CharField(
        max_length=50,
        default="django_api",
        help_text="Origin of feedback event, e.g. flutter_app, web_app.",
    )
    metadata = models.JSONField(default=dict, blank=True)
    created_at = models.DateTimeField(auto_now_add=True)

    class Meta:
        ordering = ["-created_at"]
        verbose_name = "Recommendation Feedback"
        verbose_name_plural = "Recommendation Feedback"
        indexes = [
            models.Index(fields=["user", "created_at"]),
            models.Index(fields=["request_id", "event_type"]),
        ]

    def __str__(self) -> str:
        return (
            f"{self.user.username} | content={self.content_id} | "
            f"{self.event_type} | req={self.request_id}"
        )


# ---------------------------------------------------------------------------
# Question (for content-based quizzes)
# ---------------------------------------------------------------------------

class Question(models.Model):
    """
    Quiz questions associated with learning content.
    
    Supports multiple choice questions with one or more correct answers.
    Questions can be marked as optional or required for content mastery.
    """

    question_type_choices = [
        ("multiple_choice", "Multiple Choice"),
        ("true_false", "True/False"),
        ("short_answer", "Short Answer"),
    ]

    content = models.ForeignKey(
        Content, on_delete=models.CASCADE, related_name="questions"
    )
    question_text = models.TextField()
    question_type = models.CharField(
        max_length=20, choices=question_type_choices, default="multiple_choice"
    )

    # For multiple choice and true/false
    option_a = models.CharField(max_length=500, blank=True)
    option_b = models.CharField(max_length=500, blank=True)
    option_c = models.CharField(max_length=500, blank=True)
    option_d = models.CharField(max_length=500, blank=True)

    # Comma-separated correct options: "A", "B", "A,C", etc.
    correct_answer = models.CharField(
        max_length=50, help_text="e.g., 'A' or 'A,B' for multiple correct answers"
    )

    # Explanation shown after answer
    explanation = models.TextField(
        blank=True, help_text="Explanation of the correct answer"
    )

    # Question properties
    difficulty = models.CharField(
        max_length=20,
        choices=Content.DIFFICULTY_CHOICES,
        default="beginner",
    )
    order = models.PositiveSmallIntegerField(
        default=0, help_text="Display order in quiz"
    )
    is_required = models.BooleanField(
        default=True, help_text="Must answer this to pass quiz"
    )
    points = models.PositiveSmallIntegerField(
        default=1, help_text="Points awarded for correct answer"
    )

    created_at = models.DateTimeField(auto_now_add=True)
    updated_at = models.DateTimeField(auto_now=True)

    class Meta:
        ordering = ["order"]
        verbose_name = "Question"
        verbose_name_plural = "Questions"
        unique_together = ("content", "order")

    def __str__(self) -> str:
        return f"{self.content.title} | Q{self.order}: {self.question_text[:50]}"

    def get_correct_answers(self) -> list[str]:
        """Parse correct_answer string into list of answer codes"""
        return [a.strip().upper() for a in self.correct_answer.split(",")]

    def check_answer(self, user_answer: str) -> bool:
        """Check if user's answer is correct"""
        user_answers = set(a.strip().upper() for a in str(user_answer).split(","))
        correct_answers = set(self.get_correct_answers())
        return user_answers == correct_answers


# ---------------------------------------------------------------------------
# QuizAttempt (tracks user quiz interactions)
# ---------------------------------------------------------------------------

class QuizAttempt(models.Model):
    """
    Records a user's attempt to answer a quiz question.
    
    One row per (user, content, question) to track all answer attempts,
    which feeds into the recommendation system's engagement model.
    """

    user = models.ForeignKey(
        User, on_delete=models.CASCADE, related_name="quiz_attempts"
    )
    content = models.ForeignKey(
        Content, on_delete=models.CASCADE, related_name="quiz_attempts"
    )
    question = models.ForeignKey(
        Question, on_delete=models.CASCADE, related_name="attempts"
    )

    # User's submitted answer
    user_answer = models.CharField(max_length=500, help_text="User's selected answer(s)")
    is_correct = models.BooleanField(db_index=True)

    # Scoring
    points_earned = models.PositiveSmallIntegerField(
        default=0, help_text="Points awarded (0 or question.points)"
    )
    attempt_number = models.PositiveSmallIntegerField(
        default=1, help_text="Which attempt number this is"
    )

    # Timing
    time_spent_seconds = models.PositiveIntegerField(
        default=0, help_text="Seconds spent on this question"
    )
    attempted_at = models.DateTimeField(auto_now_add=True)

    class Meta:
        ordering = ["-attempted_at"]
        verbose_name = "Quiz Attempt"
        verbose_name_plural = "Quiz Attempts"
        indexes = [
            models.Index(fields=["user", "content"]),
            models.Index(fields=["is_correct"]),
        ]

    def __str__(self) -> str:
        status = "✓" if self.is_correct else "✗"
        return (
            f"{self.user.username} | {self.content.title} | "
            f"Q{self.question.order} [{status}]"
        )
