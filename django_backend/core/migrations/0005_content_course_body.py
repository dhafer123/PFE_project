from django.db import migrations, models


class Migration(migrations.Migration):

    dependencies = [
        ("core", "0004_user_onboarding_preferences"),
    ]

    operations = [
        migrations.AddField(
            model_name="content",
            name="course_body",
            field=models.JSONField(blank=True, null=True),
        ),
    ]
