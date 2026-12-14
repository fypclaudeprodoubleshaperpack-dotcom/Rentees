"""When a listing can be booked.

Bookings are exact times: from `start_time` up to (not including) `end_time`,
so one renter can return a drill at 14:00 and the next can take it at 14:00.
The owner's blocked dates and the listing's available_from / available_to are
whole days in the server's time zone."""
from datetime import timedelta

from sqlalchemy import exists, or_, select

from ..db import day_start, days_of
from ..models import AvailabilityBlock, Booking, BookingStatus, Listing


def is_available(db, listing, start, end, exclude_booking_id=None):
    """True if no blocked day and no approved/confirmed/active booking overlaps [start, end)."""
    first, last = days_of(start, end)
    if first < listing.available_from:
        return False
    if listing.available_to and last > listing.available_to:
        return False
    blocked = db.scalar(select(exists().where(
        AvailabilityBlock.listing_id == listing.id, AvailabilityBlock.start_date <= last,
        AvailabilityBlock.end_date >= first)))
    if blocked:
        return False
    taken = [Booking.listing_id == listing.id, Booking.status.in_(BookingStatus.BLOCKING),
             Booking.start_time < end, Booking.end_time > start]
    if exclude_booking_id:
        taken.append(Booking.id != exclude_booking_id)
    return not db.scalar(select(exists().where(*taken)))


def available_between(stmt, first, last):
    """Only listings free all day, every day from `first` to `last` (dates)."""
    start, end = day_start(first), day_start(last + timedelta(days=1))
    taken = exists().where(Booking.listing_id == Listing.id, Booking.status.in_(BookingStatus.BLOCKING),
                           Booking.start_time < end, Booking.end_time > start)
    blocked = exists().where(AvailabilityBlock.listing_id == Listing.id, AvailabilityBlock.start_date <= last,
                             AvailabilityBlock.end_date >= first)
    return stmt.where(
        Listing.available_from <= first,
        or_(Listing.available_to.is_(None), Listing.available_to >= last),
        ~taken, ~blocked,
    )


def unavailable_ranges(db, listing, first, last):
    """[{start, end, reason}] between the days `first` and `last`, for the calendar.
    `start` and `end` are datetimes; `end` is not included."""
    out = []
    if first < listing.available_from:
        out.append({"start": day_start(first), "end": day_start(listing.available_from),
                    "reason": "not_yet_available"})
    if listing.available_to and last > listing.available_to:
        out.append({"start": day_start(listing.available_to + timedelta(days=1)),
                    "end": day_start(last + timedelta(days=1)), "reason": "no_longer_available"})
    for b in db.scalars(select(AvailabilityBlock).where(
            AvailabilityBlock.listing_id == listing.id, AvailabilityBlock.start_date <= last,
            AvailabilityBlock.end_date >= first)):
        out.append({"start": day_start(b.start_date), "end": day_start(b.end_date + timedelta(days=1)),
                    "reason": "blocked"})
    start, end = day_start(first), day_start(last + timedelta(days=1))
    for b in db.scalars(select(Booking).where(
            Booking.listing_id == listing.id, Booking.status.in_(BookingStatus.BLOCKING),
            Booking.start_time < end, Booking.end_time > start)):
        out.append({"start": b.start_time, "end": b.end_time, "reason": "booked"})
    return sorted(out, key=lambda r: r["start"])
