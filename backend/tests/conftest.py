"""Test setup: a fresh SQLite database and media folder for every test."""
import os
import shutil
import sys
import tempfile
from datetime import datetime, time, timedelta
from decimal import Decimal
from io import BytesIO
from pathlib import Path

TMP = Path(tempfile.mkdtemp(prefix="rentease-tests-"))
os.environ.update({
    "DATABASE_URL": f"sqlite:///{(TMP / 'test.sqlite3').as_posix()}",
    "MEDIA_ROOT": str(TMP / "media"),
    "DUE_TASKS_INTERVAL": "0",
    "LISTINGS_REQUIRE_REVIEW": "1",
    "PASSWORD_ITERATIONS": "1000",
    "FIREBASE_CREDENTIALS": "",
    "LOG_LEVEL": "WARNING",
})
sys.path.insert(0, str(Path(__file__).resolve().parent.parent))

import pytest  # noqa: E402
from fastapi.testclient import TestClient  # noqa: E402
from PIL import Image  # noqa: E402

from app import models  # noqa: E402
from app.db import Base, SessionLocal, engine, localdate, make_aware, now  # noqa: E402
from app.main import app  # noqa: E402
from app.security import _encode, hash_password, reset_throttles  # noqa: E402
from app.config import settings  # noqa: E402

PW = "Strong-pass-2026"


def photo(name="p.jpg", size=(1600, 1200)):
    buf = BytesIO()
    Image.new("RGB", size, "#336699").save(buf, "JPEG")
    return (name, buf.getvalue(), "image/jpeg")


def pytest_sessionfinish(session, exitstatus):
    engine.dispose()
    shutil.rmtree(TMP, ignore_errors=True)


class Env:
    """Users, a category and an active drill listing, like the old Django tests."""

    def __init__(self, db):
        self.db = db
        pw = hash_password(PW)

        def user(email, name, phone, role="user"):
            u = models.User(email=email, password=pw, full_name=name, phone=phone, role=role)
            db.add(u)
            return u

        self.admin = user("admin@x.com", "Admin", "03000000000", "admin")
        self.owner = user("owner@x.com", "Ali Owner", "03001112222")
        self.renter = user("renter@x.com", "Sara Renter", "03213334444")
        self.other = user("other@x.com", "Omar Other", "03335556666")
        self.cat = models.Category(name="Power Tools")
        db.add(self.cat)
        self.today = localdate()
        self.drill = models.Listing(
            owner=self.owner, category=self.cat, title="Bosch hammer drill", description="Drill for concrete walls",
            hourly_rate=Decimal(125), daily_rate=Decimal(500), deposit=Decimal(3000),
            pickup_address="House 12, Model Town", area_text="Model Town, Gujrat", latitude=Decimal("32.5742"),
            longitude=Decimal("74.0789"), available_from=self.today, status="active")
        db.add(self.drill)
        db.commit()

    def listing(self, **kw):
        d = dict(owner=self.other, category=self.cat, pickup_address="x", area_text="y", available_from=self.today,
                 status="active")
        d.update(kw)
        for k in ("hourly_rate", "daily_rate", "deposit"):
            d[k] = Decimal(d[k])
        item = models.Listing(**d)
        self.db.add(item)
        self.db.commit()
        return item

    def anon(self):
        return TestClient(app)

    def client_for(self, user):
        token = _encode({"token_type": "access", "user_id": str(user.id), "jti": "t"}, settings.ACCESS_TOKEN_LIFETIME)
        return TestClient(app, headers={"Authorization": "Bearer " + token})

    def login(self, user):
        c = TestClient(app)
        r = c.post("/api/auth/login/", json={"email": user.email, "password": PW})
        assert r.status_code == 200, r.json()
        c.headers["Authorization"] = "Bearer " + r.json()["access"]
        return c

    def span(self, start_in=1, days=3, hours=0):
        """Pickup and return times: `start_in` days from now at 10:00, or
        just now when start_in is 0, lasting `days` days plus `hours` hours."""
        if start_in:
            start = make_aware(datetime.combine(self.today + timedelta(days=start_in), time(10)))
        else:
            start = now() - timedelta(minutes=5)
        end = start + timedelta(days=days, hours=hours)
        return {"start_time": start.isoformat(), "end_time": end.isoformat()}

    def book(self, renter=None, start_in=1, days=3, hours=0):
        return self.client_for(renter or self.renter).post(
            "/api/bookings/", json={"listing": str(self.drill.id), **self.span(start_in, days, hours)})

    def paid_booking(self, start_in=0):
        r = self.book(start_in=start_in)
        assert r.status_code == 201, r.json()
        bid = r.json()["id"]
        self.client_for(self.owner).post(f"/api/bookings/{bid}/approve/")
        renter = self.client_for(self.renter)
        session = renter.post(f"/api/bookings/{bid}/pay/").json()["checkout_session"]
        renter.post(f"/api/payments/sandbox/{session}/", json={"outcome": "success"})
        return bid

    def fresh(self, obj):
        """Reload an object from the database."""
        self.db.expire_all()
        return self.db.get(type(obj), obj.id)


@pytest.fixture
def env():
    Base.metadata.drop_all(engine)
    Base.metadata.create_all(engine)
    reset_throttles()
    db = SessionLocal()
    try:
        yield Env(db)
    finally:
        db.close()
