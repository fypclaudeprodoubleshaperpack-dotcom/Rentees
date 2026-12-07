import io
import os
import shutil
import tempfile
from datetime import timedelta
from decimal import Decimal

from django.core.files.uploadedfile import SimpleUploadedFile
from django.test import override_settings
from django.utils import timezone
from PIL import Image
from rest_framework.test import APITestCase

from accounts.models import User
from catalog.models import Category, Product
from rentals.models import Notification, Order

MEDIA = tempfile.mkdtemp()
PRIVATE_MEDIA = tempfile.mkdtemp()
PW = "Str0ng-pass-123"


def png(name="p.png"):
    buf = io.BytesIO()
    Image.new("RGB", (10, 10), "red").save(buf, "PNG")
    return SimpleUploadedFile(name, buf.getvalue(), content_type="image/png")


@override_settings(
    MEDIA_ROOT=MEDIA, PRIVATE_MEDIA_ROOT=PRIVATE_MEDIA,
    RENTERS_REQUIRE_APPROVAL=True, PRODUCTS_REQUIRE_APPROVAL=True, CUSTOMERS_REQUIRE_APPROVAL=True,
)
class RentalFlowTests(APITestCase):
    @classmethod
    def tearDownClass(cls):
        super().tearDownClass()
        shutil.rmtree(MEDIA, ignore_errors=True)
        shutil.rmtree(PRIVATE_MEDIA, ignore_errors=True)

    def setUp(self):
        self.admin = User.objects.create_superuser("admin@x.com", PW, full_name="Admin")
        self.cat = Category.objects.create(name="Cameras")

    # ---------------------------------------------------------------- helpers
    def register(self, email, role, approve_customer=True):
        """Sign up. Customers are approved straight away unless approve_customer=False,
        so order tests can focus on orders."""
        r = self.client.post("/api/auth/register/", {
            "email": email, "password": PW, "full_name": email.split("@")[0], "role": role, "phone": "0500000000",
            "id_card_front": png("front.png"), "id_card_back": png("back.png"),
        }, format="multipart")
        self.assertEqual(r.status_code, 201, r.data)
        if role == "customer":
            self.assertFalse(r.data["user"]["is_approved"])
            if approve_customer:
                User.objects.filter(email=email).update(is_approved=True)
        return r.data

    def place_order(self, pid, hours_ahead=2):
        start = (timezone.now() + timedelta(hours=hours_ahead)).isoformat()
        return self.client.post("/api/orders/", {"product": pid, "plan": "day_1", "start_time": start}, format="json")

    def as_user(self, user_or_email):
        email = user_or_email if isinstance(user_or_email, str) else user_or_email.email
        r = self.client.post("/api/auth/login/", {"email": email, "password": PW}, format="json")
        self.assertEqual(r.status_code, 200, r.data)
        self.client.credentials(HTTP_AUTHORIZATION=f"Bearer {r.data['access']}")
        return r.data

    def make_approved_product(self, renter, **prices):
        self.as_user(renter)
        data = {
            "title": "Canon R6", "category": self.cat.id, "city": "Dubai", "stock": 1,
            "price_1_hour": "10.00", "price_5_hours": "40.00", "price_12_hours": "80.00",
            "price_1_day": "120.00", "security_deposit": "200.00", **prices,
        }
        r = self.client.post("/api/renter/products/", data, format="json")
        self.assertEqual(r.status_code, 201, r.data)
        self.as_user(self.admin)
        self.assertEqual(self.client.post(f"/api/admin/products/{r.data['id']}/approve/").status_code, 200)
        return r.data["id"]

    def approved_renter(self, email="renter@x.com"):
        self.register(email, "renter")
        u = User.objects.get(email=email)
        u.is_approved = True
        u.save()
        return u

    # ---------------------------------------------------------------- auth
    def test_register_login_me_logout(self):
        data = self.register("cust@x.com", "customer")
        self.assertIn("access", data)
        self.assertEqual(data["user"]["role"], "customer")
        tokens = self.as_user("cust@x.com")
        r = self.client.patch("/api/auth/me/", {"city": "Sharjah"}, format="json")
        self.assertEqual(r.data["city"], "Sharjah")
        r = self.client.post("/api/auth/logout/", {"refresh": tokens["refresh"]}, format="json")
        self.assertEqual(r.status_code, 205)
        r = self.client.post("/api/auth/token/refresh/", {"refresh": tokens["refresh"]}, format="json")
        self.assertEqual(r.status_code, 401)

    def test_id_card_required_for_every_role(self):
        for role in ("customer", "renter"):
            base = {"email": f"{role}@x.com", "password": PW, "full_name": "N", "role": role}
            r = self.client.post("/api/auth/register/", base, format="multipart")
            self.assertEqual(r.status_code, 400)
            self.assertIn("id_card_front", r.data)
            self.assertIn("id_card_back", r.data)
            r = self.client.post("/api/auth/register/", {**base, "id_card_front": png()}, format="multipart")
            self.assertEqual(r.status_code, 400)
            self.assertIn("id_card_back", r.data)
            self.assertFalse(User.objects.filter(email=base["email"]).exists())

    def test_id_card_must_be_an_image(self):
        fake = SimpleUploadedFile("id.png", b"not an image", content_type="image/png")
        r = self.client.post("/api/auth/register/", {
            "email": "c@x.com", "password": PW, "full_name": "C", "role": "customer",
            "id_card_front": fake, "id_card_back": png(),
        }, format="multipart")
        self.assertEqual(r.status_code, 400)
        self.assertIn("id_card_front", r.data)

    def test_id_card_is_private_and_admin_only(self):
        data = self.register("cust@x.com", "customer")
        self.assertTrue(data["user"]["has_id_card"])
        self.assertNotIn("id_card_front", data["user"])
        user = User.objects.get(email="cust@x.com")
        # stored outside the public media folder, under a random name
        self.assertTrue(user.id_card_front.path.startswith(PRIVATE_MEDIA))
        self.assertNotIn("cust", user.id_card_front.name)
        url = f"/api/admin/users/{user.id}/id-card/front/"

        self.as_user("cust@x.com")
        self.assertEqual(self.client.get(url).status_code, 403)
        self.client.credentials()
        self.assertEqual(self.client.get(url).status_code, 401)

        self.as_user(self.admin)
        r = self.client.get(url)
        self.assertEqual(r.status_code, 200)
        self.assertEqual(r["Content-Type"], "image/png")
        self.assertIn("no-store", r["Cache-Control"])
        self.assertTrue(b"".join(r.streaming_content)[1:].startswith(b"PNG"))
        r = self.client.get(f"/api/admin/users/{user.id}/")
        self.assertTrue(r.data["has_id_card"])
        self.assertEqual(self.client.get(f"/api/admin/users/{self.admin.id}/id-card/back/").status_code, 404)

        path = user.id_card_front.path
        self.assertEqual(self.client.delete(f"/api/admin/users/{user.id}/").status_code, 204)
        self.assertFalse(os.path.exists(path))

    # ---------------------------------------------------------------- customer approval
    def test_customer_waits_for_approval_before_ordering(self):
        pid = self.make_approved_product(self.approved_renter())
        self.client.credentials()
        self.register("cust@x.com", "customer", approve_customer=False)
        self.as_user("cust@x.com")
        r = self.place_order(pid)
        self.assertEqual(r.status_code, 403)
        self.assertIn("waiting for admin approval", str(r.data))
        # browsing still works
        self.assertEqual(self.client.get("/api/orders/").status_code, 200)
        self.assertEqual(self.client.get(f"/api/products/{pid}/").status_code, 200)

        self.as_user(self.admin)
        self.assertEqual(self.client.get("/api/admin/dashboard/").data["users"]["customers_waiting_approval"], 1)
        cust = User.objects.get(email="cust@x.com")
        self.assertEqual(self.client.post(f"/api/admin/users/{cust.id}/approve/").status_code, 200)

        self.as_user("cust@x.com")
        self.assertEqual(self.place_order(pid).status_code, 201)

    def test_existing_user_without_id_card_is_asked_for_one(self):
        pid = self.make_approved_product(self.approved_renter())
        # an account from before ID cards were required
        old = User.objects.create_user("old@x.com", PW, full_name="Old Timer", role="customer", is_approved=True)
        self.as_user("old@x.com")
        self.assertFalse(self.client.get("/api/auth/me/").data["has_id_card"])
        r = self.place_order(pid)
        self.assertEqual(r.status_code, 403)
        self.assertIn("ID card", str(r.data))

        self.as_user(self.admin)
        r = self.client.post(f"/api/admin/users/{old.id}/approve/")
        self.assertEqual(r.status_code, 400)

        self.as_user("old@x.com")
        r = self.client.post("/api/auth/me/id-card/", {"id_card_front": png()}, format="multipart")
        self.assertEqual(r.status_code, 400)
        self.assertIn("id_card_back", r.data)
        r = self.client.post("/api/auth/me/id-card/",
                             {"id_card_front": png(), "id_card_back": png()}, format="multipart")
        self.assertEqual(r.status_code, 200, r.data)
        self.assertTrue(r.data["has_id_card"])
        self.assertFalse(r.data["is_approved"])  # an admin reviews it first
        self.assertEqual(self.place_order(pid).status_code, 403)
        self.assertTrue(Notification.objects.filter(user=self.admin, title="ID card to review").exists())

        # clearer photos may be sent again while waiting; the old files are removed
        old.refresh_from_db()
        first = old.id_card_front.path
        r = self.client.post("/api/auth/me/id-card/",
                             {"id_card_front": png(), "id_card_back": png()}, format="multipart")
        self.assertEqual(r.status_code, 200)
        self.assertFalse(os.path.exists(first))

        self.as_user(self.admin)
        self.assertEqual(self.client.post(f"/api/admin/users/{old.id}/approve/").status_code, 200)
        self.as_user("old@x.com")
        self.assertEqual(self.place_order(pid).status_code, 201)
        # once verified, the ID card cannot be swapped
        r = self.client.post("/api/auth/me/id-card/",
                             {"id_card_front": png(), "id_card_back": png()}, format="multipart")
        self.assertEqual(r.status_code, 400)

    def test_renter_without_id_card_cannot_list(self):
        User.objects.create_user("oldr@x.com", PW, full_name="R", role="renter", is_approved=True)
        self.as_user("oldr@x.com")
        r = self.client.post("/api/renter/products/", {"title": "Drill", "category": self.cat.id, "price_1_day": "15"},
                             format="json")
        self.assertEqual(r.status_code, 403)
        self.assertIn("ID card", str(r.data))

    def test_cannot_register_as_admin(self):
        r = self.client.post("/api/auth/register/", {
            "email": "h@x.com", "password": PW, "full_name": "H", "role": "admin"}, format="json")
        self.assertEqual(r.status_code, 400)

    def test_blocked_user_cannot_login(self):
        self.register("c@x.com", "customer")
        User.objects.filter(email="c@x.com").update(is_active=False)
        r = self.client.post("/api/auth/login/", {"email": "c@x.com", "password": PW}, format="json")
        self.assertEqual(r.status_code, 400)
        self.assertIn("blocked", str(r.data))

    # ---------------------------------------------------------------- renter + admin approval
    def test_renter_needs_approval_then_product_needs_approval(self):
        data = self.register("r@x.com", "renter")
        self.assertFalse(data["user"]["is_approved"])
        self.as_user("r@x.com")
        body = {"title": "Drill", "category": self.cat.id, "price_1_day": "15"}
        self.assertEqual(self.client.post("/api/renter/products/", body, format="json").status_code, 403)

        self.as_user(self.admin)
        renter = User.objects.get(email="r@x.com")
        self.assertEqual(self.client.post(f"/api/admin/users/{renter.id}/approve/").status_code, 200)

        self.as_user("r@x.com")
        r = self.client.post("/api/renter/products/", body, format="json")
        self.assertEqual(r.status_code, 201, r.data)
        self.assertEqual(r.data["status"], "pending")
        self.assertEqual(r.data["offered_plans"], ["day_1"])

        self.client.credentials()
        self.assertEqual(self.client.get("/api/products/").data["count"], 0)

        self.as_user(self.admin)
        self.client.post(f"/api/admin/products/{r.data['id']}/approve/")
        self.client.credentials()
        self.assertEqual(self.client.get("/api/products/").data["count"], 1)
        self.assertTrue(Notification.objects.filter(user=renter, title="Product approved").exists())

    def test_product_needs_at_least_one_price(self):
        renter = self.approved_renter()
        self.as_user(renter)
        r = self.client.post("/api/renter/products/", {"title": "X", "category": self.cat.id}, format="json")
        self.assertEqual(r.status_code, 400)

    def test_product_images_multipart(self):
        renter = self.approved_renter()
        self.as_user(renter)
        r = self.client.post("/api/renter/products/", {
            "title": "Tent", "category": self.cat.id, "price_12_hours": "30",
            "uploaded_images": [png("a.png"), png("b.png")],
        }, format="multipart")
        self.assertEqual(r.status_code, 201, r.data)
        self.assertEqual(len(r.data["images"]), 2)
        self.assertTrue(r.data["images"][0]["is_primary"])
        self.assertTrue(r.data["is_available"])  # multipart must not default it to False
        pid = r.data["id"]
        r = self.client.post(f"/api/renter/products/{pid}/images/", {"image": png("c.png")}, format="multipart")
        self.assertEqual(r.status_code, 201)
        r = self.client.delete(f"/api/renter/products/{pid}/images/{r.data['id']}/")
        self.assertEqual(r.status_code, 204)

    def test_editing_price_sends_product_back_for_review(self):
        renter = self.approved_renter()
        pid = self.make_approved_product(renter)
        self.as_user(renter)
        r = self.client.patch(f"/api/renter/products/{pid}/", {"is_available": False}, format="json")
        self.assertEqual(r.data["status"], "approved")
        r = self.client.patch(f"/api/renter/products/{pid}/", {"price_1_day": "99"}, format="json")
        self.assertEqual(r.data["status"], "pending")

    # ---------------------------------------------------------------- full order flow
    def test_quote_order_accept_start_complete_review(self):
        renter = self.approved_renter()
        pid = self.make_approved_product(renter)
        self.register("cust@x.com", "customer")
        self.as_user("cust@x.com")
        start = (timezone.now() + timedelta(days=1)).replace(microsecond=0)

        r = self.client.get(f"/api/products/{pid}/quote/", {
            "plan": "hours_5", "plan_quantity": 2, "start_time": start.isoformat()})
        self.assertEqual(r.status_code, 200, r.data)
        self.assertEqual(Decimal(r.data["subtotal"]), Decimal("80.00"))
        self.assertEqual(Decimal(r.data["total_amount"]), Decimal("280.00"))
        self.assertTrue(r.data["is_available"])

        r = self.client.post("/api/orders/", {
            "product": pid, "plan": "hours_5", "plan_quantity": 2, "start_time": start.isoformat(),
        }, format="json")
        self.assertEqual(r.status_code, 201, r.data)
        oid = r.data["id"]
        self.assertEqual(r.data["status"], "pending")
        self.assertEqual(Order.objects.get(pk=oid).end_time - start, timedelta(hours=10))

        # customer cannot act as renter / admin
        self.assertEqual(self.client.post(f"/api/renter/orders/{oid}/accept/").status_code, 403)
        self.assertEqual(self.client.get("/api/admin/orders/").status_code, 403)

        self.as_user(renter)
        self.assertEqual(self.client.get("/api/renter/orders/").data["count"], 1)
        r = self.client.post(f"/api/renter/orders/{oid}/accept/", {"note": "Pick up at 9"}, format="json")
        self.assertEqual(r.data["status"], "accepted", r.data)

        # overlapping second order is refused (stock = 1)
        self.register("cust2@x.com", "customer")
        self.as_user("cust2@x.com")
        r = self.client.post("/api/orders/", {
            "product": pid, "plan": "hour_1", "start_time": (start + timedelta(hours=3)).isoformat(),
        }, format="json")
        self.assertEqual(r.status_code, 400)
        # non-overlapping one is fine
        r = self.client.post("/api/orders/", {
            "product": pid, "plan": "day_1", "start_time": (start + timedelta(days=2)).isoformat(),
        }, format="json")
        self.assertEqual(r.status_code, 201, r.data)

        self.as_user(renter)
        # cannot complete before starting
        self.assertEqual(self.client.post(f"/api/renter/orders/{oid}/complete/").status_code, 400)
        self.assertEqual(self.client.post(f"/api/renter/orders/{oid}/start/").data["status"], "active")
        self.assertEqual(self.client.post(f"/api/renter/orders/{oid}/mark-paid/").data["payment_status"], "paid")
        self.assertEqual(self.client.post(f"/api/renter/orders/{oid}/complete/").data["status"], "completed")
        dash = self.client.get("/api/renter/dashboard/").data
        self.assertEqual(Decimal(dash["earnings_total"]), Decimal("80.00"))

        self.as_user("cust@x.com")
        r = self.client.post(f"/api/orders/{oid}/review/", {"rating": 5, "comment": "Great"}, format="json")
        self.assertEqual(r.status_code, 201, r.data)
        self.assertEqual(self.client.post(f"/api/orders/{oid}/review/", {"rating": 4}, format="json").status_code, 400)
        self.client.credentials()
        p = self.client.get(f"/api/products/{pid}/").data
        self.assertEqual(p["avg_rating"], 5.0)
        self.assertEqual(self.client.get(f"/api/products/{pid}/reviews/").data["count"], 1)

        self.as_user("cust@x.com")
        r = self.client.get("/api/notifications/unread-count/")
        self.assertGreaterEqual(r.data["unread"], 3)

    def test_plan_not_offered_and_customer_cancel(self):
        renter = self.approved_renter()
        pid = self.make_approved_product(renter, price_1_hour=None)
        self.register("cust@x.com", "customer")
        self.as_user("cust@x.com")
        start = (timezone.now() + timedelta(hours=2)).isoformat()
        r = self.client.post("/api/orders/", {"product": pid, "plan": "hour_1", "start_time": start}, format="json")
        self.assertEqual(r.status_code, 400)
        r = self.client.post("/api/orders/", {"product": pid, "plan": "day_1", "start_time": start}, format="json")
        oid = r.data["id"]
        r = self.client.post(f"/api/orders/{oid}/cancel/", {"note": "Changed plans"}, format="json")
        self.assertEqual(r.data["status"], "cancelled")
        self.assertEqual(r.data["cancel_reason"], "Changed plans")
        self.assertEqual(self.client.post(f"/api/orders/{oid}/cancel/").status_code, 400)

    def test_renter_cannot_rent_own_product_or_see_others_orders(self):
        renter = self.approved_renter()
        other = self.approved_renter("other@x.com")
        pid = self.make_approved_product(renter)
        # renters are not customers
        self.as_user(renter)
        r = self.client.post("/api/orders/", {"product": pid, "plan": "day_1",
                                              "start_time": timezone.now().isoformat()}, format="json")
        self.assertEqual(r.status_code, 403)
        self.as_user(other)
        self.assertEqual(self.client.get(f"/api/renter/products/{pid}/").status_code, 404)

    # ---------------------------------------------------------------- admin
    def test_admin_endpoints(self):
        renter = self.approved_renter()
        pid = self.make_approved_product(renter)
        self.register("cust@x.com", "customer")
        self.as_user("cust@x.com")
        oid = self.client.post("/api/orders/", {
            "product": pid, "plan": "day_1", "start_time": (timezone.now() + timedelta(hours=1)).isoformat(),
        }, format="json").data["id"]

        self.as_user(self.admin)
        d = self.client.get("/api/admin/dashboard/").data
        self.assertEqual(d["users"]["customers"], 1)
        self.assertEqual(d["orders"]["pending"], 1)
        self.assertEqual(self.client.get("/api/admin/users/", {"role": "renter"}).data["count"], 1)
        r = self.client.patch(f"/api/admin/orders/{oid}/", {"status": "accepted", "payment_status": "paid"}, format="json")
        self.assertEqual((r.data["status"], r.data["payment_status"]), ("accepted", "paid"))
        r = self.client.patch(f"/api/admin/orders/{oid}/", {"status": "completed"}, format="json")
        self.assertEqual(r.status_code, 400)  # must go through active first
        r = self.client.post("/api/admin/categories/", {"name": "Party Supplies"}, format="json")
        self.assertEqual(r.data["slug"], "party-supplies")
        self.assertEqual(self.client.delete(f"/api/admin/categories/{self.cat.id}/").status_code, 400)
        r = self.client.post(f"/api/admin/products/{pid}/reject/", {"reason": "Blurry photos"}, format="json")
        self.assertEqual(r.data["status"], "rejected")
        cust = User.objects.get(email="cust@x.com")
        self.assertEqual(self.client.post(f"/api/admin/users/{cust.id}/block/").data["is_active"], False)
        self.assertEqual(self.client.post(f"/api/admin/users/{self.admin.id}/block/").status_code, 400)

    def test_favorites(self):
        renter = self.approved_renter()
        pid = self.make_approved_product(renter)
        self.register("cust@x.com", "customer")
        self.as_user("cust@x.com")
        self.assertEqual(self.client.post("/api/favorites/", {"product": pid}, format="json").status_code, 201)
        self.assertTrue(self.client.get(f"/api/products/{pid}/").data["is_favorite"])
        self.assertEqual(self.client.get("/api/favorites/").data["count"], 1)
        self.assertEqual(self.client.delete(f"/api/favorites/{pid}/").status_code, 204)
        self.assertEqual(self.client.get("/api/favorites/").data["count"], 0)

    def test_public_filters(self):
        renter = self.approved_renter()
        self.make_approved_product(renter)
        self.make_approved_product(renter, title="Cheap", price_1_day="20", price_1_hour=None, city="Ajman")
        self.client.credentials()
        self.assertEqual(self.client.get("/api/products/", {"max_price": 50}).data["count"], 1)
        self.assertEqual(self.client.get("/api/products/", {"plan": "hour_1"}).data["count"], 1)
        self.assertEqual(self.client.get("/api/products/", {"city": "ajman"}).data["count"], 1)
        self.assertEqual(self.client.get("/api/products/", {"search": "canon"}).data["count"], 1)
        self.assertEqual(self.client.get("/api/categories/").data[0]["product_count"], 2)


@override_settings(MEDIA_ROOT=MEDIA, PRIVATE_MEDIA_ROOT=PRIVATE_MEDIA)
class DemoSeedTests(APITestCase):
    def test_demo_accounts_have_id_cards(self):
        from rentals import demo

        self.assertTrue(demo.seed())
        for email, _name, role, approved, *_ in demo.ACCOUNTS:
            u = User.objects.get(email=email)
            self.assertEqual(u.is_approved, approved)
            self.assertEqual(u.has_id_card, role != "admin", email)
