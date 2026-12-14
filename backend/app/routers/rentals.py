"""Bookings, sandbox payments, earnings, notifications, reports and public
profiles (UC-10 to UC-20)."""
from datetime import datetime
from decimal import Decimal
from typing import Literal

from fastapi import APIRouter, Depends, Request, Response
from pydantic import BaseModel, Field, field_validator
from sqlalchemy import func, or_, select, update
from sqlalchemy.orm import joinedload, selectinload

from ..common import Body, OptText, Text, money, paginate, parse, read_body, uuid_or_404
from ..db import get_db, make_aware
from ..errors import NotFound, ValidationError
from ..models import (
    Booking, BookingStatus as S, ConditionReport, Dispute, EarningsEntry, Listing, ListingStatus, Notification,
    Payment, Report, Review, TargetType, User, UserStatus,
)
from ..security import current_user, optional_user, regular_user, throttle
from ..serializers import (
    V, booking_detail, booking_json, cancel_preview_json, earnings_json, notification_json, payment_json,
    public_user, quote_json, report_json, review_json,
)
from ..services import bookings as svc

router = APIRouter(prefix="/api")

NO_BOOKING = "No Booking matches the given query."


def booking_stmt():
    return select(Booking).options(
        joinedload(Booking.listing).joinedload(Listing.owner),
        joinedload(Booking.listing).selectinload(Listing.images),
        joinedload(Booking.renter),
    )


def detail_options(stmt):
    return stmt.options(
        selectinload(Booking.payments), selectinload(Booking.reviews).joinedload(Review.reviewer),
        selectinload(Booking.reviews).joinedload(Review.reviewee),
        selectinload(Booking.condition_reports).joinedload(ConditionReport.created_by),
        selectinload(Booking.dispute).joinedload(Dispute.raised_by),
    )


def _aware(v: datetime):
    return make_aware(v) if v.tzinfo is None else v


class QuoteIn(BaseModel):
    listing: str
    start_time: datetime = Field(description="Pickup time, e.g. 2026-12-15T10:00:00+05:00")
    end_time: datetime = Field(description="Return time")

    _a = field_validator("start_time", "end_time")(lambda cls, v: _aware(v))


class RequestIn(QuoteIn):
    message: OptText = ""


class ReasonIn(BaseModel):
    reason: OptText | None = ""


class ConditionIn(BaseModel):
    notes: OptText | None = ""


class DisputeIn(BaseModel):
    description: Text


class ReviewIn(BaseModel):
    rating: int = Field(ge=1, le=5)
    comment: OptText | None = ""


class CheckoutIn(BaseModel):
    outcome: Literal["success", "fail"]


class ReportIn(BaseModel):
    target_type: Literal["listing", "user"]
    target_id: str
    reason: OptText


# ====================================================================== bookings

def my_booking(db, user, pk):
    b = db.scalar(detail_options(booking_stmt()).where(Booking.id == uuid_or_404(pk, NO_BOOKING)))
    if b is None or not svc.is_party(b, user):
        raise NotFound(NO_BOOKING)
    return b


def detail(request, db, user, b, fresh=True):
    if fresh:
        db.expire_all()
        b = db.scalar(detail_options(booking_stmt()).where(Booking.id == b.id))
    return booking_detail(b, V(request, db, user))


@router.get("/bookings/", tags=["bookings"])
def bookings(request: Request, user=Depends(regular_user), db=Depends(get_db)):
    """Your bookings as a renter (`?role=renter`) or the requests on your
    items as an owner (`?role=owner`). `?status=requested,approved`."""
    q = request.query_params
    stmt = booking_stmt().join(Booking.listing)
    if q.get("role") == "renter":
        stmt = stmt.where(Booking.renter_id == user.id)
    elif q.get("role") == "owner":
        stmt = stmt.where(Listing.owner_id == user.id)
    else:
        stmt = stmt.where(or_(Booking.renter_id == user.id, Listing.owner_id == user.id))
    if q.get("status"):
        stmt = stmt.where(Booking.status.in_(q["status"].split(",")))
    v = V(request, db, user)
    return paginate(request, db, stmt.order_by(Booking.created_at.desc()), lambda b: booking_json(b, v))


@router.post("/bookings/quote/", tags=["bookings"])
def quote(body: Body = Depends(read_body), user=Depends(optional_user), db=Depends(get_db)):
    """Fees, availability and policy for a pickup and return time, before requesting."""
    d = parse(QuoteIn, body.data)
    listing = db.get(Listing, uuid_or_404(d.listing, "No Listing matches the given query."))
    if listing is None or listing.status != ListingStatus.ACTIVE:
        raise NotFound("No Listing matches the given query.")
    return quote_json(svc.quote(db, listing, d.start_time, d.end_time, user))


@router.post("/bookings/", status_code=201, tags=["bookings"])
def request_booking(request: Request, body: Body = Depends(read_body), user=Depends(regular_user),
                    _t=Depends(throttle("booking", "THROTTLE_BOOKING")), db=Depends(get_db)):
    """UC-10: send a booking request."""
    d = parse(RequestIn, body.data)
    listing = db.get(Listing, uuid_or_404(d.listing, "No Listing matches the given query."))
    if listing is None:
        raise NotFound("No Listing matches the given query.")
    b = svc.request_booking(db, user, listing, d.start_time, d.end_time, d.message)
    return detail(request, db, user, b)


@router.get("/bookings/{pk}/", tags=["bookings"])
def booking(pk: str, request: Request, user=Depends(regular_user), db=Depends(get_db)):
    return detail(request, db, user, my_booking(db, user, pk), fresh=False)


@router.post("/bookings/{pk}/approve/", tags=["bookings"])
def approve(pk: str, request: Request, user=Depends(regular_user), db=Depends(get_db)):
    """UC-11 (owner)."""
    return detail(request, db, user, svc.approve(db, my_booking(db, user, pk), user))


@router.post("/bookings/{pk}/reject/", tags=["bookings"])
def reject(pk: str, request: Request, body: Body = Depends(read_body), user=Depends(regular_user),
           db=Depends(get_db)):
    d = parse(ReasonIn, body.data)
    return detail(request, db, user, svc.reject(db, my_booking(db, user, pk), user, d.reason or ""))


@router.get("/bookings/{pk}/cancel-preview/", tags=["bookings"])
def cancel_preview(pk: str, user=Depends(regular_user), db=Depends(get_db)):
    """UC-12 step 2: the refund that applies if you cancel now."""
    return cancel_preview_json(svc.cancel_preview(db, my_booking(db, user, pk), user))


@router.post("/bookings/{pk}/cancel/", tags=["bookings"])
def cancel(pk: str, request: Request, body: Body = Depends(read_body), user=Depends(regular_user),
           db=Depends(get_db)):
    d = parse(ReasonIn, body.data)
    return detail(request, db, user, svc.cancel(db, my_booking(db, user, pk), user, d.reason or ""))


@router.post("/bookings/{pk}/pay/", status_code=201, tags=["bookings"])
def pay(pk: str, request: Request, user=Depends(regular_user), db=Depends(get_db)):
    """UC-13: starts a sandbox checkout. Complete it with
    POST /api/payments/sandbox/{session_id}/."""
    p = svc.start_payment(db, my_booking(db, user, pk), user)
    base = str(request.base_url).rstrip("/")
    return {"payment": payment_json(p), "checkout_session": p.provider_ref, "amount": money(p.amount),
            "checkout_url": f"{base}/api/payments/sandbox/{p.provider_ref}/"}


@router.post("/bookings/{pk}/hand-over/", tags=["bookings"])
def hand_over(pk: str, request: Request, body: Body = Depends(read_body), user=Depends(regular_user),
              db=Depends(get_db)):
    """UC-14 (owner): pickup condition notes and `photos`."""
    d = parse(ConditionIn, body.data)
    b = svc.hand_over(db, my_booking(db, user, pk), user, d.notes or "", body.photos())
    return detail(request, db, user, b)


@router.post("/bookings/{pk}/confirm-pickup/", tags=["bookings"])
def confirm_pickup(pk: str, request: Request, body: Body = Depends(read_body), user=Depends(regular_user),
                   db=Depends(get_db)):
    """UC-14 (renter): confirm the pickup, optionally with your own notes."""
    d = parse(ConditionIn, body.data)
    b = svc.confirm_pickup(db, my_booking(db, user, pk), user, d.notes or "", body.photos())
    return detail(request, db, user, b)


@router.post("/bookings/{pk}/confirm-return/", tags=["bookings"])
def confirm_return(pk: str, request: Request, body: Body = Depends(read_body), user=Depends(regular_user),
                   db=Depends(get_db)):
    """UC-15 (owner): return condition notes and `photos`."""
    d = parse(ConditionIn, body.data)
    b = svc.confirm_return(db, my_booking(db, user, pk), user, d.notes or "", body.photos())
    return detail(request, db, user, b)


@router.post("/bookings/{pk}/dispute/", tags=["bookings"])
def dispute(pk: str, request: Request, body: Body = Depends(read_body), user=Depends(regular_user),
            db=Depends(get_db)):
    """UC-18: raise a dispute with evidence `photos`."""
    d = parse(DisputeIn, body.data)
    b = my_booking(db, user, pk)
    svc.raise_dispute(db, b, user, d.description, body.photos())
    return detail(request, db, user, b)


@router.post("/bookings/{pk}/review/", tags=["bookings"])
def review(pk: str, request: Request, body: Body = Depends(read_body), user=Depends(regular_user),
           db=Depends(get_db)):
    """UC-16: rate the other party (and, as renter, the item)."""
    d = parse(ReviewIn, body.data)
    b = my_booking(db, user, pk)
    svc.write_review(db, b, user, d.rating, d.comment or "")
    return detail(request, db, user, b)


# ====================================================================== payments

def _session(db, user, session_id):
    p = db.scalar(select(Payment).join(Payment.booking).where(
        Payment.provider_ref == session_id, Booking.renter_id == user.id))
    if p is None:
        raise NotFound("No Payment matches the given query.")
    return p


@router.get("/payments/sandbox/{session_id}/", tags=["payments"])
def sandbox_session(session_id: str, user=Depends(current_user), db=Depends(get_db)):
    """The sandbox payment provider's checkout page."""
    p = _session(db, user, session_id)
    return {"session_id": session_id, "amount": money(p.amount), "status": p.status,
            "description": f"RentEase booking {p.booking.reference}: {p.booking.listing.title}",
            "test_cards": {"success": "4242 4242 4242 4242", "fail": "4000 0000 0000 0002"}}


@router.post("/payments/sandbox/{session_id}/", tags=["payments"])
def sandbox_pay(session_id: str, body: Body = Depends(read_body), user=Depends(current_user), db=Depends(get_db)):
    """POST {"outcome": "success" | "fail"} completes the test payment. The
    provider then sends a signed event to the webhook."""
    d = parse(CheckoutIn, body.data)
    _session(db, user, session_id)
    return payment_json(svc.sandbox_checkout(db, session_id, user, d.outcome))


@router.post("/payments/webhook/", tags=["payments"])
async def webhook(request: Request, db=Depends(get_db)):
    """Signed events (header X-RentEase-Signature, HMAC-SHA256 of the body).
    Safe to repeat: each event id is applied once."""
    from starlette.concurrency import run_in_threadpool

    raw = await request.body()
    result = await run_in_threadpool(svc.handle_webhook, db, raw, request.headers.get("X-RentEase-Signature", ""))
    return {"result": result}


@router.get("/payments/", tags=["payments"])
def payments(request: Request, user=Depends(regular_user), db=Depends(get_db)):
    """UC-19: your payments and refunds, with receipt numbers."""
    stmt = (select(Payment).join(Payment.booking).where(Booking.renter_id == user.id)
            .options(joinedload(Payment.booking).joinedload(Booking.listing)).order_by(Payment.created_at.desc()))
    return paginate(request, db, stmt, payment_json)


@router.get("/payments/{pk}/", tags=["payments"])
def payment(pk: str, user=Depends(regular_user), db=Depends(get_db)):
    p = db.get(Payment, uuid_or_404(pk))
    if p is None or p.booking.renter_id != user.id:
        raise NotFound("No Payment matches the given query.")
    return payment_json(p)


@router.get("/earnings/", tags=["payments"])
def earnings(user=Depends(regular_user), db=Depends(get_db)):
    """UC-19: the owner's earnings ledger."""
    entries = db.scalars(select(EarningsEntry).where(EarningsEntry.owner_id == user.id)
                         .options(joinedload(EarningsEntry.booking).joinedload(Booking.listing))
                         .order_by(EarningsEntry.created_at.desc()).limit(200))
    total = db.scalar(select(func.sum(EarningsEntry.amount)).where(EarningsEntry.owner_id == user.id))
    upcoming = db.scalar(select(func.sum(Booking.rental_fee)).join(Booking.listing).where(
        Listing.owner_id == user.id, Booking.status.in_([S.CONFIRMED, S.ACTIVE, S.RETURNED, S.DISPUTED])))
    return {"total": money(total or Decimal("0")), "upcoming": money(upcoming or Decimal("0")),
            "entries": [earnings_json(e) for e in entries]}


# ====================================================================== notifications

@router.get("/notifications/", tags=["notifications"])
def notifications(request: Request, user=Depends(current_user), db=Depends(get_db)):
    """UC-20. ?unread=true"""
    stmt = select(Notification).where(Notification.user_id == user.id)
    if request.query_params.get("unread") in ("1", "true"):
        stmt = stmt.where(Notification.is_read.is_(False))
    return paginate(request, db, stmt.order_by(Notification.created_at.desc()), notification_json)


@router.get("/notifications/unread-count/", tags=["notifications"])
def unread_count(user=Depends(current_user), db=Depends(get_db)):
    n = db.scalar(select(func.count(Notification.id)).where(Notification.user_id == user.id,
                                                            Notification.is_read.is_(False)))
    return {"count": n}


@router.post("/notifications/read-all/", status_code=204, tags=["notifications"])
def read_all(user=Depends(current_user), db=Depends(get_db)):
    db.execute(update(Notification).where(Notification.user_id == user.id, Notification.is_read.is_(False))
               .values(is_read=True))
    db.commit()
    return Response(status_code=204)


@router.post("/notifications/{pk}/read/", tags=["notifications"])
def read(pk: str, user=Depends(current_user), db=Depends(get_db)):
    n = db.get(Notification, uuid_or_404(pk))
    if n is None or n.user_id != user.id:
        raise NotFound("No Notification matches the given query.")
    n.is_read = True
    db.commit()
    return notification_json(n)


# ====================================================================== reports

@router.post("/reports/", status_code=201, tags=["reports"])
def report(body: Body = Depends(read_body), user=Depends(regular_user), db=Depends(get_db)):
    """UC-17: report a listing or a user."""
    d = parse(ReportIn, body.data)
    try:
        target_id = uuid_or_404(d.target_id)
    except NotFound:
        raise ValidationError({"target_id": "Must be a valid UUID."})
    if d.target_type == TargetType.LISTING:
        target = db.get(Listing, target_id)
        if target and target.owner_id == user.id:
            raise ValidationError("You cannot report your own listing.")
    else:
        target = db.get(User, target_id)
        if target and target.id == user.id:
            raise ValidationError("You cannot report yourself.")
    if not target:
        raise ValidationError({"target_id": "Not found."})
    if not d.reason:
        raise ValidationError({"reason": "Say what is wrong."})
    r = Report(reporter_id=user.id, target_type=d.target_type, target_id=target_id, reason=d.reason)
    db.add(r)
    db.commit()
    return report_json(r)


@router.get("/reports/", tags=["reports"])
def my_reports(request: Request, user=Depends(regular_user), db=Depends(get_db)):
    stmt = select(Report).where(Report.reporter_id == user.id).order_by(Report.created_at.desc())
    return paginate(request, db, stmt, report_json)


# ====================================================================== people

@router.get("/users/{pk}/", tags=["users"])
def profile(pk: str, request: Request, user=Depends(optional_user), db=Depends(get_db)):
    """Another user's public profile (name, photo, rating)."""
    u = db.get(User, uuid_or_404(pk, "No User matches the given query."))
    if u is None or u.status != UserStatus.ACTIVE:
        raise NotFound("No User matches the given query.")
    return public_user(u, V(request, db, user))


@router.get("/users/{pk}/reviews/", tags=["users"])
def user_reviews(pk: str, request: Request, user=Depends(optional_user), db=Depends(get_db)):
    """Reviews a user received (the last 50)."""
    u = db.get(User, uuid_or_404(pk, "No User matches the given query."))
    if u is None:
        raise NotFound("No User matches the given query.")
    rows = db.scalars(select(Review).where(Review.reviewee_id == u.id)
                      .options(joinedload(Review.reviewer), joinedload(Review.reviewee))
                      .order_by(Review.created_at.desc()).limit(50))
    v = V(request, db, user)
    return [review_json(r, v) for r in rows]
