from django.apps import AppConfig


class CoreConfig(AppConfig):
    default_auto_field = "django.db.models.BigAutoField"
    name = "core"
    verbose_name = "Recommender Core"

    def ready(self):
        # Register signal handlers (e.g., auto-create UserProfile on user creation).
        import core.signals  # noqa: F401
