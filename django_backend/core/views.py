import requests as http_client
import uuid
import re
import csv
from collections import defaultdict
from datetime import timedelta
from pathlib import Path

from django.conf import settings
from django.db.models import Avg, Case, Count, IntegerField, Q, Sum, When
from django.db.models.functions import TruncDate
from django.shortcuts import get_object_or_404
from django.utils import timezone

from rest_framework import generics, status
from rest_framework.permissions import AllowAny, IsAuthenticated
from rest_framework.response import Response
from rest_framework.views import APIView

from .models import (
    Content, ContentProgress, RecommendationFeedback, UserAchievement, UserInteraction, UserProfile,
    Question, QuizAttempt
)
from .serializers import (
    ContentSerializer,
    ContentProgressSerializer,
    RecommendationFeedbackSerializer,
    UserInteractionSerializer,
    UserProfileSerializer,
    UserRegistrationSerializer,
    QuestionSerializer,
    QuizAttemptSerializer,
)
from .services import (
    LEVELS,
    SerpApiYouTubeService,
    YouTubeLookupConfigurationError,
    YouTubeLookupError,
    get_next_level_threshold,
)
from .services.xp_service import award_xp, get_login_streak


def _is_truthy(value):
    if isinstance(value, bool):
        return value
    if value is None:
        return False
    return str(value).strip().lower() in {"1", "true", "yes", "y", "on"}


def _compute_content_quiz_score(user, content):
    total_questions = Question.objects.filter(content=content).count()
    if total_questions <= 0:
        return None

    correct_answers = QuizAttempt.objects.filter(
        user=user,
        content=content,
        is_correct=True,
    ).count()
    return round((correct_answers / total_questions) * 100.0, 2)


_RECOMMENDER_CONTENT_IDS_CACHE = None


def _load_recommender_content_ids():
    global _RECOMMENDER_CONTENT_IDS_CACHE

    if _RECOMMENDER_CONTENT_IDS_CACHE is not None:
        return _RECOMMENDER_CONTENT_IDS_CACHE

    csv_path = Path(settings.BASE_DIR).parent / "content_enhanced.csv"
    ids = set()

    if not csv_path.exists():
        _RECOMMENDER_CONTENT_IDS_CACHE = ids
        return ids

    try:
        with csv_path.open("r", encoding="utf-8", newline="") as handle:
            reader = csv.DictReader(handle)
            for row in reader:
                value = (row or {}).get("content_id")
                try:
                    ids.add(int(value))
                except (TypeError, ValueError):
                    continue
    except OSError:
        ids = set()

    _RECOMMENDER_CONTENT_IDS_CACHE = ids
    return ids


def _resolve_recommender_reference_content_id(reference_content_id, interactions, preferred_topic=None):
    valid_ids = _load_recommender_content_ids()
    if not valid_ids:
        return reference_content_id

    if reference_content_id in valid_ids:
        return reference_content_id

    topic = (preferred_topic or "").strip().lower()

    # Prefer recent interacted content from the same topic that exists in recommender data.
    interaction_qs = interactions.filter(content__is_active=True)
    if topic:
        for cid in interaction_qs.filter(content__topic__iexact=topic).values_list("content_id", flat=True):
            if cid in valid_ids:
                return cid

    for cid in interaction_qs.values_list("content_id", flat=True):
        if cid in valid_ids:
            return cid

    # Last resort: any active content that exists in recommender data.
    content_qs = Content.objects.filter(is_active=True)
    if topic:
        content_qs = content_qs.filter(topic__iexact=topic)

    for cid in content_qs.values_list("id", flat=True):
        if cid in valid_ids:
            return cid

    return reference_content_id


_XP_THEME_LEVELS = {}
_XP_AVATAR_LEVELS = {}
for _entry in LEVELS:
    _level = int(_entry.get("level", 0))
    _theme = _entry.get("theme_unlock")
    _avatar = _entry.get("avatar_unlock")

    if _theme and _theme not in _XP_THEME_LEVELS:
        _XP_THEME_LEVELS[str(_theme).strip().lower()] = _level
    if _avatar and _avatar not in _XP_AVATAR_LEVELS:
        _XP_AVATAR_LEVELS[str(_avatar).strip().lower()] = _level

_XP_AVATAR_LEVELS.setdefault("scholar", 1)


# ---------------------------------------------------------------------------
# Auth
# ---------------------------------------------------------------------------

class RegisterView(generics.CreateAPIView):
    """
    POST /api/auth/register/

    Public endpoint — no token required.
    Creates a new user account and returns the serialized user data.
    """

    permission_classes = [AllowAny]
    serializer_class = UserRegistrationSerializer


# ---------------------------------------------------------------------------
# User profile
# ---------------------------------------------------------------------------

class UserProfileView(generics.RetrieveUpdateAPIView):
    """
    GET   /api/me/  — return authenticated user's profile + computed level
    PATCH /api/me/  — update first_name, last_name, email
    """

    serializer_class = UserProfileSerializer
    permission_classes = [IsAuthenticated]

    def get_object(self):
        return self.request.user


# ---------------------------------------------------------------------------
# XP progression
# ---------------------------------------------------------------------------

class XPLogActionView(APIView):
    """POST /api/xp/log-action/ — award XP for a user action."""

    permission_classes = [IsAuthenticated]

    def post(self, request):
        action_name = request.data.get("action_name") or request.data.get("action")
        metadata = request.data.get("metadata")

        result = award_xp(request.user, action_name=action_name, metadata=metadata)
        if not result.get("ok"):
            if result.get("error_code") == "cooldown_active":
                return Response(result, status=status.HTTP_200_OK)
            return Response(result, status=status.HTTP_400_BAD_REQUEST)

        return Response(result, status=status.HTTP_200_OK)


class XPStatusView(APIView):
    """GET /api/xp/status/ — return current XP progression profile."""

    permission_classes = [IsAuthenticated]

    def get(self, request):
        profile, _ = UserProfile.objects.get_or_create(user=request.user)
        login_streak = get_login_streak(request.user)
        earned_rows = (
            UserAchievement.objects.filter(user=request.user)
            .order_by("earned_at")
            .only("achievement_key", "earned_at")
        )

        return Response(
            {
                "total_xp": profile.total_xp,
                "level": profile.current_level,
                "active_theme": profile.active_theme,
                "active_avatar": profile.active_avatar,
                "active_accent_color": profile.active_achievement_accent_color,
                "login_streak": login_streak,
                "earned_achievements": [
                    {
                        "key": row.achievement_key,
                        "earned_at": row.earned_at.isoformat(),
                    }
                    for row in earned_rows
                ],
                "next_level_threshold": get_next_level_threshold(profile.current_level),
            },
            status=status.HTTP_200_OK,
        )


class XPThemeSelectionView(APIView):
    """POST /api/xp/theme/ — set active theme if user level allows it."""

    permission_classes = [IsAuthenticated]

    def post(self, request):
        theme_key = str(
            request.data.get("theme_key") or request.data.get("theme") or ""
        ).strip().lower()
        if not theme_key:
            return Response(
                {"error": "theme_key is required."},
                status=status.HTTP_400_BAD_REQUEST,
            )

        required_level = _XP_THEME_LEVELS.get(theme_key)
        if required_level is None:
            return Response(
                {"error": f"Unknown theme key: {theme_key}"},
                status=status.HTTP_400_BAD_REQUEST,
            )

        profile, _ = UserProfile.objects.get_or_create(user=request.user)
        if profile.current_level < required_level:
            return Response(
                {
                    "error": "Theme is locked.",
                    "theme_key": theme_key,
                    "required_level": required_level,
                    "current_level": profile.current_level,
                },
                status=status.HTTP_403_FORBIDDEN,
            )

        profile.active_theme = theme_key
        profile.save(update_fields=["active_theme"])

        return Response(
            {
                "ok": True,
                "active_theme": profile.active_theme,
                "level": profile.current_level,
            },
            status=status.HTTP_200_OK,
        )


class XPAvatarSelectionView(APIView):
    """POST /api/xp/avatar/ — set active avatar if user level allows it."""

    permission_classes = [IsAuthenticated]

    def post(self, request):
        avatar_key = str(
            request.data.get("avatar_key") or request.data.get("avatar") or ""
        ).strip().lower()
        if not avatar_key:
            return Response(
                {"error": "avatar_key is required."},
                status=status.HTTP_400_BAD_REQUEST,
            )

        required_level = _XP_AVATAR_LEVELS.get(avatar_key)
        if required_level is None:
            return Response(
                {"error": f"Unknown avatar key: {avatar_key}"},
                status=status.HTTP_400_BAD_REQUEST,
            )

        profile, _ = UserProfile.objects.get_or_create(user=request.user)
        if profile.current_level < required_level:
            return Response(
                {
                    "error": "Avatar is locked.",
                    "avatar_key": avatar_key,
                    "required_level": required_level,
                    "current_level": profile.current_level,
                },
                status=status.HTTP_403_FORBIDDEN,
            )

        profile.active_avatar = avatar_key
        profile.save(update_fields=["active_avatar"])

        return Response(
            {
                "ok": True,
                "active_avatar": profile.active_avatar,
                "level": profile.current_level,
            },
            status=status.HTTP_200_OK,
        )


# ---------------------------------------------------------------------------
# Content catalogue
# ---------------------------------------------------------------------------

class ContentListView(generics.ListAPIView):
    """
    GET /api/content/

    Optional query parameters:
        ?topic=python
        ?difficulty=beginner|intermediate|advanced
    """

    serializer_class = ContentSerializer
    permission_classes = [IsAuthenticated]

    def get_queryset(self):
        qs = Content.objects.filter(is_active=True).prefetch_related("prerequisites")
        topic = self.request.query_params.get("topic")
        difficulty = self.request.query_params.get("difficulty")
        if topic:
            qs = qs.filter(topic__icontains=topic)
        if difficulty:
            qs = qs.filter(difficulty=difficulty)
        return qs


class ContentDetailView(generics.RetrieveAPIView):
    """GET /api/content/<id>/"""

    serializer_class = ContentSerializer
    permission_classes = [IsAuthenticated]
    queryset = Content.objects.filter(is_active=True).prefetch_related("prerequisites")


class YouTubeSearchView(APIView):
    """
    GET /api/youtube/search/?query=python%20basics&limit=5&include_details=false

    Uses SerpApi `engine=youtube` to return normalized video candidates.
    Set include_details=true to enrich each candidate with youtube_video metadata.
    """

    permission_classes = [IsAuthenticated]

    def get(self, request):
        query = (request.query_params.get("query") or request.query_params.get("q") or "").strip()
        if not query:
            return Response(
                {"error": "query is required."},
                status=status.HTTP_400_BAD_REQUEST,
            )

        try:
            limit = int(request.query_params.get("limit", 5))
        except (TypeError, ValueError):
            return Response(
                {"error": "limit must be an integer."},
                status=status.HTTP_400_BAD_REQUEST,
            )

        include_details = _is_truthy(request.query_params.get("include_details"))
        embeddable_only = _is_truthy(request.query_params.get("embeddable_only"))

        try:
            service = SerpApiYouTubeService(
                timeout_seconds=getattr(settings, "SERPAPI_TIMEOUT_SECONDS", 15),
            )
            results = service.search_videos(
                query=query,
                limit=limit,
                validate_embed=embeddable_only,
                candidate_pool=max(limit, 8),
            )

            if include_details:
                for item in results:
                    details = service.get_video_details(item["video_id"])
                    item["details"] = {
                        "views": details.get("views"),
                        "likes": details.get("likes"),
                        "published": details.get("published"),
                        "chapter_count": len(details.get("chapters") or []),
                    }

            return Response(
                {
                    "query": query,
                    "count": len(results),
                    "results": results,
                }
            )
        except YouTubeLookupConfigurationError as exc:
            return Response(
                {
                    "error": str(exc),
                },
                status=status.HTTP_503_SERVICE_UNAVAILABLE,
            )
        except (TypeError, ValueError) as exc:
            return Response(
                {"error": str(exc)},
                status=status.HTTP_400_BAD_REQUEST,
            )
        except YouTubeLookupError as exc:
            return Response(
                {"error": str(exc)},
                status=status.HTTP_502_BAD_GATEWAY,
            )


class YouTubeVideoDetailView(APIView):
    """
    GET /api/youtube/video/?video_id=<youtube_id>

    Uses SerpApi `engine=youtube_video` to return full details for one video.
    """

    permission_classes = [IsAuthenticated]

    def get(self, request):
        video_id = (
            request.query_params.get("video_id")
            or request.query_params.get("v")
            or ""
        ).strip()
        if not video_id:
            return Response(
                {"error": "video_id is required."},
                status=status.HTTP_400_BAD_REQUEST,
            )

        try:
            service = SerpApiYouTubeService(
                timeout_seconds=getattr(settings, "SERPAPI_TIMEOUT_SECONDS", 15),
            )
            details = service.get_video_details(video_id)
            return Response(details)
        except YouTubeLookupConfigurationError as exc:
            return Response(
                {"error": str(exc)},
                status=status.HTTP_503_SERVICE_UNAVAILABLE,
            )
        except (TypeError, ValueError) as exc:
            return Response(
                {"error": str(exc)},
                status=status.HTTP_400_BAD_REQUEST,
            )
        except YouTubeLookupError as exc:
            return Response(
                {"error": str(exc)},
                status=status.HTTP_502_BAD_GATEWAY,
            )


class ContentYouTubeSuggestionView(APIView):
    """
    GET /api/content/<content_id>/youtube-suggestion/

    Builds a query from content metadata (unless `query` is supplied) and
    returns the top candidate video + optional detailed metadata.
    """

    permission_classes = [IsAuthenticated]

    def get(self, request, content_id):
        content = get_object_or_404(Content, pk=content_id, is_active=True)

        query = (request.query_params.get("query") or "").strip()
        if not query:
            query = f"{content.title} {content.topic} {content.difficulty} tutorial"

        include_details = _is_truthy(request.query_params.get("include_details"))

        try:
            service = SerpApiYouTubeService(
                timeout_seconds=getattr(settings, "SERPAPI_TIMEOUT_SECONDS", 15),
            )
            results = service.search_videos(
                query=query,
                limit=1,
                validate_embed=True,
                candidate_pool=8,
            )

            if not results:
                return Response(
                    {
                        "content_id": content.id,
                        "query": query,
                        "result": None,
                        "message": "No embeddable videos found.",
                    },
                    status=status.HTTP_200_OK,
                )

            top_result = results[0]

            if include_details:
                top_result["details"] = service.get_video_details(top_result["video_id"])

            return Response(
                {
                    "content_id": content.id,
                    "title": content.title,
                    "query": query,
                    "result": top_result,
                }
            )
        except YouTubeLookupConfigurationError as exc:
            return Response(
                {
                    "error": str(exc),
                },
                status=status.HTTP_503_SERVICE_UNAVAILABLE,
            )
        except (TypeError, ValueError) as exc:
            return Response(
                {"error": str(exc)},
                status=status.HTTP_400_BAD_REQUEST,
            )
        except YouTubeLookupError as exc:
            return Response(
                {"error": str(exc)},
                status=status.HTTP_502_BAD_GATEWAY,
            )


# ---------------------------------------------------------------------------
# Topic catalogue
# ---------------------------------------------------------------------------

class TopicsView(APIView):
    """GET /api/topics/ — list available topics for exploration."""

    permission_classes = [IsAuthenticated]

    def get(self, request):
        limit = request.query_params.get("limit")
        exclude = (request.query_params.get("exclude") or "").strip().lower()

        try:
            limit = int(limit) if limit is not None else 30
        except (TypeError, ValueError):
            return Response(
                {"error": "limit must be an integer."},
                status=status.HTTP_400_BAD_REQUEST,
            )

        topic_qs = Content.objects.filter(is_active=True)
        if exclude:
            topic_qs = topic_qs.exclude(topic__iexact=exclude)

        topics = (
            topic_qs
            .values("topic")
            .annotate(total=Count("id"))
            .order_by("-total", "topic")
        )

        results = [row["topic"] for row in topics if row.get("topic")]
        if limit is not None:
            results = results[: max(limit, 0)]

        return Response({"topics": results}, status=status.HTTP_200_OK)


# ---------------------------------------------------------------------------
# User interactions
# ---------------------------------------------------------------------------

class UserInteractionView(APIView):
    """
    GET  /api/interactions/   — list all interactions for the current user
    POST /api/interactions/   — log or update an interaction

    POST body (all optional except content_id):
        content_id          int     required
        time_spent_seconds  int
        quiz_score          float   0–100
        liked               bool
        video_watched       bool
        notes_taken         bool
        interactions_count  int
        completed           bool
    """

    permission_classes = [IsAuthenticated]

    def get(self, request):
        interactions = (
            UserInteraction.objects
            .filter(user=request.user)
            .select_related("content")
        )

        content_id = request.query_params.get("content_id") or request.query_params.get("content")
        if content_id:
            try:
                content_id = int(content_id)
            except (TypeError, ValueError):
                return Response(
                    {"error": "content_id must be an integer."},
                    status=status.HTTP_400_BAD_REQUEST,
                )
            interactions = interactions.filter(content_id=content_id)
        serializer = UserInteractionSerializer(interactions, many=True)
        return Response(serializer.data)

    def post(self, request):
        content_id = request.data.get("content_id") or request.data.get("content")
        if not content_id:
            return Response(
                {"error": "content_id is required."},
                status=status.HTTP_400_BAD_REQUEST,
            )

        content = get_object_or_404(Content, pk=content_id, is_active=True)
        interaction, created = UserInteraction.objects.get_or_create(
            user=request.user, content=content
        )

        interaction_type = request.data.get("interaction_type")
        valid_interaction_types = {None, "view", "like", "complete", "video", "notes", "quiz"}
        if interaction_type not in valid_interaction_types:
            return Response(
                {
                    "error": (
                        "interaction_type must be one of: "
                        "view, like, complete, video, notes, quiz."
                    )
                },
                status=status.HTTP_400_BAD_REQUEST,
            )

        payload = {"content": content.id}
        allowed_fields = {
            "time_spent_seconds",
            "quiz_score",
            "liked",
            "video_watched",
            "notes_taken",
            "interactions_count",
            "completed",
        }
        for field in allowed_fields:
            if field in request.data:
                payload[field] = request.data.get(field)

        # If client did not provide an explicit counter, bump it on each interaction event.
        if "interactions_count" not in payload:
            payload["interactions_count"] = (interaction.interactions_count or 0) + 1

        # Map semantic interaction events to model fields.
        if interaction_type == "like":
            payload["liked"] = True
        elif interaction_type == "complete":
            payload["completed"] = True
        elif interaction_type == "video":
            payload["video_watched"] = True
        elif interaction_type == "notes":
            payload["notes_taken"] = True
        elif interaction_type == "quiz":
            # Keep quiz_score as a per-content percentage (0-100) derived from attempts.
            payload.pop("quiz_score", None)
            quiz_score = _compute_content_quiz_score(request.user, content)
            if quiz_score is not None:
                payload["quiz_score"] = quiz_score

        serializer = UserInteractionSerializer(
            interaction, data=payload, partial=True
        )
        serializer.is_valid(raise_exception=True)
        serializer.save()

        return Response(
            serializer.data,
            status=status.HTTP_201_CREATED if created else status.HTTP_200_OK,
        )


class ContentProgressView(APIView):
    """
    GET  /api/progress/?content_id=<id> — fetch progress for a content item
    POST /api/progress/                  — create/update progress

    POST body:
        content_id        int required
        status            str optional (not_started|in_progress|completed)
        progress_percent  int optional
        section_index     int optional
    """

    permission_classes = [IsAuthenticated]

    def get(self, request):
        content_ids_raw = request.query_params.get("content_ids")
        if content_ids_raw:
            raw_items = [item.strip() for item in content_ids_raw.split(",") if item.strip()]
            try:
                content_ids = [int(item) for item in raw_items]
            except (TypeError, ValueError):
                return Response(
                    {"error": "content_ids must be a comma-separated list of integers."},
                    status=status.HTTP_400_BAD_REQUEST,
                )

            progress_rows = (
                ContentProgress.objects.filter(
                    user=request.user,
                    content_id__in=content_ids,
                )
                .select_related("content")
            )

            serializer = ContentProgressSerializer(progress_rows, many=True)
            return Response(serializer.data, status=status.HTTP_200_OK)

        content_id = request.query_params.get("content_id") or request.query_params.get("content")
        if not content_id:
            return Response(
                {"error": "content_id is required."},
                status=status.HTTP_400_BAD_REQUEST,
            )

        try:
            content_id = int(content_id)
        except (TypeError, ValueError):
            return Response(
                {"error": "content_id must be an integer."},
                status=status.HTTP_400_BAD_REQUEST,
            )

        progress = ContentProgress.objects.filter(
            user=request.user,
            content_id=content_id,
        ).select_related("content").first()

        if not progress:
            return Response(None, status=status.HTTP_200_OK)

        serializer = ContentProgressSerializer(progress)
        return Response(serializer.data)

    def post(self, request):
        content_id = request.data.get("content_id") or request.data.get("content")
        if not content_id:
            return Response(
                {"error": "content_id is required."},
                status=status.HTTP_400_BAD_REQUEST,
            )

        content = get_object_or_404(Content, pk=content_id, is_active=True)
        progress, _ = ContentProgress.objects.get_or_create(
            user=request.user,
            content=content,
        )

        allowed_fields = {"status", "progress_percent", "section_index", "notes_text"}
        payload = {"content": content.id}
        for field in allowed_fields:
            if field in request.data:
                payload[field] = request.data.get(field)

        serializer = ContentProgressSerializer(progress, data=payload, partial=True)
        serializer.is_valid(raise_exception=True)
        serializer.save()

        return Response(serializer.data, status=status.HTTP_200_OK)


# ---------------------------------------------------------------------------
# Recommendations proxy
# ---------------------------------------------------------------------------

class RecommendationsView(APIView):
    """
    GET|POST /api/recommendations/

    Aggregates the authenticated user's latest engagement stats from the
    database, then proxies the request to the FastAPI recommender
    microservice.  The client never talks to FastAPI directly.

    Optional request body:
        content_id          int   optional; falls back to most recent interaction
        n_recommendations   int   default 5
        strict_level_only   bool  default true
        similarity_weight   float optional
        collaborative_weight float optional
        engagement_weight   float optional
        difficulty_weight   float optional
        experiment_group    str   optional: adaptive|baseline|auto

    Response: the JSON payload returned by the FastAPI /recommendations
    endpoint, passed through unchanged.
    """

    permission_classes = [IsAuthenticated]

    _DIFFICULTY_ORDER = ["beginner", "intermediate", "advanced"]
    _QUIZ_PROMOTION_THRESHOLD = {
        "beginner": 70.0,
        "intermediate": 75.0,
        "advanced": 100.0,
    }
    _MIN_COMPLETIONS_FOR_PROMOTION = {
        "beginner": 2,
        "intermediate": 2,
        "advanced": 999,
    }
    _MIN_COMPLETIONS_NO_QUIZ = {
        "beginner": 3,
        "intermediate": 3,
        "advanced": 999,
    }
    _MIN_COMPLETION_RATIO_FOR_PROMOTION = 0.85

    def _normalize_difficulty(self, difficulty):
        if not difficulty:
            return None
        value = str(difficulty).strip().lower()
        return value if value in self._DIFFICULTY_ORDER else None

    def _next_difficulty(self, difficulty):
        normalized = self._normalize_difficulty(difficulty)
        if normalized is None:
            return None
        idx = self._DIFFICULTY_ORDER.index(normalized)
        if idx >= len(self._DIFFICULTY_ORDER) - 1:
            return normalized
        return self._DIFFICULTY_ORDER[idx + 1]

    def _difficulty_rank(self, difficulty):
        normalized = self._normalize_difficulty(difficulty)
        if normalized is None:
            return -1
        return self._DIFFICULTY_ORDER.index(normalized)

    def _cap_to_user_level(self, preferred_difficulty, inferred_user_level, allow_one_level_up=False):
        preferred = self._normalize_difficulty(preferred_difficulty)
        inferred = self._normalize_difficulty(inferred_user_level)

        if preferred is None:
            return inferred
        if inferred is None:
            return preferred
        preferred_rank = self._difficulty_rank(preferred)
        inferred_rank = self._difficulty_rank(inferred)

        # Never downshift below inferred global level.
        if preferred_rank < inferred_rank:
            return inferred

        max_rank = inferred_rank + (1 if allow_one_level_up else 0)
        max_rank = min(max_rank, len(self._DIFFICULTY_ORDER) - 1)
        final_rank = min(preferred_rank, max_rank)
        return self._DIFFICULTY_ORDER[final_rank]

    def _should_promote_topic_level(self, interactions, topic, difficulty):
        normalized = self._normalize_difficulty(difficulty)
        if not topic or normalized is None or normalized == "advanced":
            return False

        topic_qs = interactions.filter(
            content__topic__iexact=topic,
            content__difficulty__iexact=normalized,
        )
        if not topic_qs.exists():
            return False

        completed_count = topic_qs.filter(completed=True).count()
        quiz_qs = topic_qs.filter(quiz_score__isnull=False)
        avg_quiz = (quiz_qs.aggregate(avg=Avg("quiz_score"))["avg"] or 0.0)
        threshold = self._QUIZ_PROMOTION_THRESHOLD.get(normalized, 100.0)
        min_completed = self._MIN_COMPLETIONS_FOR_PROMOTION.get(normalized, 999)
        min_completed_no_quiz = self._MIN_COMPLETIONS_NO_QUIZ.get(normalized, 999)

        content_pool_count = Content.objects.filter(
            is_active=True,
            topic__iexact=topic,
            difficulty__iexact=normalized,
        ).count()
        if content_pool_count <= 0:
            return False

        completion_ratio = completed_count / float(content_pool_count)
        required_with_quiz = min(min_completed, content_pool_count)
        required_without_quiz = min(min_completed_no_quiz, content_pool_count)

        if quiz_qs.exists():
            return (
                completed_count >= required_with_quiz
                and (
                    float(avg_quiz) >= threshold
                    or completion_ratio >= self._MIN_COMPLETION_RATIO_FOR_PROMOTION
                )
            )

        return (
            completed_count >= required_without_quiz
            and completion_ratio >= self._MIN_COMPLETION_RATIO_FOR_PROMOTION
        )

    def _parse_topics(self, value):
        if not value:
            return []
        if isinstance(value, list):
            raw = value
        else:
            raw = str(value).split(",")
        return [str(topic).strip().lower() for topic in raw if str(topic).strip()]

    def _resolve_topic_difficulty(self, interactions, topic, preferred_difficulty, inferred_user_level):
        normalized = self._normalize_difficulty(preferred_difficulty) or self._normalize_difficulty(
            inferred_user_level
        ) or "beginner"

        if self._should_promote_topic_level(interactions, topic, normalized):
            return self._next_difficulty(normalized) or normalized
        return normalized

    def get(self, request):
        query_data = request.query_params.dict()
        return self._recommend(request, query_data)

    def post(self, request):
        return self._recommend(request, request.data)

    def _recommend(self, request, data):
        user = request.user
        interactions = user.interactions.all().order_by("-last_accessed_at")
        request_id = data.get("request_id") or uuid.uuid4().hex
        experiment_group = data.get("experiment_group", "adaptive")

        if experiment_group == "auto":
            experiment_group = "adaptive" if (user.id % 2 == 0) else "baseline"
        if experiment_group not in {"adaptive", "baseline"}:
            return Response(
                {"error": "experiment_group must be one of: adaptive, baseline, auto."},
                status=status.HTTP_400_BAD_REQUEST,
            )

        reference_content_id = data.get("content_id")
        latest_interaction = interactions.first()
        reference_content = None

        if reference_content_id is None:
            if latest_interaction is not None:
                reference_content_id = latest_interaction.content_id
                reference_content = latest_interaction.content
        else:
            reference_content = get_object_or_404(
                Content,
                pk=reference_content_id,
                is_active=True,
            )
            reference_content_id = reference_content.id

        explicit_preferred_topic = data.get("preferred_topic")
        explicit_preferred_topics = self._parse_topics(data.get("preferred_topics"))
        explicit_preferred_difficulty = data.get("preferred_difficulty")

        stored_preferred_topics = self._parse_topics(getattr(user, "preferred_topics", ""))
        stored_preferred_level = getattr(user, "preferred_level", "") or None
        onboarding_completed = bool(getattr(user, "onboarding_completed", False))

        has_onboarding_preferences = (
            bool(explicit_preferred_topic)
            or bool(explicit_preferred_topics)
            or bool(explicit_preferred_difficulty)
            or (onboarding_completed and (bool(stored_preferred_topics) or bool(stored_preferred_level)))
        )

        preferred_topic = explicit_preferred_topic
        preferred_topics = explicit_preferred_topics
        preferred_difficulty = self._normalize_difficulty(explicit_preferred_difficulty)

        # If the reference content is not present in recommender data, fall back
        # to the most recent compatible content to avoid downstream 404 errors.
        reference_topic_hint = preferred_topic or (preferred_topics[0] if preferred_topics else None)
        if reference_content_id is not None:
            resolved_reference_content_id = _resolve_recommender_reference_content_id(
                reference_content_id,
                interactions,
                reference_topic_hint,
            )
            if resolved_reference_content_id != reference_content_id:
                reference_content_id = resolved_reference_content_id
                reference_content = (
                    Content.objects.filter(pk=reference_content_id, is_active=True)
                    .first()
                )

        # Use stored onboarding preferences when explicit preferences are absent.
        if not preferred_topic and not preferred_topics and onboarding_completed:
            preferred_topics = stored_preferred_topics
        if not preferred_difficulty and onboarding_completed:
            preferred_difficulty = self._normalize_difficulty(stored_preferred_level)

        # For onboarding/new users, keep all selected topics in play instead of
        # collapsing to a single preferred_topic.
        if not interactions.exists() and preferred_topics:
            preferred_topic = None

        if reference_content_id is None and not interactions.exists() and not has_onboarding_preferences:
            return Response(
                {
                    "error": (
                        "content_id is required for users with no interaction history."
                    )
                },
                status=status.HTTP_400_BAD_REQUEST,
            )

        # For returning users, anchor continuity by last interacted content context.
        if interactions.exists() and reference_content is not None:
            preferred_topic = preferred_topic or reference_content.topic
            preferred_difficulty = preferred_difficulty or reference_content.difficulty

        # Aggregate stats — same formula as recommender_api.py
        completed_count = interactions.filter(completed=True).count()
        total_interactions = (
            interactions.aggregate(total=Sum("interactions_count"))["total"] or 0
        )
        avg_quiz = (
            interactions.filter(quiz_score__isnull=False)
            .aggregate(avg=Avg("quiz_score"))["avg"]
            or 0
        )
        completed_ids = list(
            interactions.filter(completed=True).values_list("content_id", flat=True)
        )

        avg_time_spent = (
            interactions.aggregate(avg=Avg("time_spent_seconds"))["avg"] or 0
        )
        days_since_last = (
            (timezone.now() - latest_interaction.last_accessed_at).days
            if latest_interaction is not None
            else 0
        )
        has_completed_content = 1 if completed_count > 0 else 0
        video_watched = 1 if interactions.filter(video_watched=True).exists() else 0
        notes_taken = 1 if interactions.filter(notes_taken=True).exists() else 0

        # Mirror recommender_api.py level estimation so proxy defaults match model behavior.
        skill_score = (
            (0.6 * avg_quiz)
            + (20 * has_completed_content)
            + min(total_interactions * 4, 20)
        )
        if skill_score < 40:
            inferred_user_level = "beginner"
        elif skill_score < 70:
            inferred_user_level = "intermediate"
        else:
            inferred_user_level = "advanced"

        # Keep recommendations on the same topic and auto-promote to next difficulty
        # for that topic when completion/quiz threshold is met.
        topic_for_promotion = preferred_topic or (preferred_topics[0] if preferred_topics else None)
        allow_topic_challenge = False
        if topic_for_promotion and interactions.exists():
            preferred_difficulty = self._resolve_topic_difficulty(
                interactions,
                topic_for_promotion,
                preferred_difficulty,
                inferred_user_level,
            )
            allow_topic_challenge = self._should_promote_topic_level(
                interactions,
                topic_for_promotion,
                inferred_user_level,
            )
        elif not preferred_difficulty and interactions.exists():
            preferred_difficulty = inferred_user_level

        # Returning users stay aligned to inferred global level, with at most one
        # level of challenge when they have effectively completed the current
        # topic track.
        if interactions.exists():
            preferred_difficulty = self._cap_to_user_level(
                preferred_difficulty,
                inferred_user_level,
                allow_one_level_up=allow_topic_challenge,
            )

            if allow_topic_challenge:
                current_rank = self._difficulty_rank(preferred_difficulty)
                inferred_rank = self._difficulty_rank(inferred_user_level)
                if current_rank <= inferred_rank:
                    next_level = self._next_difficulty(inferred_user_level)
                    if next_level:
                        preferred_difficulty = next_level

        # New users with onboarding preferences should receive recommendations
        # directly from those preferences instead of cold-start fallback.
        if not interactions.exists() and has_onboarding_preferences and (preferred_topic or preferred_topics or preferred_difficulty):
            topic_filter = []
            if preferred_topics:
                topic_filter = list(dict.fromkeys(preferred_topics))
            elif preferred_topic:
                topic_filter = [str(preferred_topic).strip().lower()]

            candidate_qs = Content.objects.filter(is_active=True)
            if topic_filter:
                candidate_qs = candidate_qs.filter(topic__in=topic_filter)
            if preferred_difficulty:
                candidate_qs = candidate_qs.filter(difficulty__iexact=preferred_difficulty)

            if not candidate_qs.exists() and topic_filter:
                candidate_qs = Content.objects.filter(is_active=True, topic__in=topic_filter)
            if not candidate_qs.exists() and preferred_difficulty:
                candidate_qs = Content.objects.filter(is_active=True, difficulty__iexact=preferred_difficulty)

            top_n = int(data.get("top_n", data.get("n_recommendations", 5)))

            if len(topic_filter) > 1:
                # Interleave per-topic candidates so multiple selected topics appear.
                topic_buckets = []
                for topic_name in topic_filter:
                    topic_items = list(
                        candidate_qs
                        .filter(topic__iexact=topic_name)
                        .annotate(
                            _is_lesson=Case(
                                When(title__istartswith="Lesson ", then=1),
                                default=0,
                                output_field=IntegerField(),
                            )
                        )
                        .order_by("_is_lesson", "difficulty", "-created_at")[:top_n]
                    )
                    topic_buckets.append(topic_items)

                pref_items = []
                seen_ids = set()
                while len(pref_items) < top_n:
                    added_any = False
                    for bucket in topic_buckets:
                        while bucket and bucket[0].id in seen_ids:
                            bucket.pop(0)
                        if bucket and len(pref_items) < top_n:
                            item = bucket.pop(0)
                            pref_items.append(item)
                            seen_ids.add(item.id)
                            added_any = True
                    if not added_any:
                        break
            else:
                pref_items = list(
                    candidate_qs
                    .annotate(
                        _is_lesson=Case(
                            When(title__istartswith="Lesson ", then=1),
                            default=0,
                            output_field=IntegerField(),
                        )
                    )
                    .order_by("_is_lesson", "topic", "difficulty", "-created_at")[:top_n]
                )
            response_recs = []
            for idx, content in enumerate(pref_items, start=1):
                response_recs.append(
                    {
                        "rank": idx,
                        "content_id": content.id,
                        "title": content.title,
                        "topic": content.topic,
                        "difficulty": content.difficulty,
                        "duration_mins": content.duration_mins,
                        "similarity_score": 0.0,
                        "engagement_probability": 0.0,
                        "difficulty_match": 1.0,
                        "recommendation_score": 0.5,
                    }
                )

            return Response(
                {
                    "user_level": preferred_difficulty or inferred_user_level,
                    "engagement_probability": 0.0,
                    "recommendations": response_recs,
                    "message": "Recommendations generated from onboarding preferences",
                    "request_id": request_id,
                    "adaptive_profile": "onboarding_preferences",
                    "experiment_group": experiment_group,
                }
            )

        # Adaptive weight policy (real-time behavior loop)
        # - Respect client-provided weights when present.
        # - Otherwise adjust TF-IDF vs collaborative blend using recent feedback.
        has_weight_override = any(
            key in data
            for key in [
                "similarity_weight",
                "collaborative_weight",
                "engagement_weight",
                "difficulty_weight",
            ]
        )

        similarity_weight = data.get("similarity_weight")
        collaborative_weight = data.get("collaborative_weight")
        engagement_weight = data.get("engagement_weight")
        difficulty_weight = data.get("difficulty_weight")

        adaptive_profile = "client_override"
        if not has_weight_override:
            # Baseline from offline tuning.
            similarity_weight = 0.60
            collaborative_weight = 0.40
            engagement_weight = 0.0
            difficulty_weight = 0.0
            adaptive_profile = "baseline_0.60_0.40"

            if experiment_group == "adaptive":
                recent_cutoff = timezone.now() - timedelta(days=3)
                recent_feedback = RecommendationFeedback.objects.filter(
                    user=user,
                    created_at__gte=recent_cutoff,
                )

                shown_count = recent_feedback.filter(
                    event_type=RecommendationFeedback.EVENT_SHOWN
                ).count()
                clicked_count = recent_feedback.filter(
                    event_type=RecommendationFeedback.EVENT_CLICKED
                ).count()
                completed_count_fb = recent_feedback.filter(
                    event_type=RecommendationFeedback.EVENT_COMPLETED
                ).count()
                dismissed_count = recent_feedback.filter(
                    event_type=RecommendationFeedback.EVENT_DISMISSED
                ).count()

                if shown_count > 0:
                    positive_ratio = (clicked_count + completed_count_fb) / shown_count

                    # Strong positive interaction => lean more into collaborative behavior.
                    if positive_ratio >= 0.20:
                        similarity_weight = 0.50
                        collaborative_weight = 0.50
                        adaptive_profile = "high_positive_feedback"
                    # Weak response + many dismissals => lean back to TF-IDF stability.
                    elif positive_ratio < 0.05 and dismissed_count > clicked_count:
                        similarity_weight = 0.75
                        collaborative_weight = 0.25
                        adaptive_profile = "low_feedback_high_dismissal"
            else:
                adaptive_profile = "ab_baseline_fixed"

        payload = {
            "content_id": reference_content_id,
            "user_data": {
                "time_spent": round(avg_time_spent, 2),
                "quiz_score": round(avg_quiz, 2),
                "completed": has_completed_content,
                "interactions_count": total_interactions,
                "days_since_last": days_since_last,
                "video_watched": video_watched,
                "notes_taken": notes_taken,
            },
            "completed_content_ids": completed_ids,
            "top_n": data.get(
                "top_n",
                data.get("n_recommendations", 5),
            ),
            # When a topic preference exists, rely on preferred_topic/preferred_difficulty
            # to avoid cross-topic drift.
            "strict_level_only": data.get(
                "strict_level_only",
                False if preferred_topic else interactions.exists(),
            ),
            "preferred_topic": preferred_topic,
            "preferred_difficulty": preferred_difficulty,
            "similarity_weight": similarity_weight,
            "collaborative_weight": collaborative_weight,
            "engagement_weight": engagement_weight,
            "difficulty_weight": difficulty_weight,
        }

        # Normalize query-string values when invoked via GET.
        try:
            payload["top_n"] = int(payload.get("top_n", 5))
        except (TypeError, ValueError):
            payload["top_n"] = 5

        if isinstance(payload.get("strict_level_only"), str):
            payload["strict_level_only"] = payload["strict_level_only"].lower() in {
                "1", "true", "yes", "y", "on"
            }

        fastapi_url = settings.FASTAPI_RECOMMENDER_URL

        try:
            resp = http_client.post(
                f"{fastapi_url}/recommendations",
                json=payload,
                timeout=10,
            )
            resp.raise_for_status()

            recommender_payload = resp.json()

            # Guarantee all returned recommendation IDs exist in Django Content.
            recs = recommender_payload.get("recommendations", [])
            rec_ids = [item.get("content_id") for item in recs if item.get("content_id")]
            valid_ids = set(
                Content.objects.filter(id__in=rec_ids, is_active=True)
                .values_list("id", flat=True)
            )

            content_map = {
                c.id: c
                for c in Content.objects.filter(id__in=valid_ids, is_active=True)
            }

            filtered_recs = [
                item for item in recs if item.get("content_id") in valid_ids
            ]

            if preferred_topic or preferred_topics:
                allowed_topics = list(
                    dict.fromkeys(
                        [t for t in [preferred_topic] if t] + preferred_topics
                    )
                )
                filtered_recs = [
                    item
                    for item in filtered_recs
                    if str(item.get("topic", "")).strip().lower() in allowed_topics
                ]

            if preferred_difficulty:
                filtered_recs = [
                    item
                    for item in filtered_recs
                    if str(item.get("difficulty", "")).strip().lower()
                    == str(preferred_difficulty).strip().lower()
                ]

            # Always hydrate display fields from Django content so list/detail stay consistent.
            for item in filtered_recs:
                content_obj = content_map.get(item.get("content_id"))
                if not content_obj:
                    continue
                item["title"] = content_obj.title
                item["topic"] = content_obj.topic
                item["difficulty"] = content_obj.difficulty
                item["duration_mins"] = content_obj.duration_mins

            target_n = int(payload.get("top_n", 5))
            if len(filtered_recs) < target_n:
                # When we backfill from Django Content (not direct model output),
                # keep score fields informative instead of forcing zero values.
                base_items = [
                    item for item in filtered_recs
                    if float(item.get("recommendation_score", 0.0) or 0.0) > 0
                ]
                if base_items:
                    fallback_similarity = sum(
                        float(item.get("similarity_score", 0.0) or 0.0)
                        for item in base_items
                    ) / len(base_items)
                    fallback_engagement = sum(
                        float(item.get("engagement_probability", 0.0) or 0.0)
                        for item in base_items
                    ) / len(base_items)
                    fallback_reco_score = max(
                        0.05,
                        min(
                            float(item.get("recommendation_score", 0.0) or 0.0)
                            for item in base_items
                        ) * 0.90,
                    )
                else:
                    fallback_engagement = float(
                        recommender_payload.get("engagement_probability", 0.0) or 0.0
                    )
                    fallback_similarity = 0.0
                    fallback_reco_score = max(
                        0.05,
                        min(0.95, (0.35 * fallback_engagement) + 0.15),
                    )

                existing_ids = {
                    item.get("content_id")
                    for item in filtered_recs
                    if item.get("content_id")
                }
                exclude_ids = set(completed_ids) | existing_ids | {reference_content_id}

                fallback_qs = Content.objects.filter(is_active=True).exclude(id__in=exclude_ids)
                if preferred_topic:
                    fallback_qs = fallback_qs.filter(topic__iexact=preferred_topic)
                elif preferred_topics:
                    fallback_qs = fallback_qs.filter(topic__in=preferred_topics)
                if preferred_difficulty:
                    fallback_qs = fallback_qs.filter(difficulty__iexact=preferred_difficulty)

                needed = target_n - len(filtered_recs)
                fallback_items = list(fallback_qs.order_by("-created_at")[:needed])

                start_rank = len(filtered_recs)
                for idx, content in enumerate(fallback_items, start=start_rank + 1):
                    filtered_recs.append(
                        {
                            "rank": idx,
                            "content_id": content.id,
                            "title": content.title,
                            "topic": content.topic,
                            "difficulty": content.difficulty,
                            "duration_mins": content.duration_mins,
                            "similarity_score": float(fallback_similarity),
                            "engagement_probability": float(fallback_engagement),
                            "difficulty_match": 1.0,
                            "recommendation_score": float(fallback_reco_score),
                        }
                    )

            # Re-rank to keep payload consistent after filtering/backfill.
            for idx, item in enumerate(filtered_recs, start=1):
                item["rank"] = idx

            recommender_payload["recommendations"] = filtered_recs[:target_n]

            # Final guard: always enforce topic/difficulty continuity in response.
            effective_topic = payload.get("preferred_topic")
            effective_difficulty = payload.get("preferred_difficulty")
            guarded_recs = recommender_payload.get("recommendations", [])

            if effective_topic:
                guarded_recs = [
                    item for item in guarded_recs
                    if str(item.get("topic", "")).strip().lower()
                    == str(effective_topic).strip().lower()
                ]
            if effective_difficulty:
                guarded_recs = [
                    item for item in guarded_recs
                    if str(item.get("difficulty", "")).strip().lower()
                    == str(effective_difficulty).strip().lower()
                ]

            if len(guarded_recs) < target_n:
                base_items = [
                    item for item in guarded_recs
                    if float(item.get("recommendation_score", 0.0) or 0.0) > 0
                ]
                if base_items:
                    fallback_similarity = sum(
                        float(item.get("similarity_score", 0.0) or 0.0)
                        for item in base_items
                    ) / len(base_items)
                    fallback_engagement = sum(
                        float(item.get("engagement_probability", 0.0) or 0.0)
                        for item in base_items
                    ) / len(base_items)
                    fallback_reco_score = max(
                        0.05,
                        min(
                            float(item.get("recommendation_score", 0.0) or 0.0)
                            for item in base_items
                        ) * 0.90,
                    )
                else:
                    fallback_engagement = float(
                        recommender_payload.get("engagement_probability", 0.0) or 0.0
                    )
                    fallback_similarity = 0.0
                    fallback_reco_score = max(
                        0.05,
                        min(0.95, (0.35 * fallback_engagement) + 0.15),
                    )

                exclude_ids = {
                    item.get("content_id") for item in guarded_recs if item.get("content_id")
                }
                exclude_ids |= set(completed_ids)
                exclude_ids.add(reference_content_id)

                guard_qs = Content.objects.filter(is_active=True).exclude(id__in=exclude_ids)
                if effective_topic:
                    guard_qs = guard_qs.filter(topic__iexact=effective_topic)
                if effective_difficulty:
                    guard_qs = guard_qs.filter(difficulty__iexact=effective_difficulty)

                needed = target_n - len(guarded_recs)
                for content in guard_qs.order_by("-created_at")[:needed]:
                    guarded_recs.append(
                        {
                            "content_id": content.id,
                            "title": content.title,
                            "topic": content.topic,
                            "difficulty": content.difficulty,
                            "duration_mins": content.duration_mins,
                            "similarity_score": float(fallback_similarity),
                            "engagement_probability": float(fallback_engagement),
                            "difficulty_match": 1.0,
                            "recommendation_score": float(fallback_reco_score),
                        }
                    )

            for idx, item in enumerate(guarded_recs[:target_n], start=1):
                item["rank"] = idx

            recommender_payload["recommendations"] = guarded_recs[:target_n]

            # Best-effort logging of what was shown to the user.
            # We never fail the recommendation response if tracking fails.
            try:
                recs = recommender_payload.get("recommendations", [])
                feedback_events = []
                for rec in recs:
                    content_id = rec.get("content_id")
                    rank_position = rec.get("rank")
                    if not content_id:
                        continue
                    feedback_events.append(
                        RecommendationFeedback(
                            user=user,
                            content_id=content_id,
                            request_id=request_id,
                            rank_position=rank_position,
                            event_type=RecommendationFeedback.EVENT_SHOWN,
                            source=data.get("source", "django_proxy"),
                            metadata={
                                "strict_level_only": payload.get("strict_level_only", True),
                                "top_n": payload.get("top_n", 5),
                                "adaptive_profile": adaptive_profile,
                                "experiment_group": experiment_group,
                                "weights": {
                                    "similarity_weight": similarity_weight,
                                    "collaborative_weight": collaborative_weight,
                                    "engagement_weight": engagement_weight,
                                    "difficulty_weight": difficulty_weight,
                                },
                            },
                        )
                    )

                if feedback_events:
                    RecommendationFeedback.objects.bulk_create(feedback_events)
            except Exception:
                pass

            # Include request_id so the client can attach click/completion
            # feedback to this recommendation batch.
            recommender_payload["request_id"] = request_id
            recommender_payload["adaptive_profile"] = adaptive_profile
            recommender_payload["experiment_group"] = experiment_group
            return Response(recommender_payload)

        except http_client.exceptions.ConnectionError:
            return Response(
                {"error": "Recommender service is offline. Please try again later."},
                status=status.HTTP_503_SERVICE_UNAVAILABLE,
            )
        except http_client.exceptions.Timeout:
            return Response(
                {"error": "Recommender service timed out."},
                status=status.HTTP_504_GATEWAY_TIMEOUT,
            )
        except http_client.exceptions.HTTPError as exc:
            return Response(
                {"error": "Recommender service returned an error.", "detail": str(exc)},
                status=status.HTTP_502_BAD_GATEWAY,
            )


# ---------------------------------------------------------------------------
# Recommendation feedback
# ---------------------------------------------------------------------------

class RecommendationFeedbackView(APIView):
    """
    GET  /api/recommendation-feedback/  — list current user's feedback events
    POST /api/recommendation-feedback/  — create one feedback event

    POST body:
        content        int   required
        request_id     str   required
        event_type     str   one of shown|clicked|completed|dismissed
        rank_position  int   optional
        dwell_seconds  int   optional
        source         str   optional
        metadata       obj   optional
    """

    permission_classes = [IsAuthenticated]

    def get(self, request):
        events = RecommendationFeedback.objects.filter(user=request.user).select_related("content")
        serializer = RecommendationFeedbackSerializer(events, many=True)
        return Response(serializer.data)

    def post(self, request):
        serializer = RecommendationFeedbackSerializer(data=request.data)
        serializer.is_valid(raise_exception=True)
        serializer.save(user=request.user)
        return Response(serializer.data, status=status.HTTP_201_CREATED)


class RecommendationFeedbackBulkView(APIView):
    """
    POST /api/recommendation-feedback/bulk/

    Batch-create recommendation feedback events for the authenticated user.

    Request body:
        request_id  str   optional fallback request id for events
        events      list  required
    """

    permission_classes = [IsAuthenticated]

    def post(self, request):
        events = request.data.get("events")
        fallback_request_id = request.data.get("request_id")

        if not isinstance(events, list) or len(events) == 0:
            return Response(
                {"error": "events must be a non-empty list."},
                status=status.HTTP_400_BAD_REQUEST,
            )

        created = []
        errors = []

        for idx, event in enumerate(events):
            payload = dict(event)

            if not payload.get("request_id"):
                payload["request_id"] = fallback_request_id

            serializer = RecommendationFeedbackSerializer(data=payload)
            if serializer.is_valid():
                obj = serializer.save(user=request.user)
                created.append(obj.id)
            else:
                errors.append({"index": idx, "errors": serializer.errors})

        if errors:
            return Response(
                {
                    "error": "One or more events are invalid.",
                    "created_count": len(created),
                    "errors": errors,
                },
                status=status.HTTP_400_BAD_REQUEST,
            )

        return Response(
            {
                "created_count": len(created),
                "event_ids": created,
            },
            status=status.HTTP_201_CREATED,
        )


class RecommendationFeedbackMetricsView(APIView):
    """
    GET /api/recommendation-feedback/metrics/?days=14

    Returns daily and aggregate recommendation feedback metrics for the
    authenticated user.
    """

    permission_classes = [IsAuthenticated]

    def get(self, request):
        try:
            days = int(request.query_params.get("days", 14))
        except (TypeError, ValueError):
            return Response(
                {"error": "days must be an integer."},
                status=status.HTTP_400_BAD_REQUEST,
            )

        # Keep query bounded so dashboards remain fast.
        days = max(1, min(days, 90))

        start_dt = timezone.now() - timedelta(days=days - 1)
        qs = RecommendationFeedback.objects.filter(
            user=request.user,
            created_at__gte=start_dt,
        )

        # Daily grouped counts.
        daily_rows = (
            qs.annotate(day=TruncDate("created_at"))
            .values("day")
            .annotate(
                shown=Count("id", filter=Q(event_type=RecommendationFeedback.EVENT_SHOWN)),
                clicked=Count("id", filter=Q(event_type=RecommendationFeedback.EVENT_CLICKED)),
                completed=Count("id", filter=Q(event_type=RecommendationFeedback.EVENT_COMPLETED)),
                dismissed=Count("id", filter=Q(event_type=RecommendationFeedback.EVENT_DISMISSED)),
            )
            .order_by("day")
        )

        daily_metrics = []
        for row in daily_rows:
            shown = row["shown"] or 0
            clicked = row["clicked"] or 0
            completed = row["completed"] or 0

            ctr = (clicked / shown) if shown > 0 else 0.0
            completion_rate = (completed / shown) if shown > 0 else 0.0
            click_to_completion_rate = (completed / clicked) if clicked > 0 else 0.0

            daily_metrics.append(
                {
                    "date": row["day"].isoformat(),
                    "shown": shown,
                    "clicked": clicked,
                    "completed": completed,
                    "dismissed": row["dismissed"] or 0,
                    "ctr": round(ctr, 4),
                    "completion_rate": round(completion_rate, 4),
                    "click_to_completion_rate": round(click_to_completion_rate, 4),
                }
            )

        totals = qs.aggregate(
            shown=Count("id", filter=Q(event_type=RecommendationFeedback.EVENT_SHOWN)),
            clicked=Count("id", filter=Q(event_type=RecommendationFeedback.EVENT_CLICKED)),
            completed=Count("id", filter=Q(event_type=RecommendationFeedback.EVENT_COMPLETED)),
            dismissed=Count("id", filter=Q(event_type=RecommendationFeedback.EVENT_DISMISSED)),
        )

        shown_total = totals["shown"] or 0
        clicked_total = totals["clicked"] or 0
        completed_total = totals["completed"] or 0

        response_payload = {
            "window_days": days,
            "totals": {
                "shown": shown_total,
                "clicked": clicked_total,
                "completed": completed_total,
                "dismissed": totals["dismissed"] or 0,
                "ctr": round((clicked_total / shown_total), 4) if shown_total > 0 else 0.0,
                "completion_rate": round((completed_total / shown_total), 4)
                if shown_total > 0
                else 0.0,
                "click_to_completion_rate": round((completed_total / clicked_total), 4)
                if clicked_total > 0
                else 0.0,
            },
            "daily": daily_metrics,
        }

        return Response(response_payload)


class RecommendationExperimentMetricsView(APIView):
    """
    GET /api/recommendation-feedback/experiments/?days=14

    Returns experiment-group metrics (adaptive vs baseline) grouped by
    recommendation request_id, so project reports can compare cohorts.
    """

    permission_classes = [IsAuthenticated]

    def get(self, request):
        try:
            days = int(request.query_params.get("days", 14))
        except (TypeError, ValueError):
            return Response(
                {"error": "days must be an integer."},
                status=status.HTTP_400_BAD_REQUEST,
            )

        days = max(1, min(days, 90))
        start_dt = timezone.now() - timedelta(days=days - 1)

        qs = RecommendationFeedback.objects.filter(
            user=request.user,
            created_at__gte=start_dt,
        ).values("request_id", "event_type", "metadata")

        request_stats = {}
        for row in qs:
            req_id = row["request_id"]
            if req_id not in request_stats:
                request_stats[req_id] = {
                    "experiment_group": "unknown",
                    "shown": 0,
                    "clicked": 0,
                    "completed": 0,
                    "dismissed": 0,
                }

            event_type = row["event_type"]
            if event_type in request_stats[req_id]:
                request_stats[req_id][event_type] += 1

            metadata = row.get("metadata") or {}
            if request_stats[req_id]["experiment_group"] == "unknown":
                exp_group = metadata.get("experiment_group")
                if exp_group in {"adaptive", "baseline"}:
                    request_stats[req_id]["experiment_group"] = exp_group

        grouped = defaultdict(lambda: {
            "requests": 0,
            "shown": 0,
            "clicked": 0,
            "completed": 0,
            "dismissed": 0,
        })

        for stats in request_stats.values():
            group = stats["experiment_group"]
            grouped[group]["requests"] += 1
            grouped[group]["shown"] += stats["shown"]
            grouped[group]["clicked"] += stats["clicked"]
            grouped[group]["completed"] += stats["completed"]
            grouped[group]["dismissed"] += stats["dismissed"]

        groups_payload = {}
        for group_name, agg in grouped.items():
            shown = agg["shown"]
            clicked = agg["clicked"]
            completed = agg["completed"]
            groups_payload[group_name] = {
                **agg,
                "ctr": round((clicked / shown), 4) if shown > 0 else 0.0,
                "completion_rate": round((completed / shown), 4) if shown > 0 else 0.0,
                "click_to_completion_rate": round((completed / clicked), 4)
                if clicked > 0
                else 0.0,
            }

        # Compute experiment lift for reporting when both groups exist.
        lift = None
        adaptive = groups_payload.get("adaptive")
        baseline = groups_payload.get("baseline")
        if adaptive and baseline:
            def _pct_lift(adaptive_value, baseline_value):
                if baseline_value == 0:
                    return None
                return round(((adaptive_value - baseline_value) / baseline_value) * 100.0, 2)

            lift = {
                "ctr_lift_pct": _pct_lift(adaptive["ctr"], baseline["ctr"]),
                "completion_rate_lift_pct": _pct_lift(
                    adaptive["completion_rate"], baseline["completion_rate"]
                ),
                "click_to_completion_lift_pct": _pct_lift(
                    adaptive["click_to_completion_rate"], baseline["click_to_completion_rate"]
                ),
                "winner": (
                    "adaptive"
                    if adaptive["completion_rate"] > baseline["completion_rate"]
                    else "baseline"
                ),
            }

        return Response(
            {
                "window_days": days,
                "groups": groups_payload,
                "total_requests": len(request_stats),
                "lift": lift,
            }
        )


# ---------------------------------------------------------------------------
# Cold-start recommendations
# ---------------------------------------------------------------------------

class ColdStartRecommendationsView(APIView):
    """
    GET /api/recommendations/cold-start/?top_n=5

    For new users (0 interactions), recommend popular/new content items instead
    of returning empty recommendations. Uses content popularity metrics.
    """

    permission_classes = [IsAuthenticated]

    def get(self, request):
        user = request.user
        interactions = user.interactions.all()
        top_n = int(request.query_params.get("top_n", 5))

        # If user has interactions, they're not "cold-start"; redirect to regular recommendations
        if interactions.exists():
            return Response(
                {
                    "error": "User is not cold-start. Use /api/recommendations/ instead.",
                    "total_interactions": interactions.count(),
                },
                status=status.HTTP_400_BAD_REQUEST,
            )

        # Recommend a balanced blend: popular + fresh beginner content.
        popular_quota = max(1, top_n // 2)
        fresh_quota = max(0, top_n - popular_quota)

        # Popular beginner content from completion history.
        completed_counts = (
            UserInteraction.objects
            .filter(completed=True, content__difficulty="beginner", content__is_active=True)
            .values("content_id")
            .annotate(completion_count=Count("id"))
            .order_by("-completion_count")[:100]
        )
        popular_content_ids = [item["content_id"] for item in completed_counts]

        # Build ranked popular slice.
        beginner_content = []
        if popular_content_ids:
            rank_order = Case(
                *[When(id=pk, then=pos) for pos, pk in enumerate(popular_content_ids)],
                output_field=IntegerField(),
            )
            ranked_beginner = list(
                Content.objects.filter(
                    id__in=popular_content_ids,
                    is_active=True,
                    difficulty="beginner",
                )
                .annotate(_rank_order=rank_order)
                .order_by("_rank_order")[:popular_quota]
            )
            beginner_content.extend(ranked_beginner)

        # Always include fresh beginner content so newly added catalog items surface.
        seen_ids = [item.id for item in beginner_content]
        if fresh_quota > 0:
            fresh_beginner = list(
                Content.objects.filter(
                    is_active=True,
                    difficulty="beginner",
                )
                .exclude(id__in=seen_ids)
                .order_by("-created_at")[:fresh_quota]
            )
            beginner_content.extend(fresh_beginner)

        # Fill any remaining slots from latest beginner content.
        if len(beginner_content) < top_n:
            seen_ids = [item.id for item in beginner_content]
            fallback_beginner = list(
                Content.objects.filter(
                    is_active=True,
                    difficulty="beginner",
                )
                .exclude(id__in=seen_ids)
                .order_by("-created_at")[: top_n - len(beginner_content)]
            )
            beginner_content.extend(fallback_beginner)

        serializer = ContentSerializer(beginner_content, many=True)
        return Response(
            {
                "user_level": "beginner",
                "is_cold_start": True,
                "message": "Cold-start recommendations for new user",
                "recommendations": [
                    {
                        **content,
                        "rank": idx + 1,
                        "recommendation_score": 0.5,  # Uniform score for cold-start
                        "similarity_score": 0.0,
                    }
                    for idx, content in enumerate(serializer.data[:top_n])
                ],
            }
        )


# ---------------------------------------------------------------------------
# Quiz questions
# ---------------------------------------------------------------------------

class ContentQuizzesView(generics.ListAPIView):
    """
    GET /api/content/<content_id>/quizzes/

    Retrieve all quiz questions for a specific content item, ordered by question order.
    """

    serializer_class = QuestionSerializer
    permission_classes = [IsAuthenticated]

    def get_queryset(self):
        content_id = self.kwargs.get("content_id")
        return Question.objects.filter(content_id=content_id).order_by("order")


class ContentLessonsView(APIView):
    """
    GET /api/content/<content_id>/lessons/

    Returns lessons for course-style content pages. Currently used to show
    the generated Python Basics lesson sequence under the parent item.
    """

    permission_classes = [IsAuthenticated]

    def get(self, request, content_id):
        content = get_object_or_404(Content, pk=content_id, is_active=True)

        # Only treat the Python Basics parent item as a course container.
        if content.title.strip().lower() != "python basics":
            return Response([])

        lessons = list(
            Content.objects.filter(
                is_active=True,
                topic__iexact=content.topic,
                title__iregex=r"^lesson\s+\d+\s*:",
            ).exclude(id=content.id)
        )

        def lesson_order(item):
            match = re.search(r"lesson\s+(\d+)", item.title, flags=re.IGNORECASE)
            return int(match.group(1)) if match else 10**9

        lessons.sort(key=lambda item: (lesson_order(item), item.title.lower()))

        serializer = ContentSerializer(lessons, many=True)
        return Response(serializer.data)


# ---------------------------------------------------------------------------
# Quiz attempts
# ---------------------------------------------------------------------------

class QuizAttemptView(APIView):
    """
    GET  /api/quiz-attempts/              — list current user's quiz attempts
    POST /api/quiz-attempts/              — submit a quiz answer

    POST body:
        content     int   required
        question    int   required
        user_answer str   required (e.g., "A" or "A,B")
        time_spent_seconds  int optional
    """

    permission_classes = [IsAuthenticated]

    def get(self, request):
        attempts = (
            QuizAttempt.objects
            .filter(user=request.user)
            .select_related("content", "question")
            .order_by("-attempted_at")
        )
        content_id = request.query_params.get("content_id") or request.query_params.get("content")
        if content_id:
            try:
                content_id = int(content_id)
            except (TypeError, ValueError):
                return Response(
                    {"error": "content_id must be an integer."},
                    status=status.HTTP_400_BAD_REQUEST,
                )
            attempts = attempts.filter(content_id=content_id)
        serializer = QuizAttemptSerializer(attempts, many=True)
        return Response(serializer.data)

    def post(self, request):
        content_id = request.data.get("content")
        question_id = request.data.get("question")
        user_answer = request.data.get("user_answer", "").strip()
        time_spent = request.data.get("time_spent_seconds", 0)

        if not content_id or not question_id:
            return Response(
                {"error": "content and question are required."},
                status=status.HTTP_400_BAD_REQUEST,
            )

        content = get_object_or_404(Content, pk=content_id, is_active=True)
        question = get_object_or_404(Question, pk=question_id, content=content)

        # Create or get the attempt
        attempt, created = QuizAttempt.objects.get_or_create(
            user=request.user,
            content=content,
            question=question,
            attempt_number=1,
            defaults={
                "user_answer": user_answer,
                "is_correct": question.check_answer(user_answer),
                "points_earned": question.points if question.check_answer(user_answer) else 0,
                "time_spent_seconds": time_spent,
            },
        )

        # Update with new answer
        serializer = QuizAttemptSerializer(
            attempt,
            data={
                "content": content_id,
                "question": question_id,
                "user_answer": user_answer,
                "time_spent_seconds": time_spent,
            },
            partial=True,
        )
        serializer.is_valid(raise_exception=True)
        serializer.save()

        # Update user interaction with the current per-content quiz percentage.
        interaction, _ = UserInteraction.objects.get_or_create(
            user=request.user,
            content=content,
        )
        quiz_score = _compute_content_quiz_score(request.user, content)
        if quiz_score is not None:
            interaction.quiz_score = quiz_score

        interaction.save()

        return Response(
            {
                **serializer.data,
                "content_topic": content.topic,
                "content_title": content.title,
                "content_quiz_score": quiz_score,
                "question_text": question.question_text,
                "explanation": question.explanation if serializer.validated_data.get("is_correct") else None,
            },
            status=status.HTTP_201_CREATED if created else status.HTTP_200_OK,
        )
