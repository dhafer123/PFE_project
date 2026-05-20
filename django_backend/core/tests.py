from unittest.mock import patch

from django.contrib.auth import get_user_model
from django.urls import reverse
from rest_framework import status
from rest_framework.test import APITestCase

from .models import Content, RecommendationFeedback

User = get_user_model()


class _MockFastAPIResponse:
    def __init__(self, payload):
        self._payload = payload

    def raise_for_status(self):
        return None

    def json(self):
        return self._payload


class RecommendationsAdaptivePolicyTests(APITestCase):
    def setUp(self):
        self.user = User.objects.create_user(
            username="adaptive_user",
            email="adaptive@example.com",
            password="testpass123",
        )
        self.client.force_authenticate(user=self.user)

        self.content_a = Content.objects.create(
            title="Python Basics",
            description="Intro to Python",
            topic="python",
            difficulty=Content.BEGINNER,
            tags="python,basics",
            duration_mins=45,
            is_active=True,
        )
        self.content_b = Content.objects.create(
            title="Python Functions",
            description="Functions and parameters",
            topic="python",
            difficulty=Content.INTERMEDIATE,
            tags="python,functions",
            duration_mins=60,
            is_active=True,
        )

        self.url = reverse("recommendations")

    def _mock_recommender_payload(self):
        return {
            "user_level": "beginner",
            "engagement_probability": 0.42,
            "recommendations": [
                {
                    "rank": 1,
                    "content_id": self.content_a.id,
                    "title": self.content_a.title,
                    "topic": self.content_a.topic,
                    "difficulty": self.content_a.difficulty,
                    "duration_mins": self.content_a.duration_mins,
                    "similarity_score": 0.81,
                    "engagement_probability": 0.42,
                    "difficulty_match": 1.0,
                    "recommendation_score": 0.88,
                },
                {
                    "rank": 2,
                    "content_id": self.content_b.id,
                    "title": self.content_b.title,
                    "topic": self.content_b.topic,
                    "difficulty": self.content_b.difficulty,
                    "duration_mins": self.content_b.duration_mins,
                    "similarity_score": 0.52,
                    "engagement_probability": 0.42,
                    "difficulty_match": 1.0,
                    "recommendation_score": 0.66,
                },
            ],
            "message": "Recommendations generated successfully",
        }

    @patch("core.views.http_client.post")
    def test_baseline_profile_and_weights_without_feedback(self, mock_post):
        mock_post.return_value = _MockFastAPIResponse(self._mock_recommender_payload())

        response = self.client.post(
            self.url,
            {"content_id": self.content_a.id, "top_n": 5},
            format="json",
        )

        self.assertEqual(response.status_code, status.HTTP_200_OK)
        self.assertEqual(response.data["adaptive_profile"], "baseline_0.60_0.40")

        sent_payload = mock_post.call_args.kwargs["json"]
        self.assertEqual(sent_payload["similarity_weight"], 0.60)
        self.assertEqual(sent_payload["collaborative_weight"], 0.40)
        self.assertEqual(sent_payload["engagement_weight"], 0.0)
        self.assertEqual(sent_payload["difficulty_weight"], 0.0)

    @patch("core.views.http_client.post")
    def test_high_positive_feedback_switches_to_balanced_profile(self, mock_post):
        mock_post.return_value = _MockFastAPIResponse(self._mock_recommender_payload())

        for _ in range(10):
            RecommendationFeedback.objects.create(
                user=self.user,
                content=self.content_a,
                request_id="seed_shown",
                event_type=RecommendationFeedback.EVENT_SHOWN,
            )
        for _ in range(2):
            RecommendationFeedback.objects.create(
                user=self.user,
                content=self.content_a,
                request_id="seed_clicked",
                event_type=RecommendationFeedback.EVENT_CLICKED,
            )

        response = self.client.post(
            self.url,
            {"content_id": self.content_a.id, "top_n": 5},
            format="json",
        )

        self.assertEqual(response.status_code, status.HTTP_200_OK)
        self.assertEqual(response.data["adaptive_profile"], "high_positive_feedback")

        sent_payload = mock_post.call_args.kwargs["json"]
        self.assertEqual(sent_payload["similarity_weight"], 0.50)
        self.assertEqual(sent_payload["collaborative_weight"], 0.50)

    @patch("core.views.http_client.post")
    def test_client_weight_override_is_respected(self, mock_post):
        mock_post.return_value = _MockFastAPIResponse(self._mock_recommender_payload())

        response = self.client.post(
            self.url,
            {
                "content_id": self.content_a.id,
                "similarity_weight": 0.2,
                "collaborative_weight": 0.8,
                "engagement_weight": 0.0,
                "difficulty_weight": 0.0,
                "top_n": 5,
            },
            format="json",
        )

        self.assertEqual(response.status_code, status.HTTP_200_OK)
        self.assertEqual(response.data["adaptive_profile"], "client_override")

        sent_payload = mock_post.call_args.kwargs["json"]
        self.assertEqual(sent_payload["similarity_weight"], 0.2)
        self.assertEqual(sent_payload["collaborative_weight"], 0.8)

    @patch("core.views.http_client.post")
    def test_shown_events_are_logged_and_request_id_is_returned(self, mock_post):
        mock_post.return_value = _MockFastAPIResponse(self._mock_recommender_payload())

        response = self.client.post(
            self.url,
            {"content_id": self.content_a.id, "request_id": "req_test_123"},
            format="json",
        )

        self.assertEqual(response.status_code, status.HTTP_200_OK)
        self.assertEqual(response.data["request_id"], "req_test_123")

        shown_events = RecommendationFeedback.objects.filter(
            user=self.user,
            request_id="req_test_123",
            event_type=RecommendationFeedback.EVENT_SHOWN,
        )
        self.assertEqual(shown_events.count(), 2)

    @patch("core.views.http_client.post")
    def test_baseline_experiment_group_disables_adaptive_adjustments(self, mock_post):
        mock_post.return_value = _MockFastAPIResponse(self._mock_recommender_payload())

        for _ in range(10):
            RecommendationFeedback.objects.create(
                user=self.user,
                content=self.content_a,
                request_id="seed_shown_baseline",
                event_type=RecommendationFeedback.EVENT_SHOWN,
            )
        for _ in range(4):
            RecommendationFeedback.objects.create(
                user=self.user,
                content=self.content_a,
                request_id="seed_clicked_baseline",
                event_type=RecommendationFeedback.EVENT_CLICKED,
            )

        response = self.client.post(
            self.url,
            {
                "content_id": self.content_a.id,
                "top_n": 5,
                "experiment_group": "baseline",
            },
            format="json",
        )

        self.assertEqual(response.status_code, status.HTTP_200_OK)
        self.assertEqual(response.data["experiment_group"], "baseline")
        self.assertEqual(response.data["adaptive_profile"], "ab_baseline_fixed")

        sent_payload = mock_post.call_args.kwargs["json"]
        self.assertEqual(sent_payload["similarity_weight"], 0.60)
        self.assertEqual(sent_payload["collaborative_weight"], 0.40)

    @patch("core.views.http_client.post")
    def test_invalid_experiment_group_returns_400(self, mock_post):
        response = self.client.post(
            self.url,
            {
                "content_id": self.content_a.id,
                "experiment_group": "not_valid",
            },
            format="json",
        )

        self.assertEqual(response.status_code, status.HTTP_400_BAD_REQUEST)
        self.assertIn("experiment_group", response.data["error"])


class RecommendationFeedbackMetricsTests(APITestCase):
    def setUp(self):
        self.user = User.objects.create_user(
            username="metrics_user",
            email="metrics@example.com",
            password="testpass123",
        )
        self.client.force_authenticate(user=self.user)

        self.content = Content.objects.create(
            title="Metrics Content",
            description="Metrics test",
            topic="python",
            difficulty=Content.BEGINNER,
            tags="metrics",
            duration_mins=30,
            is_active=True,
        )

        self.metrics_url = reverse("recommendation-feedback-metrics")

    def test_metrics_endpoint_returns_expected_totals_and_rates(self):
        # 10 shown, 3 clicked, 2 completed, 1 dismissed
        for i in range(10):
            RecommendationFeedback.objects.create(
                user=self.user,
                content=self.content,
                request_id=f"req_shown_{i}",
                event_type=RecommendationFeedback.EVENT_SHOWN,
            )
        for i in range(3):
            RecommendationFeedback.objects.create(
                user=self.user,
                content=self.content,
                request_id=f"req_clicked_{i}",
                event_type=RecommendationFeedback.EVENT_CLICKED,
            )
        for i in range(2):
            RecommendationFeedback.objects.create(
                user=self.user,
                content=self.content,
                request_id=f"req_completed_{i}",
                event_type=RecommendationFeedback.EVENT_COMPLETED,
            )
        RecommendationFeedback.objects.create(
            user=self.user,
            content=self.content,
            request_id="req_dismissed_0",
            event_type=RecommendationFeedback.EVENT_DISMISSED,
        )

        response = self.client.get(self.metrics_url, {"days": 14})

        self.assertEqual(response.status_code, status.HTTP_200_OK)
        totals = response.data["totals"]

        self.assertEqual(totals["shown"], 10)
        self.assertEqual(totals["clicked"], 3)
        self.assertEqual(totals["completed"], 2)
        self.assertEqual(totals["dismissed"], 1)

        self.assertEqual(totals["ctr"], 0.3)
        self.assertEqual(totals["completion_rate"], 0.2)
        self.assertEqual(totals["click_to_completion_rate"], 0.6667)

        self.assertGreaterEqual(len(response.data["daily"]), 1)

    def test_metrics_endpoint_validates_days_param(self):
        response = self.client.get(self.metrics_url, {"days": "invalid"})
        self.assertEqual(response.status_code, status.HTTP_400_BAD_REQUEST)
        self.assertIn("days", response.data["error"])


class RecommendationFeedbackBulkTests(APITestCase):
    def setUp(self):
        self.user = User.objects.create_user(
            username="bulk_user",
            email="bulk@example.com",
            password="testpass123",
        )
        self.client.force_authenticate(user=self.user)

        self.content = Content.objects.create(
            title="Bulk Feedback Content",
            description="Bulk feedback",
            topic="python",
            difficulty=Content.BEGINNER,
            tags="bulk",
            duration_mins=25,
            is_active=True,
        )

        self.url = reverse("recommendation-feedback-bulk")

    def test_bulk_feedback_creates_multiple_events(self):
        payload = {
            "request_id": "req_bulk_123",
            "events": [
                {
                    "content": self.content.id,
                    "event_type": RecommendationFeedback.EVENT_CLICKED,
                    "rank_position": 1,
                },
                {
                    "content": self.content.id,
                    "event_type": RecommendationFeedback.EVENT_COMPLETED,
                    "dwell_seconds": 120,
                },
            ],
        }

        response = self.client.post(self.url, payload, format="json")

        self.assertEqual(response.status_code, status.HTTP_201_CREATED)
        self.assertEqual(response.data["created_count"], 2)
        self.assertEqual(
            RecommendationFeedback.objects.filter(
                user=self.user,
                request_id="req_bulk_123",
            ).count(),
            2,
        )

    def test_bulk_feedback_returns_400_when_event_invalid(self):
        payload = {
            "request_id": "req_bulk_invalid",
            "events": [
                {
                    "content": self.content.id,
                    "event_type": RecommendationFeedback.EVENT_CLICKED,
                },
                {
                    "content": self.content.id,
                    # invalid event_type
                    "event_type": "unknown_event",
                },
            ],
        }

        response = self.client.post(self.url, payload, format="json")

        self.assertEqual(response.status_code, status.HTTP_400_BAD_REQUEST)
        self.assertEqual(response.data["created_count"], 1)
        self.assertIn("errors", response.data)


class RecommendationExperimentMetricsTests(APITestCase):
    def setUp(self):
        self.user = User.objects.create_user(
            username="experiment_user",
            email="experiment@example.com",
            password="testpass123",
        )
        self.client.force_authenticate(user=self.user)

        self.content = Content.objects.create(
            title="Experiment Metrics Content",
            description="Experiment metrics test",
            topic="python",
            difficulty=Content.BEGINNER,
            tags="experiment",
            duration_mins=35,
            is_active=True,
        )

        self.url = reverse("recommendation-feedback-experiments")

    def test_experiment_metrics_groups_are_calculated(self):
        # Adaptive request
        for event in [
            RecommendationFeedback.EVENT_SHOWN,
            RecommendationFeedback.EVENT_SHOWN,
            RecommendationFeedback.EVENT_CLICKED,
            RecommendationFeedback.EVENT_COMPLETED,
        ]:
            RecommendationFeedback.objects.create(
                user=self.user,
                content=self.content,
                request_id="req_adaptive_1",
                event_type=event,
                metadata={"experiment_group": "adaptive"},
            )

        # Baseline request
        for event in [
            RecommendationFeedback.EVENT_SHOWN,
            RecommendationFeedback.EVENT_SHOWN,
            RecommendationFeedback.EVENT_DISMISSED,
        ]:
            RecommendationFeedback.objects.create(
                user=self.user,
                content=self.content,
                request_id="req_baseline_1",
                event_type=event,
                metadata={"experiment_group": "baseline"},
            )

        response = self.client.get(self.url, {"days": 14})

        self.assertEqual(response.status_code, status.HTTP_200_OK)
        groups = response.data["groups"]

        self.assertIn("adaptive", groups)
        self.assertIn("baseline", groups)

        self.assertEqual(groups["adaptive"]["requests"], 1)
        self.assertEqual(groups["adaptive"]["shown"], 2)
        self.assertEqual(groups["adaptive"]["clicked"], 1)
        self.assertEqual(groups["adaptive"]["completed"], 1)
        self.assertEqual(groups["adaptive"]["ctr"], 0.5)

        self.assertEqual(groups["baseline"]["requests"], 1)
        self.assertEqual(groups["baseline"]["shown"], 2)
        self.assertEqual(groups["baseline"]["dismissed"], 1)
        self.assertEqual(groups["baseline"]["ctr"], 0.0)

        lift = response.data["lift"]
        self.assertIsNotNone(lift)
        # baseline ctr is 0.0, so percent lift is undefined by design.
        self.assertIsNone(lift["ctr_lift_pct"])
        self.assertIsNone(lift["completion_rate_lift_pct"])
        self.assertIsNone(lift["click_to_completion_lift_pct"])
        self.assertEqual(lift["winner"], "adaptive")

    def test_experiment_metrics_validates_days_param(self):
        response = self.client.get(self.url, {"days": "bad"})
        self.assertEqual(response.status_code, status.HTTP_400_BAD_REQUEST)
        self.assertIn("days", response.data["error"])


class UserLevelComputationTests(APITestCase):
    def test_onboarding_preferred_level_is_used_without_interactions(self):
        user = User.objects.create_user(
            username="onboarding_level_user",
            email="onboarding_level@example.com",
            password="testpass123",
            onboarding_completed=True,
            preferred_level="intermediate",
        )

        self.assertEqual(user.get_level(), "intermediate")
