"""
Passwords, login tokens and "who is calling" checks.

- Passwords are saved as salted hashes (FR-01.2).
- Login gives a short access token (15 minutes) and a refresh token (FR-01.4).
- Each refresh token works only once (FR-01.5). If an old one is used again,
  every token of that login is cancelled, because it was probably stolen.
"""
import hashlib
import os
import secrets
import time
import uuid
from datetime import datetime, timedelta

import jwt
from fastapi import Depends, HTTPException, Request
from sqlalchemy.orm import Session

from database import get_db
from models import RefreshToken, User

SECRET_KEY = os.getenv("SECRET_KEY", "change-this-secret-key-before-deployment")
ACCESS_MINUTES = 15
REFRESH_DAYS = 30


# ---------- passwords ----------

def hash_password(password: str) -> str:
    salt = secrets.token_hex(16)
    digest = hashlib.pbkdf2_hmac("sha256", password.encode(), salt.encode(), 200_000)
    return f"{salt}${digest.hex()}"


def check_password(password: str, saved: str) -> bool:
    salt, digest = saved.split("$")
    new_digest = hashlib.pbkdf2_hmac("sha256", password.encode(), salt.encode(), 200_000)
    return secrets.compare_digest(new_digest.hex(), digest)


# ---------- tokens ----------

def make_access_token(user: User, minutes: int = ACCESS_MINUTES) -> str:
    data = {"sub": str(user.user_id), "role": user.role,
            "exp": datetime.now().astimezone() + timedelta(minutes=minutes)}
    return jwt.encode(data, SECRET_KEY, algorithm="HS256")


def _hash(token: str) -> str:
    return hashlib.sha256(token.encode()).hexdigest()


def make_refresh_token(db: Session, user: User, family_id=None) -> str:
    token = secrets.token_urlsafe(40)
    db.add(RefreshToken(user_id=user.user_id, token_hash=_hash(token),
                        family_id=family_id or uuid.uuid4(),
                        expires_at=datetime.now() + timedelta(days=REFRESH_DAYS)))
    return token


def login_tokens(db: Session, user: User, family_id=None) -> dict:
    refresh = make_refresh_token(db, user, family_id)
    db.commit()
    return {"access_token": make_access_token(user), "refresh_token": refresh}


def use_refresh_token(db: Session, token: str) -> dict:
    """Swap an old refresh token for a new pair (rotation)."""
    row = db.query(RefreshToken).filter_by(token_hash=_hash(token)).first()
    if row is None:
        raise HTTPException(401, "Please log in again.")
    if row.used_at or row.revoked:
        # someone used an old token again: cancel the whole login
        db.query(RefreshToken).filter_by(family_id=row.family_id).update({"revoked": True})
        db.commit()
        raise HTTPException(401, "Please log in again.")
    if row.expires_at < datetime.now():
        raise HTTPException(401, "Session expired. Please log in again.")
    user = db.get(User, row.user_id)
    if user.status != "active":
        raise HTTPException(403, "This account is suspended.")
    row.used_at = datetime.now()
    return login_tokens(db, user, row.family_id)


def cancel_refresh_token(db: Session, token: str):
    db.query(RefreshToken).filter_by(token_hash=_hash(token)).update({"revoked": True})
    db.commit()


# ---------- who is calling ----------

def _user_from_token(token: str, db: Session) -> User | None:
    try:
        data = jwt.decode(token, SECRET_KEY, algorithms=["HS256"])
    except jwt.PyJWTError:
        return None
    user = db.get(User, uuid.UUID(data["sub"]))
    if user is None or user.status != "active":
        return None
    return user


def _bearer(request: Request) -> str | None:
    header = request.headers.get("Authorization", "")
    return header[7:] if header.startswith("Bearer ") else None


def current_user(request: Request, db: Session = Depends(get_db)) -> User:
    """Use in an API route when the user must be logged in."""
    token = _bearer(request)
    user = _user_from_token(token, db) if token else None
    if user is None:
        raise HTTPException(401, "Please log in.")
    return user


def optional_user(request: Request, db: Session = Depends(get_db)) -> User | None:
    """Use when logging in is optional (for example browsing listings)."""
    token = _bearer(request)
    return _user_from_token(token, db) if token else None


def admin_from_cookie(request: Request, db: Session) -> User | None:
    """The admin web pages keep the token in a cookie."""
    token = request.cookies.get("admin_token")
    user = _user_from_token(token, db) if token else None
    return user if user and user.role == "admin" else None


# ---------- rate limit (FR-02.3) ----------

_hits: dict[str, list[float]] = {}


def rate_limit(key: str, max_calls: int, seconds: int):
    """Allow at most max_calls for this key in the last few seconds."""
    now = time.time()
    recent = [t for t in _hits.get(key, []) if now - t < seconds]
    if len(recent) >= max_calls:
        raise HTTPException(429, "Too many tries. Please wait a minute and try again.")
    recent.append(now)
    _hits[key] = recent
