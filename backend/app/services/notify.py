"""System settings, in-app notifications with push (FR-11), and the admin audit log."""
from decimal import Decimal

from sqlalchemy.orm import Session

from ..models import AuditLog, Notification, SystemSetting
from .push import send_push

# ---------------------------------------------------------------- settings


def setting(db: Session, key: str) -> str:
    row = db.get(SystemSetting, key)
    return row.value if row else SystemSetting.DEFAULTS[key][0]


def setting_decimal(db: Session, key: str) -> Decimal:
    return Decimal(setting(db, key))


def setting_int(db: Session, key: str) -> int:
    return int(Decimal(setting(db, key)))


# ---------------------------------------------------------------- notifications


def notify(db: Session, user, type, title, message, booking=None):
    """Store an in-app notification and push it to the user's phones (FCM)."""
    n = Notification(user_id=user.id, type=type, title=title, message=message,
                     booking_id=booking.id if booking is not None else None)
    db.add(n)
    send_push(db, user, title, message, {"type": type, "booking": str(booking.id) if booking is not None else ""})
    return n


_TARGET_TYPES = {"Listing": "listing", "User": "user", "Booking": "booking", "Dispute": "dispute",
                 "Category": "category", "ProhibitedItem": "rule", "Report": "report", "SystemSetting": "setting"}


def audit(db: Session, admin, action, target, details=None):
    name = type(target).__name__
    pk = target.key if name == "SystemSetting" else target.id
    log = AuditLog(admin_id=admin.id if admin else None, action=action,
                   target_type=_TARGET_TYPES.get(name, name.lower()), target_id=str(pk), details=details or {})
    db.add(log)
    return log
