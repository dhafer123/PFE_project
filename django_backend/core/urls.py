from django.urls import path

from .views import (
    ContentDetailView,
    ContentLessonsView,
    ContentListView,
    ContentYouTubeSuggestionView,
    ContentQuizzesView,
    ContentProgressView,
    ColdStartRecommendationsView,
    QuizAttemptView,
    RecommendationFeedbackBulkView,
    RecommendationExperimentMetricsView,
    RecommendationFeedbackView,
    RecommendationFeedbackMetricsView,
    RecommendationsView,
    RegisterView,
    TopicsView,
    UserInteractionView,
    UserProfileView,
    XPAvatarSelectionView,
    XPLogActionView,
    XPStatusView,
    XPThemeSelectionView,
    YouTubeSearchView,
    YouTubeVideoDetailView,
)

urlpatterns = [
    # -----------------------------------------------------------------------
    # Auth (registration — login/refresh are in the project urls.py)
    # -----------------------------------------------------------------------
    path("auth/register/", RegisterView.as_view(), name="register"),

    # -----------------------------------------------------------------------
    # User profile
    # -----------------------------------------------------------------------
    path("me/", UserProfileView.as_view(), name="user-profile"),

    # -----------------------------------------------------------------------
    # XP progression
    # -----------------------------------------------------------------------
    path("xp/log-action/", XPLogActionView.as_view(), name="xp-log-action"),
    path("xp/status/", XPStatusView.as_view(), name="xp-status"),
    path("xp/theme/", XPThemeSelectionView.as_view(), name="xp-set-theme"),
    path("xp/avatar/", XPAvatarSelectionView.as_view(), name="xp-set-avatar"),

    # -----------------------------------------------------------------------
    # Content catalogue
    # -----------------------------------------------------------------------
    path("content/", ContentListView.as_view(), name="content-list"),
    path("content/<int:pk>/", ContentDetailView.as_view(), name="content-detail"),
    path("content/<int:content_id>/lessons/", ContentLessonsView.as_view(), name="content-lessons"),
    path("content/<int:content_id>/quizzes/", ContentQuizzesView.as_view(), name="content-quizzes"),
    path(
        "content/<int:content_id>/youtube-suggestion/",
        ContentYouTubeSuggestionView.as_view(),
        name="content-youtube-suggestion",
    ),
    path("youtube/search/", YouTubeSearchView.as_view(), name="youtube-search"),
    path("youtube/video/", YouTubeVideoDetailView.as_view(), name="youtube-video-detail"),
    path("topics/", TopicsView.as_view(), name="topics"),

    # -----------------------------------------------------------------------
    # Engagement tracking
    # -----------------------------------------------------------------------
    path("interactions/", UserInteractionView.as_view(), name="user-interactions"),
    path("progress/", ContentProgressView.as_view(), name="content-progress"),

    # -----------------------------------------------------------------------
    # AI recommendations (proxied to FastAPI)
    # -----------------------------------------------------------------------
    path("recommendations/", RecommendationsView.as_view(), name="recommendations"),
    path("recommendations/cold-start/", ColdStartRecommendationsView.as_view(), name="cold-start-recommendations"),

    # -----------------------------------------------------------------------
    # Recommendation feedback tracking
    # -----------------------------------------------------------------------
    path(
        "recommendation-feedback/",
        RecommendationFeedbackView.as_view(),
        name="recommendation-feedback",
    ),
    path(
        "recommendation-feedback/bulk/",
        RecommendationFeedbackBulkView.as_view(),
        name="recommendation-feedback-bulk",
    ),
    path(
        "recommendation-feedback/metrics/",
        RecommendationFeedbackMetricsView.as_view(),
        name="recommendation-feedback-metrics",
    ),
    path(
        "recommendation-feedback/experiments/",
        RecommendationExperimentMetricsView.as_view(),
        name="recommendation-feedback-experiments",
    ),

    # -----------------------------------------------------------------------
    # Quiz attempts
    # -----------------------------------------------------------------------
    path("quiz-attempts/", QuizAttemptView.as_view(), name="quiz-attempts"),
]
