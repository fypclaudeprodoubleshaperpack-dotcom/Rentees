"""
Bookings, handover and return, condition reports, reviews, disputes and reports
(UC-09 to UC-16). The rules themselves are in rules.py.
"""
from datetime import date, datetime

from fastapi import APIRouter, Depends, File, Form, HTTPException, Request, UploadFile
from pydantic import BaseModel, Field
from sqlalchemy.orm import Session

import rules
from database import get_db
from helpers import booking_json, get_or_404, money, notify, save_photo
from models import Booking, ConditionReport, Dispute, Listing, Report, Review, User
from security import current_user, rate_limit

router = APIRouter(prefix="/api", tags=["Bookings"])

POLICY = (
    "Cancellation: cancel 24 hours or more before the start date for a full refund of the rental fee; "
    "later than that you get half of the rental fee back. If the owner cancels you get everything back. "
    "The service fee is not refunded.\n"
    "Deposit: returned after the item comes back in the same condition. If there is damage, "
    "the owner can raise a dispute within 48 hours and the admin decides how much of the deposit is kept. "
    "You are never charged more than the deposit."
)


class DatesForm(BaseModel):
    listing_id: str
    start_date: date
    end_date: date


class ReasonForm(BaseModel):
    reason: str = ""


class ReviewForm(BaseModel):
    rating: int = Field(ge=1, le=5)
    comment: str = ""


class ReportForm(BaseModel):
    target_type: str = Field(pattern="^(listing|user)$")
    target_id: str
    reason: str = Field(min_length=5)


def my_booking(db: Session, booking_id: str, me: User) -> Booking:
    """Only the renter and the owner of the item may see a booking (FR-02.2)."""
    booking = get_or_404(db, Booking, booking_id)
    if me.user_id not in (booking.renter_id, booking.listing.owner_id):
        raise HTTPException(403, "This is not your booking.")
    return booking


def only_owner(booking: Booking, me: User):
    if booking.listing.owner_id != me.user_id:
        raise HTTPException(403, "Only the owner of the item can do this.")


# ---------- request ----------

@router.post("/bookings/quote")
def get_quote(form: DatesForm, db: Session = Depends(get_db)):
    """Price breakdown and policy shown before sending a request (FR-06.2, FR-06.3)."""
    listing = get_or_404(db, Listing, form.listing_id)
    rules.check_available(db, listing, form.start_date, form.end_date)
    price = rules.quote(db, listing, form.start_date, form.end_date)
    return {**{k: money(v) if k != "days" else v for k, v in price.items()}, "policy": POLICY}


@router.post("/bookings")
def request_booking(form: DatesForm, request: Request, me: User = Depends(current_user),
                    db: Session = Depends(get_db)):
    rate_limit(f"booking:{me.user_id}", max_calls=10, seconds=60)
    listing = get_or_404(db, Listing, form.listing_id)
    if listing.status != "active":
        raise HTTPException(400, "This item is not available right now.")
    if listing.owner_id == me.user_id:
        raise HTTPException(400, "You can't book your own item.")        # FR-06.5
    rules.check_available(db, listing, form.start_date, form.end_date)  # FR-06.4
    price = rules.quote(db, listing, form.start_date, form.end_date)
    booking = Booking(listing_id=listing.listing_id, renter_id=me.user_id,
                      start_date=form.start_date, end_date=form.end_date, **price)
    db.add(booking)
    notify(db, listing.owner_id, "booking_requested",
           f"{me.full_name} wants to rent {listing.title} from {form.start_date} to {form.end_date}.")
    db.commit()
    return booking_json(booking, me)


@router.get("/my/bookings")
def my_bookings(role: str = "renter", me: User = Depends(current_user), db: Session = Depends(get_db)):
    """role=renter: things I rent. role=owner: requests for my items."""
    query = db.query(Booking)
    if role == "owner":
        query = query.join(Listing).filter(Listing.owner_id == me.user_id)
    else:
        query = query.filter(Booking.renter_id == me.user_id)
    return [booking_json(b, me) for b in query.order_by(Booking.created_at.desc())]


@router.get("/bookings/{booking_id}")
def booking_detail(booking_id: str, me: User = Depends(current_user), db: Session = Depends(get_db)):
    booking = my_booking(db, booking_id, me)
    data = booking_json(booking, me)
    reports = db.query(ConditionReport).filter_by(booking_id=booking.booking_id)
    data["condition_reports"] = [{"stage": r.stage, "notes": r.notes, "photos": r.photo_urls,
                                  "by": db.get(User, r.created_by).full_name,
                                  "date": r.created_at.isoformat()} for r in reports]
    review = db.query(Review).filter_by(booking_id=booking.booking_id, reviewer_id=me.user_id).first()
    data["my_review"] = {"rating": review.rating, "comment": review.comment} if review else None
    dispute = db.query(Dispute).filter_by(booking_id=booking.booking_id).first()
    data["dispute"] = None if dispute is None else {
        "status": dispute.status, "description": dispute.description, "decision": dispute.decision,
        "deduction_amount": money(dispute.deduction_amount) if dispute.deduction_amount else None}
    data["policy"] = POLICY
    return data


# ---------- owner answers ----------

@router.post("/bookings/{booking_id}/approve")
def approve(booking_id: str, me: User = Depends(current_user), db: Session = Depends(get_db)):
    booking = my_booking(db, booking_id, me)
    only_owner(booking, me)
    rules.approve(db, booking)
    return booking_json(booking, me)


@router.post("/bookings/{booking_id}/reject")
def reject(booking_id: str, form: ReasonForm, me: User = Depends(current_user), db: Session = Depends(get_db)):
    booking = my_booking(db, booking_id, me)
    only_owner(booking, me)
    if booking.status != "requested":
        raise HTTPException(400, "Only a new request can be rejected.")
    booking.status = "rejected"
    booking.note = form.reason or "The owner declined the request."
    notify(db, booking.renter_id, "booking_rejected", f"Your request for {booking.listing.title} was declined.")
    db.commit()
    return booking_json(booking, me)


@router.post("/bookings/{booking_id}/cancel")
def cancel(booking_id: str, form: ReasonForm, me: User = Depends(current_user), db: Session = Depends(get_db)):
    booking = my_booking(db, booking_id, me)
    rules.cancel(db, booking, me, form.reason)
    return booking_json(booking, me)


# ---------- handover and return (FR-08) ----------

@router.post("/bookings/{booking_id}/pickup")
def confirm_pickup(booking_id: str, me: User = Depends(current_user), db: Session = Depends(get_db)):
    booking = my_booking(db, booking_id, me)
    if booking.status != "confirmed":
        raise HTTPException(400, "Pickup can be confirmed only after payment.")
    booking.status = "active"
    booking.picked_up_at = datetime.now()
    other = booking.renter_id if me.user_id != booking.renter_id else booking.listing.owner_id
    notify(db, other, "picked_up", f"Pickup of {booking.listing.title} was confirmed.")
    db.commit()
    return booking_json(booking, me)


@router.post("/bookings/{booking_id}/return")
def confirm_return(booking_id: str, me: User = Depends(current_user), db: Session = Depends(get_db)):
    booking = my_booking(db, booking_id, me)
    only_owner(booking, me)
    if booking.status != "active":
        raise HTTPException(400, "Only an item that was picked up can be returned.")
    booking.status = "returned"
    booking.returned_at = datetime.now()
    booking.is_late = date.today() > booking.end_date
    notify(db, booking.renter_id, "returned",
           f"Return of {booking.listing.title} confirmed{' (late)' if booking.is_late else ''}. "
           "Your deposit will be returned after the dispute window.")
    db.commit()
    return booking_json(booking, me)


@router.post("/bookings/{booking_id}/condition")
async def add_condition_report(booking_id: str, stage: str = Form(...), notes: str = Form(...),
                               photos: list[UploadFile] = File(default=[]),
                               me: User = Depends(current_user), db: Session = Depends(get_db)):
    booking = my_booking(db, booking_id, me)
    if stage not in ("pickup", "return"):
        raise HTTPException(400, "Stage must be pickup or return.")
    urls = [await save_photo(p) for p in photos[:6]]
    db.add(ConditionReport(booking_id=booking.booking_id, stage=stage, notes=notes,
                           photo_urls=urls, created_by=me.user_id))
    db.commit()
    return {"ok": True}


# ---------- reviews (FR-09) ----------

@router.post("/bookings/{booking_id}/review")
def write_review(booking_id: str, form: ReviewForm, me: User = Depends(current_user),
                 db: Session = Depends(get_db)):
    booking = my_booking(db, booking_id, me)
    if booking.status != "completed":
        raise HTTPException(400, "You can review only after the rental is completed.")
    if db.query(Review).filter_by(booking_id=booking.booking_id, reviewer_id=me.user_id).first():
        raise HTTPException(400, "You already reviewed this booking.")
    other = booking.listing.owner_id if me.user_id == booking.renter_id else booking.renter_id
    review = Review(booking_id=booking.booking_id, reviewer_id=me.user_id, reviewee_id=other,
                    rating=form.rating, comment=form.comment)
    db.add(review)
    db.flush()
    rules.update_ratings(db, review)
    db.commit()
    return {"ok": True}


# ---------- disputes and reports (FR-10) ----------

@router.post("/bookings/{booking_id}/dispute")
async def raise_dispute(booking_id: str, description: str = Form(...),
                        photos: list[UploadFile] = File(default=[]),
                        me: User = Depends(current_user), db: Session = Depends(get_db)):
    booking = my_booking(db, booking_id, me)
    if booking.status not in ("active", "returned"):
        raise HTTPException(400, "A dispute can be raised only during or just after the rental.")
    if db.query(Dispute).filter_by(booking_id=booking.booking_id).first():
        raise HTTPException(400, "This booking already has a dispute.")
    urls = [await save_photo(p) for p in photos[:6]]
    db.add(Dispute(booking_id=booking.booking_id, raised_by=me.user_id,
                   description=description, evidence_urls=urls))
    booking.status = "disputed"           # deposit is held until the admin decides (FR-10.3)
    other = booking.listing.owner_id if me.user_id == booking.renter_id else booking.renter_id
    notify(db, other, "dispute_opened", f"A dispute was raised about {booking.listing.title}.")
    db.commit()
    return {"ok": True}


@router.post("/reports")
def report(form: ReportForm, me: User = Depends(current_user), db: Session = Depends(get_db)):
    target = get_or_404(db, Listing if form.target_type == "listing" else User, form.target_id)
    target_id = target.listing_id if form.target_type == "listing" else target.user_id
    db.add(Report(reporter_id=me.user_id, target_type=form.target_type,
                  target_id=target_id, reason=form.reason))
    db.commit()
    return {"ok": True}
