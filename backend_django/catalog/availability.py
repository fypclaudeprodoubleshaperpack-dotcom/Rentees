"""When a listing can be booked.

Bookings are exact times: from `start_time` up to (not including) `end_time`,
so one renter can return a drill at 14:00 and the next can take it at 14:00.
The owner's blocked dates and the listing's available_from / available_to are
whole days in the server's time zone."""
from datetime import datetime, time, timedelta

from django.db.models import Exists, OuterRef, Q
from django.utils import timezone


def _blocking():
    from rentals.models import Booking

    return Booking.BLOCKING


def day_start(d):
    """Midnight at the start of local day d, as an aware datetime."""
    return timezone.make_aware(datetime.combine(d, time.min))


def days_of(start, end):
    """First and last local day touched by [start, end)."""
    first = timezone.localtime(start).date()
    last = timezone.localtime(end - timedelta(microseconds=1)).date()
    return first, last


def is_available(listing, start, end, exclude_booking_id=None):
    """True if no blocked day and no approved/confirmed/active booking overlaps [start, end)."""
    first, last = days_of(start, end)
    if first < listing.available_from:
        return False
    if listing.available_to and last > listing.available_to:
        return False
    if listing.blocks.filter(start_date__lte=last, end_date__gte=first).exists():
        return False
    taken = listing.bookings.filter(status__in=_blocking(), start_time__lt=end, end_time__gt=start)
    if exclude_booking_id:
        taken = taken.exclude(pk=exclude_booking_id)
    return not taken.exists()


def available_between(qs, first, last):
    """Only listings free all day, every day from `first` to `last` (dates)."""
    from rentals.models import Booking

    from .models import AvailabilityBlock

    start, end = day_start(first), day_start(last + timedelta(days=1))
    taken = Booking.objects.filter(
        listing=OuterRef("pk"), status__in=_blocking(), start_time__lt=end, end_time__gt=start
    )
    blocked = AvailabilityBlock.objects.filter(listing=OuterRef("pk"), start_date__lte=last, end_date__gte=first)
    return (
        qs.filter(available_from__lte=first)
        .filter(Q(available_to__isnull=True) | Q(available_to__gte=last))
        .exclude(Exists(taken))
        .exclude(Exists(blocked))
    )


def unavailable_ranges(listing, first, last):
    """[{start, end, reason}] between the days `first` and `last`, for the calendar.
    `start` and `end` are datetimes; `end` is not included."""
    out = []
    if first < listing.available_from:
        out.append({"start": day_start(first), "end": day_start(listing.available_from),
                    "reason": "not_yet_available"})
    if listing.available_to and last > listing.available_to:
        out.append({"start": day_start(listing.available_to + timedelta(days=1)),
                    "end": day_start(last + timedelta(days=1)), "reason": "no_longer_available"})
    for b in listing.blocks.filter(start_date__lte=last, end_date__gte=first):
        out.append({"start": day_start(b.start_date), "end": day_start(b.end_date + timedelta(days=1)),
                    "reason": "blocked"})
    start, end = day_start(first), day_start(last + timedelta(days=1))
    for b in listing.bookings.filter(status__in=_blocking(), start_time__lt=end, end_time__gt=start):
        out.append({"start": b.start_time, "end": b.end_time, "reason": "booked"})
    return sorted(out, key=lambda r: r["start"])
