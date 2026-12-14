"""Business rules of bookings, payments, handover, return, disputes and
reviews. Views call these functions; nothing else changes a booking's
status. Money uses Decimal and every change runs in a transaction
(NFR-07)."""
import hashlib
import hmac
import json
import math
import uuid
from datetime import timedelta
from decimal import ROUND_HALF_UP, Decimal

from django.conf import settings
from django.db import transaction
from django.db.models import Avg, Count
from django.utils import timezone
from rest_framework.exceptions import PermissionDenied, ValidationError

from catalog.availability import is_available
from catalog.models import Listing

from .models import (
    Booking, ConditionReport, Dispute, EarningsEntry, Payment, PaymentEvent, Review, SystemSetting,
    new_receipt_no, notify,
)

S = Booking.Status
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


def _money(v):
    return Decimal(v).quantize(CENTS, rounding=ROUND_HALF_UP)


def today():
    return timezone.localdate()


def when(dt):
    """'15 Dec 10:00' in the server's time zone, for messages."""
    return f"{timezone.localtime(dt):%d %b %H:%M}"


# a return up to this long after the end time is not marked late
LATE_GRACE = timedelta(minutes=15)


def is_owner(booking, user):
    return booking.listing.owner_id == user.pk


def is_party(booking, user):
    return booking.renter_id == user.pk or is_owner(booking, user)


def other_party(booking, user):
    return booking.listing.owner if booking.renter_id == user.pk else booking.renter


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


def quote(listing, start, end, renter=None):
    """Fees for renting `listing` from `start` until `end` (datetimes).
    Started hours count as whole hours. Raises ValidationError when the
    times cannot be booked."""
    if end <= start:
        raise ValidationError({"end_time": "The return time must be after the pickup time."})
    if start < timezone.now() - timedelta(minutes=10):
        raise ValidationError({"start_time": "The pickup time cannot be in the past."})
    total_hours = math.ceil((end - start).total_seconds() / 3600)
    min_hours = SystemSetting.int("min_booking_hours")
    if total_hours < min_hours:
        raise ValidationError({"end_time": f"A booking must be at least {min_hours} hour{'s' if min_hours != 1 else ''}."})
    max_days = SystemSetting.int("max_booking_days")
    if total_hours > max_days * 24:
        raise ValidationError({"end_time": f"A booking can be at most {max_days} days."})

    rate = SystemSetting.decimal("service_fee_rate")
    days, hours, rental_fee = price(listing, total_hours)
    service_fee = _money(rental_fee * rate)
    deposit = _money(listing.deposit)
    available = listing.status == Listing.Status.ACTIVE and is_available(listing, start, end)
    return {
        "listing": listing.pk,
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
        "is_own_listing": bool(renter and listing.owner_id == renter.pk),
        "policy": POLICY,
    }


# ---------------------------------------------------------------- request / respond

@transaction.atomic
def request_booking(renter, listing, start, end, message=""):
    """UC-10."""
    listing = Listing.objects.select_for_update().get(pk=listing.pk)
    if listing.owner_id == renter.pk:
        raise ValidationError({"detail": "You cannot book your own item."})
    if listing.status != Listing.Status.ACTIVE:
        raise ValidationError({"detail": "This item is not available for booking."})
    q = quote(listing, start, end, renter)
    if not q["is_available"]:
        raise ValidationError({"detail": "The item is not free at that time. Pick another time."})
    if Booking.objects.filter(
        listing=listing, renter=renter, status__in=[S.REQUESTED, S.APPROVED],
        start_time__lt=end, end_time__gt=start,
    ).exists():
        raise ValidationError({"detail": "You already have a request for this time."})

    b = Booking.objects.create(
        listing=listing, renter=renter, start_time=start, end_time=end, days=q["days"], hours=q["hours"],
        hourly_rate=q["hourly_rate"], daily_rate=q["daily_rate"], rental_fee=q["rental_fee"], service_fee=q["service_fee"],
        deposit=q["deposit"], total_amount=q["total_amount"], renter_message=message[:1000],
    )
    notify(listing.owner, "booking_requested", "New booking request",
           f"{renter.full_name} wants to rent {listing.title} from {when(start)} to {when(end)}.", b)
    return b


def _lock(booking):
    return Booking.objects.select_for_update().select_related("listing__owner", "renter").get(pk=booking.pk)


def _require(booking, *statuses):
    if booking.status not in statuses:
        raise ValidationError({"detail": f"Not possible while the booking is {booking.get_status_display().lower()}."})


@transaction.atomic
def approve(booking, owner):
    """UC-11: check availability again inside the transaction, decline
    overlapping requests and give the renter a payment deadline."""
    # lock the listing first so two approvals of the same item run one after the other
    Listing.objects.select_for_update().get(pk=booking.listing_id)
    b = _lock(booking)
    if not is_owner(b, owner):
        raise PermissionDenied("Only the owner can approve this request.")
    _require(b, S.REQUESTED)
    if not is_available(b.listing, b.start_time, b.end_time, exclude_booking_id=b.pk):
        b.status, b.note = S.REJECTED, "Dates taken"
        b.save(update_fields=["status", "note", "updated_at"])
        notify(b.renter, "booking_rejected", "Booking request declined",
               f"{b.listing.title}: that time is no longer available.", b)
        raise ValidationError({"detail": "This time is already taken, so the request was declined."})

    now = timezone.now()
    b.status = S.APPROVED
    b.approved_at = now
    b.payment_due_at = now + timedelta(hours=SystemSetting.int("payment_window_hours"))
    b.save(update_fields=["status", "approved_at", "payment_due_at", "updated_at"])

    overlapping = Booking.objects.select_for_update().filter(
        listing=b.listing, status=S.REQUESTED, start_time__lt=b.end_time, end_time__gt=b.start_time
    ).exclude(pk=b.pk)
    for other in overlapping:
        other.status, other.note = S.REJECTED, "Dates taken"
        other.save(update_fields=["status", "note", "updated_at"])
        notify(other.renter, "booking_rejected", "Booking request declined",
               f"{other.listing.title}: that time was booked by someone else.", other)

    notify(b.renter, "booking_approved", "Booking approved: please pay",
           f"{b.listing.title} is approved. Pay {b.total_amount:,.0f} PKR before "
           f"{timezone.localtime(b.payment_due_at):%d %b %H:%M} to confirm.", b)
    return b


@transaction.atomic
def reject(booking, owner, reason=""):
    b = _lock(booking)
    if not is_owner(b, owner):
        raise PermissionDenied("Only the owner can reject this request.")
    _require(b, S.REQUESTED)
    b.status, b.note = S.REJECTED, (reason or "Rejected by the owner")[:500]
    b.save(update_fields=["status", "note", "updated_at"])
    notify(b.renter, "booking_rejected", "Booking request rejected", f"{b.listing.title}: {b.note}", b)
    return b


# ---------------------------------------------------------------- cancel

def _paid(b):
    return b.payments.filter(kind=Payment.Kind.CHARGE, status=Payment.Status.SUCCEEDED).exists()


def cancel_preview(booking, user):
    """What would be refunded if `user` cancelled now (UC-12 step 2)."""
    if not is_party(booking, user):
        raise PermissionDenied()
    allowed = booking.status in (S.REQUESTED, S.APPROVED) or (
        booking.status == S.CONFIRMED and not booking.handed_over_at
    )
    paid = _paid(booking)
    rental_refund, deposit_refund = Decimal("0"), Decimal("0")
    if paid:
        deposit_refund = booking.deposit
        if is_owner(booking, user) or timezone.now() < booking.start_time:
            rental_refund = booking.rental_fee + booking.service_fee
        else:
            rental_refund = _money(booking.rental_fee * SystemSetting.decimal("late_cancel_refund_rate"))
    return {
        "allowed": allowed,
        "paid": paid,
        "rental_refund": rental_refund,
        "deposit_refund": deposit_refund,
        "total_refund": rental_refund + deposit_refund,
        "policy": POLICY["cancellation"],
    }


def _refund(b, kind, amount, note=""):
    if amount <= 0:
        return None
    # The sandbox provider refunds at once; a live provider would confirm by webhook.
    return Payment.objects.create(
        booking=b, kind=kind, amount=amount, status=Payment.Status.SUCCEEDED,
        provider_ref="re_test_" + uuid.uuid4().hex[:16], receipt_no=new_receipt_no(),
    )


@transaction.atomic
def cancel(booking, user, reason=""):
    b = _lock(booking)
    preview = cancel_preview(b, user)
    if not preview["allowed"]:
        raise ValidationError({"detail": "This booking can no longer be cancelled. "
                                         "Contact the other party or raise a dispute after the return."})
    b.status = S.CANCELLED
    b.cancelled_by = user
    b.note = (reason or "Cancelled")[:500]
    b.save(update_fields=["status", "cancelled_by", "note", "updated_at"])
    b.payments.filter(status=Payment.Status.PENDING).update(status=Payment.Status.EXPIRED)
    if preview["paid"]:
        _refund(b, Payment.Kind.RENTAL_REFUND, preview["rental_refund"])
        _refund(b, Payment.Kind.DEPOSIT_REFUND, preview["deposit_refund"])
        kept = b.rental_fee - min(preview["rental_refund"], b.rental_fee)
        if kept > 0:
            EarningsEntry.objects.create(owner=b.listing.owner, booking=b, amount=kept,
                                         note="Late cancellation by the renter")
    who = "the owner" if is_owner(b, user) else "the renter"
    msg = f"{b.listing.title} was cancelled by {who}."
    if preview["total_refund"]:
        msg += f" Refund: {preview['total_refund']:,.0f} PKR."
    notify(other_party(b, user), "booking_cancelled", "Booking cancelled", msg, b)
    if preview["total_refund"] and is_owner(b, user):
        notify(b.renter, "refund_issued", "Refund issued",
               f"{preview['total_refund']:,.0f} PKR refunded for {b.listing.title}.", b)
    return b


# ---------------------------------------------------------------- payment (sandbox)

def _sign(body: bytes) -> str:
    return hmac.new(settings.PAYMENT_WEBHOOK_SECRET.encode(), body, hashlib.sha256).hexdigest()


@transaction.atomic
def start_payment(booking, renter):
    """UC-13 step 2: a pending charge and a sandbox checkout session."""
    b = _lock(booking)
    if b.renter_id != renter.pk:
        raise PermissionDenied("Only the renter pays for a booking.")
    _require(b, S.APPROVED)
    if b.payment_due_at and timezone.now() > b.payment_due_at:
        raise ValidationError({"detail": "The payment deadline has passed."})
    b.payments.filter(kind=Payment.Kind.CHARGE, status=Payment.Status.PENDING).update(status=Payment.Status.EXPIRED)
    return Payment.objects.create(
        booking=b, kind=Payment.Kind.CHARGE, amount=b.total_amount,
        provider_ref="cs_test_" + uuid.uuid4().hex[:20],
    )


def sandbox_checkout(session_id, renter, outcome):
    """The sandbox provider's checkout page: the renter completes or fails
    the test payment, and the provider sends a signed event to the webhook."""
    payment = Payment.objects.select_related("booking").filter(provider_ref=session_id).first()
    if not payment or payment.booking.renter_id != renter.pk:
        raise ValidationError({"detail": "Checkout session not found."})
    if payment.status != Payment.Status.PENDING:
        raise ValidationError({"detail": "This checkout session is already finished."})
    event = {
        "id": "evt_" + uuid.uuid4().hex,
        "type": "payment.succeeded" if outcome == "success" else "payment.failed",
        "data": {"session_id": session_id, "amount": str(payment.amount)},
    }
    body = json.dumps(event).encode()
    handle_webhook(body, _sign(body))
    payment.refresh_from_db()
    return payment


@transaction.atomic
def handle_webhook(body: bytes, signature: str):
    """Apply a provider event once. Returns 'processed', 'duplicate' or 'ignored'."""
    if not signature or not hmac.compare_digest(_sign(body), signature):
        raise PermissionDenied("Invalid signature.")
    try:
        event = json.loads(body)
        event_id, event_type = event["id"], event["type"]
        session_id = event["data"]["session_id"]
    except (ValueError, KeyError, TypeError):
        raise ValidationError({"detail": "Malformed event."})

    record, created = PaymentEvent.objects.get_or_create(
        event_id=event_id, defaults={"event_type": event_type, "payload": event}
    )
    if not created and record.processed:
        return "duplicate"  # UC-13 5a: the same event again changes nothing

    payment = Payment.objects.select_for_update().filter(provider_ref=session_id).first()
    record.payment = payment
    if payment is None or payment.status != Payment.Status.PENDING:
        record.processed = True
        record.save(update_fields=["payment", "processed"])
        return "ignored"

    b = _lock(payment.booking)
    if event_type == "payment.succeeded":
        payment.status = Payment.Status.SUCCEEDED
        payment.receipt_no = new_receipt_no()
        payment.save(update_fields=["status", "receipt_no", "updated_at"])
        if b.status == S.APPROVED:
            b.status, b.confirmed_at = S.CONFIRMED, timezone.now()
            b.save(update_fields=["status", "confirmed_at", "updated_at"])
            notify(b.renter, "payment_succeeded", "Payment received: booking confirmed",
                   f"Receipt {payment.receipt_no}. The pickup address of {b.listing.title} is now shown in the booking.", b)
            notify(b.listing.owner, "booking_confirmed", "Booking confirmed",
                   f"{b.renter.full_name} paid for {b.listing.title} ({when(b.start_time)} to {when(b.end_time)}).", b)
        else:
            # paid too late (expired or cancelled meanwhile): give the money back
            _refund(b, Payment.Kind.RENTAL_REFUND, payment.amount - b.deposit)
            _refund(b, Payment.Kind.DEPOSIT_REFUND, b.deposit)
            notify(b.renter, "refund_issued", "Payment refunded",
                   f"The booking of {b.listing.title} was no longer open, so your payment was refunded.", b)
    elif event_type == "payment.failed":
        payment.status = Payment.Status.FAILED
        payment.save(update_fields=["status", "updated_at"])
        notify(b.renter, "payment_failed", "Payment failed",
               f"The payment for {b.listing.title} failed. You can try again before the deadline.", b)
    record.processed = True
    record.save(update_fields=["payment", "processed"])
    return "processed"


# ---------------------------------------------------------------- handover / return

def _report(b, user, stage, notes, photos):
    from config.images import save_photos

    if not (notes or "").strip():
        raise ValidationError({"notes": "Describe the condition of the item."})
    paths = save_photos(photos or [], f"condition/{b.pk.hex}")
    return ConditionReport.objects.create(booking=b, stage=stage, notes=notes.strip(), photo_urls=paths, created_by=user)


@transaction.atomic
def hand_over(booking, owner, notes, photos=()):
    """UC-14 steps 1-3: the owner records the pickup condition."""
    b = _lock(booking)
    if not is_owner(b, owner):
        raise PermissionDenied("Only the owner hands over the item.")
    _require(b, S.CONFIRMED)
    if today() < timezone.localdate(b.start_time):
        raise ValidationError({"detail": f"Handover is possible on the pickup day, {timezone.localtime(b.start_time):%d %b %Y}."})
    if b.handed_over_at:
        raise ValidationError({"detail": "The pickup report is already recorded."})
    _report(b, owner, ConditionReport.Stage.PICKUP, notes, photos)
    b.handed_over_at = timezone.now()
    b.save(update_fields=["handed_over_at", "updated_at"])
    notify(b.renter, "handover_ready", "Confirm the pickup",
           f"The owner recorded the condition of {b.listing.title}. Check it and confirm the pickup.", b)
    return b


@transaction.atomic
def confirm_pickup(booking, renter, notes="", photos=()):
    """UC-14 steps 4-5 (and 4a: the renter may add their own notes)."""
    b = _lock(booking)
    if b.renter_id != renter.pk:
        raise PermissionDenied("Only the renter confirms the pickup.")
    _require(b, S.CONFIRMED)
    if not b.handed_over_at:
        raise ValidationError({"detail": "Wait until the owner records the pickup report."})
    if (notes or "").strip() or photos:
        _report(b, renter, ConditionReport.Stage.PICKUP, notes or "Photos added by the renter", photos)
    b.status, b.picked_up_at = S.ACTIVE, timezone.now()
    b.save(update_fields=["status", "picked_up_at", "updated_at"])
    notify(b.listing.owner, "pickup_confirmed", "Pickup confirmed",
           f"{b.renter.full_name} has {b.listing.title}. Return is due {when(b.end_time)}.", b)
    return b


@transaction.atomic
def confirm_return(booking, owner, notes, photos=()):
    """UC-15: the owner confirms the return and records the condition."""
    b = _lock(booking)
    if not is_owner(b, owner):
        raise PermissionDenied("Only the owner confirms the return.")
    _require(b, S.ACTIVE)
    _report(b, owner, ConditionReport.Stage.RETURN, notes, photos)
    b.status, b.returned_at = S.RETURNED, timezone.now()
    b.is_late = b.returned_at > b.end_time + LATE_GRACE
    b.save(update_fields=["status", "returned_at", "is_late", "updated_at"])
    hours = SystemSetting.int("dispute_window_hours")
    late = " The return was late." if b.is_late else ""
    notify(b.renter, "return_confirmed", "Return confirmed",
           f"{b.listing.title} was returned.{late} The deposit is refunded after {hours} hours "
           f"unless a dispute is raised.", b)
    return b


def dispute_deadline(b):
    if not b.returned_at:
        return None
    return b.returned_at + timedelta(hours=SystemSetting.int("dispute_window_hours"))


@transaction.atomic
def raise_dispute(booking, user, description, photos=()):
    """UC-18: either party, after the return and within the dispute window."""
    from config.images import save_photos

    b = _lock(booking)
    if not is_party(b, user):
        raise PermissionDenied()
    _require(b, S.RETURNED)
    if timezone.now() > dispute_deadline(b):
        raise ValidationError({"detail": "The dispute window has closed."})
    if not (description or "").strip():
        raise ValidationError({"description": "Describe what went wrong."})
    paths = save_photos(photos or [], f"disputes/{b.pk.hex}")
    d = Dispute.objects.create(booking=b, raised_by=user, description=description.strip(), evidence_urls=paths)
    b.status = S.DISPUTED
    b.save(update_fields=["status", "updated_at"])
    notify(other_party(b, user), "dispute_opened", "Dispute raised",
           f"A dispute was raised about {b.listing.title}. The deposit is held until the admin decides.", b)
    return d


@transaction.atomic
def complete(booking, deduction=Decimal("0"), note=""):
    """Refund the deposit (minus any deduction), credit the owner and
    close the booking."""
    b = _lock(booking)
    _require(b, S.RETURNED, S.DISPUTED)
    deduction = min(_money(deduction), b.deposit)
    _refund(b, Payment.Kind.DEPOSIT_REFUND, b.deposit - deduction)
    EarningsEntry.objects.create(
        owner=b.listing.owner, booking=b, amount=b.rental_fee + deduction,
        note=note or ("Rental fee" if not deduction else f"Rental fee + {deduction:,.0f} PKR from the deposit"),
    )
    b.status, b.completed_at = S.COMPLETED, timezone.now()
    b.save(update_fields=["status", "completed_at", "updated_at"])
    refunded = b.deposit - deduction
    notify(b.renter, "booking_completed", "Booking completed",
           f"{b.listing.title}: {refunded:,.0f} PKR of your deposit was refunded. You can now write a review.", b)
    notify(b.listing.owner, "booking_completed", "Booking completed",
           f"{b.listing.title}: {b.rental_fee + deduction:,.0f} PKR added to your earnings. You can now write a review.", b)
    return b


@transaction.atomic
def resolve_dispute(dispute, admin, decision, deduction=None, note=""):
    """The admin settles the deposit: never more than the deposit."""
    from .models import audit

    d = Dispute.objects.select_for_update().select_related("booking").get(pk=dispute.pk)
    if d.status == Dispute.Status.RESOLVED:
        raise ValidationError({"detail": "This dispute is already resolved."})
    deposit = d.booking.deposit
    D = Dispute.Decision
    if decision == D.FULL_REFUND:
        deduction = Decimal("0")
    elif decision == D.FULL_DEDUCTION:
        deduction = deposit
    elif decision == D.PARTIAL_DEDUCTION:
        if deduction is None:
            raise ValidationError({"deduction_amount": "Give the amount to keep from the deposit."})
        deduction = _money(deduction)
        if deduction <= 0 or deduction >= deposit:
            raise ValidationError({"deduction_amount": f"Must be more than 0 and less than the deposit ({deposit:,.0f} PKR)."})
    else:
        raise ValidationError({"decision": "Choose full_refund, partial_deduction or full_deduction."})

    d.status, d.decision, d.deduction_amount = Dispute.Status.RESOLVED, decision, deduction
    d.admin_note, d.decided_by, d.decided_at = note, admin, timezone.now()
    d.save()
    complete(d.booking, deduction, note="Dispute decided by the admin" if deduction else "")
    for user in (d.booking.renter, d.booking.listing.owner):
        notify(user, "dispute_resolved", "Dispute resolved",
               f"{d.booking.listing.title}: {d.get_decision_display()}"
               + (f", {deduction:,.0f} PKR kept from the deposit." if deduction else "."), d.booking)
    audit(admin, "dispute_resolved", d, {"decision": decision, "deduction": str(deduction), "note": note})
    return d


# ---------------------------------------------------------------- reviews

def refresh_ratings(user=None, listing=None):
    if user is not None:
        agg = Review.objects.filter(reviewee=user).aggregate(a=Avg("rating"), n=Count("id"))
        type(user).objects.filter(pk=user.pk).update(
            avg_rating=_money(agg["a"]) if agg["a"] else None, review_count=agg["n"])
    if listing is not None:
        agg = Review.objects.filter(listing=listing).aggregate(a=Avg("rating"), n=Count("id"))
        Listing.objects.filter(pk=listing.pk).update(
            avg_rating=_money(agg["a"]) if agg["a"] else None, review_count=agg["n"])


@transaction.atomic
def write_review(booking, user, rating, comment=""):
    """UC-16: one review per party per completed booking."""
    if not is_party(booking, user):
        raise PermissionDenied()
    if booking.status != S.COMPLETED:
        raise ValidationError({"detail": "You can review once the booking is completed."})
    if Review.objects.filter(booking=booking, reviewer=user).exists():
        raise ValidationError({"detail": "You have already reviewed this booking."})
    if not 1 <= int(rating) <= 5:
        raise ValidationError({"rating": "Rating must be from 1 to 5."})
    reviewee = other_party(booking, user)
    is_renter = booking.renter_id == user.pk
    r = Review.objects.create(
        booking=booking, reviewer=user, reviewee=reviewee, rating=int(rating), comment=comment.strip(),
        listing=booking.listing if is_renter else None,
    )
    refresh_ratings(user=reviewee, listing=booking.listing if is_renter else None)
    notify(reviewee, "review_received", "New review",
           f"{user.full_name} rated you {rating}/5 for {booking.listing.title}.", booking)
    return r


# ---------------------------------------------------------------- what the user can do

def available_actions(b, user):
    """Buttons the app shows on a booking for this user."""
    acts = []
    owner, renter = is_owner(b, user), b.renter_id == user.pk
    st = b.status
    if st == S.REQUESTED:
        acts += ["approve", "reject"] if owner else []
        acts += ["cancel"] if renter else []
    elif st == S.APPROVED:
        if renter and (not b.payment_due_at or timezone.now() <= b.payment_due_at):
            acts.append("pay")
        acts.append("cancel")
    elif st == S.CONFIRMED:
        if owner and not b.handed_over_at and today() >= timezone.localdate(b.start_time):
            acts.append("hand_over")
        if renter and b.handed_over_at:
            acts.append("confirm_pickup")
        if not b.handed_over_at:
            acts.append("cancel")
    elif st == S.ACTIVE:
        if owner:
            acts.append("confirm_return")
    elif st == S.RETURNED:
        deadline = dispute_deadline(b)
        if deadline and timezone.now() <= deadline:
            acts.append("dispute")
    elif st == S.COMPLETED:
        if not Review.objects.filter(booking=b, reviewer=user).exists():
            acts.append("review")
    return acts


# ---------------------------------------------------------------- timed rules

def run_due_tasks(now=None):
    """Expire unanswered requests and unpaid approvals, complete bookings
    whose dispute window has closed, and send pickup/return reminders.
    Called by RunDueTasksMiddleware (at most once a minute) and by the
    `process_due_tasks` command (for cron)."""
    now = now or timezone.now()
    done = {"expired": 0, "completed": 0, "reminders": 0}

    timeout = timedelta(hours=SystemSetting.int("request_timeout_hours"))
    stale = Booking.objects.filter(status=S.REQUESTED, created_at__lt=now - timeout) | \
        Booking.objects.filter(status=S.REQUESTED, start_time__lt=now)
    for b in stale.select_related("listing__owner", "renter"):
        with transaction.atomic():
            b = _lock(b)
            if b.status != S.REQUESTED:
                continue
            b.status, b.note = S.EXPIRED, "The owner did not answer in time"
            b.save(update_fields=["status", "note", "updated_at"])
        notify(b.renter, "booking_expired", "Request expired", f"{b.listing.title}: the owner did not answer in time.", b)
        done["expired"] += 1

    for b in Booking.objects.filter(status=S.APPROVED, payment_due_at__lt=now).select_related("listing", "renter"):
        with transaction.atomic():
            b = _lock(b)
            if b.status != S.APPROVED:
                continue
            b.status, b.note = S.EXPIRED, "Not paid before the deadline"
            b.save(update_fields=["status", "note", "updated_at"])
            b.payments.filter(status=Payment.Status.PENDING).update(status=Payment.Status.EXPIRED)
        notify(b.renter, "booking_expired", "Booking expired", f"{b.listing.title}: it was not paid in time.", b)
        notify(b.listing.owner, "booking_expired", "Booking expired",
               f"{b.listing.title}: the renter did not pay, the dates are free again.", b)
        done["expired"] += 1

    window = timedelta(hours=SystemSetting.int("dispute_window_hours"))
    for b in Booking.objects.filter(status=S.RETURNED, returned_at__lt=now - window):
        complete(b)
        done["completed"] += 1

    for b in Booking.objects.filter(status=S.CONFIRMED, pickup_reminder_sent=False,
                                    start_time__lte=now + timedelta(days=1)).select_related("listing__owner", "renter"):
        for u in (b.renter, b.listing.owner):
            notify(u, "pickup_reminder", "Pickup reminder", f"Pickup of {b.listing.title} is at {when(b.start_time)}.", b)
        Booking.objects.filter(pk=b.pk).update(pickup_reminder_sent=True)
        done["reminders"] += 1

    for b in Booking.objects.filter(status=S.ACTIVE, return_reminder_sent=False,
                                    end_time__lte=now + timedelta(days=1)).select_related("listing__owner", "renter"):
        due = "was due" if b.end_time < now else "is due"
        for u in (b.renter, b.listing.owner):
            notify(u, "return_reminder", "Return reminder", f"Return of {b.listing.title} {due} at {when(b.end_time)}.", b)
        Booking.objects.filter(pk=b.pk).update(return_reminder_sent=True)
        done["reminders"] += 1
    return done
