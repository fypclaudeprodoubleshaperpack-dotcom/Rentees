"""Sample data for trying RentEase locally. Used by `seed_demo` and `demo_details`.

Never run this against a real (production) database: the passwords are public.
"""
import io
from datetime import datetime, time, timedelta
from decimal import Decimal

from django.core.files.uploadedfile import SimpleUploadedFile
from django.db import transaction
from django.utils import timezone

from accounts.models import Address, User
from catalog.models import Category, Listing, ListingImage, ProhibitedItem

from . import services
from .models import (
    Booking, ConditionReport, Dispute, EarningsEntry, Payment, Report, Review, SystemSetting,
    new_receipt_no, notify,
)

PASSWORD = "Demo-pass-2026"

ACCOUNTS = [
    # email, full name, phone, admin?, what to try
    ("admin@demo.test", "Demo Admin", "03000000000", True,
     "Admin dashboard: pending listing, open report and dispute"),
    ("owner@demo.test", "Ali Owner", "03001112222", False,
     "Owns most items: a request to approve, a handover today, a return to confirm"),
    ("renter@demo.test", "Sara Renter", "03213334444", False,
     "Rents items: a booking to pay, history, favourites; also owns one item"),
    ("newuser@demo.test", "Usman New", "03335556666", False,
     "New account without history (sees popular recommendations)"),
]

CATEGORIES = [
    ("Power Tools", "Drills, saws, sanders and more", False),
    ("Cameras & Photography", "Cameras, lenses, drones and lights", False),
    ("Camping & Outdoor", "Tents, sleeping bags and gear", False),
    ("Party & Events", "Speakers, lights and decoration", False),
    ("Electronics", "Projectors, consoles and gadgets", False),
    ("Books & Study", "Textbooks and exam guides", False),
    ("Weapons", "Not allowed on RentEase", True),
]

RULES = [
    ("gun", "prohibited", "Firearms and replicas are not allowed."),
    ("firearm", "prohibited", "Firearms and replicas are not allowed."),
    ("alcohol", "prohibited", "Alcohol cannot be rented out."),
    ("drugs", "prohibited", "Medicines and drugs cannot be rented out."),
    ("knife", "restricted", "Kitchen knives only; the admin checks these listings."),
    ("gas cylinder", "restricted", "Only certified cylinders; the admin checks these listings."),
]

AREAS = {
    "Model Town": (32.5742, 74.0789),
    "Jalalpur Jattan Road": (32.5951, 74.0912),
    "Kutchery Chowk": (32.5711, 74.0712),
    "University Road": (32.6380, 74.1630),
    "GT Road": (32.5480, 74.0605),
}

# owner, category, title, description, condition, rate, deposit, area, colour
LISTINGS = [
    ("owner", "Power Tools", "Bosch hammer drill",
     "Corded SDS hammer drill for walls and concrete, with a set of 6 bits and a carry case. "
     "Good for putting up shelves, curtain rods and AC brackets.", "good", 500, 3000, "Model Town", "#f26419"),
    ("owner", "Cameras & Photography", "Canon EOS 250D DSLR camera",
     "24MP DSLR with 18-55mm lens, 2 batteries, charger and a 64GB card. Great for events, "
     "vlogs and photography practice.", "good", 2500, 20000, "Model Town", "#2f4858"),
    ("owner", "Camping & Outdoor", "4-person camping tent",
     "Waterproof dome tent for four people with ground sheet and pegs. Sets up in 10 minutes. "
     "Ideal for trips to the northern areas.", "good", 800, 4000, "Jalalpur Jattan Road", "#55a630"),
    ("owner", "Party & Events", "JBL PartyBox speaker",
     "Loud bluetooth party speaker with lights and a wireless microphone. Battery lasts 12 hours. "
     "For mehndi, birthdays and outdoor events.", "new", 3000, 15000, "Kutchery Chowk", "#7b2cbf"),
    ("owner", "Electronics", "Epson HD projector with screen",
     "Full HD projector with a 100-inch tripod screen and HDMI cable. For presentations, "
     "movie nights and cricket matches.", "good", 2000, 12000, "Kutchery Chowk", "#33658a"),
    ("owner", "Power Tools", "Makita angle grinder",
     "Angle grinder with cutting and grinding discs for metal and tiles.", "fair", 400, 2500,
     "GT Road", "#e09f3e"),
    ("owner", "Camping & Outdoor", "Mountain bike 26 inch",
     "21-speed mountain bike with helmet and lock. Good for weekend rides and short trips.", "good",
     1000, 8000, "Model Town", "#d00000"),
    ("renter", "Books & Study", "CSS exam preparation books set",
     "Complete set of 12 CSS compulsory subject books with past papers. Some notes in pencil.",
     "fair", 150, 1500, "University Road", "#386641"),
]


def _photo(name, color):
    from PIL import Image, ImageDraw

    im = Image.new("RGB", (800, 600), color)
    d = ImageDraw.Draw(im)
    d.rectangle((250, 180, 550, 420), outline="white", width=12)
    d.ellipse((340, 240, 460, 360), outline="white", width=12)
    buf = io.BytesIO()
    im.save(buf, "JPEG")
    return SimpleUploadedFile(name, buf.getvalue(), content_type="image/jpeg")


def hourly(daily):
    """Sample hourly price: about a sixth of the day price, rounded to 10."""
    return max(10, round(daily / 6 / 10) * 10)


def _booking(listing, renter, start, days, status, message="", hours=0, at=10):
    """A booking with the real fee rules, written directly so that past
    times are allowed for the sample history. It starts on day `start`
    at `at` o'clock and lasts `days` days plus `hours` hours."""
    begin = timezone.make_aware(datetime.combine(start, time(at)))
    end = begin + timedelta(days=days, hours=hours)
    days, hours, rental = services.price(listing, days * 24 + hours)
    rate = SystemSetting.decimal("service_fee_rate")
    service = (rental * rate).quantize(Decimal("0.01"))
    return Booking.objects.create(
        listing=listing, renter=renter, start_time=begin, end_time=end, days=days, hours=hours,
        hourly_rate=listing.hourly_rate, daily_rate=listing.daily_rate, rental_fee=rental, service_fee=service,
        deposit=listing.deposit, total_amount=rental + service + listing.deposit, status=status,
        renter_message=message,
    )


def _paid(b, when):
    p = Payment.objects.create(booking=b, kind=Payment.Kind.CHARGE, amount=b.total_amount,
                               status=Payment.Status.SUCCEEDED, provider_ref="cs_test_demo" + b.pk.hex[:10],
                               receipt_no=new_receipt_no())
    Payment.objects.filter(pk=p.pk).update(created_at=when)
    return p


def _report(b, user, stage, notes, when):
    r = ConditionReport.objects.create(booking=b, stage=stage, notes=notes, created_by=user)
    ConditionReport.objects.filter(pk=r.pk).update(created_at=when)


@transaction.atomic
def seed():
    """Create the sample data. Safe to run again: existing demo data is left alone.

    Returns True if anything was created.
    """
    if User.objects.filter(email=ACCOUNTS[0][0]).exists():
        return False

    for key, (value, _) in SystemSetting.DEFAULTS.items():
        SystemSetting.objects.get_or_create(key=key, defaults={"value": value})

    users = {}
    for email, name, phone, is_admin, _ in ACCOUNTS:
        key = email.split("@")[0]
        if is_admin:
            users[key] = User.objects.create_superuser(email, PASSWORD, full_name=name, phone=phone)
        else:
            users[key] = User.objects.create_user(email, PASSWORD, full_name=name, phone=phone)
    admin, owner, renter, newuser = users["admin"], users["owner"], users["renter"], users["newuser"]

    Address.objects.create(user=owner, label="Home", address_text="House 12, Street 4, Model Town, Gujrat",
                           area_text="Model Town, Gujrat", latitude=32.5742, longitude=74.0789, is_default=True)
    Address.objects.create(user=renter, label="Hostel", address_text="Girls Hostel 2, University of Gujrat, Hafiz Hayat Campus",
                           area_text="University Road, Gujrat", latitude=32.6380, longitude=74.1630, is_default=True)

    cats = {}
    for i, (name, desc, prohibited) in enumerate(CATEGORIES):
        cats[name] = Category.objects.create(name=name, description=desc, is_prohibited=prohibited, sort_order=i)
    for keyword, rule_type, note in RULES:
        ProhibitedItem.objects.create(keyword=keyword, rule_type=rule_type, note=note, created_by=admin)

    today = timezone.localdate()
    now = timezone.now()
    items = {}
    for i, (who, cat, title, desc, cond, rate, dep, area, color) in enumerate(LISTINGS):
        lat, lng = AREAS[area]
        listing = Listing.objects.create(
            owner=users[who], category=cats[cat], title=title, description=desc, condition=cond,
            hourly_rate=hourly(rate), daily_rate=rate, deposit=dep, pickup_address=f"Near {area}, Gujrat (exact house shared after payment)",
            latitude=lat + i * 0.001, longitude=lng, area_text=f"{area}, Gujrat",
            available_from=today - timedelta(days=60), status=Listing.Status.ACTIVE,
        )
        ListingImage.objects.create(listing=listing, image=_photo(f"demo{i}.jpg", color))
        items[title] = listing

    # waiting for the admin, and a draft
    Listing.objects.create(
        owner=owner, category=cats["Power Tools"], title="Aluminium ladder 6m", condition="good",
        description="Folding extension ladder, safe up to 150 kg.", hourly_rate=100, daily_rate=600, deposit=3000,
        pickup_address="House 12, Street 4, Model Town, Gujrat", area_text="Model Town, Gujrat",
        available_from=today, status=Listing.Status.PENDING_REVIEW,
    )
    Listing.objects.create(
        owner=owner, category=cats["Party & Events"], title="Fairy lights 20m (draft)", condition="new",
        description="Warm white LED lights.", hourly_rate=50, daily_rate=300, deposit=1000,
        pickup_address="House 12, Street 4, Model Town, Gujrat", area_text="Model Town, Gujrat",
        available_from=today, status=Listing.Status.DRAFT,
    )

    S = Booking.Status
    drill, camera, tent = items["Bosch hammer drill"], items["Canon EOS 250D DSLR camera"], items["4-person camping tent"]
    speaker, projector, bike = items["JBL PartyBox speaker"], items["Epson HD projector with screen"], items["Mountain bike 26 inch"]
    grinder, books = items["Makita angle grinder"], items["CSS exam preparation books set"]

    # 1. completed last month: the drill example from the documentation (PKR 500 x 3 days)
    start = today - timedelta(days=30)
    done = _booking(drill, renter, start, 3, S.COMPLETED, "Need it to put up shelves.")
    _paid(done, now - timedelta(days=31))
    _report(done, owner, "pickup", "Works fine, case and 6 bits included.", now - timedelta(days=30))
    _report(done, owner, "return", "Returned clean with all bits.", now - timedelta(days=27))
    Payment.objects.create(booking=done, kind=Payment.Kind.DEPOSIT_REFUND, amount=done.deposit,
                           status=Payment.Status.SUCCEEDED, provider_ref="re_test_demo1", receipt_no=new_receipt_no())
    EarningsEntry.objects.create(owner=owner, booking=done, amount=done.rental_fee, note="Rental fee")
    Booking.objects.filter(pk=done.pk).update(
        created_at=now - timedelta(days=32), approved_at=now - timedelta(days=31), confirmed_at=now - timedelta(days=31),
        handed_over_at=now - timedelta(days=30), picked_up_at=now - timedelta(days=30),
        returned_at=now - timedelta(days=27), completed_at=now - timedelta(days=25),
    )
    Review.objects.create(booking=done, reviewer=renter, reviewee=owner, listing=drill, rating=5,
                          comment="Drill was in perfect condition and Ali was on time.")
    Review.objects.create(booking=done, reviewer=owner, reviewee=renter, rating=5,
                          comment="Returned on time and clean. Recommended renter.")
    services.refresh_ratings(user=owner, listing=drill)
    services.refresh_ratings(user=renter)

    # 2. confirmed (paid), starting today: the owner can hand it over
    b2 = _booking(camera, renter, today, 2, S.CONFIRMED, "For my cousin's wedding.")
    _paid(b2, now - timedelta(hours=20))
    Booking.objects.filter(pk=b2.pk).update(approved_at=now - timedelta(hours=22), confirmed_at=now - timedelta(hours=20))

    # 3. a new request next week: the owner can approve or reject
    b3 = _booking(tent, renter, today + timedelta(days=7), 3, S.REQUESTED, "Trip to Naran with friends.")
    notify(owner, "booking_requested", "New booking request",
           f"Sara Renter wants to rent {tent.title} next week.", b3)

    # 4. approved, waiting for payment: the renter can pay in the sandbox
    # an hourly booking: 5 hours in the evening
    b4 = _booking(projector, renter, today + timedelta(days=3), 0, S.APPROVED, "Cricket final screening.",
                  hours=5, at=18)
    Booking.objects.filter(pk=b4.pk).update(approved_at=now, payment_due_at=now + timedelta(hours=24))
    notify(renter, "booking_approved", "Booking approved: please pay",
           f"{projector.title} is approved. Pay within 24 hours to confirm.", b4)

    # 5. active, return due tomorrow: the owner can confirm the return
    b5 = _booking(bike, renter, today - timedelta(days=2), 4, S.ACTIVE)
    _paid(b5, now - timedelta(days=3))
    _report(b5, owner, "pickup", "Bike serviced, brakes OK, small scratch on the frame.", now - timedelta(days=2))
    Booking.objects.filter(pk=b5.pk).update(
        approved_at=now - timedelta(days=3), confirmed_at=now - timedelta(days=3),
        handed_over_at=now - timedelta(days=2), picked_up_at=now - timedelta(days=2),
    )

    # 6. returned with a dispute, for the admin to decide
    b6 = _booking(speaker, newuser, today - timedelta(days=5), 2, S.DISPUTED, "Birthday party.")
    _paid(b6, now - timedelta(days=6))
    _report(b6, owner, "pickup", "Speaker and mic working, no marks.", now - timedelta(days=5))
    _report(b6, owner, "return", "Microphone is missing and there is a crack on the side.", now - timedelta(days=3))
    Booking.objects.filter(pk=b6.pk).update(
        approved_at=now - timedelta(days=6), confirmed_at=now - timedelta(days=6),
        handed_over_at=now - timedelta(days=5), picked_up_at=now - timedelta(days=5),
        returned_at=now - timedelta(hours=30),
    )
    Dispute.objects.create(booking=b6, raised_by=owner,
                           description="The wireless microphone was not returned and the side panel is cracked.")

    # 7. the renter's own item, requested by the owner: one account is owner and renter
    b7 = _booking(books, owner, today + timedelta(days=2), 5, S.REQUESTED, "For my nephew's exam.")
    notify(renter, "booking_requested", "New booking request", f"Ali Owner wants to rent {books.title}.", b7)

    # history for recommendations
    from catalog.models import Favourite, RecentView

    Favourite.objects.create(user=renter, listing=grinder)
    Favourite.objects.create(user=renter, listing=tent)
    RecentView.objects.create(user=renter, listing=camera)
    RecentView.objects.create(user=renter, listing=grinder)

    Report.objects.create(reporter=renter, target_type=Report.TargetType.LISTING, target_id=grinder.pk,
                          reason="The photos look like they are from the internet.")
    return True
