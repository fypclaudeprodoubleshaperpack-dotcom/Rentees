"""Push notifications through Firebase Cloud Messaging (FR-11).

Every notification is also stored in the database and shown in the app's
notification list, which always works. Pushing to phones needs a Firebase
project: set FIREBASE_CREDENTIALS to the path of its service-account JSON
file. Without it, pushes are only written to the log (NFR-09: graceful
degradation).
"""
import logging
from pathlib import Path

from sqlalchemy import delete, select

from ..config import settings
from ..models import DeviceToken

log = logging.getLogger("rentease.push")

_app = None
_tried = False


def firebase():
    """The firebase-admin app, or None when Firebase is not configured."""
    global _app, _tried
    if _tried:
        return _app
    _tried = True
    path = settings.FIREBASE_CREDENTIALS
    if not path:
        log.info("FIREBASE_CREDENTIALS not set: push notifications are only logged")
        return None
    if not Path(path).is_file():
        log.warning("FIREBASE_CREDENTIALS file not found: %s (push is only logged)", path)
        return None
    try:
        import firebase_admin
        from firebase_admin import credentials

        _app = firebase_admin.initialize_app(credentials.Certificate(path), name="rentease")
        log.info("Firebase Cloud Messaging is on")
    except Exception:
        log.exception("Firebase could not start (push is only logged)")
        _app = None
    return _app


def send_push(db, user, title, message, data=None):
    """Send to all of the user's devices. Returns how many were sent.
    Tokens that Firebase reports as no longer valid are removed."""
    tokens = list(db.scalars(select(DeviceToken.fcm_token).where(DeviceToken.user_id == user.id)))
    if not tokens:
        return 0
    app = firebase()
    if app is None:
        log.info("push to user %s (%d device(s)): %s", user.id, len(tokens), title)
        return 0
    try:
        from firebase_admin import messaging

        msg = messaging.MulticastMessage(
            tokens=tokens,
            notification=messaging.Notification(title=title, body=message),
            data={k: str(v) for k, v in (data or {}).items()},
            android=messaging.AndroidConfig(priority="high"),
        )
        result = messaging.send_each_for_multicast(msg, app=app)
        dead = [
            tokens[i] for i, r in enumerate(result.responses)
            if not r.success and type(r.exception).__name__ in ("UnregisteredError", "SenderIdMismatchError",
                                                                 "InvalidArgumentError")
        ]
        if dead:
            db.execute(delete(DeviceToken).where(DeviceToken.fcm_token.in_(dead)))
        return result.success_count
    except Exception:  # a push problem must never break the booking flow
        log.exception("push failed")
        return 0
