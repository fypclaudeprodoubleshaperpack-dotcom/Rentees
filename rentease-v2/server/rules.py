"""
Business rules of the booking engine (BookingService and PaymentService in Chapter 3).

Booking life cycle (state chart, Figure 3.31):
  requested -> approved -> confirmed (paid) -> active (picked up) -> returned -> completed
  A request can also become rejected, cancelled or expired.
  A returned booking can become disputed, and the admin then completes it.

Only approved, confirmed and active bookings block the dates for other renters.
"""
import secrets
from datetime import date, datetime, timedelta
from decimal import ROUND_HALF_UP, Decimal

from fastapi import HTTPException
from sqlalchemy import func
from sqlalchemy.orm import Session

from helpers import get_setting, notify
from models import (AvailabilityBlock, Booking, EarningsEntry, Listing, Notification,
                    Payment, Review, User)

BLOCKING = ("approved", "confirmed", "active")


def round_money(value) -> Decimal:
    return Decimal(value).quantize(Decimal("0.01"), rounding=ROUND_HALF_UP)


# ---------- price ----------

def quote(db: Session, listing: Listing, start: date, end: date) -> dict:
    """Rental fee, service fee, deposit and total (FR-06.2)."""
    if end < start:
        raise HTTPException(400, "End date must be on or after the start date.")
    days = (end - start).days + 1
    rental_fee = round_money(listing.daily_rate * days)
    service_fee = round_money(rental_fee * Decimal(get_setting(db, "service_fee_rate")))
    deposit = round_money(listing.deposit)
    return {"days": days, "daily_rate": round_money(listing.daily_rate), "rental_fee": rental_fee,
            "service_fee": service_fee, "deposit": deposit,
            "total_amount": rental_fee + service_fee + deposit}


# ---------- availability ----------

def has_overlap(db: Session, listing_id, start: date, end: date, skip_booking_id=None) -> bool:
    """True if another approved, confirmed or active booking uses any of these dates."""
    query = db.query(Booking).filter(
        Booking.listing_id == listing_id,
        Booking.status.in_(BLOCKING),
        Booking.start_date <= end,
        Booking.end_date >= start,
    )
    if skip_booking_id:
        query = query.filter(Booking.booking_id != skip_booking_id)
    return query.first() is not None


def check_available(db: Session, listing: Listing, start: date, end: date):
    """Raises an error with a clear message if the item can't be rented on these dates."""
    if start < date.today():
        raise HTTPException(400, "Start date is in the past.")
    if start < listing.available_from or (listing.available_to and end > listing.available_to):
        raise HTTPException(400, "The item is not offered on these dates.")
    blocked = db.query(AvailabilityBlock).filter(
        AvailabilityBlock.listing_id == listing.listing_id,
        AvailabilityBlock.start_date <= end,
        AvailabilityBlock.end_date >= start).first()
    if blocked:
        raise HTTPException(400, "The owner has marked these dates as not available.")
    if has_overlap(db, listing.listing_id, start, end):
        raise HTTPException(409, "Someone else has already booked these dates.")


# ---------- booking actions ----------

def approve(db: Session, booking: Booking):
    """Owner approves. Dates are checked again inside the transaction (FR-06.7)."""
    # lock the listing row so two approvals for the same item run one after the other
    db.query(Listing).filter_by(listing_id=booking.listing_id).with_for_update().one()
    if booking.status != "requested":
        raise HTTPException(400, f"This booking is already {booking.status}.")
    if has_overlap(db, booking.listing_id, booking.start_date, booking.end_date):
        raise HTTPException(409, "These dates were just given to another renter.")

    hours = int(get_setting(db, "payment_expiry_hours"))
    booking.status = "approved"
    booking.payment_due_at = datetime.now() + timedelta(hours=hours)
    notify(db, booking.renter_id, "booking_approved",
           f"Your request for {booking.listing.title} was approved. Please pay within {hours} hours.")

    # other waiting requests for the same dates are declined automatically (FR-06.8)
    others = db.query(Booking).filter(
        Booking.listing_id == booking.listing_id, Booking.status == "requested",
        Booking.booking_id != booking.booking_id,
        Booking.start_date <= booking.end_date, Booking.end_date >= booking.start_date).all()
    for other in others:
        other.status = "rejected"
        other.note = "Dates were given to another renter."
        notify(db, other.renter_id, "booking_rejected",
               f"Your request for {other.listing.title} was declined because the dates were taken.")
    db.commit()


def new_receipt_no() -> str:
    return f"RE-{date.today():%Y%m%d}-{secrets.token_hex(3).upper()}"


def refund(db: Session, booking: Booking, kind: str, amount: Decimal):
    """Record a refund as a payment row (FR-07.4). Sandbox: it succeeds at once."""
    if amount <= 0:
        return
    db.add(Payment(booking_id=booking.booking_id, kind=kind, amount=round_money(amount),
                   status="succeeded", provider_ref=f"sandbox_refund_{secrets.token_hex(6)}",
                   receipt_no=new_receipt_no()))
    notify(db, booking.renter_id, "refund",
           f"Refund of PKR {round_money(amount)} ({kind.replace('_', ' ')}) for {booking.listing.title}.")


def cancel(db: Session, booking: Booking, user: User, reason: str):
    """Renter or owner cancels before pickup (FR-06.10).

    Cancellation policy (shown before booking):
      - deposit is always returned
      - 24 hours or more before the start date: full rental fee back
      - less than 24 hours before: half of the rental fee back
      - the service fee is not returned
      - if the OWNER cancels, the renter gets the full rental fee back
    """
    if booking.status not in ("requested", "approved", "confirmed"):
        raise HTTPException(400, "This booking can no longer be cancelled.")
    if booking.status == "confirmed":
        start = datetime.combine(booking.start_date, datetime.min.time())
        by_owner = user.user_id == booking.listing.owner_id
        if by_owner or start - datetime.now() >= timedelta(hours=24):
            rental_back = booking.rental_fee
        else:
            rental_back = booking.rental_fee / 2
        refund(db, booking, "rental_refund", rental_back)
        refund(db, booking, "deposit_refund", booking.deposit)
    booking.status = "cancelled"
    booking.note = reason or "Cancelled"
    other = booking.listing.owner_id if user.user_id == booking.renter_id else booking.renter_id
    notify(db, other, "booking_cancelled", f"Booking for {booking.listing.title} was cancelled.")
    db.commit()


def payment_succeeded(db: Session, payment: Payment):
    booking = db.get(Booking, payment.booking_id)
    if booking.status != "approved":
        # paid too late (booking expired or cancelled): give the money back
        payment.status = "succeeded"
        payment.receipt_no = new_receipt_no()
        refund(db, booking, "rental_refund", payment.amount)
        return
    payment.status = "succeeded"
    payment.receipt_no = new_receipt_no()
    booking.status = "confirmed"
    notify(db, booking.renter_id, "payment_succeeded",
           f"Payment of PKR {payment.amount} received. Receipt {payment.receipt_no}.")
    notify(db, booking.listing.owner_id, "booking_confirmed",
           f"{booking.renter.full_name} paid for {booking.listing.title}.")


def complete(db: Session, booking: Booking, deduction: Decimal = Decimal("0")):
    """Return the deposit (minus any damage deduction) and credit the owner (FR-07.6, FR-08.5)."""
    deduction = min(round_money(deduction), booking.deposit)    # never more than the deposit
    refund(db, booking, "deposit_refund", booking.deposit - deduction)
    db.add(EarningsEntry(owner_id=booking.listing.owner_id, booking_id=booking.booking_id,
                         amount=booking.rental_fee))
    booking.status = "completed"
    for person in (booking.renter_id, booking.listing.owner_id):
        notify(db, person, "booking_completed",
               f"Rental of {booking.listing.title} is completed. You can now leave a review.")


def update_ratings(db: Session, review: Review):
    """Recalculate the average rating of a user and of the listing (FR-09.2)."""
    user = db.get(User, review.reviewee_id)
    user.avg_rating = db.query(func.avg(Review.rating)).filter(
        Review.reviewee_id == user.user_id).scalar()
    booking = db.get(Booking, review.booking_id)
    listing = booking.listing
    if review.reviewee_id == listing.owner_id:   # renters' reviews also rate the item
        listing.avg_rating = db.query(func.avg(Review.rating)).join(
            Booking, Booking.booking_id == Review.booking_id).filter(
            Booking.listing_id == listing.listing_id,
            Review.reviewee_id == listing.owner_id).scalar()


# ---------- rules that depend on time (run every minute) ----------

def run_timed_rules(db: Session):
    now = datetime.now()

    # 1. requests the owner did not answer (FR-06.9)
    limit = now - timedelta(hours=int(get_setting(db, "request_expiry_hours")))
    for b in db.query(Booking).filter(Booking.status == "requested", Booking.created_at < limit):
        b.status = "expired"
        b.note = "The owner did not answer in time."
        notify(db, b.renter_id, "booking_expired", f"Your request for {b.listing.title} expired.")

    # 2. approved bookings that were not paid in time
    for b in db.query(Booking).filter(Booking.status == "approved", Booking.payment_due_at < now):
        b.status = "expired"
        b.note = "Payment was not made in time."
        db.query(Payment).filter_by(booking_id=b.booking_id, status="pending").update({"status": "expired"})
        notify(db, b.renter_id, "booking_expired", f"Booking for {b.listing.title} expired (not paid).")

    # 3. returned bookings with no dispute after the dispute window (FR-08.4)
    window = now - timedelta(hours=int(get_setting(db, "dispute_window_hours")))
    for b in db.query(Booking).filter(Booking.status == "returned", Booking.returned_at < window):
        complete(db, b)

    # 4. reminders one day before pickup and before return (FR-11.3)
    tomorrow = date.today() + timedelta(days=1)
    for b in db.query(Booking).filter(Booking.status == "confirmed", Booking.start_date == tomorrow):
        _remind_once(db, b.renter_id, "pickup_reminder",
                     f"Reminder: pickup of {b.listing.title} is tomorrow ({b.start_date}).")
    for b in db.query(Booking).filter(Booking.status == "active", Booking.end_date == tomorrow):
        _remind_once(db, b.renter_id, "return_reminder",
                     f"Reminder: please return {b.listing.title} tomorrow ({b.end_date}).")
    db.commit()


def _remind_once(db: Session, user_id, type_: str, message: str):
    exists = db.query(Notification).filter_by(user_id=user_id, type=type_, message=message).first()
    if not exists:
        notify(db, user_id, type_, message)
