"""Sample data for trying the app locally. Used by `seed_demo` and `demo_details`.

Never run this against a real (production) database: the passwords are public.
"""
import io
from datetime import timedelta

from django.core.files.uploadedfile import SimpleUploadedFile
from django.db import transaction
from django.utils import timezone

from accounts.models import User
from catalog import pricing
from catalog.models import Category, Product, ProductImage

from .models import Order, Review, notify

PASSWORD = "Demo-pass-2026"

ACCOUNTS = [
    # email, full name, role, approved, phone, city, what to try
    ("admin@demo.test", "Demo Admin", "admin", True, "", "Lahore",
     "Approves renters and products, sees every order"),
    ("renter@demo.test", "Rita Renter", "renter", True, "03001112222", "Lahore",
     "Owns the sample items; has a pending order to accept"),
    ("newrenter@demo.test", "Nadia New", "renter", False, "", "Karachi",
     "Waiting for admin approval (cannot add items yet)"),
    ("customer@demo.test", "Carl Customer", "customer", True, "03213334444", "Lahore",
     "Browse and book; has one pending and one completed rental"),
    ("newcustomer@demo.test", "Nina Newcomer", "customer", False, "03005556666", "Lahore",
     "Waiting for admin approval (can browse, cannot order yet)"),
]

CATEGORIES = [("Cameras", 1), ("Tools", 2), ("Party & Events", 3)]

# category, title, description, 1 h, 5 h, 12 h, 1 day, deposit, stock, photo colour
PRODUCTS = [
    ("Cameras", "Canon EOS R6 camera kit",
     "Full-frame mirrorless camera with 24-105mm lens, 2 batteries and a 128GB card.",
     1500, 5000, 9000, 14000, 50000, 1, "#2f4858"),
    ("Cameras", "DJI Mini 4 Pro drone", "Lightweight 4K drone with 3 batteries and controller.",
     2500, 8000, 14000, 22000, 80000, 1, "#33658a"),
    ("Tools", "Bosch hammer drill", "Corded SDS hammer drill with bits set.",
     500, 1500, None, 3000, 10000, 2, "#f26419"),
    ("Tools", "Pressure washer 2000W", "Electric pressure washer with patio cleaner.",
     None, 2500, 4000, 6000, 15000, 1, "#86bbd8"),
]
PENDING_PRODUCT = "Ladder 6m (new listing)"


def _photo(name, color):
    from PIL import Image, ImageDraw

    im = Image.new("RGB", (800, 600), color)
    d = ImageDraw.Draw(im)
    d.rectangle((250, 180, 550, 420), outline="white", width=12)
    d.ellipse((340, 240, 460, 360), outline="white", width=12)
    buf = io.BytesIO()
    im.save(buf, "JPEG")
    return SimpleUploadedFile(name, buf.getvalue(), content_type="image/jpeg")


def _id_card(name, side):
    """A clearly fake ID card image for the sample accounts."""
    from PIL import Image, ImageDraw

    im = Image.new("RGB", (856, 540), "#e8f3ee")
    d = ImageDraw.Draw(im)
    d.rectangle((0, 0, 856, 90), fill="#0b5a44")
    d.text((30, 35), f"SAMPLE ID CARD - {side.upper()} - NOT A REAL DOCUMENT", fill="white")
    if side == "front":
        d.rectangle((40, 140, 260, 420), outline="#0b5a44", width=6)
        d.text((300, 160), f"Name: {name}", fill="black")
        d.text((300, 200), "Number: 00000-0000000-0", fill="black")
    else:
        d.rectangle((40, 400, 816, 480), fill="#cfd8d3")
        d.text((40, 160), "Demo data for trying the app locally.", fill="black")
    buf = io.BytesIO()
    im.save(buf, "JPEG")
    return SimpleUploadedFile(f"{side}.jpg", buf.getvalue(), content_type="image/jpeg")


def _order(customer, product, plan, start, plan_quantity=1, note=""):
    q = pricing.calculate(product, plan, plan_quantity, 1, start)
    return Order.objects.create(
        customer=customer, renter=product.renter, product=product, plan=plan,
        plan_quantity=plan_quantity, units=1, start_time=start, end_time=q["end_time"],
        unit_price=q["unit_price"], subtotal=q["subtotal"],
        security_deposit=q["security_deposit"], total_amount=q["total_amount"],
        delivery_address=customer.address, contact_phone=customer.phone, customer_note=note,
    )


@transaction.atomic
def seed():
    """Create the sample data. Safe to run again: existing demo data is left alone.

    Returns True if anything was created.
    """
    if User.objects.filter(email=ACCOUNTS[0][0]).exists():
        return False

    users = {}
    for email, name, role, approved, phone, city, _ in ACCOUNTS:
        extra = dict(full_name=name, phone=phone, city=city, address=f"DHA Phase 5, {city}")
        if role == "admin":
            users[role] = User.objects.create_superuser(email, PASSWORD, **extra)
        else:
            u = User.objects.create_user(
                email, PASSWORD, role=role, is_approved=approved,
                id_card_front=_id_card(name, "front"), id_card_back=_id_card(name, "back"), **extra,
            )
            users.setdefault(role, u)  # first renter (the approved one) owns the items

    cats = {}
    for name, order in CATEGORIES:
        cats[name], _ = Category.objects.get_or_create(name=name, defaults={"sort_order": order})

    renter, customer = users["renter"], users["customer"]
    products = {}
    for i, (cat, title, desc, h1, h5, h12, d1, dep, stock, color) in enumerate(PRODUCTS):
        p = Product.objects.create(
            renter=renter, category=cats[cat], title=title, description=desc, city="Lahore",
            address="DHA Phase 5, Lahore", price_1_hour=h1, price_5_hours=h5, price_12_hours=h12,
            price_1_day=d1, security_deposit=dep, stock=stock, status=Product.Status.APPROVED,
        )
        ProductImage.objects.create(product=p, image=_photo(f"demo{i}.jpg", color), is_primary=True)
        products[title] = p

    Product.objects.create(
        renter=renter, category=cats["Tools"], title=PENDING_PRODUCT, city="Lahore",
        description="Aluminium extension ladder.", price_1_day=2000, status=Product.Status.PENDING,
    )

    # a finished rental last week, paid and reviewed
    now = timezone.now().replace(minute=0, second=0, microsecond=0)
    done = _order(customer, products["Canon EOS R6 camera kit"], "day_1", now - timedelta(days=7), 2)
    # created_at is set automatically to "now", so back-date it to match the story
    Order.objects.filter(pk=done.pk).update(
        status=Order.Status.COMPLETED, payment_status=Order.PaymentStatus.PAID,
        created_at=done.start_time - timedelta(days=1),
        accepted_at=done.start_time - timedelta(hours=20), started_at=done.start_time,
        completed_at=done.end_time,
    )
    review = Review.objects.create(order=done, product=done.product, customer=customer, rating=5,
                                   comment="Camera was in perfect condition. Easy pickup.")
    Review.objects.filter(pk=review.pk).update(created_at=done.end_time + timedelta(hours=2))

    # a new request for tomorrow, waiting for the renter
    tomorrow = (now + timedelta(days=1)).replace(hour=10)
    pending = _order(customer, products["Bosch hammer drill"], "day_1", tomorrow,
                     note="Need it for a weekend job.")
    notify(renter, "New rental request", f"{pending.product.title} — order {pending.order_number}", pending)
    return True
