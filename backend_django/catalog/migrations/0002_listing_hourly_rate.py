import django.core.validators
from decimal import Decimal, ROUND_HALF_UP

from django.db import migrations, models


def fill_hourly(apps, schema_editor):
    """Existing listings: one hour costs about a sixth of the day price."""
    Listing = apps.get_model("catalog", "Listing")
    for item in Listing.objects.all():
        item.hourly_rate = (item.daily_rate / 6).quantize(Decimal("1"), rounding=ROUND_HALF_UP) or Decimal("1")
        item.save(update_fields=["hourly_rate"])


class Migration(migrations.Migration):

    dependencies = [
        ("catalog", "0001_initial"),
    ]

    operations = [
        migrations.AddField(
            model_name="listing",
            name="hourly_rate",
            field=models.DecimalField(decimal_places=2, default=0, help_text="Price for one hour", max_digits=10,
                                      validators=[django.core.validators.MinValueValidator(0)]),
            preserve_default=False,
        ),
        migrations.RunPython(fill_hourly, migrations.RunPython.noop),
        migrations.AlterField(
            model_name="listing",
            name="daily_rate",
            field=models.DecimalField(decimal_places=2, help_text="Price for a whole day (24 hours)", max_digits=10,
                                      validators=[django.core.validators.MinValueValidator(0)]),
        ),
    ]
