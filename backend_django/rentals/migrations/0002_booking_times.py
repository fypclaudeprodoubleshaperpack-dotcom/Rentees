from datetime import datetime, time, timedelta

from django.db import migrations, models
from django.utils import timezone


def dates_to_times(apps, schema_editor):
    """Old bookings were whole days: start at midnight, end at midnight after the last day."""
    Booking = apps.get_model("rentals", "Booking")
    for b in Booking.objects.all():
        b.start_time = timezone.make_aware(datetime.combine(b.start_date, time.min))
        b.end_time = timezone.make_aware(datetime.combine(b.end_date + timedelta(days=1), time.min))
        b.hourly_rate = b.daily_rate
        b.save(update_fields=["start_time", "end_time", "hourly_rate"])


class Migration(migrations.Migration):

    dependencies = [
        ("rentals", "0001_initial"),
    ]

    operations = [
        migrations.RemoveIndex(model_name="booking", name="rentals_boo_listing_317e47_idx"),
        migrations.AddField(model_name="booking", name="start_time", field=models.DateTimeField(null=True)),
        migrations.AddField(model_name="booking", name="end_time", field=models.DateTimeField(null=True)),
        migrations.AddField(model_name="booking", name="hours", field=models.PositiveSmallIntegerField(default=0)),
        migrations.AddField(model_name="booking", name="hourly_rate",
                            field=models.DecimalField(decimal_places=2, default=0, max_digits=10)),
        migrations.RunPython(dates_to_times, migrations.RunPython.noop),
        migrations.RemoveField(model_name="booking", name="start_date"),
        migrations.RemoveField(model_name="booking", name="end_date"),
        migrations.AlterField(model_name="booking", name="start_time", field=models.DateTimeField()),
        migrations.AlterField(model_name="booking", name="end_time",
                              field=models.DateTimeField(help_text="Return time (not included in the booking)")),
        migrations.AlterField(model_name="booking", name="days", field=models.PositiveSmallIntegerField(default=0)),
        migrations.AddIndex(model_name="booking",
                            index=models.Index(fields=["listing", "start_time", "end_time"], name="rentals_boo_listing_d93a2a_idx")),
    ]
