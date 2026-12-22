"""
Sandbox payments (UC-11, FR-07). No real money is used.

How it works, like a real payment company:
1. The app asks for a checkout for an approved booking -> a "pending" payment is made.
2. The renter presses Pay on the sandbox screen. The sandbox "provider" then sends
   an event (payment.succeeded or payment.failed) to our webhook, signed with a secret.
3. The webhook checks the signature (FR-07.2) and saves the event id. Because
   event_id is the primary key, the same event can never be applied twice (FR-07.3).
"""
import hashlib
import hmac
import json
import os
import secrets

from fastapi import APIRouter, Depends, HTTPException, Request
from sqlalchemy.orm import Session

import rules
from database import get_db
from helpers import get_or_404, money, notify
from models import Booking, EarningsEntry, Listing, Payment, PaymentEvent, User
from routes.bookings import my_booking
from security import current_user

router = APIRouter(prefix="/api", tags=["Payments"])

WEBHOOK_SECRET = os.getenv("WEBHOOK_SECRET", "sandbox-webhook-secret")


def sign(body: bytes) -> str:
    return hmac.new(WEBHOOK_SECRET.encode(), body, hashlib.sha256).hexdigest()


def payment_json(p: Payment, db: Session) -> dict:
    booking = db.get(Booking, p.booking_id)
    return {"payment_id": str(p.payment_id), "booking_id": str(p.booking_id),
            "item": booking.listing.title, "kind": p.kind, "amount": money(p.amount),
            "status": p.status, "receipt_no": p.receipt_no, "date": p.created_at.isoformat()}


@router.post("/bookings/{booking_id}/checkout")
def checkout(booking_id: str, me: User = Depends(current_user), db: Session = Depends(get_db)):
    booking = my_booking(db, booking_id, me)
    if booking.renter_id != me.user_id:
        raise HTTPException(403, "Only the renter pays.")
    if booking.status != "approved":
        raise HTTPException(400, "This booking is not waiting for payment.")
    payment = db.query(Payment).filter_by(booking_id=booking.booking_id, kind="charge",
                                          status="pending").first()
    if payment is None:
        payment = Payment(booking_id=booking.booking_id, kind="charge", amount=booking.total_amount,
                          provider_ref=f"sandbox_checkout_{secrets.token_hex(6)}")
        db.add(payment)
        db.commit()
    return payment_json(payment, db)


@router.post("/payments/{payment_id}/sandbox-pay")
def sandbox_pay(payment_id: str, success: bool = True, me: User = Depends(current_user),
                db: Session = Depends(get_db)):
    """Pretend to be the payment company: build a signed event and send it to the webhook."""
    payment = get_or_404(db, Payment, payment_id)
    if db.get(Booking, payment.booking_id).renter_id != me.user_id:
        raise HTTPException(403, "Not your payment.")
    event = {"id": f"evt_{secrets.token_hex(8)}", "payment_id": str(payment.payment_id),
             "type": "payment.succeeded" if success else "payment.failed"}
    body = json.dumps(event).encode()
    handle_event(db, body, sign(body))
    db.refresh(payment)
    return payment_json(payment, db)


@router.post("/payments/webhook")
async def webhook(request: Request, db: Session = Depends(get_db)):
    """Where the payment company sends its events."""
    body = await request.body()
    handle_event(db, body, request.headers.get("X-Signature", ""))
    return {"ok": True}


def handle_event(db: Session, body: bytes, signature: str):
    if not hmac.compare_digest(sign(body), signature):
        raise HTTPException(400, "Wrong signature.")
    event = json.loads(body)
    if db.get(PaymentEvent, event["id"]):
        return                                  # already done before: do nothing
    payment = get_or_404(db, Payment, event["payment_id"])
    db.add(PaymentEvent(event_id=event["id"], payment_id=payment.payment_id,
                        event_type=event["type"], processed=True))
    if payment.status == "pending":
        if event["type"] == "payment.succeeded":
            rules.payment_succeeded(db, payment)
        elif event["type"] == "payment.failed":
            payment.status = "failed"
            booking = db.get(Booking, payment.booking_id)
            notify(db, booking.renter_id, "payment_failed",
                   f"Payment for {booking.listing.title} failed. You can try again.")
    db.commit()


@router.get("/my/payments")
def my_payments(me: User = Depends(current_user), db: Session = Depends(get_db)):
    """Payment history and receipts (FR-07.5)."""
    rows = db.query(Payment).join(Booking).filter(Booking.renter_id == me.user_id,
                                                  Payment.status != "pending")
    return [payment_json(p, db) for p in rows.order_by(Payment.created_at.desc())]


@router.get("/my/earnings")
def my_earnings(me: User = Depends(current_user), db: Session = Depends(get_db)):
    """Owner earnings ledger (FR-07.6). No payouts in this project."""
    rows = db.query(EarningsEntry).filter_by(owner_id=me.user_id).order_by(EarningsEntry.created_at.desc())
    entries = [{"item": db.get(Booking, e.booking_id).listing.title, "amount": money(e.amount),
                "date": e.created_at.isoformat()} for e in rows]
    return {"total": sum(e["amount"] for e in entries), "entries": entries}
