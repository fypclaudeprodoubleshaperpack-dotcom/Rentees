"""API tests for the main RentEase flows. Run: python -m pytest"""
import json
import uuid
from datetime import datetime, time, timedelta
from decimal import Decimal

from PIL import Image
from sqlalchemy import func, select

from app.config import settings
from app.db import make_aware, now
from app.models import (
    AuditLog, Booking, Category, EarningsEntry, Listing, ListingImage, Notification, Payment, PaymentEvent,
    ProhibitedItem, Report,
)
from app.services import bookings as services
from app.services.notify import setting_decimal

from conftest import PW, photo


def D(v):
    return Decimal(v)


def run_due(env, at=None):
    env.db.expire_all()
    return services.run_due_tasks(env.db, at)


# ====================================================================== auth

def test_register_login_and_one_account_for_both_roles(env):
    c = env.anon()
    r = c.post("/api/auth/register/", json={"email": "New@X.com", "password": PW, "full_name": "New",
                                            "phone": "0300 1234567"})
    assert r.status_code == 201, r.json()
    assert r.json()["user"]["role"] == "user"
    assert r.json()["user"]["email"] == "new@x.com"
    # the same account can list an item...
    c.headers["Authorization"] = "Bearer " + r.json()["access"]
    r = c.post("/api/my/listings/", json={
        "category": env.cat.id, "title": "Ladder", "description": "6m ladder", "condition": "good",
        "hourly_rate": "80", "daily_rate": "300", "deposit": "1000", "pickup_address": "Home", "area_text": "Gujrat",
        "available_from": str(env.today)})
    assert r.status_code == 201, r.json()
    assert r.json()["status"] == "pending_review"
    # ...and rent someone else's
    r = c.post("/api/bookings/", json={"listing": str(env.drill.id), **env.span(2, 0, 4)})
    assert r.status_code == 201, r.json()


def test_register_rejects_bad_phone_and_duplicate(env):
    r = env.anon().post("/api/auth/register/", json={"email": "owner@x.com", "password": PW, "full_name": "X",
                                                     "phone": "12"})
    assert r.status_code == 400
    assert "phone" in r.json()
    r = env.anon().post("/api/auth/register/", json={"email": "owner@x.com", "password": PW, "full_name": "X",
                                                     "phone": "03001234567"})
    assert r.status_code == 400
    assert "email" in r.json()


def test_suspended_user_cannot_log_in_or_use_token(env):
    c = env.login(env.renter)
    r = env.client_for(env.admin).post(f"/api/admin/users/{env.renter.id}/suspend/", json={"reason": "spam"})
    assert r.status_code == 200, r.json()
    assert r.json()["status"] == "suspended"
    assert c.get("/api/auth/me/").status_code == 401
    r = env.anon().post("/api/auth/login/", json={"email": env.renter.email, "password": PW})
    assert r.status_code == 400
    assert "suspended" in str(r.json())
    assert env.db.scalar(select(func.count()).where(AuditLog.action == "user_suspended")) == 1


def test_login_is_rate_limited(env):
    c = env.anon()
    codes = [c.post("/api/auth/login/", json={"email": "x@x.com", "password": "nope"}).status_code for _ in range(12)]
    assert codes[0] == 400
    assert codes[-1] == 429


def test_refresh_rotation_and_reuse_revokes_family(env):
    c = env.anon()
    tokens = c.post("/api/auth/login/", json={"email": env.renter.email, "password": PW}).json()
    r1 = c.post("/api/auth/token/refresh/", json={"refresh": tokens["refresh"]})
    assert r1.status_code == 200
    assert r1.json()["refresh"] != tokens["refresh"]
    # reuse of the old token: rejected, and the new one is revoked too
    assert c.post("/api/auth/token/refresh/", json={"refresh": tokens["refresh"]}).status_code == 401
    assert c.post("/api/auth/token/refresh/", json={"refresh": r1.json()["refresh"]}).status_code == 401


def test_delete_account_blocked_by_booking_in_progress(env):
    env.book()
    r = env.client_for(env.renter).request("DELETE", "/api/auth/me/", json={"password": PW})
    assert r.status_code == 400
    r = env.client_for(env.other).request("DELETE", "/api/auth/me/", json={"password": PW})
    assert r.status_code == 204
    other = env.fresh(env.other)
    assert other.status == "deleted"
    assert "other@x.com" not in other.email


def test_addresses_single_default(env):
    c = env.client_for(env.owner)
    a = c.post("/api/auth/addresses/", json={"label": "Home", "address_text": "H 1"}).json()
    assert a["is_default"]
    b = c.post("/api/auth/addresses/", json={"label": "Shop", "address_text": "S 2", "is_default": True}).json()
    assert b["is_default"]
    data = c.get("/api/auth/addresses/").json()
    assert sum(1 for x in data if x["is_default"]) == 1
    assert data[0]["label"] == "Shop"
    r = c.post("/api/auth/addresses/", json={"label": "X", "address_text": "Y", "latitude": 32.5})
    assert r.status_code == 400


def test_profile_photo_and_device_token(env):
    c = env.client_for(env.renter)
    r = c.patch("/api/auth/me/", data={"full_name": "Sara R"}, files={"photo": photo()})
    assert r.status_code == 200, r.json()
    assert r.json()["full_name"] == "Sara R"
    assert r.json()["photo"].startswith("http://testserver/media/avatars/")
    assert c.post("/api/auth/device-token/", json={"fcm_token": "abc"}).status_code == 204
    # the same phone signed in as another user moves to that user
    assert env.client_for(env.other).post("/api/auth/device-token/", json={"fcm_token": "abc"}).status_code == 204


# ====================================================================== listings

def form(env, **kw):
    d = {"category": env.cat.id, "title": "Cordless drill", "description": "18V drill", "condition": "new",
         "hourly_rate": "100", "daily_rate": "400", "deposit": "2000", "pickup_address": "House 1", "area_text": "Gujrat",
         "available_from": str(env.today)}
    d.update(kw)
    return d


def test_prohibited_category_and_keyword(env):
    bad = Category(name="Weapons", is_prohibited=True)
    env.db.add_all([bad, ProhibitedItem(keyword="gun", rule_type="prohibited"),
                    ProhibitedItem(keyword="knife", rule_type="restricted")])
    env.db.commit()
    c = env.client_for(env.owner)
    assert c.post("/api/my/listings/", json=form(env, category=bad.id)).status_code == 400
    assert c.post("/api/my/listings/", json=form(env, title="Air gun for kids")).status_code == 400
    r = c.post("/api/my/listings/", json=form(env, title="Chef knife set"))
    assert r.status_code == 201
    assert r.json()["flagged_keywords"] == "knife"
    # anyone can read the rules
    rules = env.anon().get("/api/prohibited-items/").json()
    assert rules["prohibited_categories"] == ["Weapons"]


def test_photos_are_resized(env):
    c = env.client_for(env.owner)
    r = c.post("/api/my/listings/", data=form(env), files=[("photos", photo()), ("photos", photo("b.png"))])
    assert r.status_code == 201, r.json()
    lid = r.json()["id"]
    imgs = list(env.db.scalars(select(ListingImage).join(Listing).where(Listing.id == ListingImage.listing_id)))
    assert len(imgs) == 2
    assert max(Image.open(settings.MEDIA_ROOT / imgs[0].image).size) <= 1280
    r = c.post(f"/api/my/listings/{lid}/photos/", files=[("photos", ("x.jpg", b"not an image", "image/jpeg"))])
    assert r.status_code == 400
    # remove a photo
    image_id = c.get(f"/api/my/listings/{lid}/").json()["images"][0]["id"]
    r = c.delete(f"/api/my/listings/{lid}/photos/{image_id}/")
    assert len(r.json()["images"]) == 1


def test_moderation_and_edit_returns_to_review(env):
    c = env.client_for(env.owner)
    lid = c.post("/api/my/listings/", json=form(env)).json()["id"]
    assert lid not in [x["id"] for x in env.anon().get("/api/listings/").json()["results"]]
    a = env.client_for(env.admin)
    assert a.post(f"/api/admin/listings/{lid}/reject/", json={}).status_code == 400
    assert a.post(f"/api/admin/listings/{lid}/approve/").status_code == 200
    assert lid in [x["id"] for x in env.anon().get("/api/listings/").json()["results"]]
    r = c.patch(f"/api/my/listings/{lid}/", json={"daily_rate": "450"})
    assert r.json()["status"] == "pending_review"
    assert r.json()["daily_rate"] == "450.00"
    assert env.db.scalar(select(func.count()).where(AuditLog.action == "listing_approved",
                                                    AuditLog.target_id == lid)) == 1


def test_draft_pause_resume_and_delete_rules(env):
    c = env.client_for(env.owner)
    lid = c.post("/api/my/listings/", json=form(env, submit=False)).json()["id"]
    assert c.get(f"/api/my/listings/{lid}/").json()["status"] == "draft"
    assert c.post(f"/api/my/listings/{lid}/submit/").json()["status"] == "pending_review"
    assert c.post(f"/api/my/listings/{env.drill.id}/pause/").json()["status"] == "paused"
    assert c.post(f"/api/my/listings/{env.drill.id}/resume/").json()["status"] == "active"
    env.paid_booking()
    assert c.delete(f"/api/my/listings/{env.drill.id}/").status_code == 400
    assert c.delete(f"/api/my/listings/{lid}/").status_code == 204


def test_exact_address_hidden_until_confirmed(env):
    r = env.client_for(env.renter).get(f"/api/listings/{env.drill.id}/").json()
    assert r["pickup_address"] is None
    assert r["exact_latitude"] is None
    assert r["latitude"] == 32.57
    bid = env.paid_booking()
    r = env.client_for(env.renter).get(f"/api/listings/{env.drill.id}/").json()
    assert r["pickup_address"] == "House 12, Model Town"
    assert r["exact_latitude"] == 32.5742
    b = env.client_for(env.renter).get(f"/api/bookings/{bid}/").json()
    assert b["pickup_address"]["address"] == "House 12, Model Town"
    assert b["owner"]["phone"] == "03001112222"


def test_search_filters(env):
    env.listing(title="Canon camera", description="DSLR for photos", hourly_rate=625, daily_rate=2500,
                deposit=10000, area_text="GT Road")
    c = env.anon()
    assert [x["title"] for x in c.get("/api/listings/?q=drill").json()["results"]] == ["Bosch hammer drill"]
    assert len(c.get("/api/listings/?max_price=1000").json()["results"]) == 1
    # AI search: plain words, no exact title word
    r = c.get("/api/listings/", params={"q": "I need something to make holes in a wall", "mode": "ai"}).json()
    assert r["search_mode"] == "ai"
    assert r["results"][0]["title"] == "Bosch hammer drill"
    r = c.get("/api/listings/", params={"q": "photography for a wedding", "mode": "ai"}).json()
    assert r["results"][0]["title"] == "Canon camera"
    # dates already booked are filtered out
    env.paid_booking(start_in=1)
    start = env.today + timedelta(days=2)
    r = c.get("/api/listings/", params={"start_date": str(start), "end_date": str(start)}).json()
    assert "Bosch hammer drill" not in [x["title"] for x in r["results"]]
    # distance
    r = c.get("/api/listings/", params={"lat": 32.57, "lng": 74.08, "radius_km": 5}).json()
    assert r["results"]
    assert all(x["distance_km"] is not None and x["distance_km"] <= 5 for x in r["results"])
    # pagination format
    assert set(c.get("/api/listings/").json()) == {"count", "next", "previous", "results", "search_mode"}


def test_recommendations(env):
    tent = env.listing(category=Category(name="Camping"), title="Camping tent", description="4 person tent",
                       hourly_rate=200, daily_rate=800, deposit=4000)
    grinder = env.listing(title="Angle grinder", description="Power tool for metal", hourly_rate=100,
                          daily_rate=400, deposit=2000)
    c = env.client_for(env.renter)
    assert c.get("/api/listings/recommended/").json()["kind"] == "popular"
    c.get(f"/api/listings/{env.drill.id}/")  # recently viewed
    r = c.get("/api/listings/recommended/").json()
    assert r["kind"] == "personal"
    titles = [x["title"] for x in r["results"]]
    assert titles.index(grinder.title) < titles.index(tent.title)
    assert [x["title"] for x in c.get("/api/recent-views/").json()] == ["Bosch hammer drill"]
    # never the user's own items
    mine = env.client_for(env.owner).get("/api/listings/recommended/").json()["results"]
    assert str(env.drill.id) not in [x["id"] for x in mine]


def test_favourites(env):
    c = env.client_for(env.renter)
    r = c.post("/api/favourites/", json={"listing": str(env.drill.id)})
    assert r.status_code == 201
    assert c.get(f"/api/listings/{env.drill.id}/").json()["is_favourite"]
    assert c.get("/api/favourites/").json()["count"] == 1
    assert c.delete(f"/api/favourites/{env.drill.id}/").status_code == 204
    assert c.get("/api/favourites/").json()["count"] == 0


# ====================================================================== bookings

def test_documentation_price_example(env):
    r = env.anon().post("/api/bookings/quote/", json={"listing": str(env.drill.id), **env.span(1, 3)})
    assert r.status_code == 200, r.json()
    q = r.json()
    assert q["days"] == 3
    assert (q["rental_fee"], q["service_fee"], q["total_amount"]) == ("1500.00", "150.00", "4650.00")
    assert "cancellation" in q["policy"]


def test_owner_cannot_book_own_item_and_dates_validated(env):
    assert env.book(renter=env.owner).status_code == 400
    assert env.book(start_in=-1).status_code == 400
    assert env.client_for(env.admin).post("/api/bookings/", json={}).status_code == 403


def test_full_happy_path(env):
    r = env.book(start_in=0)
    assert r.status_code == 201, r.json()
    bid = r.json()["id"]
    assert r.json()["actions"] == ["cancel"]
    owner, renter = env.client_for(env.owner), env.client_for(env.renter)
    assert owner.get(f"/api/bookings/{bid}/").json()["actions"] == ["approve", "reject"]

    r = owner.post(f"/api/bookings/{bid}/approve/").json()
    assert r["status"] == "approved"
    assert r["payment_due_at"] is not None
    assert r["pickup_address"] is None

    pay = renter.post(f"/api/bookings/{bid}/pay/").json()
    assert pay["amount"] == "4650.00"
    r = renter.post(f"/api/payments/sandbox/{pay['checkout_session']}/", json={"outcome": "success"}).json()
    assert r["status"] == "succeeded"
    assert r["receipt_no"].startswith("RE-")
    assert renter.get(f"/api/bookings/{bid}/").json()["status"] == "confirmed"

    assert owner.post(f"/api/bookings/{bid}/hand-over/", data={"notes": ""}).status_code == 400
    r = owner.post(f"/api/bookings/{bid}/hand-over/", data={"notes": "Works, 6 bits"}, files={"photos": photo()})
    assert r.status_code == 200, r.json()
    assert len(r.json()["condition_reports"][0]["photos"]) == 1
    r = renter.post(f"/api/bookings/{bid}/confirm-pickup/", data={})
    assert r.json()["status"] == "active"

    r = owner.post(f"/api/bookings/{bid}/confirm-return/", data={"notes": "All good"}).json()
    assert r["status"] == "returned"
    assert not r["is_late"]
    assert "dispute" in r["actions"]

    # nothing happens before the dispute window closes...
    run_due(env)
    assert env.db.get(Booking, env.db.scalar(select(Booking.id))).status == "returned"
    # ...then the deposit is refunded and the owner credited
    run_due(env, now() + timedelta(hours=49))
    env.db.expire_all()
    b = env.db.scalar(select(Booking))
    assert b.status == "completed"
    refund = [p for p in b.payments if p.kind == "deposit_refund"]
    assert refund[0].amount == D("3000.00")
    assert env.db.scalar(select(EarningsEntry.amount).where(EarningsEntry.booking_id == b.id)) == D("1500.00")
    assert owner.get("/api/earnings/").json()["total"] == "1500.00"
    assert len(renter.get("/api/payments/").json()["results"]) == 2

    # reviews: once per party
    assert renter.post(f"/api/bookings/{bid}/review/", json={"rating": 5, "comment": "Great"}).status_code == 200
    assert renter.post(f"/api/bookings/{bid}/review/", json={"rating": 4}).status_code == 400
    owner.post(f"/api/bookings/{bid}/review/", json={"rating": 4})
    assert env.fresh(env.drill).avg_rating == D("5.00")
    assert env.fresh(env.owner).avg_rating == D("5.00")
    assert env.fresh(env.renter).avg_rating == D("4.00")
    assert len(env.anon().get(f"/api/users/{env.owner.id}/reviews/").json()) == 1
    assert env.anon().get(f"/api/listings/{env.drill.id}/reviews/").json()["count"] == 1


def test_approval_declines_overlapping_requests(env):
    a = env.book(start_in=1, days=3).json()["id"]
    b = env.book(renter=env.other, start_in=2, days=3).json()["id"]
    env.client_for(env.owner).post(f"/api/bookings/{a}/approve/")
    other = env.db.get(Booking, __import__("uuid").UUID(b))
    env.db.refresh(other)
    assert (other.status, other.note) == ("rejected", "Dates taken")
    # and new requests for those dates are refused
    assert env.book(renter=env.other, start_in=3, days=1).status_code == 400


def test_webhook_signature_and_idempotency(env):
    bid = env.book().json()["id"]
    env.client_for(env.owner).post(f"/api/bookings/{bid}/approve/")
    session = env.client_for(env.renter).post(f"/api/bookings/{bid}/pay/").json()["checkout_session"]
    body = json.dumps({"id": "evt_1", "type": "payment.succeeded", "data": {"session_id": session}}).encode()
    c = env.anon()
    h = {"Content-Type": "application/json"}
    r = c.post("/api/payments/webhook/", content=body, headers={**h, "X-RentEase-Signature": "bad"})
    assert r.status_code == 403
    sig = services.sign(body)
    r = c.post("/api/payments/webhook/", content=body, headers={**h, "X-RentEase-Signature": sig})
    assert r.json()["result"] == "processed"
    r = c.post("/api/payments/webhook/", content=body, headers={**h, "X-RentEase-Signature": sig})
    assert r.json()["result"] == "duplicate"
    assert env.db.scalar(select(func.count(PaymentEvent.event_id))) == 1
    assert env.db.scalar(select(func.count(Payment.id)).where(Payment.status == "succeeded",
                                                              Payment.kind == "charge")) == 1
    assert env.client_for(env.renter).get(f"/api/bookings/{bid}/").json()["status"] == "confirmed"


def test_failed_payment_can_retry(env):
    bid = env.book().json()["id"]
    env.client_for(env.owner).post(f"/api/bookings/{bid}/approve/")
    renter = env.client_for(env.renter)
    s1 = renter.post(f"/api/bookings/{bid}/pay/").json()["checkout_session"]
    assert renter.post(f"/api/payments/sandbox/{s1}/", json={"outcome": "fail"}).json()["status"] == "failed"
    assert renter.get(f"/api/bookings/{bid}/").json()["status"] == "approved"
    s2 = renter.post(f"/api/bookings/{bid}/pay/").json()["checkout_session"]
    renter.post(f"/api/payments/sandbox/{s2}/", json={"outcome": "success"})
    assert renter.get(f"/api/bookings/{bid}/").json()["status"] == "confirmed"


def status_of(env, bid, user=None):
    return env.client_for(user or env.renter).get(f"/api/bookings/{bid}/").json()["status"]


def test_expiry_of_requests_and_unpaid_approvals(env):
    a = env.book(start_in=5).json()["id"]
    b = env.book(renter=env.other, start_in=10).json()["id"]
    env.client_for(env.owner).post(f"/api/bookings/{b}/approve/")
    run_due(env, now() + timedelta(hours=25))
    assert status_of(env, b, env.other) == "expired"
    assert status_of(env, a) == "requested"
    run_due(env, now() + timedelta(hours=49))
    assert status_of(env, a) == "expired"


def refunds(env, bid):
    env.db.expire_all()
    return sum(p.amount for p in env.db.scalars(select(Payment).where(
        Payment.booking_id == __import__("uuid").UUID(bid), Payment.kind != "charge")))


def test_cancel_refunds(env):
    bid = env.paid_booking(start_in=3)
    renter = env.client_for(env.renter)
    prev = renter.get(f"/api/bookings/{bid}/cancel-preview/").json()
    assert prev["allowed"]
    assert prev["total_refund"] == "4650.00"
    r = renter.post(f"/api/bookings/{bid}/cancel/", json={"reason": "Plans changed"})
    assert r.json()["status"] == "cancelled"
    assert refunds(env, bid) == D("4650.00")


def test_late_cancel_keeps_part_of_rental_fee(env):
    bid = env.paid_booking(start_in=0)
    r = env.client_for(env.renter).post(f"/api/bookings/{bid}/cancel/", json={})
    assert r.json()["status"] == "cancelled"
    assert refunds(env, bid) == D("3750.00")  # deposit + 50% of 1500
    assert env.db.scalar(select(EarningsEntry.amount)) == D("750.00")


def test_no_cancel_after_handover(env):
    bid = env.paid_booking()
    env.client_for(env.owner).post(f"/api/bookings/{bid}/hand-over/", data={"notes": "ok"})
    assert env.client_for(env.renter).post(f"/api/bookings/{bid}/cancel/").status_code == 400


def test_others_cannot_act(env):
    bid = env.book().json()["id"]
    assert env.client_for(env.other).get(f"/api/bookings/{bid}/").status_code == 404
    assert env.client_for(env.renter).post(f"/api/bookings/{bid}/approve/").status_code == 403
    assert env.client_for(env.renter).get("/api/bookings/not-a-uuid/").status_code == 404


def test_hourly_pricing(env):
    # drill: 125 per hour, 500 per day
    def quote(days, hours):
        return env.anon().post("/api/bookings/quote/", json={"listing": str(env.drill.id),
                                                            **env.span(1, days, hours)}).json()

    q = quote(0, 3)
    assert (q["total_hours"], q["days"], q["hours"]) == (3, 0, 3)
    assert q["rental_fee"] == "375.00"
    assert q["total_amount"] == "3412.50"
    # 1 day + 2 hours = 500 + 250
    q = quote(1, 2)
    assert (q["days"], q["hours"], q["rental_fee"]) == (1, 2, "750.00")
    # 5 hours would cost 625, more than a day: charged as one day
    q = quote(0, 5)
    assert (q["days"], q["hours"], q["rental_fee"]) == (1, 0, "500.00")
    # started hours count as whole hours
    start = make_aware(datetime.combine(env.today + timedelta(days=1), time(10)))
    r = env.anon().post("/api/bookings/quote/", json={"listing": str(env.drill.id), "start_time": start.isoformat(),
                                                      "end_time": (start + timedelta(minutes=90)).isoformat()})
    assert r.json()["total_hours"] == 2
    # end before start, and the past, are refused
    r = env.anon().post("/api/bookings/quote/", json={"listing": str(env.drill.id), "start_time": start.isoformat(),
                                                      "end_time": start.isoformat()})
    assert "end_time" in r.json()
    past = now() - timedelta(days=1)
    r = env.anon().post("/api/bookings/quote/", json={"listing": str(env.drill.id), "start_time": past.isoformat(),
                                                      "end_time": (past + timedelta(hours=3)).isoformat()})
    assert "start_time" in r.json()


def test_hourly_bookings_share_a_day(env):
    # morning booking 10:00-14:00 is approved; 14:00-17:00 the same day is still free, 13:00-15:00 is not
    bid = env.book(start_in=1, days=0, hours=4).json()["id"]
    env.client_for(env.owner).post(f"/api/bookings/{bid}/approve/")
    start = make_aware(datetime.combine(env.today + timedelta(days=1), time(14)))

    def free(a, b):
        return env.anon().post("/api/bookings/quote/", json={
            "listing": str(env.drill.id), "start_time": a.isoformat(), "end_time": b.isoformat()}).json()["is_available"]

    assert free(start, start + timedelta(hours=3))
    assert not free(start - timedelta(hours=1), start + timedelta(hours=1))
    r = env.anon().get(f"/api/listings/{env.drill.id}/availability/").json()
    assert [x["reason"] for x in r["unavailable"]] == ["booked"]


def test_hourly_rate_cannot_exceed_daily_rate(env):
    r = env.client_for(env.owner).patch(f"/api/my/listings/{env.drill.id}/", json={"hourly_rate": "600"})
    assert r.status_code == 400
    assert "hourly_rate" in r.json()


def test_late_return_and_dispute_resolution(env):
    bid = env.paid_booking()
    owner, renter = env.client_for(env.owner), env.client_for(env.renter)
    owner.post(f"/api/bookings/{bid}/hand-over/", data={"notes": "ok"})
    renter.post(f"/api/bookings/{bid}/confirm-pickup/", data={})
    env.db.expire_all()
    b = env.db.scalar(select(Booking))
    b.end_time = now() - timedelta(hours=2)
    env.db.commit()
    r = owner.post(f"/api/bookings/{bid}/confirm-return/", data={"notes": "Bit missing"}).json()
    assert r["is_late"]
    r = owner.post(f"/api/bookings/{bid}/dispute/", data={"description": "A bit is missing"}, files={"photos": photo()})
    assert r.json()["status"] == "disputed"
    assert len(r.json()["dispute"]["evidence"]) == 1
    # deposit held: the window passing does not complete it
    run_due(env, now() + timedelta(hours=100))
    assert status_of(env, bid) == "disputed"

    admin = env.client_for(env.admin)
    did = admin.get("/api/admin/disputes/?status=open").json()["results"][0]["id"]
    assert admin.post(f"/api/admin/disputes/{did}/review/").json()["status"] == "under_review"
    r = admin.post(f"/api/admin/disputes/{did}/resolve/", json={"decision": "partial_deduction",
                                                                "deduction_amount": "5000"})
    assert r.status_code == 400  # more than the deposit
    r = admin.post(f"/api/admin/disputes/{did}/resolve/", json={"decision": "partial_deduction",
                                                                "deduction_amount": "500", "note": "Missing bit"})
    assert r.status_code == 200, r.json()
    env.db.expire_all()
    b = env.db.scalar(select(Booking))
    assert b.status == "completed"
    assert [p.amount for p in b.payments if p.kind == "deposit_refund"] == [D("2500.00")]
    assert env.db.scalar(select(EarningsEntry.amount)) == D("2000.00")
    assert env.db.scalar(select(func.count()).where(AuditLog.action == "dispute_resolved")) == 1


def test_reports_and_admin_resolution(env):
    renter = env.client_for(env.renter)
    r = renter.post("/api/reports/", json={"target_type": "listing", "target_id": str(env.drill.id),
                                           "reason": "Looks fake"})
    assert r.status_code == 201, r.json()
    assert renter.post("/api/reports/", json={"target_type": "user", "target_id": str(env.renter.id),
                                              "reason": "x"}).status_code == 400
    admin = env.client_for(env.admin)
    rid = admin.get("/api/admin/reports/?status=open").json()["results"][0]["id"]
    r = admin.post(f"/api/admin/reports/{rid}/resolve/", json={"status": "action_taken", "action": "remove_listing"})
    assert r.status_code == 200, r.json()
    assert env.fresh(env.drill).status == "deleted"
    assert env.db.scalar(select(Report.status)) == "action_taken"


def test_admin_stats_settings_and_permissions(env):
    assert env.client_for(env.renter).get("/api/admin/stats/").status_code == 403
    assert env.anon().get("/api/admin/stats/").status_code == 401
    admin = env.client_for(env.admin)
    r = admin.get("/api/admin/stats/").json()
    assert r["listings"]["active"] == 1
    assert admin.patch("/api/admin/settings/", json={"service_fee_rate": "2"}).status_code == 400
    admin.patch("/api/admin/settings/", json={"service_fee_rate": "0.20"})
    env.db.expire_all()
    assert setting_decimal(env.db, "service_fee_rate") == D("0.20")
    assert admin.get("/api/admin/audit-logs/").json()["results"]
    assert admin.get("/api/admin/users/?search=sara").json()["count"] == 1
    cat = admin.post("/api/admin/categories/", json={"name": "Garden"}).json()
    assert admin.patch(f"/api/admin/categories/{cat['id']}/", json={"is_active": False}).json()["is_active"] is False
    assert admin.delete(f"/api/admin/categories/{cat['id']}/").status_code == 204


def test_notifications(env):
    env.book()
    c = env.client_for(env.owner)
    assert c.get("/api/notifications/unread-count/").json()["count"] == 1
    assert c.get("/api/notifications/").json()["results"][0]["type"] == "booking_requested"
    c.post("/api/notifications/read-all/")
    assert c.get("/api/notifications/unread-count/").json()["count"] == 0


def test_reminders(env):
    bid = env.paid_booking(start_in=1)
    # pickup 12 hours from now, inside the 24-hour reminder window at any time of day
    b = env.db.get(Booking, uuid.UUID(bid))
    b.start_time, b.end_time = now() + timedelta(hours=12), now() + timedelta(days=3)
    env.db.commit()

    def count():
        return env.db.scalar(select(func.count(Notification.id)).where(Notification.user_id == env.renter.id,
                                                                       Notification.type == "pickup_reminder"))

    run_due(env)
    assert count() == 1
    run_due(env)
    assert count() == 1


def test_push_is_only_logged_without_firebase(env):
    from app.services.push import send_push
    from app.models import DeviceToken

    env.db.add(DeviceToken(user_id=env.owner.id, fcm_token="tok"))
    env.db.commit()
    assert send_push(env.db, env.owner, "Hi", "Test") == 0
