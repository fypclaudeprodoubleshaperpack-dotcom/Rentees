"""What the API sends back: one function per kind of object.

The fields and formats are the same as the app expects: money as text
("1500.00"), times as ISO text, ids as text (categories and prohibited
items use numbers). `V` carries the request, the database session and
the user looking at the data, since what is shown depends on who asks.
"""
from sqlalchemy import exists, select

from .common import day, money, sid, ts
from .files import media_url, media_urls
from .models import (
    Booking, BookingStatus, Category, Favourite, Listing, Payment, PaymentKind, PaymentStatus,
    SystemSetting, TargetType, User,
)
from .services import bookings as svc


class V:
    """The viewer: request (for photo URLs), database and current user."""

    def __init__(self, request, db, user=None):
        self.request = request
        self.db = db
        self.user = user
        self._favs = None

    @property
    def is_admin(self):
        return bool(self.user and self.user.is_admin)

    def favourite_ids(self):
        if self._favs is None:
            self._favs = set() if self.user is None else set(
                self.db.scalars(select(Favourite.listing_id).where(Favourite.user_id == self.user.id)))
        return self._favs

    def url(self, rel):
        return media_url(self.request, rel)


def _flt(v):
    return None if v is None else float(v)


# ====================================================================== users

def user_json(u: User, v: V):
    """Your own profile."""
    return {
        "id": sid(u.id), "email": u.email, "full_name": u.full_name, "phone": u.phone, "role": u.role,
        "status": u.status, "photo": v.url(u.photo), "avg_rating": money(u.avg_rating),
        "review_count": u.review_count, "date_joined": ts(u.date_joined),
    }


def public_user(u: User, v: V):
    """What other users may see: no email, no phone."""
    return {"id": sid(u.id), "full_name": u.full_name, "photo": v.url(u.photo), "avg_rating": money(u.avg_rating),
            "review_count": u.review_count, "date_joined": ts(u.date_joined)}


def contact_user(u: User, v: V):
    """The other party of a confirmed booking also sees the phone number."""
    return {"id": sid(u.id), "full_name": u.full_name, "photo": v.url(u.photo), "avg_rating": money(u.avg_rating),
            "review_count": u.review_count, "phone": u.phone}


def admin_user_json(u: User, v: V, listing_count=0, booking_count=0):
    return {**user_json(u, v), "last_login": ts(u.last_login), "listing_count": listing_count,
            "booking_count": booking_count}


def address_json(a):
    return {"id": sid(a.id), "label": a.label, "address_text": a.address_text, "area_text": a.area_text,
            "latitude": None if a.latitude is None else str(a.latitude),
            "longitude": None if a.longitude is None else str(a.longitude), "is_default": a.is_default}


# ====================================================================== catalog

def category_json(c: Category, listing_count=None):
    out = {"id": c.id, "name": c.name, "description": c.description, "is_prohibited": c.is_prohibited,
           "is_active": c.is_active, "sort_order": c.sort_order}
    if listing_count is not None:
        out["listing_count"] = listing_count
    return out


def rule_json(r):
    return {"id": r.id, "keyword": r.keyword, "rule_type": r.rule_type, "note": r.note, "created_at": ts(r.created_at)}


def block_json(b):
    return {"id": sid(b.id), "start_date": day(b.start_date), "end_date": day(b.end_date)}


def can_see_exact(db, listing, user):
    """The exact pickup point: the owner, the admin, and the renter of a
    confirmed (or later) booking."""
    if user is None:
        return False
    if user.is_admin or listing.owner_id == user.id:
        return True
    return bool(db.scalar(select(exists().where(
        Booking.listing_id == listing.id, Booking.renter_id == user.id,
        Booking.status.in_(BookingStatus.CONTACT_SHARED)))))


def _cover(listing, v):
    return v.url(listing.images[0].image) if listing.images else None


def listing_card(item: Listing, v: V):
    """Short form for lists and search results."""
    d = getattr(item, "distance_km", None)
    return {
        "id": sid(item.id), "title": item.title, "category": item.category_id, "category_name": item.category.name,
        "condition": item.condition, "hourly_rate": money(item.hourly_rate), "daily_rate": money(item.daily_rate),
        "deposit": money(item.deposit), "area_text": item.area_text, "latitude": item.approx_latitude,
        "longitude": item.approx_longitude, "cover": _cover(item, v), "avg_rating": money(item.avg_rating),
        "review_count": item.review_count, "status": item.status, "owner": public_user(item.owner, v),
        "is_favourite": item.id in v.favourite_ids(), "distance_km": None if d is None else round(d, 1),
        "match_score": getattr(item, "match_score", None), "created_at": ts(item.created_at),
    }


def listing_detail(item: Listing, v: V):
    exact = can_see_exact(v.db, item, v.user)
    out = listing_card(item, v)
    out.update({
        "description": item.description,
        "images": [{"id": sid(i.id), "image": v.url(i.image), "sort_order": i.sort_order} for i in item.images],
        "blocks": [block_json(b) for b in item.blocks],
        "available_from": day(item.available_from), "available_to": day(item.available_to),
        "pickup_address": item.pickup_address if exact else None,
        "exact_latitude": _flt(item.latitude) if exact else None,
        "exact_longitude": _flt(item.longitude) if exact else None,
        "reject_reason": item.reject_reason,
        "is_own": bool(v.user and item.owner_id == v.user.id),
        "view_count": item.view_count, "updated_at": ts(item.updated_at),
    })
    if v.user and (v.user.is_admin or item.owner_id == v.user.id):
        out["flagged_keywords"] = item.flagged_keywords
    return out


def admin_listing(item: Listing, v: V):
    return {**listing_detail(item, v), "owner_email": item.owner.email}


# ====================================================================== bookings

def payment_json(p: Payment):
    return {"id": sid(p.id), "booking": sid(p.booking_id), "booking_reference": p.booking.reference,
            "listing_title": p.booking.listing.title, "kind": p.kind, "amount": money(p.amount), "status": p.status,
            "provider_ref": p.provider_ref, "receipt_no": p.receipt_no, "created_at": ts(p.created_at)}


def condition_json(r, v: V):
    return {"id": sid(r.id), "stage": r.stage, "notes": r.notes, "photos": media_urls(v.request, r.photo_urls),
            "created_by": sid(r.created_by_id), "created_by_name": r.created_by.full_name,
            "by_owner": r.created_by_id == r.booking.listing.owner_id, "created_at": ts(r.created_at)}


def dispute_json(d, v: V):
    return {"id": sid(d.id), "booking": sid(d.booking_id), "raised_by": sid(d.raised_by_id),
            "raised_by_name": d.raised_by.full_name, "description": d.description,
            "evidence": media_urls(v.request, d.evidence_urls), "status": d.status, "decision": d.decision,
            "deduction_amount": money(d.deduction_amount), "deposit": money(d.booking.deposit),
            "admin_note": d.admin_note, "decided_at": ts(d.decided_at), "created_at": ts(d.created_at)}


def admin_dispute(d, v: V):
    return {**dispute_json(d, v), "booking": booking_detail(d.booking, v)}


def review_json(r, v: V):
    return {"id": sid(r.id), "booking": sid(r.booking_id), "reviewer": public_user(r.reviewer, v),
            "reviewee": sid(r.reviewee_id), "reviewee_name": r.reviewee.full_name, "listing": sid(r.listing_id),
            "rating": r.rating, "comment": r.comment, "created_at": ts(r.created_at)}


def _contact(b, v):
    return b.status in BookingStatus.CONTACT_SHARED or v.is_admin


def booking_json(b: Booking, v: V):
    person = contact_user if _contact(b, v) else public_user
    role = None
    if v.user:
        if b.renter_id == v.user.id:
            role = "renter"
        elif b.listing.owner_id == v.user.id:
            role = "owner"
        elif v.is_admin:
            role = "admin"
    l = b.listing
    return {
        "id": sid(b.id), "reference": b.reference,
        "listing": {"id": sid(l.id), "title": l.title, "area_text": l.area_text, "condition": l.condition,
                    "cover": _cover(l, v)},
        "renter": person(b.renter, v), "owner": person(l.owner, v), "my_role": role,
        "start_time": ts(b.start_time), "end_time": ts(b.end_time), "total_hours": b.total_hours,
        "days": b.days, "hours": b.hours, "hourly_rate": money(b.hourly_rate), "daily_rate": money(b.daily_rate),
        "rental_fee": money(b.rental_fee), "service_fee": money(b.service_fee), "deposit": money(b.deposit),
        "total_amount": money(b.total_amount), "status": b.status, "status_label": b.status_label,
        "payment_due_at": ts(b.payment_due_at), "picked_up_at": ts(b.picked_up_at),
        "returned_at": ts(b.returned_at), "completed_at": ts(b.completed_at), "is_late": b.is_late,
        "created_at": ts(b.created_at),
    }


def booking_detail(b: Booking, v: V):
    out = booking_json(b, v)
    l = b.listing
    pending = next((p for p in b.payments
                    if p.kind == PaymentKind.CHARGE and p.status == PaymentStatus.PENDING), None)
    out.update({
        "renter_message": b.renter_message, "note": b.note,
        # hidden until the booking is confirmed (paid)
        "pickup_address": {"address": l.pickup_address, "latitude": _flt(l.latitude),
                           "longitude": _flt(l.longitude)} if _contact(b, v) else None,
        "condition_reports": [condition_json(r, v) for r in b.condition_reports],
        "payments": [payment_json(p) for p in b.payments],
        "dispute": dispute_json(b.dispute, v) if b.dispute else None,
        "reviews": [review_json(r, v) for r in b.reviews],
        "actions": svc.available_actions(v.db, b, v.user) if v.user and not v.is_admin else [],
        "dispute_deadline": ts(svc.dispute_deadline(v.db, b)),
        "checkout_session": pending.provider_ref if pending else None,
        "handed_over_at": ts(b.handed_over_at),
        "policy": svc.POLICY,
    })
    return out


def quote_json(q):
    return {
        "listing": sid(q["listing"]), "start_time": ts(q["start_time"]), "end_time": ts(q["end_time"]),
        "total_hours": q["total_hours"], "days": q["days"], "hours": q["hours"],
        "hourly_rate": money(q["hourly_rate"]), "daily_rate": money(q["daily_rate"]),
        "rental_fee": money(q["rental_fee"]), "service_fee_rate": str(q["service_fee_rate"]),
        "service_fee": money(q["service_fee"]), "deposit": money(q["deposit"]),
        "total_amount": money(q["total_amount"]), "is_available": q["is_available"],
        "is_own_listing": q["is_own_listing"], "policy": q["policy"],
    }


def cancel_preview_json(p):
    return {**p, "rental_refund": money(p["rental_refund"]), "deposit_refund": money(p["deposit_refund"]),
            "total_refund": money(p["total_refund"])}


def earnings_json(e):
    return {"id": sid(e.id), "booking": sid(e.booking_id), "booking_reference": e.booking.reference,
            "listing_title": e.booking.listing.title, "amount": money(e.amount), "note": e.note,
            "created_at": ts(e.created_at)}


def notification_json(n):
    return {"id": sid(n.id), "type": n.type, "title": n.title, "message": n.message, "booking": sid(n.booking_id),
            "is_read": n.is_read, "created_at": ts(n.created_at)}


def report_json(r):
    return {"id": sid(r.id), "target_type": r.target_type, "target_id": sid(r.target_id), "reason": r.reason,
            "status": r.status, "created_at": ts(r.created_at)}


def report_target(db, r):
    model = Listing if r.target_type == TargetType.LISTING else User
    return db.get(model, r.target_id)


def admin_report(r, v: V):
    t = report_target(v.db, r)
    if t is None:
        name = "(gone)"
    else:
        name = t.title if r.target_type == TargetType.LISTING else f"{t.full_name} <{t.email}>"
    return {"id": sid(r.id), "reporter": public_user(r.reporter, v), "target_type": r.target_type,
            "target_id": sid(r.target_id), "target_name": name, "target_status": t.status if t else None,
            "reason": r.reason, "status": r.status, "admin_note": r.admin_note, "resolved_at": ts(r.resolved_at),
            "created_at": ts(r.created_at)}


def setting_json(s: SystemSetting):
    return {"key": s.key, "value": s.value, "description": SystemSetting.DEFAULTS.get(s.key, ("", ""))[1],
            "updated_at": ts(s.updated_at)}


def audit_json(a):
    return {"id": sid(a.id), "admin": sid(a.admin_id), "admin_name": a.admin.full_name if a.admin else None,
            "action": a.action, "target_type": a.target_type, "target_id": a.target_id, "details": a.details,
            "created_at": ts(a.created_at)}

