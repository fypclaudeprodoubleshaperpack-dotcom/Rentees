"""Sample data for trying RentEase locally. Used by `manage.py seed_demo`
and `manage.py demo_details`.

Never run this against a real (production) database: the passwords are public.
"""
import io
from pathlib import Path
from datetime import datetime, time, timedelta
from decimal import Decimal

from sqlalchemy import exists, select
from sqlalchemy.orm import joinedload

from .db import localdate, localtime, make_aware, now as _now
from .files import save_image
from .models import (
    Address, Booking, BookingStatus as S, Category, ConditionReport, Dispute, EarningsEntry, Favourite, Listing,
    ListingImage, ListingStatus, Payment, PaymentKind, PaymentStatus, ProhibitedItem, RecentView, Report, Review,
    Role, SystemSetting, TargetType, User, new_receipt_no,
)
from .security import hash_password
from .services import bookings as services
from .services.notify import notify, setting_decimal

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
    ("Power Tools", "Drills, saws, grinders and sanders", False),
    ("Hand Tools", "Spanners, socket sets and screwdrivers", False),
    ("Garden Tools", "Mowers, wheelbarrows and trimmers", False),
    ("Ladders & Access", "Step ladders and extension ladders", False),
    ("Cleaning Equipment", "Pressure washers and wet & dry vacuums", False),
    ("Generators & Welding", "Petrol generators and welding machines", False),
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

# owner, category, title, description, condition, daily rate, deposit, area, photos
# (photos in app/demo_images, credits in app/demo_images/CREDITS.md)
LISTINGS = [
    ("owner", "Power Tools", "Rotary hammer drill (SDS)",
     "Corded SDS rotary hammer drill for walls and concrete, with a set of 6 bits and a carry case. "
     "Good for putting up shelves, curtain rods and AC brackets.", "good", 500, 3000, "Model Town",
     ["hammer_drill.jpg", "hammer_drill_2.jpg"]),
    ("owner", "Power Tools", "Cordless drill driver 18V",
     "18V cordless drill with two batteries, charger and a box of screwdriver and drill bits. "
     "For furniture assembly and light drilling.", "good", 350, 2500, "Model Town",
     ["cordless_drill.jpg", "cordless_drill_2.jpg"]),
    ("owner", "Power Tools", "Makita angle grinder",
     "4.5 inch angle grinder with cutting and grinding discs for metal, tiles and stone.", "fair", 400, 2500,
     "GT Road", ["angle_grinder.jpg"]),
    ("owner", "Power Tools", "DeWalt circular saw",
     "Cordless circular saw with a sharp 165 mm blade and a spare blade. Straight cuts in wood and plywood.",
     "good", 700, 5000, "Kutchery Chowk", ["circular_saw.jpg"]),
    ("owner", "Power Tools", "Bosch cordless jigsaw",
     "Jigsaw for curved cuts in wood, plastic and thin metal. Comes with 5 blades.", "new", 450, 3000,
     "Kutchery Chowk", ["jigsaw.jpg", "jigsaw_2.jpg"]),
    ("owner", "Power Tools", "Makita orbital sander",
     "Random orbit sander with dust bag and 20 sanding pads (80 to 240 grit). For doors and furniture.",
     "good", 400, 2500, "Model Town", ["orbital_sander.jpg", "orbital_sander_2.jpg"]),
    ("owner", "Power Tools", "Hot air heat gun",
     "2000W heat gun with two heat settings. Strips paint, shrinks tubing and bends PVC pipe.", "good", 250, 1500,
     "GT Road", ["heat_gun.jpg"]),
    ("owner", "Cleaning Equipment", "Petrol pressure washer",
     "Petrol pressure washer with 10 m hose and lance. Cleans cars, driveways, water tanks and walls.", "good",
     1200, 8000, "Jalalpur Jattan Road", ["pressure_washer.jpg"]),
    ("owner", "Cleaning Equipment", "Wet & dry vacuum cleaner",
     "Wet and dry vacuum with all attachments. For water spills, workshops and after-construction dust.",
     "new", 600, 4000, "Model Town", ["wet_dry_vacuum.jpg"]),
    ("owner", "Generators & Welding", "Petrol generator 7.5 kVA",
     "7.5 kVA petrol generator on wheels for load shedding, events and site work. Tank lasts about 8 hours.",
     "good", 2500, 20000, "Kutchery Chowk", ["generator.jpg"]),
    ("owner", "Generators & Welding", "Arc welding machine",
     "Arc welder with cables, earth clamp, helmet and gloves. For gates, grills and small repairs.", "fair",
     1500, 10000, "GT Road", ["welder.jpg"]),
    ("owner", "Ladders & Access", "Wooden step ladder 6 ft",
     "Strong wooden step ladder, 6 feet. For painting, ceiling fans and light fittings.", "good", 200, 1500,
     "Model Town", ["step_ladder.jpg"]),
    ("owner", "Garden Tools", "Push reel lawn mower",
     "Manual reel mower, no fuel needed. Cuts small and medium lawns neatly.", "good", 300, 2500,
     "University Road", ["lawn_mower.jpg"]),
    ("owner", "Garden Tools", "Garden wheelbarrow",
     "Steel wheelbarrow with a pneumatic tyre. Moves soil, sand, bricks and plants.", "fair", 150, 1000,
     "Jalalpur Jattan Road", ["wheelbarrow.jpg"]),
    ("renter", "Hand Tools", "Socket wrench set (20 pc)",
     "Metric deep socket set, 1/2 inch drive, with ratchet and extension bar, in a hard case.", "good", 200, 1500,
     "University Road", ["socket_set.jpg"]),
    ("renter", "Hand Tools", "Screwdriver and plier set",
     "Rack of flat and Phillips screwdrivers, pliers and cutters for electrical and home repairs.", "good",
     150, 1000, "University Road", ["screwdriver_set.jpg", "tool_box.jpg"]),
]


PHOTOS = Path(__file__).resolve().parent / "demo_images"


def _photo(name):
    """A sample photo from app/demo_images, or a plain tile if it is missing."""
    path = PHOTOS / name
    if path.exists():
        return path.read_bytes()
    from PIL import Image, ImageDraw

    im = Image.new("RGB", (800, 600), "#127a5d")
    d = ImageDraw.Draw(im)
    d.rectangle((250, 180, 550, 420), outline="white", width=12)
    buf = io.BytesIO()
    im.save(buf, "JPEG")
    return buf.getvalue()


def hourly(daily):
    """Sample hourly price: about a sixth of the day price, rounded to 10."""
    return max(10, round(daily / 6 / 10) * 10)


def _booking(db, listing, renter, start, days, status, message="", hours=0, at=10):
    """A booking with the real fee rules, written directly so that past
    times are allowed for the sample history. It starts on day `start`
    at `at` o'clock and lasts `days` days plus `hours` hours."""
    begin = make_aware(datetime.combine(start, time(at)))
    end = begin + timedelta(days=days, hours=hours)
    days, hours, rental = services.price(listing, days * 24 + hours)
    service = (rental * setting_decimal(db, "service_fee_rate")).quantize(Decimal("0.01"))
    b = Booking(listing=listing, renter=renter, start_time=begin, end_time=end, days=days, hours=hours,
                hourly_rate=listing.hourly_rate, daily_rate=listing.daily_rate, rental_fee=rental,
                service_fee=service, deposit=listing.deposit, total_amount=rental + service + listing.deposit,
                status=status, renter_message=message)
    db.add(b)
    db.flush()
    return b


def _paid(db, b, when):
    p = Payment(booking=b, kind=PaymentKind.CHARGE, amount=b.total_amount, status=PaymentStatus.SUCCEEDED,
                provider_ref="cs_test_demo" + b.id.hex[:10], receipt_no=new_receipt_no(), created_at=when)
    db.add(p)
    return p


def _report(db, b, user, stage, notes, when):
    db.add(ConditionReport(booking=b, stage=stage, notes=notes, created_by_id=user.id, created_at=when))


def seed(db):
    """Create the sample data. Safe to run again: existing demo data is left alone.

    Returns True if anything was created.
    """
    if db.scalar(select(exists().where(User.email == ACCOUNTS[0][0]))):
        return False

    for key, (value, _) in SystemSetting.DEFAULTS.items():
        if db.get(SystemSetting, key) is None:
            db.add(SystemSetting(key=key, value=value))
    db.flush()

    pw = hash_password(PASSWORD)
    users = {}
    for email, name, phone, is_admin, _ in ACCOUNTS:
        u = User(email=email, password=pw, full_name=name, phone=phone, role=Role.ADMIN if is_admin else Role.USER)
        db.add(u)
        users[email.split("@")[0]] = u
    db.flush()
    admin, owner, renter, newuser = users["admin"], users["owner"], users["renter"], users["newuser"]

    db.add(Address(user=owner, label="Home", address_text="House 12, Street 4, Model Town, Gujrat",
                   area_text="Model Town, Gujrat", latitude=Decimal("32.5742"), longitude=Decimal("74.0789"),
                   is_default=True))
    db.add(Address(user=renter, label="Hostel",
                   address_text="Girls Hostel 2, University of Gujrat, Hafiz Hayat Campus",
                   area_text="University Road, Gujrat", latitude=Decimal("32.6380"), longitude=Decimal("74.1630"),
                   is_default=True))

    cats = {}
    for i, (name, desc, prohibited) in enumerate(CATEGORIES):
        cats[name] = Category(name=name, description=desc, is_prohibited=prohibited, sort_order=i)
        db.add(cats[name])
    for keyword, rule_type, note in RULES:
        db.add(ProhibitedItem(keyword=keyword, rule_type=rule_type, note=note, created_by_id=admin.id))
    db.flush()

    today = localdate()
    now = _now()
    items = {}
    for i, (who, cat, title, desc, cond, rate, dep, area, photos) in enumerate(LISTINGS):
        lat, lng = AREAS[area]
        listing = Listing(
            owner=users[who], category=cats[cat], title=title, description=desc, condition=cond,
            hourly_rate=Decimal(hourly(rate)), daily_rate=Decimal(rate), deposit=Decimal(dep),
            pickup_address=f"Near {area}, Gujrat (exact house shared after payment)",
            latitude=Decimal(str(round(lat + i * 0.001, 6))), longitude=Decimal(str(lng)),
            area_text=f"{area}, Gujrat", available_from=today - timedelta(days=60), status=ListingStatus.ACTIVE,
        )
        for n, photo in enumerate(photos):
            listing.images.append(ListingImage(image=save_image(_photo(photo), "listings/demo"), sort_order=n))
        db.add(listing)
        items[title] = listing

    # waiting for the admin, and a draft
    db.add(Listing(
        owner=owner, category=cats["Ladders & Access"], title="Aluminium extension ladder 6m", condition="good",
        description="Folding extension ladder, safe up to 150 kg.", hourly_rate=Decimal(100),
        daily_rate=Decimal(600), deposit=Decimal(3000), pickup_address="House 12, Street 4, Model Town, Gujrat",
        area_text="Model Town, Gujrat", available_from=today, status=ListingStatus.PENDING_REVIEW,
    ))
    db.add(Listing(
        owner=owner, category=cats["Power Tools"], title="Concrete mixer (draft)", condition="good",
        description="One-bag electric concrete mixer.", hourly_rate=Decimal(300), daily_rate=Decimal(1800),
        deposit=Decimal(1000), pickup_address="House 12, Street 4, Model Town, Gujrat",
        area_text="Model Town, Gujrat", available_from=today, status=ListingStatus.DRAFT,
    ))
    db.flush()

    drill, generator, washer = (items["Rotary hammer drill (SDS)"], items["Petrol generator 7.5 kVA"],
                                items["Petrol pressure washer"])
    welder, saw, sander = items["Arc welding machine"], items["DeWalt circular saw"], items["Makita orbital sander"]
    grinder, sockets = items["Makita angle grinder"], items["Socket wrench set (20 pc)"]
    days = lambda n: now - timedelta(days=n)  # noqa: E731

    # 1. completed last month: the drill example from the documentation (PKR 500 x 3 days)
    done = _booking(db, drill, renter, today - timedelta(days=30), 3, S.COMPLETED, "Need it to put up shelves.")
    _paid(db, done, days(31))
    _report(db, done, owner, "pickup", "Works fine, case and 6 bits included.", days(30))
    _report(db, done, owner, "return", "Returned clean with all bits.", days(27))
    db.add(Payment(booking=done, kind=PaymentKind.DEPOSIT_REFUND, amount=done.deposit, status=PaymentStatus.SUCCEEDED,
                   provider_ref="re_test_demo1", receipt_no=new_receipt_no()))
    db.add(EarningsEntry(owner_id=owner.id, booking=done, amount=done.rental_fee, note="Rental fee"))
    done.created_at, done.approved_at, done.confirmed_at = days(32), days(31), days(31)
    done.handed_over_at, done.picked_up_at, done.returned_at, done.completed_at = days(30), days(30), days(27), days(25)
    db.add(Review(booking=done, reviewer_id=renter.id, reviewee_id=owner.id, listing_id=drill.id, rating=5,
                  comment="Drill was in perfect condition and Ali was on time."))
    db.add(Review(booking=done, reviewer_id=owner.id, reviewee_id=renter.id, rating=5,
                  comment="Returned on time and clean. Recommended renter."))
    services.refresh_ratings(db, user=owner, listing=drill)
    services.refresh_ratings(db, user=renter)

    # 2. confirmed (paid), starting today: the owner can hand it over
    b2 = _booking(db, generator, renter, today, 2, S.CONFIRMED, "Backup power for my cousin's wedding.")
    _paid(db, b2, now - timedelta(hours=20))
    b2.approved_at, b2.confirmed_at = now - timedelta(hours=22), now - timedelta(hours=20)

    # 3. a new request next week: the owner can approve or reject
    b3 = _booking(db, washer, renter, today + timedelta(days=7), 3, S.REQUESTED, "Cleaning the house before Eid.")
    notify(db, owner, "booking_requested", "New booking request", f"Sara Renter wants to rent {washer.title} next week.", b3)

    # 4. approved, waiting for payment: an hourly booking, 5 hours in the evening
    b4 = _booking(db, welder, renter, today + timedelta(days=3), 0, S.APPROVED, "Repairing the main gate.",
                  hours=5, at=18)
    b4.approved_at, b4.payment_due_at = now, now + timedelta(hours=24)
    notify(db, renter, "booking_approved", "Booking approved: please pay",
           f"{welder.title} is approved. Pay within 24 hours to confirm.", b4)

    # 5. active, return due tomorrow: the owner can confirm the return
    b5 = _booking(db, sander, renter, today - timedelta(days=2), 4, S.ACTIVE)
    _paid(db, b5, days(3))
    _report(db, b5, owner, "pickup", "Sander working, new pads fitted, small scratch on the body.", days(2))
    b5.approved_at, b5.confirmed_at, b5.handed_over_at, b5.picked_up_at = days(3), days(3), days(2), days(2)

    # 6. returned with a dispute, for the admin to decide
    b6 = _booking(db, saw, newuser, today - timedelta(days=5), 2, S.DISPUTED, "Making a wooden bed frame.")
    _paid(db, b6, days(6))
    _report(db, b6, owner, "pickup", "Saw and both batteries working, blade guard OK.", days(5))
    _report(db, b6, owner, "return", "Spare blade is missing and the blade guard is cracked.", days(3))
    b6.approved_at, b6.confirmed_at, b6.handed_over_at, b6.picked_up_at = days(6), days(6), days(5), days(5)
    b6.returned_at = now - timedelta(hours=30)
    db.add(Dispute(booking=b6, raised_by_id=owner.id,
                   description="The spare blade was not returned and the blade guard is cracked."))

    # 7. the renter's own item, requested by the owner: one account is owner and renter
    b7 = _booking(db, sockets, owner, today + timedelta(days=2), 5, S.REQUESTED, "Servicing my car.")
    notify(db, renter, "booking_requested", "New booking request", f"Ali Owner wants to rent {sockets.title}.", b7)

    # history for recommendations
    db.add(Favourite(user_id=renter.id, listing_id=grinder.id))
    db.add(Favourite(user_id=renter.id, listing_id=washer.id))
    db.add(RecentView(user_id=renter.id, listing_id=generator.id))
    db.add(RecentView(user_id=renter.id, listing_id=grinder.id))

    db.add(Report(reporter_id=renter.id, target_type=TargetType.LISTING, target_id=grinder.id,
                  reason="The photos look like they are from the internet."))
    db.commit()
    return True


def pkr(v):
    return "-" if v is None else f"PKR {v:,.0f}"


def details(db, api="http://127.0.0.1:8000"):
    """The sample logins, items and bookings (what is in the database now), as text."""
    api = api.rstrip("/")
    out = [f"\nSAMPLE LOGINS   (password for all: {PASSWORD})"]
    for email, _name, _phone, _admin, note in ACCOUNTS:
        u = db.scalar(select(User).where(User.email == email))
        if u:
            out.append(f"  {Role.label(u.role):<6} {email:<20} {note}")

    out.append("\nITEMS FOR RENT   hourly and daily rate, deposit")
    for item in db.scalars(select(Listing).options(joinedload(Listing.owner))
                           .where(Listing.status != ListingStatus.DELETED).order_by(Listing.status, Listing.title)):
        st = "" if item.status == ListingStatus.ACTIVE else f"  [{ListingStatus.label(item.status)}]"
        out.append(f"  {item.title:<34} {pkr(item.hourly_rate):>9}/h {pkr(item.daily_rate):>10}/day  "
                   f"deposit {pkr(item.deposit):>11}  {item.owner.full_name}{st}")

    rows = list(db.scalars(select(Booking).order_by(Booking.start_time)))
    if rows:
        out.append("\nBOOKINGS")
        for b in rows:
            out.append(f"  {b.reference:<12} {b.listing.title:<34} {b.status_label:<30} {pkr(b.total_amount):>11}  "
                       f"{localtime(b.start_time):%d %b %H:%M} +{b.days}d {b.hours}h  {b.renter.email}")

    out.append("\nLINKS")
    out.append(f"  API:       {api}/api/")
    out.append(f"  API docs:  {api}/api/docs/")
    out.append("  Admin:     log in to the app as admin@demo.test\n")
    return "\n".join(out)
