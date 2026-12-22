"""
Accounts: register, login, logout, profile, addresses, delete account (UC-01 to UC-04).
"""
from fastapi import APIRouter, Depends, File, HTTPException, Request, UploadFile
from pydantic import BaseModel, Field
from sqlalchemy.orm import Session

from database import get_db
from helpers import get_or_404, save_photo, user_json
from models import Address, Booking, DeviceToken, Listing, RefreshToken, User
from security import (cancel_refresh_token, check_password, current_user, hash_password,
                      login_tokens, rate_limit, use_refresh_token)

router = APIRouter(prefix="/api", tags=["Accounts"])

EMAIL = r"^[^@\s]+@[^@\s]+\.[^@\s]+$"   # something@something.something


class RegisterForm(BaseModel):
    full_name: str = Field(min_length=2, max_length=100)
    email: str = Field(pattern=EMAIL)
    phone: str = Field(min_length=7, max_length=20)
    password: str = Field(min_length=8)


class LoginForm(BaseModel):
    email: str = Field(pattern=EMAIL)
    password: str


class TokenForm(BaseModel):
    refresh_token: str


class ProfileForm(BaseModel):
    full_name: str = Field(min_length=2, max_length=100)
    phone: str = Field(min_length=7, max_length=20)


class AddressForm(BaseModel):
    label: str = Field(min_length=1, max_length=40)
    address_text: str
    lat: float
    lng: float
    is_default: bool = False


@router.post("/auth/register")
def register(form: RegisterForm, db: Session = Depends(get_db)):
    if form.password.isdigit():
        raise HTTPException(400, "Password must not be only numbers.")
    email = form.email.lower()
    if db.query(User).filter_by(email=email).first():
        raise HTTPException(400, "This email is already registered.")
    user = User(full_name=form.full_name, email=email, phone=form.phone,
                password_hash=hash_password(form.password))
    db.add(user)
    db.commit()
    return {"user": user_json(user), **login_tokens(db, user)}


@router.post("/auth/login")
def login(form: LoginForm, request: Request, db: Session = Depends(get_db)):
    rate_limit(f"login:{request.client.host}", max_calls=10, seconds=60)
    user = db.query(User).filter_by(email=form.email.lower()).first()
    if user is None or user.status == "deleted" or not check_password(form.password, user.password_hash):
        raise HTTPException(401, "Wrong email or password.")
    if user.status == "suspended":
        raise HTTPException(403, "This account is suspended. Please contact support.")
    return {"user": user_json(user), **login_tokens(db, user)}


@router.post("/auth/refresh")
def refresh(form: TokenForm, db: Session = Depends(get_db)):
    return use_refresh_token(db, form.refresh_token)


@router.post("/auth/logout")
def logout(form: TokenForm, db: Session = Depends(get_db)):
    cancel_refresh_token(db, form.refresh_token)
    return {"ok": True}


@router.get("/me")
def my_profile(me: User = Depends(current_user)):
    return user_json(me)


@router.put("/me")
def update_profile(form: ProfileForm, me: User = Depends(current_user), db: Session = Depends(get_db)):
    me.full_name, me.phone = form.full_name, form.phone
    db.add(me)
    db.commit()
    return user_json(me)


@router.post("/me/photo")
async def update_photo(photo: UploadFile = File(...), me: User = Depends(current_user),
                       db: Session = Depends(get_db)):
    me.photo_url = await save_photo(photo)
    db.add(me)
    db.commit()
    return user_json(me)


@router.delete("/me")
def delete_account(me: User = Depends(current_user), db: Session = Depends(get_db)):
    """Allowed only when no booking is in progress (FR-01.10)."""
    in_progress = ("requested", "approved", "confirmed", "active", "returned", "disputed")
    busy = db.query(Booking).join(Listing).filter(
        Booking.status.in_(in_progress),
        (Booking.renter_id == me.user_id) | (Listing.owner_id == me.user_id)).first()
    if busy:
        raise HTTPException(400, "You have a booking in progress. Finish or cancel it first.")
    db.query(Listing).filter_by(owner_id=me.user_id).update({"status": "deleted"})
    db.query(RefreshToken).filter_by(user_id=me.user_id).update({"revoked": True})
    me.status = "deleted"
    me.email = f"deleted-{me.user_id}@deleted"
    db.add(me)
    db.commit()
    return {"ok": True}


# ---------- saved pickup addresses (FR-01.9) ----------

def address_json(a: Address) -> dict:
    return {"address_id": str(a.address_id), "label": a.label, "address_text": a.address_text,
            "lat": a.lat, "lng": a.lng, "is_default": a.is_default}


@router.get("/me/addresses")
def my_addresses(me: User = Depends(current_user), db: Session = Depends(get_db)):
    return [address_json(a) for a in db.query(Address).filter_by(user_id=me.user_id)]


@router.post("/me/addresses")
def add_address(form: AddressForm, me: User = Depends(current_user), db: Session = Depends(get_db)):
    if form.is_default:
        db.query(Address).filter_by(user_id=me.user_id).update({"is_default": False})
    address = Address(user_id=me.user_id, **form.model_dump())
    db.add(address)
    db.commit()
    return address_json(address)


@router.put("/me/addresses/{address_id}")
def edit_address(address_id: str, form: AddressForm, me: User = Depends(current_user),
                 db: Session = Depends(get_db)):
    address = get_or_404(db, Address, address_id)
    if address.user_id != me.user_id:
        raise HTTPException(403, "Not your address.")
    if form.is_default:
        db.query(Address).filter_by(user_id=me.user_id).update({"is_default": False})
    for key, value in form.model_dump().items():
        setattr(address, key, value)
    db.commit()
    return address_json(address)


@router.delete("/me/addresses/{address_id}")
def delete_address(address_id: str, me: User = Depends(current_user), db: Session = Depends(get_db)):
    address = get_or_404(db, Address, address_id)
    if address.user_id != me.user_id:
        raise HTTPException(403, "Not your address.")
    db.delete(address)
    db.commit()
    return {"ok": True}


class DeviceForm(BaseModel):
    fcm_token: str


@router.post("/me/device-token")
def save_device_token(form: DeviceForm, me: User = Depends(current_user), db: Session = Depends(get_db)):
    """Phone token for Firebase push notifications."""
    row = db.query(DeviceToken).filter_by(fcm_token=form.fcm_token).first()
    if row is None:
        db.add(DeviceToken(user_id=me.user_id, fcm_token=form.fcm_token))
        db.commit()
    return {"ok": True}
