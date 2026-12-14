"""/api/auth/: registration, login, tokens, profile, addresses, push token
(UC-01 to UC-04)."""
import re
import uuid

from fastapi import APIRouter, Depends, Request, Response
from pydantic import BaseModel, field_validator, model_validator
from sqlalchemy import delete, exists, or_, select, update

from ..common import Body, Coord, OptText, Text, parse, read_body, uuid_or_404
from ..db import get_db
from ..errors import NotFound, ValidationError
from ..files import delete_file, save_image
from ..models import (
    Address, Booking, BookingStatus, DeviceToken, Favourite, Listing, ListingStatus, RecentView, Role, User,
    UserStatus,
)
from ..security import (
    check_password, current_user, hash_password, login, regular_user, revoke_all_tokens,
    revoke_refresh, rotate_refresh, throttle, tokens_for, validate_password,
)
from ..serializers import V, address_json, user_json

router = APIRouter(prefix="/api/auth", tags=["auth"])

EMAIL = re.compile(r"^[^@\s]+@[^@\s]+\.[^@\s]+$")


def _email(v):
    v = (v or "").strip().lower()
    if not EMAIL.match(v):
        raise ValueError("Enter a valid email address.")
    return v


class RegisterIn(BaseModel):
    email: Text
    password: str
    full_name: Text
    phone: Text

    _e = field_validator("email")(lambda cls, v: _email(v))

    @field_validator("full_name")
    @classmethod
    def _name(cls, v):
        if len(v) > 100:
            raise ValueError("Ensure this field has no more than 100 characters.")
        return v

    @field_validator("phone")
    @classmethod
    def _phone(cls, v):
        if len([c for c in v if c.isdigit()]) < 10 or len(v) > 20:
            raise ValueError("Enter a valid phone number.")
        return v


class LoginIn(BaseModel):
    email: Text
    password: str


class RefreshIn(BaseModel):
    refresh: Text


class ChangePasswordIn(BaseModel):
    old_password: str
    new_password: str


class DeleteIn(BaseModel):
    password: str


class ProfileIn(BaseModel):
    full_name: Text | None = None
    phone: OptText | None = None


class AddressIn(BaseModel):
    label: Text
    address_text: Text
    area_text: OptText = ""
    latitude: Coord | None = None
    longitude: Coord | None = None
    is_default: bool = False


class DeviceIn(BaseModel):
    fcm_token: Text


def auth_response(request, db, user):
    pair = tokens_for(db, user)
    db.commit()
    return {"user": user_json(user, V(request, db, user)), **pair}


@router.post("/register/", status_code=201, dependencies=[Depends(throttle("auth", "THROTTLE_AUTH"))])
def register(request: Request, body: Body = Depends(read_body), db=Depends(get_db)):
    """UC-01: anyone registers with name, email, phone and password. Returns tokens and the user."""
    d = parse(RegisterIn, body.data)
    if db.scalar(select(exists().where(User.email == d.email))):
        raise ValidationError({"email": "An account with this email already exists."})
    validate_password(d.password, d.email, d.full_name)
    user = User(email=d.email, password=hash_password(d.password), full_name=d.full_name, phone=d.phone,
                role=Role.USER)
    db.add(user)
    db.flush()
    return auth_response(request, db, user)


@router.post("/login/", dependencies=[Depends(throttle("auth", "THROTTLE_AUTH"))])
def do_login(request: Request, body: Body = Depends(read_body), db=Depends(get_db)):
    """UC-02. Rate limited. Suspended accounts cannot log in."""
    d = parse(LoginIn, body.data)
    user = login(db, d.email, d.password)
    return auth_response(request, db, user)


@router.post("/token/refresh/")
def refresh(body: Body = Depends(read_body), db=Depends(get_db)):
    """New access token. The refresh token rotates on every use; using an
    old one again ends every session of that user."""
    d = parse(RefreshIn, body.data)
    return rotate_refresh(db, d.refresh)


@router.post("/logout/", status_code=205)
def logout(body: Body = Depends(read_body), user=Depends(current_user), db=Depends(get_db)):
    """Cancel the refresh token so it cannot be used again."""
    d = parse(RefreshIn, body.data)
    revoke_refresh(db, d.refresh)
    return Response(status_code=205)


@router.get("/me/")
def me(request: Request, user=Depends(current_user), db=Depends(get_db)):
    """UC-03: your profile."""
    return user_json(user, V(request, db, user))


@router.patch("/me/")
def edit_me(request: Request, body: Body = Depends(read_body), user=Depends(current_user), db=Depends(get_db)):
    """UC-03: edit name, phone and photo (multipart for the photo)."""
    d = parse(ProfileIn, body.data)
    if "full_name" in d.model_fields_set:
        if d.full_name is None:
            raise ValidationError({"full_name": "This field may not be null."})
        user.full_name = d.full_name
    if "phone" in d.model_fields_set:
        user.phone = d.phone or ""
    photos = body.photos("photo")
    if photos:
        old = user.photo
        user.photo = save_image(photos[0], "avatars")
        delete_file(old)
    elif "photo" in body.data and body.data["photo"] is None:
        delete_file(user.photo)
        user.photo = None
    db.commit()
    return user_json(user, V(request, db, user))


@router.delete("/me/", status_code=204)
def delete_me(body: Body = Depends(read_body), user=Depends(current_user), db=Depends(get_db)):
    """UC-04: delete your account (with your password). Bookings and
    payments stay in the history, without your personal data."""
    d = parse(DeleteIn, body.data)
    if not check_password(d.password, user.password):
        raise ValidationError({"password": "Password is wrong."})
    if user.is_admin:
        raise ValidationError({"detail": "Admin accounts are removed by another admin."})
    busy = db.scalar(select(exists().where(
        Booking.status.in_(BookingStatus.IN_PROGRESS),
        or_(Booking.renter_id == user.id, Booking.listing_id.in_(select(Listing.id).where(Listing.owner_id == user.id))))))
    if busy:
        raise ValidationError({"detail": "You have a booking in progress. Finish or cancel it first."})
    db.execute(update(Listing).where(Listing.owner_id == user.id).values(status=ListingStatus.DELETED))
    for model in (Address, DeviceToken, Favourite, RecentView):
        db.execute(delete(model).where(model.user_id == user.id))
    user.status = UserStatus.DELETED
    user.email = f"deleted-{user.id.hex}@deleted.rentease"
    user.full_name, user.phone = "Deleted user", ""
    delete_file(user.photo)
    user.photo = None
    user.password = "!" + uuid.uuid4().hex  # can never match
    revoke_all_tokens(db, user)
    db.commit()
    return Response(status_code=204)


@router.post("/change-password/")
def change_password(request: Request, body: Body = Depends(read_body), user=Depends(current_user),
                    db=Depends(get_db)):
    """Ends every other session and returns new tokens."""
    d = parse(ChangePasswordIn, body.data)
    if not check_password(d.old_password, user.password):
        raise ValidationError({"old_password": "Current password is wrong."})
    try:
        validate_password(d.new_password, user.email, user.full_name)
    except ValidationError as e:
        raise ValidationError({"new_password": e.detail["password"]})
    user.password = hash_password(d.new_password)
    revoke_all_tokens(db, user)
    return auth_response(request, db, user)


@router.post("/device-token/", status_code=204)
def device_token(body: Body = Depends(read_body), user=Depends(current_user), db=Depends(get_db)):
    """Register the phone's FCM token for push notifications."""
    d = parse(DeviceIn, body.data)
    row = db.scalar(select(DeviceToken).where(DeviceToken.fcm_token == d.fcm_token))
    if row:
        row.user_id = user.id
    else:
        db.add(DeviceToken(user_id=user.id, fcm_token=d.fcm_token))
    db.commit()
    return Response(status_code=204)


# ---------------------------------------------------------------- addresses

def _check_coords(lat, lng):
    if (lat is None) != (lng is None):
        raise ValidationError("Give both latitude and longitude, or neither.")
    if lat is not None and not (-90 <= lat <= 90 and -180 <= lng <= 180):
        raise ValidationError("Coordinates are out of range.")


def _only_default(db, user, keep):
    """One default address: a new default replaces the old one, and with
    no other default this one becomes it."""
    db.flush()
    others = [Address.user_id == user.id, Address.id != keep.id]
    if keep.is_default:
        db.execute(update(Address).where(*others).values(is_default=False))
    elif not db.scalar(select(exists().where(*others, Address.is_default.is_(True)))):
        keep.is_default = True


def _my_address(db, user, pk):
    a = db.get(Address, uuid_or_404(pk))
    if a is None or a.user_id != user.id:
        raise NotFound()
    return a


@router.get("/addresses/")
def addresses(user=Depends(regular_user), db=Depends(get_db)):
    """UC-03: saved pickup addresses."""
    rows = db.scalars(select(Address).where(Address.user_id == user.id)
                      .order_by(Address.is_default.desc(), Address.label))
    return [address_json(a) for a in rows]


@router.post("/addresses/", status_code=201)
def add_address(body: Body = Depends(read_body), user=Depends(regular_user), db=Depends(get_db)):
    d = parse(AddressIn, body.data)
    _check_coords(d.latitude, d.longitude)
    a = Address(user_id=user.id, **d.model_dump())
    db.add(a)
    db.flush()
    _only_default(db, user, a)
    db.commit()
    return address_json(a)


@router.get("/addresses/{pk}/")
def get_address(pk: str, user=Depends(regular_user), db=Depends(get_db)):
    return address_json(_my_address(db, user, pk))


def _edit_address(pk, body, user, db, partial):
    a = _my_address(db, user, pk)
    if partial:
        merged = {**address_json(a), **body.data}
        merged.pop("id", None)
        d = parse(AddressIn, merged)
    else:
        d = parse(AddressIn, body.data)
    _check_coords(d.latitude, d.longitude)
    for k, val in d.model_dump().items():
        setattr(a, k, val)
    _only_default(db, user, a)
    db.commit()
    return address_json(a)


@router.put("/addresses/{pk}/")
def put_address(pk: str, body: Body = Depends(read_body), user=Depends(regular_user), db=Depends(get_db)):
    return _edit_address(pk, body, user, db, partial=False)


@router.patch("/addresses/{pk}/")
def patch_address(pk: str, body: Body = Depends(read_body), user=Depends(regular_user), db=Depends(get_db)):
    return _edit_address(pk, body, user, db, partial=True)


@router.delete("/addresses/{pk}/", status_code=204)
def delete_address(pk: str, user=Depends(regular_user), db=Depends(get_db)):
    db.delete(_my_address(db, user, pk))
    db.commit()
    return Response(status_code=204)

