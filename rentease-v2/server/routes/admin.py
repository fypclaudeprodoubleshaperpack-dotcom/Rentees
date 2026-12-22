"""
Admin dashboard (web pages). Open http://127.0.0.1:8000/admin in a browser.

Each page is a normal HTML file in the templates folder. Buttons send a small
form back to one of the routes below. Every action is written to the audit log.
"""
from decimal import Decimal

from fastapi import APIRouter, Depends, Form, HTTPException, Request
from fastapi.responses import RedirectResponse
from fastapi.templating import Jinja2Templates
from sqlalchemy import func
from sqlalchemy.orm import Session

import rules
from database import get_db
from helpers import DEFAULT_SETTINGS, audit, get_or_404, get_setting, notify
from models import (AuditLog, Booking, Category, Dispute, Listing, Payment, ProhibitedItem,
                    Report, SystemSetting, User)
from security import admin_from_cookie, check_password, make_access_token

router = APIRouter(prefix="/admin", include_in_schema=False)
templates = Jinja2Templates(directory="templates")


def need_admin(request: Request, db: Session = Depends(get_db)) -> User:
    admin = admin_from_cookie(request, db)
    if admin is None:
        raise HTTPException(303, headers={"Location": "/admin/login"})
    return admin


def page(request: Request, name: str, **data):
    return templates.TemplateResponse(request, name, data)


def back(url: str):
    return RedirectResponse(url, status_code=303)


# ---------- login ----------

@router.get("/login")
def login_page(request: Request):
    return page(request, "login.html", error=None)


@router.post("/login")
def login(request: Request, email: str = Form(...), password: str = Form(...), db: Session = Depends(get_db)):
    user = db.query(User).filter_by(email=email.lower()).first()
    if user is None or user.role != "admin" or not check_password(password, user.password_hash):
        return page(request, "login.html", error="Wrong email or password, or not an admin.")
    response = back("/admin")
    response.set_cookie("admin_token", make_access_token(user, minutes=8 * 60), httponly=True)
    return response


@router.get("/logout")
def logout():
    response = back("/admin/login")
    response.delete_cookie("admin_token")
    return response


# ---------- dashboard (FR-14.4) ----------

@router.get("")
def dashboard(request: Request, admin: User = Depends(need_admin), db: Session = Depends(get_db)):
    by_status = dict(db.query(Booking.status, func.count()).group_by(Booking.status).all())
    stats = {
        "users": db.query(User).filter(User.status != "deleted").count(),
        "active_listings": db.query(Listing).filter_by(status="active").count(),
        "pending_listings": db.query(Listing).filter_by(status="pending_review").count(),
        "open_disputes": db.query(Dispute).filter(Dispute.status != "resolved").count(),
        "open_reports": db.query(Report).filter_by(status="open").count(),
    }
    return page(request, "dashboard.html", admin=admin, stats=stats, by_status=by_status)


# ---------- listings (FR-14.1, FR-14.2) ----------

@router.get("/listings")
def listings(request: Request, status: str = "pending_review", admin: User = Depends(need_admin),
             db: Session = Depends(get_db)):
    rows = db.query(Listing).filter_by(status=status).order_by(Listing.created_at.desc()).all()
    return page(request, "listings.html", admin=admin, listings=rows, status=status)


@router.post("/listings/{listing_id}/approve")
def approve_listing(listing_id: str, admin: User = Depends(need_admin), db: Session = Depends(get_db)):
    listing = get_or_404(db, Listing, listing_id)
    listing.status, listing.reject_reason = "active", None
    notify(db, listing.owner_id, "listing_approved", f"Your listing '{listing.title}' is now live.")
    audit(db, admin, "listing_approved", "listing", listing.listing_id)
    db.commit()
    return back("/admin/listings")


@router.post("/listings/{listing_id}/reject")
def reject_listing(listing_id: str, reason: str = Form(...), admin: User = Depends(need_admin),
                   db: Session = Depends(get_db)):
    listing = get_or_404(db, Listing, listing_id)
    listing.status, listing.reject_reason = "rejected", reason
    notify(db, listing.owner_id, "listing_rejected", f"Your listing '{listing.title}' was rejected: {reason}")
    audit(db, admin, "listing_rejected", "listing", listing.listing_id, {"reason": reason})
    db.commit()
    return back("/admin/listings")


@router.post("/listings/{listing_id}/remove")
def remove_listing(listing_id: str, admin: User = Depends(need_admin), db: Session = Depends(get_db)):
    listing = get_or_404(db, Listing, listing_id)
    listing.status = "deleted"
    notify(db, listing.owner_id, "listing_removed", f"Your listing '{listing.title}' was removed by the admin.")
    audit(db, admin, "listing_removed", "listing", listing.listing_id)
    db.commit()
    return back("/admin/listings?status=active")


# ---------- users ----------

@router.get("/users")
def users(request: Request, admin: User = Depends(need_admin), db: Session = Depends(get_db)):
    rows = db.query(User).filter(User.status != "deleted").order_by(User.created_at.desc()).all()
    return page(request, "users.html", admin=admin, users=rows)


@router.post("/users/{user_id}/{action}")
def change_user(user_id: str, action: str, admin: User = Depends(need_admin), db: Session = Depends(get_db)):
    user = get_or_404(db, User, user_id)
    if user.role == "admin":
        raise HTTPException(400, "Admins can't be suspended here.")
    user.status = "suspended" if action == "suspend" else "active"
    audit(db, admin, f"user_{user.status}", "user", user.user_id)
    db.commit()
    return back("/admin/users")


# ---------- bookings and payments (FR-14.3) ----------

@router.get("/bookings")
def bookings(request: Request, admin: User = Depends(need_admin), db: Session = Depends(get_db)):
    rows = db.query(Booking).order_by(Booking.created_at.desc()).limit(200).all()
    return page(request, "bookings.html", admin=admin, bookings=rows)


@router.get("/payments")
def payments(request: Request, admin: User = Depends(need_admin), db: Session = Depends(get_db)):
    rows = db.query(Payment).order_by(Payment.created_at.desc()).limit(200).all()
    titles = {b.booking_id: b.listing.title for b in db.query(Booking)}
    return page(request, "payments.html", admin=admin, payments=rows, titles=titles)


# ---------- reports and disputes (FR-10.4, FR-10.5) ----------

@router.get("/reports")
def reports(request: Request, admin: User = Depends(need_admin), db: Session = Depends(get_db)):
    rows = db.query(Report).order_by(Report.created_at.desc()).all()
    names = {u.user_id: u.full_name for u in db.query(User)}
    titles = {l.listing_id: l.title for l in db.query(Listing)}
    return page(request, "reports.html", admin=admin, reports=rows, names=names, titles=titles)


@router.post("/reports/{report_id}")
def close_report(report_id: str, result: str = Form(...), admin: User = Depends(need_admin),
                 db: Session = Depends(get_db)):
    report = get_or_404(db, Report, report_id)
    report.status, report.resolved_by = result, admin.user_id
    audit(db, admin, f"report_{result}", "report", report.report_id)
    db.commit()
    return back("/admin/reports")


@router.get("/disputes")
def disputes(request: Request, admin: User = Depends(need_admin), db: Session = Depends(get_db)):
    rows = db.query(Dispute).order_by(Dispute.created_at.desc()).all()
    data = [(d, db.get(Booking, d.booking_id), db.get(User, d.raised_by)) for d in rows]
    return page(request, "disputes.html", admin=admin, disputes=data)


@router.post("/disputes/{dispute_id}/review")
def start_review(dispute_id: str, admin: User = Depends(need_admin), db: Session = Depends(get_db)):
    dispute = get_or_404(db, Dispute, dispute_id)
    if dispute.status == "open":
        dispute.status = "under_review"
        audit(db, admin, "dispute_under_review", "dispute", dispute.dispute_id)
        db.commit()
    return back("/admin/disputes")


@router.post("/disputes/{dispute_id}/decide")
def decide(dispute_id: str, decision: str = Form(...), amount: str = Form("0"),
           admin: User = Depends(need_admin), db: Session = Depends(get_db)):
    dispute = get_or_404(db, Dispute, dispute_id)
    booking = db.get(Booking, dispute.booking_id)
    if dispute.status == "resolved":
        return back("/admin/disputes")
    if decision == "full_refund":
        deduction = Decimal("0")
    elif decision == "full_deduction":
        deduction = booking.deposit
    else:
        deduction = min(Decimal(amount or "0"), booking.deposit)   # never more than the deposit
    dispute.status, dispute.decision = "resolved", decision
    dispute.deduction_amount, dispute.decided_by = deduction, admin.user_id
    rules.complete(db, booking, deduction)
    audit(db, admin, "dispute_resolved", "dispute", dispute.dispute_id,
          {"decision": decision, "deduction": str(deduction)})
    db.commit()
    return back("/admin/disputes")


# ---------- categories and prohibited items (FR-04) ----------

@router.get("/categories")
def categories(request: Request, admin: User = Depends(need_admin), db: Session = Depends(get_db)):
    return page(request, "categories.html", admin=admin,
                categories=db.query(Category).order_by(Category.name).all(),
                rules=db.query(ProhibitedItem).order_by(ProhibitedItem.keyword).all())


@router.post("/categories")
def add_category(name: str = Form(...), admin: User = Depends(need_admin), db: Session = Depends(get_db)):
    if not db.query(Category).filter_by(name=name.strip()).first():
        category = Category(name=name.strip())
        db.add(category)
        db.flush()
        audit(db, admin, "category_added", "category", category.category_id, {"name": name})
        db.commit()
    return back("/admin/categories")


@router.post("/categories/{category_id}/{field}")
def toggle_category(category_id: int, field: str, admin: User = Depends(need_admin), db: Session = Depends(get_db)):
    category = db.get(Category, category_id)
    if category is None or field not in ("is_active", "is_prohibited"):
        raise HTTPException(404, "Not found.")
    setattr(category, field, not getattr(category, field))
    audit(db, admin, "category_changed", "category", category_id, {field: getattr(category, field)})
    db.commit()
    return back("/admin/categories")


@router.post("/prohibited")
def add_rule(keyword: str = Form(...), rule_type: str = Form(...), note: str = Form(""),
             admin: User = Depends(need_admin), db: Session = Depends(get_db)):
    db.add(ProhibitedItem(keyword=keyword.strip(), rule_type=rule_type, note=note, created_by=admin.user_id))
    audit(db, admin, "prohibited_added", "category", keyword)
    db.commit()
    return back("/admin/categories")


@router.post("/prohibited/{rule_id}/delete")
def delete_rule(rule_id: int, admin: User = Depends(need_admin), db: Session = Depends(get_db)):
    rule = db.get(ProhibitedItem, rule_id)
    if rule:
        audit(db, admin, "prohibited_removed", "category", rule.keyword)
        db.delete(rule)
        db.commit()
    return back("/admin/categories")


# ---------- settings and audit log ----------

@router.get("/settings")
def settings(request: Request, admin: User = Depends(need_admin), db: Session = Depends(get_db)):
    values = {key: get_setting(db, key) for key in DEFAULT_SETTINGS}
    logs = db.query(AuditLog).order_by(AuditLog.created_at.desc()).limit(100).all()
    names = {u.user_id: u.full_name for u in db.query(User).filter_by(role="admin")}
    return page(request, "settings.html", admin=admin, values=values, logs=logs, names=names)


@router.post("/settings")
async def save_settings(request: Request, admin: User = Depends(need_admin), db: Session = Depends(get_db)):
    form = await request.form()
    for key in DEFAULT_SETTINGS:
        if key in form:
            row = db.get(SystemSetting, key) or SystemSetting(key=key)
            row.value, row.updated_by = str(form[key]), admin.user_id
            db.add(row)
    audit(db, admin, "settings_changed", "settings", "settings", dict(form))
    db.commit()
    return back("/admin/settings")
