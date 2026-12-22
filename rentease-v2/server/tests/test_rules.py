"""
Tests for the success criteria in the proposal:
  - prices are calculated correctly
  - two overlapping bookings can never both be approved
  - a user can't change another user's listings or bookings
  - a repeated payment event changes nothing the second time
  - a used refresh token can't be used again

Run with:   pytest
"""
import json
import os
import threading
from datetime import date, timedelta

import pytest

from conftest import login


def owner_item(client, headers):
    """First active listing of the owner (Ali Raza)."""
    mine = client.get("/api/my/listings", headers=headers).json()
    return next(l for l in mine if l["status"] == "active")


def days_ahead(n):
    return (date.today() + timedelta(days=n)).isoformat()


def test_price_calculation(client, owner):
    item = owner_item(client, owner)
    r = client.post("/api/bookings/quote", json={"listing_id": item["listing_id"],
                                                 "start_date": days_ahead(40), "end_date": days_ahead(42)})
    q = r.json()
    rate = item["daily_rate"]
    assert q["days"] == 3
    assert q["rental_fee"] == rate * 3
    assert q["service_fee"] == round(rate * 3 * 0.10, 2)
    assert q["deposit"] == item["deposit"]
    assert q["total_amount"] == round(q["rental_fee"] + q["service_fee"] + q["deposit"], 2)


def test_no_double_booking(client, owner, renter, bilal):
    item = owner_item(client, owner)
    dates = {"listing_id": item["listing_id"], "start_date": days_ahead(20), "end_date": days_ahead(22)}
    first = client.post("/api/bookings", json=dates, headers=renter).json()
    second = client.post("/api/bookings", json=dates, headers=bilal).json()

    assert client.post(f"/api/bookings/{first['booking_id']}/approve", headers=owner).status_code == 200
    # the other request for the same dates was declined automatically
    second_now = client.get(f"/api/bookings/{second['booking_id']}", headers=bilal).json()
    assert second_now["status"] == "rejected"
    # and nobody can request those dates any more
    again = client.post("/api/bookings", json=dates, headers=bilal)
    assert again.status_code == 409


@pytest.mark.skipif(os.environ["DATABASE_URL"].startswith("sqlite"),
                    reason="row locks need PostgreSQL (set TEST_DATABASE_URL)")
def test_two_approvals_at_the_same_time(client, owner, renter, bilal):
    item = owner_item(client, owner)
    dates = {"listing_id": item["listing_id"], "start_date": days_ahead(30), "end_date": days_ahead(31)}
    a = client.post("/api/bookings", json=dates, headers=renter).json()
    b = client.post("/api/bookings", json={**dates, "end_date": days_ahead(32)}, headers=bilal).json()
    results = []

    def approve(booking_id):
        results.append(client.post(f"/api/bookings/{booking_id}/approve", headers=owner).status_code)

    threads = [threading.Thread(target=approve, args=(x["booking_id"],)) for x in (a, b)]
    [t.start() for t in threads]
    [t.join() for t in threads]
    assert results.count(200) == 1


def test_cannot_book_own_item(client, owner):
    item = owner_item(client, owner)
    r = client.post("/api/bookings", json={"listing_id": item["listing_id"],
                                           "start_date": days_ahead(50), "end_date": days_ahead(51)}, headers=owner)
    assert r.status_code == 400


def test_cannot_edit_other_users_listing(client, owner, renter):
    item = owner_item(client, owner)
    form = {k: item[k] for k in ("title", "description", "category_id", "condition", "daily_rate",
                                 "deposit", "area_text", "available_from")}
    form.update(pickup_lat=item["lat"], pickup_lng=item["lng"], title="Hacked")
    assert client.put(f"/api/listings/{item['listing_id']}", json=form, headers=renter).status_code == 403
    assert client.delete(f"/api/listings/{item['listing_id']}", headers=renter).status_code == 403


def test_cannot_see_other_users_booking(client, renter, bilal):
    booking = client.get("/api/my/bookings", headers=renter).json()[0]
    assert client.get(f"/api/bookings/{booking['booking_id']}", headers=bilal).status_code == 403


def test_prohibited_item_is_rejected(client, owner):
    form = {"title": "Pistol for rent", "description": "A pistol for events and shows",
            "category_id": 1, "condition": "good", "daily_rate": 100, "deposit": 100,
            "pickup_lat": 32.57, "pickup_lng": 74.07, "area_text": "Gujrat",
            "available_from": date.today().isoformat()}
    assert client.post("/api/listings", json=form, headers=owner).status_code == 400


def test_payment_event_is_applied_once(client, owner, renter):
    from routes.payments import sign
    item = owner_item(client, owner)
    booking = client.post("/api/bookings", json={"listing_id": item["listing_id"], "start_date": days_ahead(60),
                                                 "end_date": days_ahead(61)}, headers=renter).json()
    client.post(f"/api/bookings/{booking['booking_id']}/approve", headers=owner)
    payment = client.post(f"/api/bookings/{booking['booking_id']}/checkout", headers=renter).json()

    body = json.dumps({"id": "evt_test_1", "payment_id": payment["payment_id"],
                       "type": "payment.succeeded"}).encode()
    bad = client.post("/api/payments/webhook", content=body, headers={"X-Signature": "wrong"})
    assert bad.status_code == 400
    for _ in range(2):          # the same event arrives twice
        r = client.post("/api/payments/webhook", content=body, headers={"X-Signature": sign(body)})
        assert r.status_code == 200
    history = client.get("/api/my/payments", headers=renter).json()
    assert len([p for p in history if p["payment_id"] == payment["payment_id"]]) == 1
    status = client.get(f"/api/bookings/{booking['booking_id']}", headers=renter).json()["status"]
    assert status == "confirmed"


def test_refresh_token_works_only_once(client):
    tokens = login(client, "renter@demo.test")
    first = client.post("/api/auth/refresh", json={"refresh_token": tokens["refresh_token"]})
    assert first.status_code == 200
    reused = client.post("/api/auth/refresh", json={"refresh_token": tokens["refresh_token"]})
    assert reused.status_code == 401
    # the new token was cancelled too, because the old one was reused
    newer = client.post("/api/auth/refresh", json={"refresh_token": first.json()["refresh_token"]})
    assert newer.status_code == 401
