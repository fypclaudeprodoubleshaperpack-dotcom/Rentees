"""Categories, prohibited items, listings (search, AI search,
recommendations), the owner's listings, favourites and recent views
(UC-05 to UC-09)."""
from datetime import date, timedelta
from decimal import Decimal
from typing import Literal

from fastapi import APIRouter, Depends, Request, Response
from pydantic import BaseModel, field_validator
from sqlalchemy import and_, exists, func, select, update
from sqlalchemy.orm import joinedload, selectinload

from ..common import Body, Coord, Money, Text, paginate, parse, read_body, uuid_or_404
from ..config import settings
from ..db import get_db, localdate, now
from ..errors import NotFound, ValidationError
from ..files import dated_folder, delete_file, save_image
from ..models import (
    AvailabilityBlock, Booking, BookingStatus, Category, Favourite, Listing, ListingImage, ListingStatus as A,
    ProhibitedItem, RecentView, Review,
)
from ..security import current_user, optional_user, regular_user
from ..serializers import V, block_json, category_json, listing_card, listing_detail, review_json, rule_json
from ..services import search
from ..services.availability import available_between, unavailable_ranges
from ..services.rules import check_listing_text

router = APIRouter(prefix="/api", tags=["listings"])

NO_LISTING = "No Listing matches the given query."


def parse_date(value, name):
    if value in (None, ""):
        return None
    try:
        return date.fromisoformat(value)
    except ValueError:
        raise ValidationError({name: "Use the format YYYY-MM-DD."})


def parse_float(value, name):
    if value in (None, ""):
        return None
    try:
        return float(value)
    except ValueError:
        raise ValidationError({name: "Must be a number."})


def card_stmt():
    """Listings with what the cards need, loaded in a few queries."""
    return select(Listing).options(
        joinedload(Listing.category), joinedload(Listing.owner), selectinload(Listing.images))


def detail_stmt():
    return card_stmt().options(selectinload(Listing.blocks))


def submitted_status():
    return A.PENDING_REVIEW if settings.LISTINGS_REQUIRE_REVIEW else A.ACTIVE


# ====================================================================== public

@router.get("/categories/", tags=["browse"])
def categories(db=Depends(get_db)):
    """Active categories, with how many active listings each has."""
    n = (select(func.count(Listing.id)).where(Listing.category_id == Category.id, Listing.status == A.ACTIVE)
         .correlate(Category).scalar_subquery())
    rows = db.execute(select(Category, n).where(Category.is_active.is_(True))
                      .order_by(Category.sort_order, Category.name))
    return [category_json(c, count) for c, count in rows]


@router.get("/categories/{pk}/", tags=["browse"])
def category(pk: str, db=Depends(get_db)):
    c = db.get(Category, int(pk)) if pk.isdigit() else None
    if c is None or not c.is_active:
        raise NotFound("No Category matches the given query.")
    n = db.scalar(select(func.count(Listing.id)).where(Listing.category_id == c.id, Listing.status == A.ACTIVE))
    return category_json(c, n)


@router.get("/prohibited-items/", tags=["browse"])
def prohibited_items(db=Depends(get_db)):
    """The list of prohibited and restricted items, shown to owners and
    before booking (NFR-08)."""
    rules = db.scalars(select(ProhibitedItem).order_by(ProhibitedItem.rule_type, ProhibitedItem.keyword))
    cats = db.scalars(select(Category.name).where(Category.is_prohibited.is_(True))
                      .order_by(Category.sort_order, Category.name))
    return {"rules": [rule_json(r) for r in rules], "prohibited_categories": list(cats)}


def public_stmt(user):
    """Active listings in active categories, without the user's own."""
    stmt = card_stmt().where(Listing.status == A.ACTIVE, Listing.category.has(Category.is_active.is_(True)))
    return stmt.where(Listing.owner_id != user.id) if user else stmt


def filtered(request, stmt):
    """Hard filters, used by keyword search, AI search and recommendations."""
    p = request.query_params
    if p.get("category"):
        if not p["category"].isdigit():
            raise ValidationError({"category": "A valid integer is required."})
        stmt = stmt.where(Listing.category_id == int(p["category"]))
    if p.get("condition"):
        stmt = stmt.where(Listing.condition == p["condition"])
    lo, hi = parse_float(p.get("min_price"), "min_price"), parse_float(p.get("max_price"), "max_price")
    if lo is not None:
        stmt = stmt.where(Listing.daily_rate >= Decimal(str(lo)))
    if hi is not None:
        stmt = stmt.where(Listing.daily_rate <= Decimal(str(hi)))
    start, end = parse_date(p.get("start_date"), "start_date"), parse_date(p.get("end_date"), "end_date")
    if start or end:
        stmt = available_between(stmt, start or end, end or start)
    return stmt


def near(request, items):
    """Distance filter (Haversine in Python, so no GIS extension is needed)."""
    p = request.query_params
    lat, lng = parse_float(p.get("lat"), "lat"), parse_float(p.get("lng"), "lng")
    radius = parse_float(p.get("radius_km"), "radius_km")
    if lat is None or lng is None:
        return list(items), False
    out = []
    for item in items:
        item.distance_km = None
        if item.latitude is not None:
            item.distance_km = search.distance_km(lat, lng, item.latitude, item.longitude)
        if radius is not None and (item.distance_km is None or item.distance_km > radius):
            continue
        out.append(item)
    return out, True


SORTS = {
    "price_low": (Listing.daily_rate.asc(),),
    "price_high": (Listing.daily_rate.desc(),),
    "rating": (Listing.avg_rating.desc().nulls_last(),),
}


@router.get("/listings/")
def listings(request: Request, user=Depends(optional_user), db=Depends(get_db)):
    """UC-06/07: search and filter active listings.

    `q` words, `mode` keyword|ai, `category`, `condition`, `min_price`,
    `max_price` (daily rate), `start_date`/`end_date` (free on those days),
    `lat`/`lng`/`radius_km`, `sort` relevance|newest|price_low|price_high|rating|distance."""
    p = request.query_params
    stmt = filtered(request, public_stmt(user))
    items, mode = search.search(db, stmt, (p.get("q") or "").strip(), p.get("mode", "keyword"))

    sort = p.get("sort") or ("relevance" if mode == "ai" else "newest")
    if not isinstance(items, list):
        items = items.order_by(*SORTS.get(sort, ()), Listing.created_at.desc())
        items = db.scalars(items).unique().all()
    items, has_location = near(request, items)
    if sort == "distance" and has_location:
        items.sort(key=lambda i: (i.distance_km is None, i.distance_km or 0))
    elif mode == "ai" and sort != "relevance":
        key = {"price_low": lambda i: i.daily_rate, "price_high": lambda i: -i.daily_rate,
               "rating": lambda i: -(i.avg_rating or 0), "newest": lambda i: -i.created_at.timestamp()}
        if sort in key:
            items.sort(key=key[sort])
    db.commit()  # stored search vectors
    v = V(request, db, user)
    return paginate(request, db, items, lambda i: listing_card(i, v), {"search_mode": mode})


@router.get("/listings/recommended/")
def recommended(request: Request, user=Depends(optional_user), db=Depends(get_db)):
    """UC-08: recommendations. Free-today, active listings only, never the
    user's own. New users get popular listings."""
    today = localdate()
    stmt = available_between(filtered(request, public_stmt(user)), today, today)
    try:
        limit = min(max(int(request.query_params.get("limit", 10)), 1), 50)
    except ValueError:
        limit = 10
    items, kind = search.recommend(db, user if user and not user.is_admin else None, stmt, limit=limit)
    db.commit()
    v = V(request, db, user)
    return {"kind": kind, "results": [listing_card(i, v) for i in items]}


def visible_listing(db, pk, user):
    """A listing this user may open."""
    item = db.scalar(detail_stmt().where(Listing.id == uuid_or_404(pk, NO_LISTING)))
    if item is None or item.status == A.DELETED:
        raise NotFound(NO_LISTING)
    if item.status == A.ACTIVE or (user and (user.is_admin or item.owner_id == user.id)):
        return item
    if user and db.scalar(select(exists().where(Booking.listing_id == item.id, Booking.renter_id == user.id))):
        return item
    raise NotFound(NO_LISTING)


@router.get("/listings/{pk}/")
def listing(pk: str, request: Request, user=Depends(optional_user), db=Depends(get_db)):
    """One listing. Opening it adds it to your recently viewed items."""
    item = visible_listing(db, pk, user)
    if user and item.owner_id != user.id and not user.is_admin:
        seen = db.scalar(select(RecentView).where(RecentView.user_id == user.id, RecentView.listing_id == item.id))
        if seen:
            seen.viewed_at = now()
        else:
            db.add(RecentView(user_id=user.id, listing_id=item.id))
        db.execute(update(Listing).where(Listing.id == item.id)
                   .values(view_count=Listing.view_count + 1, updated_at=Listing.updated_at)
                   .execution_options(synchronize_session=False))
        db.commit()
    return listing_detail(item, V(request, db, user))


@router.get("/listings/{pk}/availability/")
def availability(pk: str, request: Request, user=Depends(optional_user), db=Depends(get_db)):
    """Times that cannot be booked, for the calendar (default: next 180 days).
    Each range is {start, end, reason}; `end` is not included."""
    from ..common import ts

    item = visible_listing(db, pk, user)
    q = request.query_params
    start = parse_date(q.get("from"), "from") or localdate()
    end = parse_date(q.get("to"), "to") or start + timedelta(days=180)
    ranges = unavailable_ranges(db, item, start, end)
    return {"available_from": item.available_from.isoformat(),
            "available_to": item.available_to.isoformat() if item.available_to else None,
            "unavailable": [{"start": ts(r["start"]), "end": ts(r["end"]), "reason": r["reason"]} for r in ranges]}


@router.get("/listings/{pk}/reviews/")
def listing_reviews(pk: str, request: Request, user=Depends(optional_user), db=Depends(get_db)):
    item = visible_listing(db, pk, user)
    stmt = (select(Review).where(Review.listing_id == item.id)
            .options(joinedload(Review.reviewer), joinedload(Review.reviewee)).order_by(Review.created_at.desc()))
    v = V(request, db, user)
    return paginate(request, db, stmt, lambda r: review_json(r, v))


@router.get("/listings/{pk}/similar/")
def similar(pk: str, request: Request, user=Depends(optional_user), db=Depends(get_db)):
    """Other active items like this one (AI similarity)."""
    item = visible_listing(db, pk, user)
    stmt = public_stmt(user).where(Listing.id != item.id)
    try:
        with db.begin_nested():
            ranked = search.semantic_rank(db, db.scalars(stmt).unique(), f"{item.title} {item.category.name}")[:8]
        items = [i for i, _ in ranked]
    except Exception:
        items = list(db.scalars(stmt.where(Listing.category_id == item.category_id).limit(8)).unique())
    db.commit()
    v = V(request, db, user)
    return [listing_card(i, v) for i in items]


# ====================================================================== owner

class ListingIn(BaseModel):
    category: int
    title: Text
    description: Text
    condition: Literal["new", "good", "fair"] = "good"
    hourly_rate: Money
    daily_rate: Money
    deposit: Money
    pickup_address: Text
    latitude: Coord | None = None
    longitude: Coord | None = None
    area_text: Text
    available_from: date | None = None
    available_to: date | None = None
    submit: bool = True

    @field_validator("title")
    @classmethod
    def _title(cls, v):
        if len(v) < 3:
            raise ValueError("Give the item a title of at least 3 characters.")
        if len(v) > 120:
            raise ValueError("Ensure this field has no more than 120 characters.")
        return v

    @field_validator("area_text")
    @classmethod
    def _area(cls, v):
        if len(v) > 80:
            raise ValueError("Ensure this field has no more than 80 characters.")
        return v

    @field_validator("daily_rate")
    @classmethod
    def _daily(cls, v):
        if v <= 0:
            raise ValueError("The daily rate must be more than 0.")
        return v

    @field_validator("hourly_rate")
    @classmethod
    def _hourly(cls, v):
        if v <= 0:
            raise ValueError("The hourly rate must be more than 0.")
        return v

    @field_validator("deposit")
    @classmethod
    def _deposit(cls, v):
        if v < 0:
            raise ValueError("The deposit cannot be negative.")
        return v


CONTENT_FIELDS = {"category", "title", "description", "condition", "hourly_rate", "daily_rate", "deposit",
                  "pickup_address", "latitude", "longitude", "area_text", "available_from", "available_to"}


def _as_input(item: Listing):
    """A listing's current values, as the form would send them."""
    return {"category": item.category_id, "title": item.title, "description": item.description,
            "condition": item.condition, "hourly_rate": str(item.hourly_rate), "daily_rate": str(item.daily_rate),
            "deposit": str(item.deposit), "pickup_address": item.pickup_address,
            "latitude": None if item.latitude is None else str(item.latitude),
            "longitude": None if item.longitude is None else str(item.longitude), "area_text": item.area_text,
            "available_from": item.available_from.isoformat(),
            "available_to": item.available_to.isoformat() if item.available_to else None}


def _validate_listing(db, data: dict, given: set, creating: bool):
    """Checks of the owner's form. Returns (values, category)."""
    d = parse(ListingIn, data)
    category = db.get(Category, d.category)
    if category is None:
        raise ValidationError({"category": f'Invalid pk "{d.category}" - object does not exist.'})
    if "category" in given:
        if not category.is_active:
            raise ValidationError({"category": "This category is not available."})
        if category.is_prohibited:
            raise ValidationError({"category": f"Items in '{category.name}' are not allowed on RentEase."})
    if creating and not d.available_from:
        d.available_from = localdate()
    if d.available_from and d.available_to and d.available_to < d.available_from:
        raise ValidationError({"available_to": "Must be on or after the first available date."})
    if d.hourly_rate > d.daily_rate:
        raise ValidationError({"hourly_rate": "One hour cannot cost more than a whole day."})
    if (d.latitude is None) != (d.longitude is None):
        raise ValidationError({"latitude": "Give both latitude and longitude, or neither."})
    if d.latitude is not None and not (-90 <= d.latitude <= 90 and -180 <= d.longitude <= 180):
        raise ValidationError({"latitude": "Coordinates are out of range."})
    return d, category


def _add_photos(db, item, photos):
    if not photos:
        return
    existing = len(item.images)
    if existing + len(photos) > settings.MAX_PHOTOS:
        raise ValidationError({"photos": f"At most {settings.MAX_PHOTOS} photos per item."})
    for i, data in enumerate(photos):
        item.images.append(ListingImage(image=save_image(data, dated_folder("listings")), sort_order=existing + i))


def my_listing(db, user, pk):
    item = db.scalar(detail_stmt().where(Listing.id == uuid_or_404(pk, NO_LISTING), Listing.owner_id == user.id,
                                         Listing.status != A.DELETED))
    if item is None:
        raise NotFound(NO_LISTING)
    return item


def _detail(request, db, user, item):
    db.refresh(item)
    return listing_detail(item, V(request, db, user))


@router.get("/my/listings/", tags=["my listings"])
def my_listings(request: Request, user=Depends(regular_user), db=Depends(get_db)):
    """UC-05: your listings. ?status=draft"""
    stmt = detail_stmt().where(Listing.owner_id == user.id, Listing.status != A.DELETED)
    if request.query_params.get("status"):
        stmt = stmt.where(Listing.status == request.query_params["status"])
    v = V(request, db, user)
    return paginate(request, db, stmt.order_by(Listing.created_at.desc()), lambda i: listing_detail(i, v))


@router.post("/my/listings/", status_code=201, tags=["my listings"])
def create_listing(request: Request, body: Body = Depends(read_body), user=Depends(regular_user),
                   db=Depends(get_db)):
    """UC-05: list an item. Multipart with `photos` files, or JSON without
    photos. `submit=false` keeps it as a draft."""
    d, category = _validate_listing(db, body.data, set(body.data), creating=True)
    flags = check_listing_text(db, category, d.title, d.description)
    photos = body.photos()
    values = d.model_dump(exclude={"submit", "category"})
    item = Listing(owner_id=user.id, category_id=category.id, status=submitted_status() if d.submit else A.DRAFT,
                   flagged_keywords=", ".join(flags), **values)
    db.add(item)
    _add_photos(db, item, photos)
    db.commit()
    return _detail(request, db, user, item)


@router.get("/my/listings/{pk}/", tags=["my listings"])
def get_my_listing(pk: str, request: Request, user=Depends(regular_user), db=Depends(get_db)):
    return listing_detail(my_listing(db, user, pk), V(request, db, user))


def _update(pk, request, body, user, db, partial):
    item = my_listing(db, user, pk)
    given = set(body.data) & (CONTENT_FIELDS | {"submit"})
    data = {**_as_input(item), **body.data} if partial else dict(body.data)
    if not partial and "available_from" not in data:
        data["available_from"] = item.available_from.isoformat()
    d, category = _validate_listing(db, data, given, creating=False)
    for k in CONTENT_FIELDS - {"category"}:
        setattr(item, k, getattr(d, k))
    item.category_id = category.id
    item.category = category
    item.flagged_keywords = ", ".join(check_listing_text(db, category, item.title, item.description))
    photos = body.photos()
    changed = bool(CONTENT_FIELDS & given) or bool(photos)
    # a changed listing goes back to review (FR-03)
    if item.status in (A.ACTIVE, A.PAUSED, A.REJECTED) and changed:
        item.status, item.reject_reason = submitted_status(), ""
    elif item.status == A.DRAFT and "submit" in given and d.submit:
        item.status = submitted_status()
    _add_photos(db, item, photos)
    item.updated_at = now()
    db.commit()
    return _detail(request, db, user, item)


@router.put("/my/listings/{pk}/", tags=["my listings"])
def put_listing(pk: str, request: Request, body: Body = Depends(read_body), user=Depends(regular_user),
                db=Depends(get_db)):
    return _update(pk, request, body, user, db, partial=False)


@router.patch("/my/listings/{pk}/", tags=["my listings"])
def patch_listing(pk: str, request: Request, body: Body = Depends(read_body), user=Depends(regular_user),
                  db=Depends(get_db)):
    """Edit a listing. A changed active listing goes back to review."""
    return _update(pk, request, body, user, db, partial=True)


@router.delete("/my/listings/{pk}/", status_code=204, tags=["my listings"])
def delete_listing(pk: str, user=Depends(regular_user), db=Depends(get_db)):
    item = my_listing(db, user, pk)
    if db.scalar(select(exists().where(Booking.listing_id == item.id, Booking.status.in_(BookingStatus.IN_PROGRESS)))):
        raise ValidationError({"detail": "This item has a booking in progress and cannot be deleted. Pause it instead."})
    item.status = A.DELETED
    db.commit()
    return Response(status_code=204)


@router.post("/my/listings/{pk}/submit/", tags=["my listings"])
def submit_listing(pk: str, request: Request, user=Depends(regular_user), db=Depends(get_db)):
    """Send a draft or rejected listing for review."""
    item = my_listing(db, user, pk)
    if item.status not in (A.DRAFT, A.REJECTED):
        raise ValidationError({"detail": "Only drafts and rejected listings can be submitted."})
    check_listing_text(db, item.category, item.title, item.description)
    item.status, item.reject_reason = submitted_status(), ""
    db.commit()
    return _detail(request, db, user, item)


@router.post("/my/listings/{pk}/pause/", tags=["my listings"])
def pause_listing(pk: str, request: Request, user=Depends(regular_user), db=Depends(get_db)):
    item = my_listing(db, user, pk)
    if item.status != A.ACTIVE:
        raise ValidationError({"detail": "Only active listings can be paused."})
    item.status = A.PAUSED
    db.commit()
    return _detail(request, db, user, item)


@router.post("/my/listings/{pk}/resume/", tags=["my listings"])
def resume_listing(pk: str, request: Request, user=Depends(regular_user), db=Depends(get_db)):
    item = my_listing(db, user, pk)
    if item.status != A.PAUSED:
        raise ValidationError({"detail": "Only paused listings can be resumed."})
    item.status = A.ACTIVE
    db.commit()
    return _detail(request, db, user, item)


@router.post("/my/listings/{pk}/photos/", tags=["my listings"])
def add_photos(pk: str, request: Request, body: Body = Depends(read_body), user=Depends(regular_user),
               db=Depends(get_db)):
    item = my_listing(db, user, pk)
    photos = body.photos()
    if not photos:
        raise ValidationError({"photos": "Choose at least one photo."})
    _add_photos(db, item, photos)
    if item.status in (A.ACTIVE, A.PAUSED):
        item.status = submitted_status()
    item.updated_at = now()
    db.commit()
    return _detail(request, db, user, item)


@router.delete("/my/listings/{pk}/photos/{image_id}/", tags=["my listings"])
def delete_photo(pk: str, image_id: str, request: Request, user=Depends(regular_user), db=Depends(get_db)):
    item = my_listing(db, user, pk)
    img = next((i for i in item.images if i.id == uuid_or_404(image_id)), None)
    if img is None:
        raise NotFound("No ListingImage matches the given query.")
    delete_file(img.image)
    item.images.remove(img)
    db.commit()
    return _detail(request, db, user, item)


class BlockIn(BaseModel):
    start_date: date
    end_date: date


@router.get("/my/listings/{pk}/blocks/", tags=["my listings"])
def blocks(pk: str, user=Depends(regular_user), db=Depends(get_db)):
    """Dates you marked as not available."""
    return [block_json(b) for b in my_listing(db, user, pk).blocks]


@router.post("/my/listings/{pk}/blocks/", tags=["my listings"])
def add_block(pk: str, body: Body = Depends(read_body), user=Depends(regular_user), db=Depends(get_db)):
    item = my_listing(db, user, pk)
    d = parse(BlockIn, body.data)
    if d.end_date < d.start_date:
        raise ValidationError("The last day must be on or after the first day.")
    db.add(AvailabilityBlock(listing_id=item.id, start_date=d.start_date, end_date=d.end_date))
    db.commit()
    db.refresh(item)
    return [block_json(b) for b in item.blocks]


@router.delete("/my/listings/{pk}/blocks/{block_id}/", tags=["my listings"])
def delete_block(pk: str, block_id: str, user=Depends(regular_user), db=Depends(get_db)):
    item = my_listing(db, user, pk)
    b = next((b for b in item.blocks if b.id == uuid_or_404(block_id)), None)
    if b is None:
        raise NotFound("No AvailabilityBlock matches the given query.")
    item.blocks.remove(b)
    db.commit()
    return [block_json(b) for b in item.blocks]


# ====================================================================== favourites / recent

@router.get("/favourites/", tags=["favourites"])
def favourites(request: Request, user=Depends(current_user), db=Depends(get_db)):
    """UC-09: your saved items."""
    stmt = (card_stmt().join(Favourite, and_(Favourite.listing_id == Listing.id, Favourite.user_id == user.id))
            .where(Listing.status != A.DELETED).order_by(Favourite.created_at.desc()))
    v = V(request, db, user)
    return paginate(request, db, stmt, lambda i: listing_card(i, v))


@router.post("/favourites/", status_code=201, tags=["favourites"])
def add_favourite(body: Body = Depends(read_body), user=Depends(current_user), db=Depends(get_db)):
    """POST {"listing": id} to save an item."""
    item = db.get(Listing, uuid_or_404(body.data.get("listing"), NO_LISTING))
    if item is None or item.status == A.DELETED:
        raise NotFound(NO_LISTING)
    if not db.scalar(select(exists().where(Favourite.user_id == user.id, Favourite.listing_id == item.id))):
        db.add(Favourite(user_id=user.id, listing_id=item.id))
        db.commit()
    return {"listing": str(item.id), "is_favourite": True}


@router.delete("/favourites/{listing_id}/", status_code=204, tags=["favourites"])
def remove_favourite(listing_id: str, user=Depends(current_user), db=Depends(get_db)):
    fav = db.scalar(select(Favourite).where(Favourite.user_id == user.id,
                                            Favourite.listing_id == uuid_or_404(listing_id)))
    if fav:
        db.delete(fav)
        db.commit()
    return Response(status_code=204)


@router.get("/recent-views/", tags=["favourites"])
def recent_views(request: Request, user=Depends(current_user), db=Depends(get_db)):
    """The last 20 active items you opened."""
    stmt = (card_stmt().join(RecentView, and_(RecentView.listing_id == Listing.id, RecentView.user_id == user.id))
            .where(Listing.status == A.ACTIVE).order_by(RecentView.viewed_at.desc()).limit(20))
    v = V(request, db, user)
    return [listing_card(i, v) for i in db.scalars(stmt).unique()]

