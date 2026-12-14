"""Business rules of bookings, payments, handover, return, disputes and
reviews. Routes call these functions; nothing else changes a booking's
status. Money uses Decimal, and each function commits once at the end, so
a failure changes nothing (NFR-07)."""
import hashlib
import hmac
import json
import math
import uuid
from datetime import timedelta
from decimal import ROUND_HALF_UP, Decimal

from sqlalchemy import exists, func, or_, select, update

from ..config import settings
from ..db import localdate, localtime, now as _now
from ..errors import PermissionDenied, ValidationError
from ..files import save_photos
from ..models import (
    Booking, BookingStatus as S, ConditionReport, Decision, Dispute, DisputeStatus, EarningsEntry, Listing,
    ListingStatus, Payment, PaymentEvent, PaymentKind, PaymentStatus, Review, Stage, new_receipt_no,
)
from .availability import is_available
from .notify import audit, notify, setting_decimal, setting_int

CENTS = Decimal("0.01")

POLICY = {
    "cancellation": (
        "Either party can cancel before the item is handed over. Cancelled before the start date: "
        "everything paid is refunded. If the renter cancels on or after the start date, the deposit "
        "and part of the rental fee are refunded and the service fee is kept. If the owner cancels, "
        "everything is refunded. Once the item is handed over the booking cannot be cancelled."
    ),
    "damage": (
        "The owner records the item's condition with notes and photos at pickup and at return. If the "
        "item comes back damaged, late or incomplete, either party can raise a dispute with proof "
        "within the dispute window. The admin decides, and can keep part or all of the deposit, never more."
    ),
    "deposit": (
        "The refundable deposit is paid with the rental. If no dispute is raised within the dispute "
        "window after the return, the full deposit is refunded automatically. While a dispute is open "
        "the deposit is held."
    ),
}

# a return up to this long after the end time is not marked late
LATE_GRACE = timedelta(minutes=15)


def _money(v):
    return Decimal(v).quantize(CENTS, rounding=ROUND_HALF_UP)


def pkr(v):
    return f"{v:,.0f}"


def when(dt):
    """'15 Dec 10:00' in the server's time zone, for messages."""
    return f"{localtime(dt):%d %b %H:%M}"


def is_owner(b, user):
    return b.listing.owner_id == user.id


def is_party(b, user):
    return b.renter_id == user.id or is_owner(b, user)


def other_party(b, user):
    return b.listing.owner if b.renter_id == user.id else b.renter


# ---------------------------------------------------------------- quote

def price(listing, total_hours):
    """Cheapest mix of whole days and hours for `total_hours`.
    Each full 24 hours costs the daily rate; the hours left over cost the
    hourly rate, but never more than one more day.
    Returns (days, hours, rental_fee). Example: 30 h at 100/h and 500/day
    = 1 day + 6 h = 500 + 600 -> capped at 2 days = 1000."""
    days, hours = divmod(total_hours, 24)
    if hours and hours * listing.hourly_rate >= listing.daily_rate:
        days, hours = days + 1, 0
    return days, hours, _money(days * listing.daily_rate + hours * listing.hourly_rate)


def quote(db, listing, start, end, renter=None):
    """Fees for renting `listing` from `start` until `end` (datetimes).
    Started hours count as whole hours. Raises ValidationError when the
    times cannot be booked."""
    if end <= start:
        raise ValidationError({"end_time": "The return time must be after the pickup time."})
    if start < _now() - timedelta(minutes=10):
        raise ValidationError({"start_time": "The pickup time cannot be in the past."})
    total_hours = math.ceil((end - start).total_seconds() / 3600)
    min_hours = setting_int(db, "min_booking_hours")
    if total_hours < min_hours:
        raise ValidationError({"end_time": f"A booking must be at least {min_hours} hour{'s' if min_hours != 1 else ''}."})
    max_days = setting_int(db, "max_booking_days")
    if total_hours > max_days * 24:
        raise ValidationError({"end_time": f"A booking can be at most {max_days} days."})

    rate = setting_decimal(db, "service_fee_rate")
    days, hours, rental_fee = price(listing, total_hours)
    service_fee = _money(rental_fee * rate)
    deposit = _money(listing.deposit)
    available = listing.status == ListingStatus.ACTIVE and is_available(db, listing, start, end)
    return {
        "listing": listing.id,
        "start_time": start,
        "end_time": end,
        "total_hours": total_hours,
        "days": days,
        "hours": hours,
        "hourly_rate": _money(listing.hourly_rate),
        "daily_rate": _money(listing.daily_rate),
        "rental_fee": rental_fee,
        "service_fee_rate": rate,
        "service_fee": service_fee,
        "deposit": deposit,
        "total_amount": rental_fee + service_fee + deposit,
        "is_available": available,
        "is_own_listing": bool(renter and listing.owner_id == renter.id),
        "policy": POLICY,
    }


# ---------------------------------------------------------------- locking

def _lock_listing(db, listing_id):
    """Lock the listing row (PostgreSQL) so two requests for the same item
    run one after the other."""
    return db.get(Listing, listing_id, with_for_update=True, populate_existing=True)


def _lock(db, booking):
    return db.get(Booking, booking.id, with_for_update=True, populate_existing=True)


def _require(b, *statuses):
    if b.status not in statuses:
        raise ValidationError({"detail": f"Not possible while the booking is {S.label(b.status).lower()}."})


# ---------------------------------------------------------------- request / respond

def request_booking(db, renter, listing, start, end, message=""):
    """UC-10."""
    listing = _lock_listing(db, listing.id)
    if listing.owner_id == renter.id:
        raise ValidationError({"detail": "You cannot book your own item."})
    if listing.status != ListingStatus.ACTIVE:
        raise ValidationError({"detail": "This item is not available for booking."})
    q = quote(db, listing, start, end, renter)
    if not q["is_available"]:
        raise ValidationError({"detail": "The item is not free at that time. Pick another time."})
    if db.scalar(select(exists().where(
            Booking.listing_id == listing.id, Booking.renter_id == renter.id,
            Booking.status.in_([S.REQUESTED, S.APPROVED]), Booking.start_time < end, Booking.end_time > start))):
        raise ValidationError({"detail": "You already have a request for this time."})

    b = Booking(
        listing=listing, renter=renter, start_time=start, end_time=end, days=q["days"], hours=q["hours"],
        hourly_rate=q["hourly_rate"], daily_rate=q["daily_rate"], rental_fee=q["rental_fee"],
        service_fee=q["service_fee"], deposit=q["deposit"], total_amount=q["total_amount"],
        renter_message=(message or "")[:1000],
    )
    db.add(b)
    db.flush()
    notify(db, listing.owner, "booking_requested", "New booking request",
           f"{renter.full_name} wants to rent {listing.title} from {when(start)} to {when(end)}.", b)
    db.commit()
    return b


def approve(db, booking, owner):
    """UC-11: check availability again while the listing is locked, decline
    overlapping requests and give the renter a payment deadline."""
    _lock_listing(db, booking.listing_id)
    b = _lock(db, booking)
    if not is_owner(b, owner):
        raise PermissionDenied("Only the owner can approve this request.")
    _require(b, S.REQUESTED)
    if not is_available(db, b.listing, b.start_time, b.end_time, exclude_booking_id=b.id):
        b.status, b.note = S.REJECTED, "Dates taken"
        notify(db, b.renter, "booking_rejected", "Booking request declined",
               f"{b.listing.title}: that time is no longer available.", b)
        db.commit()
        raise ValidationError({"detail": "This time is already taken, so the request was declined."})

    t = _now()
    b.status = S.APPROVED
    b.approved_at = t
    b.payment_due_at = t + timedelta(hours=setting_int(db, "payment_window_hours"))

    overlapping = list(db.scalars(select(Booking).where(
        Booking.listing_id == b.listing_id, Booking.status == S.REQUESTED, Booking.id != b.id,
        Booking.start_time < b.end_time, Booking.end_time > b.start_time).with_for_update()))
    for other in overlapping:
        other.status, other.note = S.REJECTED, "Dates taken"
        notify(db, other.renter, "booking_rejected", "Booking request declined",
               f"{other.listing.title}: that time was booked by someone else.", other)

    notify(db, b.renter, "booking_approved", "Booking approved: please pay",
           f"{b.listing.title} is approved. Pay {pkr(b.total_amount)} PKR before "
           f"{localtime(b.payment_due_at):%d %b %H:%M} to confirm.", b)
    db.commit()
    return b


def reject(db, booking, owner, reason=""):
    b = _lock(db, booking)
    if not is_owner(b, owner):
        raise PermissionDenied("Only the owner can reject this request.")
    _require(b, S.REQUESTED)
    b.status, b.note = S.REJECTED, (reason or "Rejected by the owner")[:500]
    notify(db, b.renter, "booking_rejected", "Booking request rejected", f"{b.listing.title}: {b.note}", b)
    db.commit()
    return b


# ---------------------------------------------------------------- cancel

def _paid(db, b):
    return bool(db.scalar(select(exists().where(
        Payment.booking_id == b.id, Payment.kind == PaymentKind.CHARGE, Payment.status == PaymentStatus.SUCCEEDED))))


def cancel_preview(db, b, user):
    """What would be refunded if `user` cancelled now (UC-12 step 2)."""
    if not is_party(b, user):
        raise PermissionDenied()
    allowed = b.status in (S.REQUESTED, S.APPROVED) or (b.status == S.CONFIRMED and not b.handed_over_at)
    paid = _paid(db, b)
    rental_refund, deposit_refund = Decimal("0"), Decimal("0")
    if paid:
        deposit_refund = b.deposit
        if is_owner(b, user) or _now() < b.start_time:
            rental_refund = b.rental_fee + b.service_fee
        else:
            rental_refund = _money(b.rental_fee * setting_decimal(db, "late_cancel_refund_rate"))
    return {
        "allowed": allowed,
        "paid": paid,
        "rental_refund": rental_refund,
        "deposit_refund": deposit_refund,
        "total_refund": rental_refund + deposit_refund,
        "policy": POLICY["cancellation"],
    }


def _refund(db, b, kind, amount):
    if amount <= 0:
        return None
    # The sandbox provider refunds at once; a live provider would confirm by webhook.
    p = Payment(booking=b, kind=kind, amount=amount, status=PaymentStatus.SUCCEEDED,
                provider_ref="re_test_" + uuid.uuid4().hex[:16], receipt_no=new_receipt_no())
    db.add(p)
    return p


def _expire_pending(db, b, kind=None):
    where = [Payment.booking_id == b.id, Payment.status == PaymentStatus.PENDING]
    if kind:
        where.append(Payment.kind == kind)
    db.execute(update(Payment).where(*where).values(status=PaymentStatus.EXPIRED, updated_at=_now())
               .execution_options(synchronize_session="fetch"))


def cancel(db, booking, user, reason=""):
    b = _lock(db, booking)
    preview = cancel_preview(db, b, user)
    if not preview["allowed"]:
        raise ValidationError({"detail": "This booking can no longer be cancelled. "
                                         "Contact the other party or raise a dispute after the return."})
    b.status = S.CANCELLED
    b.cancelled_by_id = user.id
    b.note = (reason or "Cancelled")[:500]
    _expire_pending(db, b)
    if preview["paid"]:
        _refund(db, b, PaymentKind.RENTAL_REFUND, preview["rental_refund"])
        _refund(db, b, PaymentKind.DEPOSIT_REFUND, preview["deposit_refund"])
        kept = b.rental_fee - min(preview["rental_refund"], b.rental_fee)
        if kept > 0:
            db.add(EarningsEntry(owner_id=b.listing.owner_id, booking=b, amount=kept,
                                 note="Late cancellation by the renter"))
    who = "the owner" if is_owner(b, user) else "the renter"
    msg = f"{b.listing.title} was cancelled by {who}."
    if preview["total_refund"]:
        msg += f" Refund: {pkr(preview['total_refund'])} PKR."
    notify(db, other_party(b, user), "booking_cancelled", "Booking cancelled", msg, b)
    if preview["total_refund"] and is_owner(b, user):
        notify(db, b.renter, "refund_issued", "Refund issued",
               f"{pkr(preview['total_refund'])} PKR refunded for {b.listing.title}.", b)
    db.commit()
    return b


# ---------------------------------------------------------------- payment (sandbox)

def sign(body: bytes) -> str:
    return hmac.new(settings.PAYMENT_WEBHOOK_SECRET.encode(), body, hashlib.sha256).hexdigest()


def start_payment(db, booking, renter):
    """UC-13 step 2: a pending charge and a sandbox checkout session."""
    b = _lock(db, booking)
    if b.renter_id != renter.id:
        raise PermissionDenied("Only the renter pays for a booking.")
    _require(b, S.APPROVED)
    if b.payment_due_at and _now() > b.payment_due_at:
        raise ValidationError({"detail": "The payment deadline has passed."})
    _expire_pending(db, b, PaymentKind.CHARGE)
    p = Payment(booking=b, kind=PaymentKind.CHARGE, amount=b.total_amount,
                provider_ref="cs_test_" + uuid.uuid4().hex[:20])
    db.add(p)
    db.commit()
    return p


def sandbox_checkout(db, session_id, renter, outcome):
    """The sandbox provider's checkout page: the renter completes or fails
    the test payment, and the provider sends a signed event to the webhook."""
    payment = db.scalar(select(Payment).where(Payment.provider_ref == session_id))
    if not payment or payment.booking.renter_id != renter.id:
        raise ValidationError({"detail": "Checkout session not found."})
    if payment.status != PaymentStatus.PENDING:
        raise ValidationError({"detail": "This checkout session is already finished."})
    event = {
        "id": "evt_" + uuid.uuid4().hex,
        "type": "payment.succeeded" if outcome == "success" else "payment.failed",
        "data": {"session_id": session_id, "amount": str(payment.amount)},
    }
    body = json.dumps(event).encode()
    handle_webhook(db, body, sign(body))
    db.refresh(payment)
    return payment


def handle_webhook(db, body: bytes, signature: str):
    """Apply a provider event once. Returns 'processed', 'duplicate' or 'ignored'."""
    if not signature or not hmac.compare_digest(sign(body), signature):
        raise PermissionDenied("Invalid signature.")
    try:
        event = json.loads(body)
        event_id, event_type = event["id"], event["type"]
        session_id = event["data"]["session_id"]
    except (ValueError, KeyError, TypeError):
        raise ValidationError({"detail": "Malformed event."})

    record = db.get(PaymentEvent, event_id, with_for_update=True)
    if record is None:
        record = PaymentEvent(event_id=event_id, event_type=event_type, payload=event)
        db.add(record)
    elif record.processed:
        return "duplicate"  # UC-13 5a: the same event again changes nothing

    payment = db.scalar(select(Payment).where(Payment.provider_ref == session_id).with_for_update())
    record.payment_id = payment.id if payment else None
    if payment is None or payment.status != PaymentStatus.PENDING:
        record.processed = True
        db.commit()
        return "ignored"

    b = _lock(db, payment.booking)
    if event_type == "payment.succeeded":
        payment.status = PaymentStatus.SUCCEEDED
        payment.receipt_no = new_receipt_no()
        if b.status == S.APPROVED:
            b.status, b.confirmed_at = S.CONFIRMED, _now()
            notify(db, b.renter, "payment_succeeded", "Payment received: booking confirmed",
                   f"Receipt {payment.receipt_no}. The pickup address of {b.listing.title} is now shown in the booking.", b)
            notify(db, b.listing.owner, "booking_confirmed", "Booking confirmed",
                   f"{b.renter.full_name} paid for {b.listing.title} ({when(b.start_time)} to {when(b.end_time)}).", b)
        else:
            # paid too late (expired or cancelled meanwhile): give the money back
            _refund(db, b, PaymentKind.RENTAL_REFUND, payment.amount - b.deposit)
            _refund(db, b, PaymentKind.DEPOSIT_REFUND, b.deposit)
            notify(db, b.renter, "refund_issued", "Payment refunded",
                   f"The booking of {b.listing.title} was no longer open, so your payment was refunded.", b)
    elif event_type == "payment.failed":
        payment.status = PaymentStatus.FAILED
        notify(db, b.renter, "payment_failed", "Payment failed",
               f"The payment for {b.listing.title} failed. You can try again before the deadline.", b)
    record.processed = True
    db.commit()
    return "processed"


# ---------------------------------------------------------------- handover / return

def _report(db, b, user, stage, notes, photos):
    if not (notes or "").strip():
        raise ValidationError({"notes": "Describe the condition of the item."})
    paths = save_photos(list(photos or []), f"condition/{b.id.hex}")
    r = ConditionReport(booking=b, stage=stage, notes=notes.strip(), photo_urls=paths, created_by_id=user.id)
    db.add(r)
    return r


def hand_over(db, booking, owner, notes, photos=()):
    """UC-14 steps 1-3: the owner records the pickup condition."""
    b = _lock(db, booking)
    if not is_owner(b, owner):
        raise PermissionDenied("Only the owner hands over the item.")
    _require(b, S.CONFIRMED)
    if localdate() < localdate(b.start_time):
        raise ValidationError({"detail": f"Handover is possible on the pickup day, {localtime(b.start_time):%d %b %Y}."})
    if b.handed_over_at:
        raise ValidationError({"detail": "The pickup report is already recorded."})
    _report(db, b, owner, Stage.PICKUP, notes, photos)
    b.handed_over_at = _now()
    notify(db, b.renter, "handover_ready", "Confirm the pickup",
           f"The owner recorded the condition of {b.listing.title}. Check it and confirm the pickup.", b)
    db.commit()
    return b


def confirm_pickup(db, booking, renter, notes="", photos=()):
    """UC-14 steps 4-5 (and 4a: the renter may add their own notes)."""
    b = _lock(db, booking)
    if b.renter_id != renter.id:
        raise PermissionDenied("Only the renter confirms the pickup.")
    _require(b, S.CONFIRMED)
    if not b.handed_over_at:
        raise ValidationError({"detail": "Wait until the owner records the pickup report."})
    if (notes or "").strip() or photos:
        _report(db, b, renter, Stage.PICKUP, notes or "Photos added by the renter", photos)
    b.status, b.picked_up_at = S.ACTIVE, _now()
    notify(db, b.listing.owner, "pickup_confirmed", "Pickup confirmed",
           f"{b.renter.full_name} has {b.listing.title}. Return is due {when(b.end_time)}.", b)
    db.commit()
    return b


def confirm_return(db, booking, owner, notes, photos=()):
    """UC-15: the owner confirms the return and records the condition."""
    b = _lock(db, booking)
    if not is_owner(b, owner):
        raise PermissionDenied("Only the owner confirms the return.")
    _require(b, S.ACTIVE)
    _report(db, b, owner, Stage.RETURN, notes, photos)
    b.status, b.returned_at = S.RETURNED, _now()
    b.is_late = b.returned_at > b.end_time + LATE_GRACE
    hours = setting_int(db, "dispute_window_hours")
    late = " The return was late." if b.is_late else ""
    notify(db, b.renter, "return_confirmed", "Return confirmed",
           f"{b.listing.title} was returned.{late} The deposit is refunded after {hours} hours "
           f"unless a dispute is raised.", b)
    db.commit()
    return b


def dispute_deadline(db, b):
    if not b.returned_at:
        return None
    return b.returned_at + timedelta(hours=setting_int(db, "dispute_window_hours"))


def raise_dispute(db, booking, user, description, photos=()):
    """UC-18: either party, after the return and within the dispute window."""
    b = _lock(db, booking)
    if not is_party(b, user):
        raise PermissionDenied()
    _require(b, S.RETURNED)
    if _now() > dispute_deadline(db, b):
        raise ValidationError({"detail": "The dispute window has closed."})
    if not (description or "").strip():
        raise ValidationError({"description": "Describe what went wrong."})
    paths = save_photos(list(photos or []), f"disputes/{b.id.hex}")
    d = Dispute(booking=b, raised_by_id=user.id, description=description.strip(), evidence_urls=paths)
    db.add(d)
    b.status = S.DISPUTED
    notify(db, other_party(b, user), "dispute_opened", "Dispute raised",
           f"A dispute was raised about {b.listing.title}. The deposit is held until the admin decides.", b)
    db.commit()
    return d


def _complete(db, b, deduction=Decimal("0"), note=""):
    """Refund the deposit (minus any deduction), credit the owner and
    close the booking. Does not commit."""
    _require(b, S.RETURNED, S.DISPUTED)
    deduction = min(_money(deduction), b.deposit)
    _refund(db, b, PaymentKind.DEPOSIT_REFUND, b.deposit - deduction)
    db.add(EarningsEntry(
        owner_id=b.listing.owner_id, booking=b, amount=b.rental_fee + deduction,
        note=note or ("Rental fee" if not deduction else f"Rental fee + {pkr(deduction)} PKR from the deposit"),
    ))
    b.status, b.completed_at = S.COMPLETED, _now()
    refunded = b.deposit - deduction
    notify(db, b.renter, "booking_completed", "Booking completed",
           f"{b.listing.title}: {pkr(refunded)} PKR of your deposit was refunded. You can now write a review.", b)
    notify(db, b.listing.owner, "booking_completed", "Booking completed",
           f"{b.listing.title}: {pkr(b.rental_fee + deduction)} PKR added to your earnings. You can now write a review.", b)
    return b


def complete(db, booking, deduction=Decimal("0"), note=""):
    b = _complete(db, _lock(db, booking), deduction, note)
    db.commit()
    return b


def resolve_dispute(db, dispute, admin, decision, deduction=None, note=""):
    """The admin settles the deposit: never more than the deposit."""
    d = db.get(Dispute, dispute.id, with_for_update=True, populate_existing=True)
    if d.status == DisputeStatus.RESOLVED:
        raise ValidationError({"detail": "This dispute is already resolved."})
    deposit = d.booking.deposit
    if decision == Decision.FULL_REFUND:
        deduction = Decimal("0")
    elif decision == Decision.FULL_DEDUCTION:
        deduction = deposit
    elif decision == Decision.PARTIAL_DEDUCTION:
        if deduction is None:
            raise ValidationError({"deduction_amount": "Give the amount to keep from the deposit."})
        deduction = _money(deduction)
        if deduction <= 0 or deduction >= deposit:
            raise ValidationError({"deduction_amount": f"Must be more than 0 and less than the deposit ({pkr(deposit)} PKR)."})
    else:
        raise ValidationError({"decision": "Choose full_refund, partial_deduction or full_deduction."})

    d.status, d.decision, d.deduction_amount = DisputeStatus.RESOLVED, decision, deduction
    d.admin_note, d.decided_by_id, d.decided_at = note or "", admin.id, _now()
    b = _lock(db, d.booking)
    _complete(db, b, deduction, note="Dispute decided by the admin" if deduction else "")
    for user in (b.renter, b.listing.owner):
        notify(db, user, "dispute_resolved", "Dispute resolved",
               f"{b.listing.title}: {Decision.label(decision)}"
               + (f", {pkr(deduction)} PKR kept from the deposit." if deduction else "."), b)
    audit(db, admin, "dispute_resolved", d, {"decision": decision, "deduction": str(deduction), "note": note or ""})
    db.commit()
    return d


# ---------------------------------------------------------------- reviews

def refresh_ratings(db, user=None, listing=None):
    db.flush()
    if user is not None:
        avg, n = db.execute(select(func.avg(Review.rating), func.count(Review.id))
                            .where(Review.reviewee_id == user.id)).one()
        user.avg_rating, user.review_count = (_money(avg) if avg else None), n
    if listing is not None:
        avg, n = db.execute(select(func.avg(Review.rating), func.count(Review.id))
                            .where(Review.listing_id == listing.id)).one()
        listing.avg_rating, listing.review_count = (_money(avg) if avg else None), n


def has_reviewed(db, b, user):
    return bool(db.scalar(select(exists().where(Review.booking_id == b.id, Review.reviewer_id == user.id))))


def write_review(db, b, user, rating, comment=""):
    """UC-16: one review per party per completed booking."""
    if not is_party(b, user):
        raise PermissionDenied()
    if b.status != S.COMPLETED:
        raise ValidationError({"detail": "You can review once the booking is completed."})
    if has_reviewed(db, b, user):
        raise ValidationError({"detail": "You have already reviewed this booking."})
    if not 1 <= int(rating) <= 5:
        raise ValidationError({"rating": "Rating must be from 1 to 5."})
    reviewee = other_party(b, user)
    is_renter = b.renter_id == user.id
    r = Review(booking=b, reviewer_id=user.id, reviewee_id=reviewee.id, rating=int(rating),
               comment=(comment or "").strip(), listing_id=b.listing_id if is_renter else None)
    db.add(r)
    refresh_ratings(db, user=reviewee, listing=b.listing if is_renter else None)
    notify(db, reviewee, "review_received", "New review",
           f"{user.full_name} rated you {rating}/5 for {b.listing.title}.", b)
    db.commit()
    return r


# ---------------------------------------------------------------- what the user can do

def available_actions(db, b, user):
    """Buttons the app shows on a booking for this user."""
    acts = []
    owner, renter = is_owner(b, user), b.renter_id == user.id
    st = b.status
    if st == S.REQUESTED:
        acts += ["approve", "reject"] if owner else []
        acts += ["cancel"] if renter else []
    elif st == S.APPROVED:
        if renter and (not b.payment_due_at or _now() <= b.payment_due_at):
            acts.append("pay")
        acts.append("cancel")
    elif st == S.CONFIRMED:
        if owner and not b.handed_over_at and localdate() >= localdate(b.start_time):
            acts.append("hand_over")
        if renter and b.handed_over_at:
            acts.append("confirm_pickup")
        if not b.handed_over_at:
            acts.append("cancel")
    elif st == S.ACTIVE:
        if owner:
            acts.append("confirm_return")
    elif st == S.RETURNED:
        deadline = dispute_deadline(db, b)
        if deadline and _now() <= deadline:
            acts.append("dispute")
    elif st == S.COMPLETED:
        if not has_reviewed(db, b, user):
            acts.append("review")
    return acts


# ---------------------------------------------------------------- timed rules

def run_due_tasks(db, now=None):
    """Expire unanswered requests and unpaid approvals, complete bookings
    whose dispute window has closed, and send pickup/return reminders.
    Called by the API at most once a minute and by
    `manage.py process_due_tasks` (for cron)."""
    t = now or _now()
    done = {"expired": 0, "completed": 0, "reminders": 0}

    timeout = timedelta(hours=setting_int(db, "request_timeout_hours"))
    stale = list(db.scalars(select(Booking).where(
        Booking.status == S.REQUESTED, or_(Booking.created_at < t - timeout, Booking.start_time < t))))
    for b in stale:
        b = _lock(db, b)
        if b.status != S.REQUESTED:
            continue
        b.status, b.note = S.EXPIRED, "The owner did not answer in time"
        notify(db, b.renter, "booking_expired", "Request expired",
               f"{b.listing.title}: the owner did not answer in time.", b)
        db.commit()
        done["expired"] += 1

    for b in list(db.scalars(select(Booking).where(Booking.status == S.APPROVED, Booking.payment_due_at < t))):
        b = _lock(db, b)
        if b.status != S.APPROVED:
            continue
        b.status, b.note = S.EXPIRED, "Not paid before the deadline"
        _expire_pending(db, b)
        notify(db, b.renter, "booking_expired", "Booking expired", f"{b.listing.title}: it was not paid in time.", b)
        notify(db, b.listing.owner, "booking_expired", "Booking expired",
               f"{b.listing.title}: the renter did not pay, the dates are free again.", b)
        db.commit()
        done["expired"] += 1

    window = timedelta(hours=setting_int(db, "dispute_window_hours"))
    for b in list(db.scalars(select(Booking).where(Booking.status == S.RETURNED, Booking.returned_at < t - window))):
        complete(db, b)
        done["completed"] += 1

    for b in list(db.scalars(select(Booking).where(
            Booking.status == S.CONFIRMED, Booking.pickup_reminder_sent.is_(False),
            Booking.start_time <= t + timedelta(days=1)))):
        for u in (b.renter, b.listing.owner):
            notify(db, u, "pickup_reminder", "Pickup reminder", f"Pickup of {b.listing.title} is at {when(b.start_time)}.", b)
        b.pickup_reminder_sent = True
        db.commit()
        done["reminders"] += 1

    for b in list(db.scalars(select(Booking).where(
            Booking.status == S.ACTIVE, Booking.return_reminder_sent.is_(False),
            Booking.end_time <= t + timedelta(days=1)))):
        due = "was due" if b.end_time < t else "is due"
        for u in (b.renter, b.listing.owner):
            notify(db, u, "return_reminder", "Return reminder", f"Return of {b.listing.title} {due} at {when(b.end_time)}.", b)
        b.return_reminder_sent = True
        db.commit()
        done["reminders"] += 1
    return done
