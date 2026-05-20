"""
Management command to create test user with known credentials.
Usage: python manage.py create_test_user --username testuser --password testpass
"""

from django.core.management.base import BaseCommand
from core.models import User


class Command(BaseCommand):
    help = 'Create a test user with known credentials'

    def add_arguments(self, parser):
        parser.add_argument(
            '--username',
            type=str,
            default='testuser',
            help='Username for test account',
        )
        parser.add_argument(
            '--password',
            type=str,
            default='testpass123',
            help='Password for test account',
        )
        parser.add_argument(
            '--email',
            type=str,
            default='testuser@example.com',
            help='Email for test account',
        )

    def handle(self, *args, **options):
        username = options['username']
        password = options['password']
        email = options['email']

        if User.objects.filter(username=username).exists():
            user = User.objects.get(username=username)
            user.set_password(password)
            user.email = email
            user.save()
            self.stdout.write(self.style.WARNING(f'Updated user {username} with password: {password}'))
        else:
            user = User.objects.create_user(
                username=username,
                email=email,
                password=password,
            )
            self.stdout.write(self.style.SUCCESS(f'✓ Created test user: {username} / {password}'))
