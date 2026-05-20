import os

from django.db.models.signals import post_save
from django.dispatch import receiver

from .models import User, UserProfile


@receiver(post_save, sender=User)
def create_user_profile(sender, instance, created, **kwargs):
    """Ensure each new user has a profile row with default XP settings."""
    if os.getenv("DISABLE_USERPROFILE_SIGNAL") == "1":
        return
    if created:
        UserProfile.objects.get_or_create(user=instance)
