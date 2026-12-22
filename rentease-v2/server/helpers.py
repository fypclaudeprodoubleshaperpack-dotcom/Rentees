"""
Small helpers used by many files: settings, notifications, the audit log,
saving photos and turning database rows into JSON for the app.
"""
import io
import math
import uuid
from pathlib import Path

from fastapi import HTTPException, UploadFile
from PIL import Image
from sqlalchemy.orm import Session

from models import AuditLog, Booking, Listing, Notification, SystemSetting, User

UPLOAD_DIR = Path(__file__).parent / "uploads"
UPLOAD_DIR.mkdir(exist_ok=True)

# default values of the system settings (the admin can change them)
DEFAULT_SETTINGS = {
    "service_fee_rate": "0.10",        # 10% platform fee
    "request_expiry_hours": "24",      # owner must answer within this time
    "payment_expiry_hours": "2",       # renter must pay within this time after approval
    "dispute_window_hours": "48",      # time to raise a dispute after return
}


def get_setting(db: Session, key: str) -> str:
    row = db.get(SystemSetting, key)
    return row.value if row else DEFAULT_SETTINGS[key]


def notify(db: Session, user_id, type_: str, message: str):
    """In-app notification (FR-11). Saved now, sent with the next commit."""
    db.add(Notification(user_id=user_id, type=type_, message=message))


def audit(db: Session, admin: User, action: str, target_type: str, target_id, details=None):
    """Every admin action is written to the audit log (FR-10.6)."""
    db.add(AuditLog(admin_id=admin.user_id, action=action, target_type=target_type,
                    target_id=str(target_id), details=details))


def get_or_404(db: Session, model, id_):
    try:
        row = db.get(model, uuid.UUID(str(id_)))
    except ValueError:
        row = None
    if row is None:
        raise HTTPException(404, "Not found.")
    return row


async def save_photo(file: UploadFile) -> str:
    """Check the photo, make it smaller and save it. Returns its web address (FR-03.2)."""
    if file.content_type not in ("image/jpeg", "image/png", "image/webp"):
        raise HTTPException(400, "Only JPG, PNG or WEBP photos are allowed.")
    data = await file.read()
    if len(data) > 5 * 1024 * 1024:
        raise HTTPException(400, "Photo is too big (max 5 MB).")
    try:
        image = Image.open(io.BytesIO(data)).convert("RGB")
    except Exception:
        raise HTTPException(400, "This file is not a valid photo.")
    image.thumbnail((1200, 1200))
    name = f"{uuid.uuid4().hex}.jpg"
    image.save(UPLOAD_DIR / name, "JPEG", quality=82)
    return f"/uploads/{name}"


def distance_km(lat1, lng1, lat2, lng2) -> float:
    """Straight-line distance between two points on Earth (haversine formula)."""
    r = 6371
    p1, p2 = math.radians(lat1), math.radians(lat2)
    dp, dl = math.radians(lat2 - lat1), math.radians(lng2 - lng1)
    a = math.sin(dp / 2) ** 2 + math.cos(p1) * math.cos(p2) * math.sin(dl / 2) ** 2
    return 2 * r * math.asin(math.sqrt(a))


def money(value) -> float:
    return float(value) if value is not None else 0.0


# ---------- rows to JSON ----------

def user_json(user: User) -> dict:
    return {"user_id": str(user.user_id), "full_name": user.full_name, "email": user.email,
            "phone": user.phone, "role": user.role, "photo_url": user.photo_url,
            "avg_rating": money(user.avg_rating) if user.avg_rating else None}


def listing_json(listing: Listing, exact_location: bool = False) -> dict:
    data = {
        "listing_id": str(listing.listing_id),
        "owner_id": str(listing.owner_id),
        "owner_name": listing.owner.full_name,
        "owner_rating": money(listing.owner.avg_rating) if listing.owner.avg_rating else None,
        "category_id": listing.category_id,
        "category": listing.category.name,
        "title": listing.title,
        "description": listing.description,
        "condition": listing.condition,
        "daily_rate": money(listing.daily_rate),
        "deposit": money(listing.deposit),
        "area_text": listing.area_text,
        # rounded location: about 1 km, so the exact address stays hidden (FR-05.5)
        "lat": round(listing.pickup_lat, 2),
        "lng": round(listing.pickup_lng, 2),
        "available_from": listing.available_from.isoformat(),
        "available_to": listing.available_to.isoformat() if listing.available_to else None,
        "status": listing.status,
        "reject_reason": listing.reject_reason,
        "avg_rating": money(listing.avg_rating) if listing.avg_rating else None,
        "images": [img.url for img in listing.images],
    }
    if exact_location:
        data["lat"], data["lng"] = listing.pickup_lat, listing.pickup_lng
    return data


def booking_json(booking: Booking, me: User) -> dict:
    listing = booking.listing
    # exact pickup point only after payment (FR-05.5)
    show_exact = booking.status in ("confirmed", "active", "returned", "disputed", "completed")
    return {
        "booking_id": str(booking.booking_id),
        "listing": listing_json(listing, exact_location=show_exact),
        "renter_id": str(booking.renter_id),
        "renter_name": booking.renter.full_name,
        "renter_phone": booking.renter.phone if show_exact else None,
        "owner_phone": listing.owner.phone if show_exact else None,
        "i_am_owner": listing.owner_id == me.user_id,
        "start_date": booking.start_date.isoformat(),
        "end_date": booking.end_date.isoformat(),
        "days": booking.days,
        "daily_rate": money(booking.daily_rate),
        "rental_fee": money(booking.rental_fee),
        "service_fee": money(booking.service_fee),
        "deposit": money(booking.deposit),
        "total_amount": money(booking.total_amount),
        "status": booking.status,
        "payment_due_at": booking.payment_due_at.isoformat() if booking.payment_due_at else None,
        "is_late": booking.is_late,
        "note": booking.note,
        "created_at": booking.created_at.isoformat(),
    }
