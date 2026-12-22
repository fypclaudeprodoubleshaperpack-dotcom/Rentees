"""
Listings, search, favourites, recently viewed and recommendations (UC-05 to UC-08).

Listing life cycle (Figure 3.30):
  new or edited -> pending_review -> active (admin approves) or rejected
  active <-> paused, and deleted when no booking is running.
"""
from datetime import date

from fastapi import APIRouter, Depends, File, HTTPException, UploadFile
from pydantic import BaseModel, Field
from sqlalchemy.orm import Session

import ai
from database import get_db
from helpers import distance_km, get_or_404, listing_json, save_photo
from models import (AvailabilityBlock, Booking, Category, Favourite, Listing, ListingImage,
                    ProhibitedItem, RecentView, Review, User)
from rules import BLOCKING, has_overlap
from security import current_user, optional_user

router = APIRouter(prefix="/api", tags=["Listings"])


class ListingForm(BaseModel):
    title: str = Field(min_length=3, max_length=120)
    description: str = Field(min_length=10)
    category_id: int
    condition: str = Field(pattern="^(new|good|fair)$")
    daily_rate: float = Field(gt=0)
    deposit: float = Field(ge=0)
    pickup_lat: float
    pickup_lng: float
    area_text: str = Field(min_length=2, max_length=80)
    available_from: date
    available_to: date | None = None


class BlockForm(BaseModel):
    start_date: date
    end_date: date


def my_listing(db: Session, listing_id: str, me: User) -> Listing:
    """Get a listing and make sure it belongs to the caller (FR-02.2)."""
    listing = get_or_404(db, Listing, listing_id)
    if listing.owner_id != me.user_id or listing.status == "deleted":
        raise HTTPException(403, "This is not your listing.")
    return listing


def check_prohibited(db: Session, form: ListingForm):
    """Reject prohibited categories and words (FR-03.6)."""
    category = db.get(Category, form.category_id)
    if category is None or not category.is_active:
        raise HTTPException(400, "Please choose a valid category.")
    if category.is_prohibited:
        raise HTTPException(400, f"Items in '{category.name}' are not allowed on RentEase.")
    text = f"{form.title} {form.description}".lower()
    for rule in db.query(ProhibitedItem).filter_by(rule_type="prohibited"):
        if rule.keyword.lower() in text:
            raise HTTPException(400, f"'{rule.keyword}' is a prohibited item. {rule.note or ''}".strip())


# ---------- categories ----------

@router.get("/categories")
def categories(db: Session = Depends(get_db)):
    rows = db.query(Category).filter_by(is_active=True, is_prohibited=False).order_by(Category.name)
    return [{"category_id": c.category_id, "name": c.name} for c in rows]


# ---------- search (FR-05, FR-12) ----------

def is_free(db: Session, listing: Listing, start: date, end: date) -> bool:
    if start < listing.available_from or (listing.available_to and end > listing.available_to):
        return False
    blocked = db.query(AvailabilityBlock).filter(
        AvailabilityBlock.listing_id == listing.listing_id,
        AvailabilityBlock.start_date <= end, AvailabilityBlock.end_date >= start).first()
    return not blocked and not has_overlap(db, listing.listing_id, start, end)


@router.get("/listings")
def search(q: str = "", smart: bool = False, category_id: int | None = None,
           min_price: float | None = None, max_price: float | None = None,
           condition: str | None = None, min_rating: float | None = None,
           lat: float | None = None, lng: float | None = None, max_km: float | None = None,
           start: date | None = None, end: date | None = None, sort: str = "newest",
           me: User | None = Depends(optional_user), db: Session = Depends(get_db)):
    query = db.query(Listing).filter(Listing.status == "active")
    if category_id:
        query = query.filter(Listing.category_id == category_id)
    if min_price is not None:
        query = query.filter(Listing.daily_rate >= min_price)
    if max_price is not None:
        query = query.filter(Listing.daily_rate <= max_price)
    if condition:
        query = query.filter(Listing.condition == condition)
    if min_rating:
        query = query.filter(Listing.avg_rating >= min_rating)
    listings = query.all()

    def km(listing):
        if lat is None or lng is None:
            return None
        return distance_km(lat, lng, listing.pickup_lat, listing.pickup_lng)

    # hard filters: distance and dates are always applied (FR-12.4)
    if max_km and lat is not None:
        listings = [l for l in listings if km(l) <= max_km]
    if start and end:
        listings = [l for l in listings if is_free(db, l, start, end)]

    if q.strip():
        listings = [l for l, _score in ai.rank(db, q, listings, smart)]   # best match first
    elif sort == "distance" and lat is not None:
        listings.sort(key=km)
    elif sort == "price":
        listings.sort(key=lambda l: l.daily_rate)
    elif sort == "rating":
        listings.sort(key=lambda l: l.avg_rating or 0, reverse=True)
    else:
        listings.sort(key=lambda l: l.created_at, reverse=True)

    result = []
    for listing in listings[:60]:
        data = listing_json(listing)
        distance = km(listing)
        data["distance_km"] = round(distance, 1) if distance is not None else None
        result.append(data)
    return result


@router.get("/recommendations")
def recommendations(lat: float | None = None, lng: float | None = None,
                    me: User | None = Depends(optional_user), db: Session = Depends(get_db)):
    """Recommended items: never paused, unavailable or your own items (FR-13.2)."""
    listings = db.query(Listing).filter(Listing.status == "active").all()
    if me:
        listings = [l for l in listings if l.owner_id != me.user_id]
    distance = (lambda l: distance_km(lat, lng, l.pickup_lat, l.pickup_lng)) if lat is not None else (lambda l: None)
    return [listing_json(l) for l in ai.recommend(db, me, listings, distance)[:10]]


# ---------- one listing ----------

@router.get("/listings/{listing_id}")
def listing_detail(listing_id: str, me: User | None = Depends(optional_user), db: Session = Depends(get_db)):
    listing = get_or_404(db, Listing, listing_id)
    mine = me is not None and listing.owner_id == me.user_id
    if listing.status != "active" and not mine:
        raise HTTPException(404, "This listing is not available.")
    if me and not mine:
        db.add(RecentView(user_id=me.user_id, listing_id=listing.listing_id))   # FR-05.8
        db.commit()

    data = listing_json(listing)
    # dates already taken, for the calendar (FR-05.6)
    taken = db.query(Booking).filter(Booking.listing_id == listing.listing_id,
                                     Booking.status.in_(BLOCKING), Booking.end_date >= date.today())
    blocks = db.query(AvailabilityBlock).filter_by(listing_id=listing.listing_id)
    data["busy_dates"] = [{"start": b.start_date.isoformat(), "end": b.end_date.isoformat()} for b in taken]
    data["blocks"] = [{"block_id": str(b.block_id), "start": b.start_date.isoformat(),
                       "end": b.end_date.isoformat()} for b in blocks]
    reviews = db.query(Review).join(Booking, Booking.booking_id == Review.booking_id).filter(
        Booking.listing_id == listing.listing_id, Review.reviewee_id == listing.owner_id)
    data["reviews"] = [{"rating": r.rating, "comment": r.comment,
                        "reviewer": db.get(User, r.reviewer_id).full_name,
                        "date": r.created_at.date().isoformat()} for r in reviews]
    data["is_favourite"] = bool(me and db.get(Favourite, (me.user_id, listing.listing_id)))
    data["is_mine"] = mine
    return data


@router.post("/listings")
def create_listing(form: ListingForm, me: User = Depends(current_user), db: Session = Depends(get_db)):
    check_prohibited(db, form)
    listing = Listing(owner_id=me.user_id, status="pending_review", **form.model_dump())
    db.add(listing)
    db.flush()
    ai.save_listing_embedding(db, listing)
    db.commit()
    return listing_json(listing, exact_location=True)


@router.put("/listings/{listing_id}")
def edit_listing(listing_id: str, form: ListingForm, me: User = Depends(current_user),
                 db: Session = Depends(get_db)):
    listing = my_listing(db, listing_id, me)
    check_prohibited(db, form)
    for key, value in form.model_dump().items():
        setattr(listing, key, value)
    listing.status = "pending_review"         # every change is checked again by the admin (FR-03.3)
    listing.reject_reason = None
    ai.save_listing_embedding(db, listing)
    db.commit()
    return listing_json(listing, exact_location=True)


@router.post("/listings/{listing_id}/pause")
def pause_listing(listing_id: str, me: User = Depends(current_user), db: Session = Depends(get_db)):
    listing = my_listing(db, listing_id, me)
    if listing.status != "active":
        raise HTTPException(400, "Only an active listing can be paused.")
    listing.status = "paused"
    db.commit()
    return listing_json(listing, exact_location=True)


@router.post("/listings/{listing_id}/resume")
def resume_listing(listing_id: str, me: User = Depends(current_user), db: Session = Depends(get_db)):
    listing = my_listing(db, listing_id, me)
    if listing.status != "paused":
        raise HTTPException(400, "Only a paused listing can be resumed.")
    listing.status = "active"
    db.commit()
    return listing_json(listing, exact_location=True)


@router.delete("/listings/{listing_id}")
def delete_listing(listing_id: str, me: User = Depends(current_user), db: Session = Depends(get_db)):
    listing = my_listing(db, listing_id, me)
    running = db.query(Booking).filter(Booking.listing_id == listing.listing_id,
                                       Booking.status.in_(BLOCKING)).first()
    if running:
        raise HTTPException(400, "This item has a booking in progress, so it can't be deleted (FR-03.5).")
    listing.status = "deleted"
    db.commit()
    return {"ok": True}


@router.get("/my/listings")
def my_listings(me: User = Depends(current_user), db: Session = Depends(get_db)):
    rows = db.query(Listing).filter(Listing.owner_id == me.user_id, Listing.status != "deleted")
    return [listing_json(l, exact_location=True) for l in rows.order_by(Listing.created_at.desc())]


# ---------- photos ----------

@router.post("/listings/{listing_id}/images")
async def add_image(listing_id: str, photo: UploadFile = File(...), me: User = Depends(current_user),
                    db: Session = Depends(get_db)):
    listing = my_listing(db, listing_id, me)
    if len(listing.images) >= 8:
        raise HTTPException(400, "A listing can have at most 8 photos.")
    url = await save_photo(photo)
    db.add(ListingImage(listing_id=listing.listing_id, url=url, sort_order=len(listing.images)))
    listing.status = "pending_review"
    db.commit()
    db.refresh(listing)
    return listing_json(listing, exact_location=True)


@router.delete("/listings/{listing_id}/images/{index}")
def delete_image(listing_id: str, index: int, me: User = Depends(current_user), db: Session = Depends(get_db)):
    listing = my_listing(db, listing_id, me)
    if not 0 <= index < len(listing.images):
        raise HTTPException(404, "Photo not found.")
    db.delete(listing.images[index])
    db.commit()
    db.refresh(listing)
    return listing_json(listing, exact_location=True)


# ---------- dates the owner closes ----------

@router.post("/listings/{listing_id}/blocks")
def add_block(listing_id: str, form: BlockForm, me: User = Depends(current_user), db: Session = Depends(get_db)):
    listing = my_listing(db, listing_id, me)
    if form.end_date < form.start_date:
        raise HTTPException(400, "End date must be after the start date.")
    db.add(AvailabilityBlock(listing_id=listing.listing_id, **form.model_dump()))
    db.commit()
    return {"ok": True}


@router.delete("/blocks/{block_id}")
def delete_block(block_id: str, me: User = Depends(current_user), db: Session = Depends(get_db)):
    block = get_or_404(db, AvailabilityBlock, block_id)
    my_listing(db, str(block.listing_id), me)
    db.delete(block)
    db.commit()
    return {"ok": True}


# ---------- favourites and recently viewed ----------

@router.post("/listings/{listing_id}/favourite")
def add_favourite(listing_id: str, me: User = Depends(current_user), db: Session = Depends(get_db)):
    listing = get_or_404(db, Listing, listing_id)
    if not db.get(Favourite, (me.user_id, listing.listing_id)):
        db.add(Favourite(user_id=me.user_id, listing_id=listing.listing_id))
        db.commit()
    return {"ok": True}


@router.delete("/listings/{listing_id}/favourite")
def remove_favourite(listing_id: str, me: User = Depends(current_user), db: Session = Depends(get_db)):
    listing = get_or_404(db, Listing, listing_id)
    row = db.get(Favourite, (me.user_id, listing.listing_id))
    if row:
        db.delete(row)
        db.commit()
    return {"ok": True}


@router.get("/my/favourites")
def my_favourites(me: User = Depends(current_user), db: Session = Depends(get_db)):
    rows = db.query(Listing).join(Favourite).filter(Favourite.user_id == me.user_id,
                                                    Listing.status == "active")
    return [listing_json(l) for l in rows]


@router.get("/my/recent")
def my_recent(me: User = Depends(current_user), db: Session = Depends(get_db)):
    views = db.query(RecentView).filter_by(user_id=me.user_id).order_by(RecentView.viewed_at.desc()).limit(40)
    result, seen = [], set()
    for view in views:
        listing = db.get(Listing, view.listing_id)
        if listing.listing_id not in seen and listing.status == "active":
            seen.add(listing.listing_id)
            result.append(listing_json(listing))
    return result[:15]
