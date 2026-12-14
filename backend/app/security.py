"""Passwords, JWT access tokens with refresh-token rotation, the current
user, and rate limits.

* Passwords: PBKDF2-SHA256 with a random salt (Python standard library).
* Access tokens live 15 minutes. Refresh tokens are stored by id (jti) and
  rotate: each use revokes the old one and issues a new one. Using a
  revoked refresh token again is treated as theft and ends every session
  of that user.
"""
import base64
import hashlib
import hmac
import secrets
import time
import uuid
from collections import defaultdict, deque
from threading import Lock

import jwt
from fastapi import Depends, Request
from sqlalchemy import select, update
from sqlalchemy.orm import Session

from .config import settings
from .db import get_db, now
from .errors import NotAuthenticated, PermissionDenied, Throttled, ValidationError
from .models import RefreshToken, User, UserStatus

ALGORITHM = "HS256"

# ---------------------------------------------------------------- passwords

COMMON_PASSWORDS = set("""
password password1 password123 12345678 123456789 1234567890 qwerty123 qwertyuiop iloveyou
admin123 welcome1 letmein1 abc12345 11111111 00000000 pakistan pakistan123 football cricket123
""".split())


def hash_password(raw, iterations=None):
    iterations = iterations or settings.PASSWORD_ITERATIONS
    salt = secrets.token_hex(12)
    dk = hashlib.pbkdf2_hmac("sha256", raw.encode(), salt.encode(), iterations)
    return f"pbkdf2_sha256${iterations}${salt}${base64.b64encode(dk).decode()}"


def check_password(raw, hashed):
    try:
        algo, iterations, salt, digest = hashed.split("$", 3)
    except (ValueError, AttributeError):
        return False
    if algo != "pbkdf2_sha256":
        return False
    dk = hashlib.pbkdf2_hmac("sha256", raw.encode(), salt.encode(), int(iterations))
    return hmac.compare_digest(base64.b64encode(dk).decode(), digest)


def validate_password(raw, email="", full_name=""):
    """Raises ValidationError({"password": [...]}) for weak passwords."""
    problems = []
    if len(raw) < 8:
        problems.append("This password is too short. It must contain at least 8 characters.")
    if raw.isdigit():
        problems.append("This password is entirely numeric.")
    if raw.lower() in COMMON_PASSWORDS:
        problems.append("This password is too common.")
    local = (email or "").split("@")[0].lower()
    if len(local) >= 4 and local in raw.lower():
        problems.append("The password is too similar to the email.")
    if problems:
        raise ValidationError({"password": problems})


# ---------------------------------------------------------------- tokens

def _encode(payload, lifetime):
    t = int(time.time())
    return jwt.encode({**payload, "iat": t, "exp": t + int(lifetime.total_seconds())},
                      settings.SECRET_KEY, algorithm=ALGORITHM)


def decode(token, verify_exp=True):
    return jwt.decode(token, settings.SECRET_KEY, algorithms=[ALGORITHM],
                      options={"verify_exp": verify_exp})


def tokens_for(db: Session, user: User):
    """A new access + refresh pair. The refresh token is recorded."""
    jti = uuid.uuid4().hex
    db.add(RefreshToken(jti=jti, user_id=user.id, expires_at=now() + settings.REFRESH_TOKEN_LIFETIME))
    refresh = _encode({"token_type": "refresh", "user_id": str(user.id), "jti": jti}, settings.REFRESH_TOKEN_LIFETIME)
    access = _encode({"token_type": "access", "user_id": str(user.id), "jti": uuid.uuid4().hex},
                     settings.ACCESS_TOKEN_LIFETIME)
    return {"refresh": refresh, "access": access}


def revoke_all_tokens(db: Session, user: User):
    """Log the user out everywhere (refresh tokens; access tokens end within minutes
    and are refused at once for suspended or deleted users)."""
    db.execute(update(RefreshToken).where(RefreshToken.user_id == user.id, RefreshToken.revoked_at.is_(None))
               .values(revoked_at=now()))


def rotate_refresh(db: Session, raw: str):
    """Use a refresh token: returns a new pair, or raises 401."""
    expired = NotAuthenticated("Session expired. Please log in again.")
    try:
        payload = decode(raw)
    except jwt.ExpiredSignatureError:
        raise expired
    except jwt.InvalidTokenError:
        # an old token that is also badly signed or expired: still check reuse
        raise expired
    if payload.get("token_type") != "refresh":
        raise expired
    row = db.get(RefreshToken, payload.get("jti"))
    user = db.get(User, uuid.UUID(payload["user_id"])) if payload.get("user_id") else None
    if row is None or user is None:
        raise expired
    if row.revoked_at is not None:
        # reuse of a rotated token: someone else may have it
        revoke_all_tokens(db, user)
        db.commit()
        raise expired
    if not user.is_active:
        raise expired
    row.revoked_at = now()
    pair = tokens_for(db, user)
    db.commit()
    return pair


def revoke_refresh(db: Session, raw: str):
    try:
        payload = decode(raw, verify_exp=False)
    except jwt.InvalidTokenError:
        return
    row = db.get(RefreshToken, payload.get("jti"))
    if row and row.revoked_at is None:
        row.revoked_at = now()
        db.commit()


# ---------------------------------------------------------------- current user

def _bearer(request: Request):
    h = request.headers.get("Authorization", "")
    if h.startswith("Bearer "):
        return h[7:].strip()
    return None


def optional_user(request: Request, db: Session = Depends(get_db)) -> User | None:
    token = _bearer(request)
    if not token:
        return None
    try:
        payload = decode(token)
    except jwt.ExpiredSignatureError:
        raise NotAuthenticated("Token expired")
    except jwt.InvalidTokenError:
        raise NotAuthenticated("Given token not valid for any token type")
    if payload.get("token_type") != "access":
        raise NotAuthenticated("Given token not valid for any token type")
    user = db.get(User, uuid.UUID(payload["user_id"]))
    if user is None:
        raise NotAuthenticated("User not found")
    if not user.is_active:
        raise NotAuthenticated("User is inactive")
    request.state.user = user
    return user


def current_user(user: User | None = Depends(optional_user)) -> User:
    if user is None:
        raise NotAuthenticated()
    return user


def regular_user(user: User = Depends(current_user)) -> User:
    """A normal (owner / renter) account. Admins manage the platform only."""
    if user.is_admin:
        raise PermissionDenied("This is for owner and renter accounts.")
    return user


def admin_user(user: User = Depends(current_user)) -> User:
    if not user.is_admin:
        raise PermissionDenied("Admin access only.")
    return user


def login(db: Session, email: str, password: str) -> User:
    email = (email or "").strip().lower()
    user = db.scalar(select(User).where(User.email == email))
    if user is None or not check_password(password or "", user.password):
        raise ValidationError("Invalid email or password.")
    if user.status == UserStatus.SUSPENDED:
        raise ValidationError("Your account is suspended. Contact support.")
    if user.status == UserStatus.DELETED:
        raise ValidationError("Invalid email or password.")
    user.last_login = now()
    return user


# ---------------------------------------------------------------- rate limits

_PERIODS = {"s": 1, "sec": 1, "m": 60, "min": 60, "h": 3600, "hour": 3600, "d": 86400, "day": 86400}
_hits: dict = defaultdict(deque)
_lock = Lock()


def _parse(rate):
    n, period = rate.split("/")
    return int(n), _PERIODS[period]


def reset_throttles():
    with _lock:
        _hits.clear()


def throttle(scope: str, rate_setting: str):
    """Dependency: at most `rate` requests per user (or address) in the period."""

    def check(request: Request):
        rate = getattr(settings, rate_setting)
        if not rate:
            return
        limit, period = _parse(rate)
        user = getattr(request.state, "user", None)
        ident = f"user:{user.id}" if user else f"ip:{request.client.host if request.client else '-'}"
        key = (scope, ident)
        t = time.monotonic()
        with _lock:
            q = _hits[key]
            while q and q[0] <= t - period:
                q.popleft()
            if len(q) >= limit:
                wait = int(period - (t - q[0])) + 1
                raise Throttled(f"Request was throttled. Expected available in {wait} seconds.",
                                headers={"Retry-After": str(wait)})
            q.append(t)

    return check
