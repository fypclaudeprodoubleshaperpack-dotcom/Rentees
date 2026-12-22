"""
In-app notifications with read and unread status (FR-11.4).
"""
from fastapi import APIRouter, Depends
from sqlalchemy.orm import Session

from database import get_db
from helpers import get_or_404
from models import Notification, User
from security import current_user

router = APIRouter(prefix="/api", tags=["Notifications"])


@router.get("/my/notifications")
def my_notifications(me: User = Depends(current_user), db: Session = Depends(get_db)):
    rows = db.query(Notification).filter_by(user_id=me.user_id).order_by(Notification.created_at.desc()).limit(100)
    return [{"notification_id": str(n.notification_id), "type": n.type, "message": n.message,
             "is_read": n.is_read, "date": n.created_at.isoformat()} for n in rows]


@router.get("/my/notifications/unread")
def unread_count(me: User = Depends(current_user), db: Session = Depends(get_db)):
    return {"count": db.query(Notification).filter_by(user_id=me.user_id, is_read=False).count()}


@router.post("/notifications/{notification_id}/read")
def mark_read(notification_id: str, me: User = Depends(current_user), db: Session = Depends(get_db)):
    row = get_or_404(db, Notification, notification_id)
    if row.user_id == me.user_id:
        row.is_read = True
        db.commit()
    return {"ok": True}


@router.post("/notifications/read-all")
def mark_all_read(me: User = Depends(current_user), db: Session = Depends(get_db)):
    db.query(Notification).filter_by(user_id=me.user_id, is_read=False).update({"is_read": True})
    db.commit()
    return {"ok": True}
