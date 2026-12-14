"""API tests for the main RentEase flows. Run: python manage.py test"""
import json
import shutil
import tempfile
from datetime import datetime, time, timedelta
from decimal import Decimal
from io import BytesIO

from django.core.cache import cache
from django.core.files.uploadedfile import SimpleUploadedFile
from django.test import TestCase, override_settings
from django.utils import timezone
from PIL import Image
from rest_framework.test import APIClient

from accounts.models import User
from catalog.models import Category, Listing, ProhibitedItem

from . import services
from .models import AuditLog, Booking, EarningsEntry, Payment, PaymentEvent, Report, SystemSetting

MEDIA = tempfile.mkdtemp()
PW = "Strong-pass-2026"
def photo(name="p.jpg", size=(1600, 1200)):
    buf = BytesIO()
    Image.new("RGB", size, "#336699").save(buf, "JPEG")
    return SimpleUploadedFile(name, buf.getvalue(), content_type="image/jpeg")


@override_settings(MEDIA_ROOT=MEDIA, LISTINGS_REQUIRE_REVIEW=True, DUE_TASKS_INTERVAL=0,
                   PASSWORD_HASHERS=["django.contrib.auth.hashers.MD5PasswordHasher"])
class Base(TestCase):
    @classmethod
    def tearDownClass(cls):
        super().tearDownClass()
        shutil.rmtree(MEDIA, ignore_errors=True)

    def setUp(self):
        cache.clear()  # rate limit counters
        self.admin = User.objects.create_superuser("admin@x.com", PW, full_name="Admin", phone="03000000000")
        self.owner = User.objects.create_user("owner@x.com", PW, full_name="Ali Owner", phone="03001112222")
        self.renter = User.objects.create_user("renter@x.com", PW, full_name="Sara Renter", phone="03213334444")
        self.other = User.objects.create_user("other@x.com", PW, full_name="Omar Other", phone="03335556666")
        self.cat = Category.objects.create(name="Power Tools")
        self.today = timezone.localdate()
        self.drill = Listing.objects.create(
            owner=self.owner, category=self.cat, title="Bosch hammer drill",
            description="Drill for concrete walls", hourly_rate=125, daily_rate=500, deposit=3000,
            pickup_address="House 12, Model Town", area_text="Model Town, Gujrat",
            latitude=32.5742, longitude=74.0789, available_from=self.today, status=Listing.Status.ACTIVE,
        )

    def client_for(self, user):
        c = APIClient()
        c.force_authenticate(user)
        return c

    def login(self, user):
        c = APIClient()
        r = c.post("/api/auth/login/", {"email": user.email, "password": PW}, format="json")
        self.assertEqual(r.status_code, 200, r.data)
        c.credentials(HTTP_AUTHORIZATION="Bearer " + r.data["access"])
        return c

    def span(self, start_in=1, days=3, hours=0):
        """Pickup and return times: `start_in` days from now at 10:00, or
        just now when start_in is 0, lasting `days` days plus `hours` hours."""
        if start_in:
            start = timezone.make_aware(datetime.combine(self.today + timedelta(days=start_in), time(10)))
        else:
            start = timezone.now() - timedelta(minutes=5)
        end = start + timedelta(days=days, hours=hours)
        return {"start_time": start.isoformat(), "end_time": end.isoformat()}

    def book(self, renter=None, start_in=1, days=3, hours=0):
        return self.client_for(renter or self.renter).post("/api/bookings/", {
            "listing": str(self.drill.pk), **self.span(start_in, days, hours),
        }, format="json")

    def paid_booking(self, start_in=0):
        r = self.book(start_in=start_in)
        self.assertEqual(r.status_code, 201, r.data)
        bid = r.data["id"]
        self.client_for(self.owner).post(f"/api/bookings/{bid}/approve/")
        renter = self.client_for(self.renter)
        session = renter.post(f"/api/bookings/{bid}/pay/").data["checkout_session"]
        renter.post(f"/api/payments/sandbox/{session}/", {"outcome": "success"}, format="json")
        return bid


class AuthTests(Base):
    def test_register_login_and_one_account_for_both_roles(self):
        c = APIClient()
        r = c.post("/api/auth/register/", {"email": "New@X.com", "password": PW, "full_name": "New",
                                           "phone": "0300 1234567"}, format="json")
        self.assertEqual(r.status_code, 201, r.data)
        self.assertEqual(r.data["user"]["role"], "user")
        self.assertEqual(r.data["user"]["email"], "new@x.com")
        # the same account can list an item...
        c.credentials(HTTP_AUTHORIZATION="Bearer " + r.data["access"])
        r = c.post("/api/my/listings/", {
            "category": self.cat.pk, "title": "Ladder", "description": "6m ladder", "condition": "good",
            "hourly_rate": "80", "daily_rate": "300", "deposit": "1000", "pickup_address": "Home", "area_text": "Gujrat",
            "available_from": str(self.today),
        }, format="json")
        self.assertEqual(r.status_code, 201, r.data)
        self.assertEqual(r.data["status"], "pending_review")
        # ...and rent someone else's
        r = c.post("/api/bookings/", {"listing": str(self.drill.pk), **self.span(2, 0, 4)}, format="json")
        self.assertEqual(r.status_code, 201, r.data)

    def test_register_rejects_bad_phone_and_duplicate(self):
        c = APIClient()
        r = c.post("/api/auth/register/", {"email": "owner@x.com", "password": PW, "full_name": "X", "phone": "12"}, format="json")
        self.assertEqual(r.status_code, 400)
        self.assertIn("email", r.data)
        self.assertIn("phone", r.data)

    def test_suspended_user_cannot_log_in_or_use_token(self):
        c = self.login(self.renter)
        r = self.client_for(self.admin).post(f"/api/admin/users/{self.renter.pk}/suspend/", {"reason": "spam"}, format="json")
        self.assertEqual(r.status_code, 200)
        self.assertEqual(r.data["status"], "suspended")
        self.assertEqual(c.get("/api/auth/me/").status_code, 401)
        r = APIClient().post("/api/auth/login/", {"email": self.renter.email, "password": PW}, format="json")
        self.assertEqual(r.status_code, 400)
        self.assertIn("suspended", str(r.data))
        self.assertTrue(AuditLog.objects.filter(action="user_suspended").exists())

    def test_login_is_rate_limited(self):
        c = APIClient()
        codes = [c.post("/api/auth/login/", {"email": "x@x.com", "password": "nope"}, format="json").status_code
                 for _ in range(12)]
        self.assertEqual(codes[0], 400)
        self.assertEqual(codes[-1], 429)

    def test_refresh_rotation_and_reuse_revokes_family(self):
        c = APIClient()
        tokens = c.post("/api/auth/login/", {"email": self.renter.email, "password": PW}, format="json").data
        r1 = c.post("/api/auth/token/refresh/", {"refresh": tokens["refresh"]}, format="json")
        self.assertEqual(r1.status_code, 200)
        self.assertNotEqual(r1.data["refresh"], tokens["refresh"])
        # reuse of the old token: rejected, and the new one is revoked too
        self.assertEqual(c.post("/api/auth/token/refresh/", {"refresh": tokens["refresh"]}, format="json").status_code, 401)
        self.assertEqual(c.post("/api/auth/token/refresh/", {"refresh": r1.data["refresh"]}, format="json").status_code, 401)

    def test_delete_account_blocked_by_booking_in_progress(self):
        self.book()
        c = self.client_for(self.renter)
        r = c.delete("/api/auth/me/", {"password": PW}, format="json")
        self.assertEqual(r.status_code, 400)
        r = self.client_for(self.other).delete("/api/auth/me/", {"password": PW}, format="json")
        self.assertEqual(r.status_code, 204)
        self.other.refresh_from_db()
        self.assertEqual(self.other.status, "deleted")
        self.assertNotIn("other@x.com", self.other.email)

    def test_addresses_single_default(self):
        c = self.client_for(self.owner)
        a = c.post("/api/auth/addresses/", {"label": "Home", "address_text": "H 1"}, format="json").data
        self.assertTrue(a["is_default"])
        b = c.post("/api/auth/addresses/", {"label": "Shop", "address_text": "S 2", "is_default": True}, format="json").data
        self.assertTrue(b["is_default"])
        data = c.get("/api/auth/addresses/").data
        self.assertEqual(sum(1 for x in data if x["is_default"]), 1)


class ListingTests(Base):
    def form(self, **kw):
        d = {"category": self.cat.pk, "title": "Cordless drill", "description": "18V drill", "condition": "new",
             "hourly_rate": "100", "daily_rate": "400", "deposit": "2000", "pickup_address": "House 1", "area_text": "Gujrat",
             "available_from": str(self.today)}
        d.update(kw)
        return d

    def test_prohibited_category_and_keyword(self):
        bad = Category.objects.create(name="Weapons", is_prohibited=True)
        ProhibitedItem.objects.create(keyword="gun", rule_type="prohibited")
        ProhibitedItem.objects.create(keyword="knife", rule_type="restricted")
        c = self.client_for(self.owner)
        self.assertEqual(c.post("/api/my/listings/", self.form(category=bad.pk), format="json").status_code, 400)
        r = c.post("/api/my/listings/", self.form(title="Air gun for kids"), format="json")
        self.assertEqual(r.status_code, 400)
        r = c.post("/api/my/listings/", self.form(title="Chef knife set"), format="json")
        self.assertEqual(r.status_code, 201)
        self.assertEqual(r.data["flagged_keywords"], "knife")

    def test_photos_are_resized(self):
        c = self.client_for(self.owner)
        r = c.post("/api/my/listings/", {**self.form(), "photos": [photo(), photo("b.png")]}, format="multipart")
        self.assertEqual(r.status_code, 201, r.data)
        listing = Listing.objects.get(pk=r.data["id"])
        self.assertEqual(listing.images.count(), 2)
        self.assertLessEqual(max(Image.open(listing.images.first().image.path).size), 1280)
        bad = SimpleUploadedFile("x.jpg", b"not an image", content_type="image/jpeg")
        r = c.post(f"/api/my/listings/{listing.pk}/photos/", {"photos": [bad]}, format="multipart")
        self.assertEqual(r.status_code, 400)

    def test_moderation_and_edit_returns_to_review(self):
        c = self.client_for(self.owner)
        lid = c.post("/api/my/listings/", self.form(), format="json").data["id"]
        self.assertNotIn(lid, [x["id"] for x in APIClient().get("/api/listings/").data["results"]])
        a = self.client_for(self.admin)
        self.assertEqual(a.post(f"/api/admin/listings/{lid}/reject/", {}, format="json").status_code, 400)
        a.post(f"/api/admin/listings/{lid}/approve/")
        self.assertIn(lid, [x["id"] for x in APIClient().get("/api/listings/").data["results"]])
        r = c.patch(f"/api/my/listings/{lid}/", {"daily_rate": "450"}, format="json")
        self.assertEqual(r.data["status"], "pending_review")
        self.assertTrue(AuditLog.objects.filter(action="listing_approved", target_id=lid).exists())

    def test_draft_pause_resume_and_delete_rules(self):
        c = self.client_for(self.owner)
        lid = c.post("/api/my/listings/", self.form(submit=False), format="json").data["id"]
        self.assertEqual(Listing.objects.get(pk=lid).status, "draft")
        self.assertEqual(c.post(f"/api/my/listings/{lid}/submit/").data["status"], "pending_review")
        self.assertEqual(c.post(f"/api/my/listings/{self.drill.pk}/pause/").data["status"], "paused")
        self.assertEqual(c.post(f"/api/my/listings/{self.drill.pk}/resume/").data["status"], "active")
        self.paid_booking()
        self.assertEqual(c.delete(f"/api/my/listings/{self.drill.pk}/").status_code, 400)
        self.assertEqual(c.delete(f"/api/my/listings/{lid}/").status_code, 204)

    def test_exact_address_hidden_until_confirmed(self):
        r = self.client_for(self.renter).get(f"/api/listings/{self.drill.pk}/")
        self.assertIsNone(r.data["pickup_address"])
        self.assertEqual(r.data["latitude"], 32.57)
        bid = self.paid_booking()
        r = self.client_for(self.renter).get(f"/api/listings/{self.drill.pk}/")
        self.assertEqual(r.data["pickup_address"], "House 12, Model Town")
        b = self.client_for(self.renter).get(f"/api/bookings/{bid}/").data
        self.assertEqual(b["pickup_address"]["address"], "House 12, Model Town")
        self.assertEqual(b["owner"]["phone"], "03001112222")

    def test_search_filters(self):
        Listing.objects.create(owner=self.other, category=self.cat, title="Canon camera", description="DSLR for photos",
                               hourly_rate=625, daily_rate=2500, deposit=10000, pickup_address="x", area_text="GT Road",
                               available_from=self.today, status="active")
        c = APIClient()
        self.assertEqual([x["title"] for x in c.get("/api/listings/?q=drill").data["results"]], ["Bosch hammer drill"])
        self.assertEqual(len(c.get("/api/listings/?max_price=1000").data["results"]), 1)
        # AI search: plain words, no exact title word
        r = c.get("/api/listings/", {"q": "I need something to make holes in a wall", "mode": "ai"})
        self.assertEqual(r.data["search_mode"], "ai")
        self.assertEqual(r.data["results"][0]["title"], "Bosch hammer drill")
        r = c.get("/api/listings/", {"q": "photography for a wedding", "mode": "ai"})
        self.assertEqual(r.data["results"][0]["title"], "Canon camera")
        # dates already booked are filtered out
        self.paid_booking(start_in=1)
        start = self.today + timedelta(days=2)
        r = c.get("/api/listings/", {"start_date": str(start), "end_date": str(start)})
        self.assertNotIn("Bosch hammer drill", [x["title"] for x in r.data["results"]])
        # distance
        r = c.get("/api/listings/", {"lat": 32.57, "lng": 74.08, "radius_km": 5})
        self.assertTrue(all(x["distance_km"] is not None and x["distance_km"] <= 5 for x in r.data["results"]))

    def test_recommendations(self):
        tent = Listing.objects.create(owner=self.other, category=Category.objects.create(name="Camping"),
                                      title="Camping tent", description="4 person tent", hourly_rate=200, daily_rate=800, deposit=4000,
                                      pickup_address="x", area_text="y", available_from=self.today, status="active")
        grinder = Listing.objects.create(owner=self.other, category=self.cat, title="Angle grinder",
                                         description="Power tool for metal", hourly_rate=100, daily_rate=400, deposit=2000,
                                         pickup_address="x", area_text="y", available_from=self.today, status="active")
        c = self.client_for(self.renter)
        r = c.get("/api/listings/recommended/")
        self.assertEqual(r.data["kind"], "popular")
        c.get(f"/api/listings/{self.drill.pk}/")  # recently viewed
        r = c.get("/api/listings/recommended/")
        self.assertEqual(r.data["kind"], "personal")
        titles = [x["title"] for x in r.data["results"]]
        self.assertLess(titles.index(grinder.title), titles.index(tent.title))
        # never the user's own items
        mine = self.client_for(self.owner).get("/api/listings/recommended/").data["results"]
        self.assertNotIn(str(self.drill.pk), [x["id"] for x in mine])


class BookingFlowTests(Base):
    def test_documentation_price_example(self):
        r = APIClient().post("/api/bookings/quote/", {
            "listing": str(self.drill.pk), **self.span(1, 3)}, format="json")
        self.assertEqual(r.status_code, 200, r.data)
        self.assertEqual(r.data["days"], 3)
        self.assertEqual(r.data["rental_fee"], Decimal("1500.00"))
        self.assertEqual(r.data["service_fee"], Decimal("150.00"))
        self.assertEqual(r.data["total_amount"], Decimal("4650.00"))
        self.assertIn("cancellation", r.data["policy"])

    def test_owner_cannot_book_own_item_and_dates_validated(self):
        self.assertEqual(self.book(renter=self.owner).status_code, 400)
        self.assertEqual(self.book(start_in=-1).status_code, 400)

    def test_full_happy_path(self):
        r = self.book(start_in=0)
        self.assertEqual(r.status_code, 201, r.data)
        bid = r.data["id"]
        self.assertEqual(r.data["actions"], ["cancel"])
        owner, renter = self.client_for(self.owner), self.client_for(self.renter)
        self.assertEqual(owner.get(f"/api/bookings/{bid}/").data["actions"], ["approve", "reject"])

        r = owner.post(f"/api/bookings/{bid}/approve/")
        self.assertEqual(r.data["status"], "approved")
        self.assertIsNotNone(r.data["payment_due_at"])
        self.assertIsNone(r.data["pickup_address"])

        pay = renter.post(f"/api/bookings/{bid}/pay/").data
        self.assertEqual(pay["amount"], Decimal("4650.00"))
        r = renter.post(f"/api/payments/sandbox/{pay['checkout_session']}/", {"outcome": "success"}, format="json")
        self.assertEqual(r.data["status"], "succeeded")
        self.assertTrue(r.data["receipt_no"].startswith("RE-"))
        b = renter.get(f"/api/bookings/{bid}/").data
        self.assertEqual(b["status"], "confirmed")

        self.assertEqual(owner.post(f"/api/bookings/{bid}/hand-over/", {"notes": ""}).status_code, 400)
        r = owner.post(f"/api/bookings/{bid}/hand-over/", {"notes": "Works, 6 bits", "photos": [photo()]}, format="multipart")
        self.assertEqual(r.status_code, 200, r.data)
        self.assertEqual(len(r.data["condition_reports"][0]["photos"]), 1)
        r = renter.post(f"/api/bookings/{bid}/confirm-pickup/", {}, format="multipart")
        self.assertEqual(r.data["status"], "active")

        r = owner.post(f"/api/bookings/{bid}/confirm-return/", {"notes": "All good"}, format="multipart")
        self.assertEqual(r.data["status"], "returned")
        self.assertFalse(r.data["is_late"])
        self.assertIn("dispute", r.data["actions"])

        # nothing happens before the dispute window closes...
        services.run_due_tasks()
        self.assertEqual(Booking.objects.get(pk=bid).status, "returned")
        # ...then the deposit is refunded and the owner credited
        services.run_due_tasks(timezone.now() + timedelta(hours=49))
        b = Booking.objects.get(pk=bid)
        self.assertEqual(b.status, "completed")
        refund = b.payments.get(kind="deposit_refund")
        self.assertEqual(refund.amount, Decimal("3000.00"))
        self.assertEqual(EarningsEntry.objects.get(booking=b).amount, Decimal("1500.00"))
        self.assertEqual(owner.get("/api/earnings/").data["total"], Decimal("1500.00"))
        self.assertEqual(len(renter.get("/api/payments/").data["results"]), 2)

        # reviews: once per party
        self.assertEqual(renter.post(f"/api/bookings/{bid}/review/", {"rating": 5, "comment": "Great"}, format="json").status_code, 200)
        self.assertEqual(renter.post(f"/api/bookings/{bid}/review/", {"rating": 4}, format="json").status_code, 400)
        owner.post(f"/api/bookings/{bid}/review/", {"rating": 4}, format="json")
        self.drill.refresh_from_db()
        self.owner.refresh_from_db()
        self.renter.refresh_from_db()
        self.assertEqual(self.drill.avg_rating, Decimal("5.00"))
        self.assertEqual(self.owner.avg_rating, Decimal("5.00"))
        self.assertEqual(self.renter.avg_rating, Decimal("4.00"))

    def test_approval_declines_overlapping_requests(self):
        a = self.book(start_in=1, days=3).data["id"]
        b = self.book(renter=self.other, start_in=2, days=3).data["id"]
        owner = self.client_for(self.owner)
        owner.post(f"/api/bookings/{a}/approve/")
        self.assertEqual(Booking.objects.get(pk=b).status, "rejected")
        self.assertEqual(Booking.objects.get(pk=b).note, "Dates taken")
        # and new requests for those dates are refused
        self.assertEqual(self.book(renter=self.other, start_in=3, days=1).status_code, 400)

    def test_webhook_signature_and_idempotency(self):
        bid = self.book().data["id"]
        self.client_for(self.owner).post(f"/api/bookings/{bid}/approve/")
        session = self.client_for(self.renter).post(f"/api/bookings/{bid}/pay/").data["checkout_session"]
        body = json.dumps({"id": "evt_1", "type": "payment.succeeded", "data": {"session_id": session}}).encode()
        c = APIClient()
        r = c.post("/api/payments/webhook/", body, content_type="application/json", HTTP_X_RENTEASE_SIGNATURE="bad")
        self.assertEqual(r.status_code, 403)
        sig = services._sign(body)
        r = c.post("/api/payments/webhook/", body, content_type="application/json", HTTP_X_RENTEASE_SIGNATURE=sig)
        self.assertEqual(r.data["result"], "processed")
        r = c.post("/api/payments/webhook/", body, content_type="application/json", HTTP_X_RENTEASE_SIGNATURE=sig)
        self.assertEqual(r.data["result"], "duplicate")
        self.assertEqual(PaymentEvent.objects.count(), 1)
        self.assertEqual(Payment.objects.filter(status="succeeded", kind="charge").count(), 1)
        self.assertEqual(Booking.objects.get(pk=bid).status, "confirmed")

    def test_failed_payment_can_retry(self):
        bid = self.book().data["id"]
        self.client_for(self.owner).post(f"/api/bookings/{bid}/approve/")
        renter = self.client_for(self.renter)
        s1 = renter.post(f"/api/bookings/{bid}/pay/").data["checkout_session"]
        self.assertEqual(renter.post(f"/api/payments/sandbox/{s1}/", {"outcome": "fail"}, format="json").data["status"], "failed")
        self.assertEqual(Booking.objects.get(pk=bid).status, "approved")
        s2 = renter.post(f"/api/bookings/{bid}/pay/").data["checkout_session"]
        renter.post(f"/api/payments/sandbox/{s2}/", {"outcome": "success"}, format="json")
        self.assertEqual(Booking.objects.get(pk=bid).status, "confirmed")

    def test_expiry_of_requests_and_unpaid_approvals(self):
        a = self.book(start_in=5).data["id"]
        b = self.book(renter=self.other, start_in=10).data["id"]
        self.client_for(self.owner).post(f"/api/bookings/{b}/approve/")
        services.run_due_tasks(timezone.now() + timedelta(hours=25))
        self.assertEqual(Booking.objects.get(pk=b).status, "expired")
        self.assertEqual(Booking.objects.get(pk=a).status, "requested")
        services.run_due_tasks(timezone.now() + timedelta(hours=49))
        self.assertEqual(Booking.objects.get(pk=a).status, "expired")

    def test_cancel_refunds(self):
        bid = self.paid_booking(start_in=3)
        renter = self.client_for(self.renter)
        prev = renter.get(f"/api/bookings/{bid}/cancel-preview/").data
        self.assertTrue(prev["allowed"])
        self.assertEqual(prev["total_refund"], Decimal("4650.00"))
        r = renter.post(f"/api/bookings/{bid}/cancel/", {"reason": "Plans changed"}, format="json")
        self.assertEqual(r.data["status"], "cancelled")
        refunds = Payment.objects.filter(booking_id=bid).exclude(kind="charge")
        self.assertEqual(sum(p.amount for p in refunds), Decimal("4650.00"))

    def test_late_cancel_keeps_part_of_rental_fee(self):
        bid = self.paid_booking(start_in=0)
        r = self.client_for(self.renter).post(f"/api/bookings/{bid}/cancel/", format="json")
        self.assertEqual(r.data["status"], "cancelled")
        refunds = Payment.objects.filter(booking_id=bid).exclude(kind="charge")
        self.assertEqual(sum(p.amount for p in refunds), Decimal("3750.00"))  # deposit + 50% of 1500
        self.assertEqual(EarningsEntry.objects.get(booking_id=bid).amount, Decimal("750.00"))

    def test_no_cancel_after_handover(self):
        bid = self.paid_booking()
        self.client_for(self.owner).post(f"/api/bookings/{bid}/hand-over/", {"notes": "ok"}, format="multipart")
        self.assertEqual(self.client_for(self.renter).post(f"/api/bookings/{bid}/cancel/").status_code, 400)

    def test_others_cannot_act(self):
        bid = self.book().data["id"]
        self.assertEqual(self.client_for(self.other).get(f"/api/bookings/{bid}/").status_code, 404)
        self.assertEqual(self.client_for(self.renter).post(f"/api/bookings/{bid}/approve/").status_code, 403)

    def test_hourly_pricing(self):
        # drill: 125 per hour, 500 per day
        quote = lambda days, hours: APIClient().post("/api/bookings/quote/", {
            "listing": str(self.drill.pk), **self.span(1, days, hours)}, format="json").data
        q = quote(0, 3)
        self.assertEqual((q["total_hours"], q["days"], q["hours"]), (3, 0, 3))
        self.assertEqual(q["rental_fee"], Decimal("375.00"))
        self.assertEqual(q["total_amount"], Decimal("375.00") + Decimal("37.50") + Decimal("3000.00"))
        # 1 day + 2 hours = 500 + 250
        q = quote(1, 2)
        self.assertEqual((q["days"], q["hours"], q["rental_fee"]), (1, 2, Decimal("750.00")))
        # 5 hours would cost 625, more than a day: charged as one day
        q = quote(0, 5)
        self.assertEqual((q["days"], q["hours"], q["rental_fee"]), (1, 0, Decimal("500.00")))
        # started hours count as whole hours
        start = timezone.make_aware(datetime.combine(self.today + timedelta(days=1), time(10)))
        r = APIClient().post("/api/bookings/quote/", {"listing": str(self.drill.pk), "start_time": start.isoformat(),
                                                      "end_time": (start + timedelta(minutes=90)).isoformat()},
                             format="json")
        self.assertEqual(r.data["total_hours"], 2)
        # end before start, and the past, are refused
        r = APIClient().post("/api/bookings/quote/", {"listing": str(self.drill.pk), "start_time": start.isoformat(),
                                                      "end_time": start.isoformat()}, format="json")
        self.assertIn("end_time", r.data)
        past = timezone.now() - timedelta(days=1)
        r = APIClient().post("/api/bookings/quote/", {"listing": str(self.drill.pk), "start_time": past.isoformat(),
                                                      "end_time": (past + timedelta(hours=3)).isoformat()},
                             format="json")
        self.assertIn("start_time", r.data)

    def test_hourly_bookings_share_a_day(self):
        # morning booking 10:00-14:00 is paid; 14:00-17:00 the same day is still free, 13:00-15:00 is not
        r = self.book(start_in=1, days=0, hours=4)
        bid = r.data["id"]
        self.client_for(self.owner).post(f"/api/bookings/{bid}/approve/")
        start = timezone.make_aware(datetime.combine(self.today + timedelta(days=1), time(14)))
        free = lambda a, b: APIClient().post("/api/bookings/quote/", {
            "listing": str(self.drill.pk), "start_time": a.isoformat(), "end_time": b.isoformat()},
            format="json").data["is_available"]
        self.assertTrue(free(start, start + timedelta(hours=3)))
        self.assertFalse(free(start - timedelta(hours=1), start + timedelta(hours=1)))
        r = APIClient().get(f"/api/listings/{self.drill.pk}/availability/")
        self.assertEqual([x["reason"] for x in r.data["unavailable"]], ["booked"])

    def test_hourly_rate_cannot_exceed_daily_rate(self):
        r = self.client_for(self.owner).patch(f"/api/my/listings/{self.drill.pk}/", {"hourly_rate": "600"},
                                              format="json")
        self.assertEqual(r.status_code, 400)
        self.assertIn("hourly_rate", r.data)

    def test_late_return_and_dispute_resolution(self):
        bid = self.paid_booking()
        owner, renter = self.client_for(self.owner), self.client_for(self.renter)
        owner.post(f"/api/bookings/{bid}/hand-over/", {"notes": "ok"}, format="multipart")
        renter.post(f"/api/bookings/{bid}/confirm-pickup/", {}, format="multipart")
        Booking.objects.filter(pk=bid).update(end_time=timezone.now() - timedelta(hours=2))
        r = owner.post(f"/api/bookings/{bid}/confirm-return/", {"notes": "Bit missing"}, format="multipart")
        self.assertTrue(r.data["is_late"])
        r = owner.post(f"/api/bookings/{bid}/dispute/", {"description": "A bit is missing", "photos": [photo()]},
                       format="multipart")
        self.assertEqual(r.data["status"], "disputed")
        # deposit held: the window passing does not complete it
        services.run_due_tasks(timezone.now() + timedelta(hours=100))
        self.assertEqual(Booking.objects.get(pk=bid).status, "disputed")

        admin = self.client_for(self.admin)
        did = admin.get("/api/admin/disputes/?status=open").data["results"][0]["id"]
        admin.post(f"/api/admin/disputes/{did}/review/")
        r = admin.post(f"/api/admin/disputes/{did}/resolve/", {"decision": "partial_deduction", "deduction_amount": "5000"},
                       format="json")
        self.assertEqual(r.status_code, 400)  # more than the deposit
        r = admin.post(f"/api/admin/disputes/{did}/resolve/", {"decision": "partial_deduction", "deduction_amount": "500",
                                                                "note": "Missing bit"}, format="json")
        self.assertEqual(r.status_code, 200, r.data)
        b = Booking.objects.get(pk=bid)
        self.assertEqual(b.status, "completed")
        self.assertEqual(b.payments.get(kind="deposit_refund").amount, Decimal("2500.00"))
        self.assertEqual(EarningsEntry.objects.get(booking=b).amount, Decimal("2000.00"))
        self.assertTrue(AuditLog.objects.filter(action="dispute_resolved").exists())

    def test_reports_and_admin_resolution(self):
        renter = self.client_for(self.renter)
        r = renter.post("/api/reports/", {"target_type": "listing", "target_id": str(self.drill.pk),
                                          "reason": "Looks fake"}, format="json")
        self.assertEqual(r.status_code, 201, r.data)
        self.assertEqual(renter.post("/api/reports/", {"target_type": "user", "target_id": str(self.renter.pk),
                                                       "reason": "x"}, format="json").status_code, 400)
        admin = self.client_for(self.admin)
        rid = admin.get("/api/admin/reports/?status=open").data["results"][0]["id"]
        r = admin.post(f"/api/admin/reports/{rid}/resolve/", {"status": "action_taken", "action": "remove_listing"},
                       format="json")
        self.assertEqual(r.status_code, 200, r.data)
        self.drill.refresh_from_db()
        self.assertEqual(self.drill.status, "deleted")
        self.assertEqual(Report.objects.get(pk=rid).status, "action_taken")

    def test_admin_stats_settings_and_permissions(self):
        self.assertEqual(self.client_for(self.renter).get("/api/admin/stats/").status_code, 403)
        admin = self.client_for(self.admin)
        r = admin.get("/api/admin/stats/")
        self.assertEqual(r.data["listings"]["active"], 1)
        r = admin.patch("/api/admin/settings/", {"service_fee_rate": "2"}, format="json")
        self.assertEqual(r.status_code, 400)
        admin.patch("/api/admin/settings/", {"service_fee_rate": "0.20"}, format="json")
        self.assertEqual(SystemSetting.decimal("service_fee_rate"), Decimal("0.20"))
        self.assertTrue(admin.get("/api/admin/audit-logs/").data["results"])

    def test_notifications(self):
        self.book()
        c = self.client_for(self.owner)
        self.assertEqual(c.get("/api/notifications/unread-count/").data["count"], 1)
        c.post("/api/notifications/read-all/")
        self.assertEqual(c.get("/api/notifications/unread-count/").data["count"], 0)

    def test_reminders(self):
        self.paid_booking(start_in=1)
        services.run_due_tasks()
        self.assertTrue(self.renter.notifications.filter(type="pickup_reminder").exists())
        n = self.renter.notifications.count()
        services.run_due_tasks()
        self.assertEqual(self.renter.notifications.count(), n)
