"""/api/admin/: everything the admin does (UC-21 to UC-25). Every action
is written to the audit log."""
from datetime import timedelta
from decimal import Decimal, InvalidOperation
from typing import Literal

from fastapi import APIRouter, Depends, Request, Response
from pydantic import BaseModel
from sqlalchemy import exists, func, or_, select
from sqlalchemy.orm import joinedload

from ..common import Body, Money, OptText, Text, paginate, parse, read_body, uuid_or_404, int_or_404, money
from ..db import get_db, now
from ..errors import NotFound, ValidationError
from ..models import (
    AuditLog, Booking, BookingStatus as S, Category, Dispute, DisputeStatus, EarningsEntry, Listing,
    ListingStatus as A, Payment, PaymentKind, PaymentStatus, ProhibitedItem, Report, ReportStatus, Role,
    SystemSetting, TargetType, User, UserStatus,
)
from ..security import admin_user, revoke_all_tokens
from ..serializers import (
    V, admin_dispute, admin_listing, admin_report, admin_user_json, audit_json, booking_detail, booking_json,
    category_json, payment_json, rule_json, setting_json,
)
from ..services import bookings as svc
from ..services.notify import audit, notify
from .catalog import NO_LISTING, detail_stmt
from .rentals import booking_stmt, detail_options

router = APIRouter(prefix="/api/admin", tags=["admin"], dependencies=[Depends(admin_user)])


def _like(q):
    return "%" + q.replace("\\", "\\\\").replace("%", "\\%").replace("_", "\\_") + "%"


def searched(stmt, request, *columns):
    """DRF-style ?search=: every word must match one of the columns."""
    for word in (request.query_params.get("search") or "").split():
        p = _like(word)
        stmt = stmt.where(or_(*[c.ilike(p, escape="\\") for c in columns]))
    return stmt


class ReasonIn(BaseModel):
    reason: OptText | None = ""


# ====================================================================== users

def _counts():
    listings = (select(func.count(Listing.id)).where(Listing.owner_id == User.id).correlate(User).scalar_subquery())
    bookings = (select(func.count(Booking.id)).where(Booking.renter_id == User.id).correlate(User).scalar_subquery())
    return listings, bookings


def _user_row(db, request, user_id):
    lc, bc = _counts()
    u, n_l, n_b = db.execute(select(User, lc, bc).where(User.id == user_id)).one()
    return admin_user_json(u, V(request, db), n_l, n_b)


@router.get("/users/")
def users(request: Request, db=Depends(get_db)):
    """UC-22: users. ?status=active&role=user&search=..."""
    q = request.query_params
    lc, bc = _counts()
    stmt = select(User, lc, bc)
    if q.get("status"):
        stmt = stmt.where(User.status == q["status"])
    if q.get("role"):
        stmt = stmt.where(User.role == q["role"])
    stmt = searched(stmt, request, User.email, User.full_name, User.phone).order_by(User.date_joined.desc())
    v = V(request, db)
    count = db.scalar(select(func.count()).select_from(stmt.order_by(None).subquery()))
    rows = [(u, n_l, n_b) for u, n_l, n_b in db.execute(stmt)]
    page = paginate(request, db, rows, lambda r: admin_user_json(r[0], v, r[1], r[2]))
    page["count"] = count
    return page


@router.get("/users/{pk}/")
def user_detail(pk: str, request: Request, db=Depends(get_db)):
    u = db.get(User, uuid_or_404(pk, "No User matches the given query."))
    if u is None:
        raise NotFound("No User matches the given query.")
    return _user_row(db, request, u.id)


def _set_status(pk, request, body, admin, db, new_status, action_name, message):
    u = db.get(User, uuid_or_404(pk, "No User matches the given query."))
    if u is None:
        raise NotFound("No User matches the given query.")
    if u.id == admin.id:
        raise ValidationError({"detail": "You cannot change your own account here."})
    if u.status == UserStatus.DELETED:
        raise ValidationError({"detail": "This account was deleted."})
    reason = parse(ReasonIn, body.data).reason or ""
    u.status = new_status
    if new_status == UserStatus.SUSPENDED:
        revoke_all_tokens(db, u)
    notify(db, u, action_name, message, reason or message)
    audit(db, admin, action_name, u, {"reason": reason})
    db.commit()
    return _user_row(db, request, u.id)


@router.post("/users/{pk}/suspend/")
def suspend(pk: str, request: Request, body: Body = Depends(read_body), admin=Depends(admin_user),
            db=Depends(get_db)):
    return _set_status(pk, request, body, admin, db, UserStatus.SUSPENDED, "user_suspended",
                       "Your account was suspended")


@router.post("/users/{pk}/reactivate/")
def reactivate(pk: str, request: Request, body: Body = Depends(read_body), admin=Depends(admin_user),
               db=Depends(get_db)):
    return _set_status(pk, request, body, admin, db, UserStatus.ACTIVE, "user_reactivated",
                       "Your account was reactivated")


# ====================================================================== listings

@router.get("/listings/")
def listings(request: Request, admin=Depends(admin_user), db=Depends(get_db)):
    """UC-21: moderate listings. ?status=pending_review&search=..."""
    st = request.query_params.get("status")
    stmt = detail_stmt().join(Listing.owner)
    stmt = stmt.where(Listing.status == st) if st else stmt.where(Listing.status != A.DELETED)
    stmt = searched(stmt, request, Listing.title, Listing.description, User.email, User.full_name)
    v = V(request, db, admin)
    return paginate(request, db, stmt.order_by(Listing.updated_at.desc()), lambda i: admin_listing(i, v))


def _listing(db, pk):
    item = db.scalar(detail_stmt().where(Listing.id == uuid_or_404(pk, NO_LISTING)))
    if item is None:
        raise NotFound(NO_LISTING)
    return item


@router.get("/listings/{pk}/")
def listing(pk: str, request: Request, admin=Depends(admin_user), db=Depends(get_db)):
    return admin_listing(_listing(db, pk), V(request, db, admin))


def _done(request, db, admin, item, action_name, title, message, details=None):
    notify(db, item.owner, action_name, title, message)
    audit(db, admin, action_name, item, details)
    item.updated_at = now()
    db.commit()
    return admin_listing(item, V(request, db, admin))


@router.post("/listings/{pk}/approve/")
def approve_listing(pk: str, request: Request, admin=Depends(admin_user), db=Depends(get_db)):
    item = _listing(db, pk)
    if item.status != A.PENDING_REVIEW:
        raise ValidationError({"detail": "Only listings pending review can be approved."})
    item.status, item.reject_reason = A.ACTIVE, ""
    return _done(request, db, admin, item, "listing_approved", "Listing approved", f"{item.title} is now live.")


@router.post("/listings/{pk}/reject/")
def reject_listing(pk: str, request: Request, body: Body = Depends(read_body), admin=Depends(admin_user),
                   db=Depends(get_db)):
    item = _listing(db, pk)
    reason = parse(ReasonIn, body.data).reason or ""
    if not reason:
        raise ValidationError({"reason": "Give a reason so the owner can fix it."})
    if item.status != A.PENDING_REVIEW:
        raise ValidationError({"detail": "Only listings pending review can be rejected."})
    item.status, item.reject_reason = A.REJECTED, reason
    return _done(request, db, admin, item, "listing_rejected", "Listing rejected", f"{item.title}: {reason}",
                 {"reason": reason})


def _has_blocking(db, item):
    return db.scalar(select(exists().where(Booking.listing_id == item.id, Booking.status.in_(S.BLOCKING))))


@router.post("/listings/{pk}/remove/")
def remove_listing(pk: str, request: Request, body: Body = Depends(read_body), admin=Depends(admin_user),
                   db=Depends(get_db)):
    """Take a listing down (e.g. after a report)."""
    item = _listing(db, pk)
    reason = parse(ReasonIn, body.data).reason or "Removed by the admin"
    if _has_blocking(db, item):
        raise ValidationError({"detail": "Cancel or finish its approved and active bookings first."})
    item.status, item.reject_reason = A.DELETED, reason
    return _done(request, db, admin, item, "listing_removed", "Listing removed",
                 f"{item.title} was removed: {reason}", {"reason": reason})


# ====================================================================== categories / rules

class CategoryIn(BaseModel):
    name: Text
    description: OptText = ""
    is_prohibited: bool = False
    is_active: bool = True
    sort_order: int = 0


def _category_count(db, c):
    return db.scalar(select(func.count(Listing.id)).where(Listing.category_id == c.id, Listing.status != A.DELETED))


def _category(db, pk):
    c = db.get(Category, int_or_404(pk, "No Category matches the given query."))
    if c is None:
        raise NotFound("No Category matches the given query.")
    return c


def _unique_name(db, name, pk=None):
    stmt = select(exists().where(func.lower(Category.name) == name.lower(), Category.id != (pk or -1)))
    if db.scalar(stmt):
        raise ValidationError({"name": "category with this name already exists."})


@router.get("/categories/")
def categories(db=Depends(get_db)):
    """UC-24: categories."""
    return [category_json(c, _category_count(db, c))
            for c in db.scalars(select(Category).order_by(Category.sort_order, Category.name))]


@router.post("/categories/", status_code=201)
def add_category(body: Body = Depends(read_body), admin=Depends(admin_user), db=Depends(get_db)):
    d = parse(CategoryIn, body.data)
    _unique_name(db, d.name)
    c = Category(**d.model_dump())
    db.add(c)
    db.flush()
    audit(db, admin, "category_created", c, {"name": c.name})
    db.commit()
    return category_json(c, 0)


@router.get("/categories/{pk}/")
def get_category(pk: str, db=Depends(get_db)):
    c = _category(db, pk)
    return category_json(c, _category_count(db, c))


def _edit_category(pk, body, admin, db, partial):
    c = _category(db, pk)
    current = {"name": c.name, "description": c.description, "is_prohibited": c.is_prohibited,
               "is_active": c.is_active, "sort_order": c.sort_order}
    d = parse(CategoryIn, {**current, **body.data} if partial else body.data)
    _unique_name(db, d.name, c.id)
    for k, val in d.model_dump().items():
        setattr(c, k, val)
    audit(db, admin, "category_updated", c, {k: v for k, v in body.data.items()})
    db.commit()
    return category_json(c, _category_count(db, c))


@router.put("/categories/{pk}/")
def put_category(pk: str, body: Body = Depends(read_body), admin=Depends(admin_user), db=Depends(get_db)):
    return _edit_category(pk, body, admin, db, partial=False)


@router.patch("/categories/{pk}/")
def patch_category(pk: str, body: Body = Depends(read_body), admin=Depends(admin_user), db=Depends(get_db)):
    return _edit_category(pk, body, admin, db, partial=True)


@router.delete("/categories/{pk}/", status_code=204)
def delete_category(pk: str, admin=Depends(admin_user), db=Depends(get_db)):
    c = _category(db, pk)
    if db.scalar(select(exists().where(Listing.category_id == c.id))):
        raise ValidationError({"detail": "This category has listings. Make it inactive instead."})
    audit(db, admin, "category_deleted", c, {"name": c.name})
    db.delete(c)
    db.commit()
    return Response(status_code=204)


class RuleIn(BaseModel):
    keyword: Text
    rule_type: Literal["prohibited", "restricted"] = "prohibited"
    note: OptText = ""


def _rule(db, pk):
    r = db.get(ProhibitedItem, int_or_404(pk, "No ProhibitedItem matches the given query."))
    if r is None:
        raise NotFound("No ProhibitedItem matches the given query.")
    return r


def _check_rule(db, d, pk=None):
    d.keyword = d.keyword.lower()
    if db.scalar(select(exists().where(ProhibitedItem.keyword == d.keyword, ProhibitedItem.id != (pk or -1)))):
        raise ValidationError({"keyword": "prohibited item with this keyword already exists."})


@router.get("/prohibited-items/")
def rules(db=Depends(get_db)):
    """UC-24: prohibited and restricted items."""
    return [rule_json(r) for r in db.scalars(select(ProhibitedItem)
                                             .order_by(ProhibitedItem.rule_type, ProhibitedItem.keyword))]


@router.post("/prohibited-items/", status_code=201)
def add_rule(body: Body = Depends(read_body), admin=Depends(admin_user), db=Depends(get_db)):
    d = parse(RuleIn, body.data)
    _check_rule(db, d)
    r = ProhibitedItem(**d.model_dump(), created_by_id=admin.id)
    db.add(r)
    db.flush()
    audit(db, admin, "rule_created", r, {"keyword": r.keyword})
    db.commit()
    return rule_json(r)


@router.get("/prohibited-items/{pk}/")
def get_rule(pk: str, db=Depends(get_db)):
    return rule_json(_rule(db, pk))


def _edit_rule(pk, body, admin, db, partial):
    r = _rule(db, pk)
    current = {"keyword": r.keyword, "rule_type": r.rule_type, "note": r.note}
    d = parse(RuleIn, {**current, **body.data} if partial else body.data)
    _check_rule(db, d, r.id)
    for k, val in d.model_dump().items():
        setattr(r, k, val)
    audit(db, admin, "rule_updated", r, {k: v for k, v in body.data.items()})
    db.commit()
    return rule_json(r)


@router.put("/prohibited-items/{pk}/")
def put_rule(pk: str, body: Body = Depends(read_body), admin=Depends(admin_user), db=Depends(get_db)):
    return _edit_rule(pk, body, admin, db, partial=False)


@router.patch("/prohibited-items/{pk}/")
def patch_rule(pk: str, body: Body = Depends(read_body), admin=Depends(admin_user), db=Depends(get_db)):
    return _edit_rule(pk, body, admin, db, partial=True)


@router.delete("/prohibited-items/{pk}/", status_code=204)
def delete_rule(pk: str, admin=Depends(admin_user), db=Depends(get_db)):
    r = _rule(db, pk)
    audit(db, admin, "rule_deleted", r, {"keyword": r.keyword})
    db.delete(r)
    db.commit()
    return Response(status_code=204)


# ====================================================================== bookings / payments

@router.get("/bookings/")
def bookings(request: Request, admin=Depends(admin_user), db=Depends(get_db)):
    """UC-25: all bookings. ?status=...&search=..."""
    from sqlalchemy.orm import aliased

    owner = aliased(User)
    stmt = booking_stmt().join(Booking.listing).join(Booking.renter).join(owner, Listing.owner_id == owner.id)
    st = request.query_params.get("status")
    if st:
        stmt = stmt.where(Booking.status.in_(st.split(",")))
    stmt = searched(stmt, request, Listing.title, User.email, owner.email)
    v = V(request, db, admin)
    return paginate(request, db, stmt.order_by(Booking.created_at.desc()), lambda b: booking_json(b, v))


@router.get("/bookings/{pk}/")
def booking(pk: str, request: Request, admin=Depends(admin_user), db=Depends(get_db)):
    b = db.scalar(detail_options(booking_stmt()).where(Booking.id == uuid_or_404(pk)))
    if b is None:
        raise NotFound("No Booking matches the given query.")
    return booking_detail(b, V(request, db, admin))


@router.get("/payments/")
def payments(request: Request, db=Depends(get_db)):
    """UC-25: payment records. ?kind=charge&status=succeeded&search=..."""
    stmt = (select(Payment).join(Payment.booking).join(Booking.listing).join(Booking.renter)
            .options(joinedload(Payment.booking).joinedload(Booking.listing)))
    for f in ("kind", "status"):
        val = request.query_params.get(f)
        if val:
            stmt = stmt.where(getattr(Payment, f) == val)
    stmt = searched(stmt, request, Payment.receipt_no, Payment.provider_ref, Listing.title, User.email)
    return paginate(request, db, stmt.order_by(Payment.created_at.desc()), payment_json)


@router.get("/payments/{pk}/")
def payment(pk: str, db=Depends(get_db)):
    p = db.get(Payment, uuid_or_404(pk))
    if p is None:
        raise NotFound("No Payment matches the given query.")
    return payment_json(p)


# ====================================================================== reports

class ResolveReportIn(BaseModel):
    status: Literal["action_taken", "dismissed"]
    action: Literal["none", "remove_listing", "suspend_user"] = "none"
    note: OptText | None = ""


def _report(db, pk):
    r = db.get(Report, uuid_or_404(pk))
    if r is None:
        raise NotFound("No Report matches the given query.")
    return r


@router.get("/reports/")
def reports(request: Request, admin=Depends(admin_user), db=Depends(get_db)):
    """UC-23: reports. ?status=open"""
    stmt = select(Report).options(joinedload(Report.reporter))
    if request.query_params.get("status"):
        stmt = stmt.where(Report.status == request.query_params["status"])
    v = V(request, db, admin)
    return paginate(request, db, stmt.order_by(Report.created_at.desc()), lambda r: admin_report(r, v))


@router.get("/reports/{pk}/")
def get_report(pk: str, request: Request, admin=Depends(admin_user), db=Depends(get_db)):
    return admin_report(_report(db, pk), V(request, db, admin))


@router.post("/reports/{pk}/resolve/")
def resolve_report(pk: str, request: Request, body: Body = Depends(read_body), admin=Depends(admin_user),
                   db=Depends(get_db)):
    r = _report(db, pk)
    if r.status != ReportStatus.OPEN:
        raise ValidationError({"detail": "This report is already closed."})
    d = parse(ResolveReportIn, body.data)
    note = d.note or ""
    act = d.action if d.status == ReportStatus.ACTION_TAKEN else "none"
    if act == "remove_listing":
        if r.target_type != TargetType.LISTING:
            raise ValidationError({"action": "This report is about a user."})
        item = db.get(Listing, r.target_id)
        if item is None:
            raise NotFound(NO_LISTING)
        if _has_blocking(db, item):
            raise ValidationError({"detail": "The listing has approved or active bookings. Resolve those first."})
        item.status, item.reject_reason = A.DELETED, note or "Removed after a report"
        notify(db, item.owner, "listing_removed", "Listing removed", f"{item.title} was removed after a report.")
        audit(db, admin, "listing_removed", item, {"report": str(r.id)})
    elif act == "suspend_user":
        uid = r.target_id
        if r.target_type == TargetType.LISTING:
            item = db.get(Listing, r.target_id)
            if item is None:
                raise NotFound(NO_LISTING)
            uid = item.owner_id
        u = db.get(User, uid)
        if u is None:
            raise NotFound("No User matches the given query.")
        if u.is_admin:
            raise ValidationError({"detail": "Admins cannot be suspended here."})
        u.status = UserStatus.SUSPENDED
        revoke_all_tokens(db, u)
        audit(db, admin, "user_suspended", u, {"report": str(r.id)})
    r.status, r.admin_note = d.status, note
    r.resolved_by_id, r.resolved_at = admin.id, now()
    audit(db, admin, f"report_{d.status}", r, {"action": act, "note": note})
    notify(db, r.reporter, "report_closed", "Your report was reviewed",
           "Thank you. The admin " + ("took action." if d.status == ReportStatus.ACTION_TAKEN else "dismissed it."))
    db.commit()
    return admin_report(r, V(request, db, admin))


# ====================================================================== disputes

class ResolveDisputeIn(BaseModel):
    decision: Literal["full_refund", "partial_deduction", "full_deduction"]
    deduction_amount: Money | None = None
    note: OptText | None = ""


def _dispute(db, pk):
    d = db.get(Dispute, uuid_or_404(pk))
    if d is None:
        raise NotFound("No Dispute matches the given query.")
    return d


@router.get("/disputes/")
def disputes(request: Request, admin=Depends(admin_user), db=Depends(get_db)):
    """Disputes. ?status=open"""
    stmt = select(Dispute).options(joinedload(Dispute.raised_by))
    if request.query_params.get("status"):
        stmt = stmt.where(Dispute.status == request.query_params["status"])
    v = V(request, db, admin)
    return paginate(request, db, stmt.order_by(Dispute.created_at.desc()), lambda d: admin_dispute(d, v))


@router.get("/disputes/{pk}/")
def get_dispute(pk: str, request: Request, admin=Depends(admin_user), db=Depends(get_db)):
    return admin_dispute(_dispute(db, pk), V(request, db, admin))


@router.post("/disputes/{pk}/review/")
def review_dispute(pk: str, request: Request, admin=Depends(admin_user), db=Depends(get_db)):
    """Mark as under review."""
    d = _dispute(db, pk)
    if d.status != DisputeStatus.OPEN:
        raise ValidationError({"detail": "Only open disputes can be put under review."})
    d.status = DisputeStatus.UNDER_REVIEW
    audit(db, admin, "dispute_under_review", d)
    db.commit()
    return admin_dispute(d, V(request, db, admin))


@router.post("/disputes/{pk}/resolve/")
def resolve_dispute(pk: str, request: Request, body: Body = Depends(read_body), admin=Depends(admin_user),
                    db=Depends(get_db)):
    """Settle the deposit: full_refund, partial_deduction (with
    deduction_amount) or full_deduction."""
    data = parse(ResolveDisputeIn, body.data)
    d = svc.resolve_dispute(db, _dispute(db, pk), admin, data.decision, data.deduction_amount, data.note or "")
    db.expire_all()
    return admin_dispute(_dispute(db, str(d.id)), V(request, db, admin))


# ====================================================================== stats / settings / audit

@router.get("/stats/")
def stats(db=Depends(get_db)):
    """UC-25: platform statistics."""
    def by_status(model, choices, *where):
        counts = dict(db.execute(select(model.status, func.count()).where(*where).group_by(model.status)).all())
        return {k: counts.get(k, 0) for k in choices.values()}

    def total(stmt):
        return money(db.scalar(stmt) or Decimal("0"))

    week = now() - timedelta(days=7)
    paid = [S.CONFIRMED, S.ACTIVE, S.RETURNED, S.DISPUTED, S.COMPLETED]
    top = db.execute(select(Category.name, func.count(Listing.id).label("n")).join(Listing.category)
                     .where(Listing.status == A.ACTIVE).group_by(Category.name)
                     .order_by(func.count(Listing.id).desc()).limit(5)).all()
    return {
        "users": by_status(User, UserStatus, User.role == Role.USER),
        "listings": by_status(Listing, A),
        "bookings": by_status(Booking, S),
        "open_reports": db.scalar(select(func.count(Report.id)).where(Report.status == ReportStatus.OPEN)),
        "open_disputes": db.scalar(select(func.count(Dispute.id)).where(Dispute.status != DisputeStatus.RESOLVED)),
        "new_users_7d": db.scalar(select(func.count(User.id)).where(User.date_joined >= week)),
        "new_bookings_7d": db.scalar(select(func.count(Booking.id)).where(Booking.created_at >= week)),
        "payments_total": total(select(func.sum(Payment.amount)).where(
            Payment.kind == PaymentKind.CHARGE, Payment.status == PaymentStatus.SUCCEEDED)),
        "refunds_total": total(select(func.sum(Payment.amount)).where(
            Payment.kind != PaymentKind.CHARGE, Payment.status == PaymentStatus.SUCCEEDED)),
        "service_fees_total": total(select(func.sum(Booking.service_fee)).where(Booking.status.in_(paid))),
        "owner_earnings_total": total(select(func.sum(EarningsEntry.amount))),
        "top_categories": [{"category__name": name, "n": n} for name, n in top],
    }


def _all_settings(db):
    for key, (value, _) in SystemSetting.DEFAULTS.items():
        if db.get(SystemSetting, key) is None:
            db.add(SystemSetting(key=key, value=value))
    db.commit()
    return [setting_json(s) for s in db.scalars(select(SystemSetting).order_by(SystemSetting.key))]


@router.get("/settings/")
def get_settings(db=Depends(get_db)):
    """System settings used by the business rules."""
    return _all_settings(db)


@router.patch("/settings/")
def patch_settings(body: Body = Depends(read_body), admin=Depends(admin_user), db=Depends(get_db)):
    """PATCH {"service_fee_rate": "0.12", ...}"""
    _all_settings(db)
    errors = {}
    for key, value in body.data.items():
        if key not in SystemSetting.DEFAULTS:
            errors[key] = "Unknown setting."
            continue
        try:
            num = Decimal(str(value))
        except (InvalidOperation, ValueError):
            errors[key] = "Must be a number."
            continue
        if not num.is_finite() or num < 0 or (key.endswith("_rate") and num > 1):
            errors[key] = "Rates are from 0 to 1; other values must not be negative."
    if errors:
        raise ValidationError(errors)
    for key, value in body.data.items():
        row = db.get(SystemSetting, key)
        old = row.value
        row.value, row.updated_by_id = str(value), admin.id
        audit(db, admin, "setting_changed", row, {"old": old, "new": str(value)})
    db.commit()
    return _all_settings(db)


@router.get("/audit-logs/")
def audit_logs(request: Request, db=Depends(get_db)):
    """Every admin action. ?target_type=listing&search=..."""
    stmt = select(AuditLog).options(joinedload(AuditLog.admin))
    t = request.query_params.get("target_type")
    if t:
        stmt = stmt.where(AuditLog.target_type == t)
    stmt = searched(stmt, request, AuditLog.action, AuditLog.target_id)
    return paginate(request, db, stmt.order_by(AuditLog.created_at.desc()), audit_json)


@router.get("/audit-logs/{pk}/")
def audit_log(pk: str, db=Depends(get_db)):
    a = db.get(AuditLog, uuid_or_404(pk))
    if a is None:
        raise NotFound("No AuditLog matches the given query.")
    return audit_json(a)
