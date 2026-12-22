"""
Sample data so the app is not empty on the first run.
It runs only when the database has no users yet.

Sample logins (password for all: Demo@1234)
  admin@demo.test   - admin dashboard
  owner@demo.test   - owns most of the items
  renter@demo.test  - rents items
"""
import shutil
from datetime import date, datetime, timedelta
from decimal import Decimal
from pathlib import Path

import ai
from helpers import UPLOAD_DIR
from models import (Booking, Category, EarningsEntry, Listing, ListingImage, Payment,
                    ProhibitedItem, Review, User)
from rules import quote, update_ratings
from security import hash_password

PHOTOS = Path(__file__).parent / "seed_images"

CATEGORIES = ["Power Tools", "Hand Tools", "Garden Tools", "Cleaning Equipment",
              "Generators and Power", "Ladders and Access", "Cameras and Electronics",
              "Event Supplies", "Weapons"]

# title, category, condition, rate, deposit, area, lat, lng, photos, description
ITEMS = [
    ("Bosch hammer drill", "Power Tools", "good", 900, 5000, "Civil Lines, Gujrat", 32.5752, 74.0790,
     ["hammer_drill.jpg", "hammer_drill_2.jpg"],
     "Strong hammer drill for concrete and brick walls. Comes with 5 drill bits and a carry case. Good for fixing shelves, AC brackets and curtain rods."),
    ("Cordless drill 18V with two batteries", "Power Tools", "new", 700, 4000, "Model Town, Gujrat", 32.5810, 74.0705,
     ["cordless_drill.jpg", "cordless_drill_2.jpg"],
     "Light cordless drill and screwdriver. Two batteries and charger included, so you can work all day. Easy for furniture assembly."),
    ("Makita angle grinder", "Power Tools", "good", 600, 3500, "GT Road, Gujrat", 32.5680, 74.0850,
     ["angle_grinder.jpg"], "Angle grinder for cutting and grinding metal, tiles and stone. Cutting disc and grinding disc included. Safety glasses given."),
    ("DeWalt circular saw", "Power Tools", "good", 1100, 7000, "Shadman Colony, Gujrat", 32.5620, 74.0720,
     ["circular_saw.jpg"], "Circular saw for straight cuts in wood and plywood. Sharp blade fitted. Ideal for carpentry and home renovation work."),
    ("Bosch jigsaw", "Power Tools", "fair", 500, 3000, "Rehman Shaheed Road, Gujrat", 32.5700, 74.0650,
     ["jigsaw.jpg", "jigsaw_2.jpg"], "Jigsaw for curved cuts in wood, plastic and thin metal. A few spare blades included. Older model but works well."),
    ("Makita orbital sander", "Power Tools", "good", 450, 2500, "Civil Lines, Gujrat", 32.5760, 74.0805,
     ["orbital_sander.jpg", "orbital_sander_2.jpg"], "Random orbit sander for smoothing furniture and doors before painting. 10 sanding sheets included."),
    ("Hot air heat gun", "Power Tools", "good", 300, 1500, "Jinnah Road, Gujrat", 32.5735, 74.0760,
     ["heat_gun.jpg"], "Heat gun for removing old paint, bending PVC pipes and shrink wrapping. Two heat settings."),
    ("Petrol pressure washer", "Cleaning Equipment", "good", 1500, 8000, "Model Town, Gujrat", 32.5825, 74.0690,
     ["pressure_washer.jpg"], "High pressure washer for cleaning cars, driveways, walls and water tanks. Petrol engine, no electricity needed."),
    ("Wet and dry vacuum cleaner", "Cleaning Equipment", "new", 800, 4000, "Satellite Town, Gujrat", 32.5600, 74.0900,
     ["wet_dry_vacuum.jpg"], "Vacuum that picks up water and dust. Great for cleaning after construction, flooded rooms and car interiors."),
    ("Petrol generator 7.5 kVA", "Generators and Power", "good", 3500, 20000, "GT Road, Gujrat", 32.5670, 74.0870,
     ["generator.jpg"], "Large petrol generator for weddings, events and load shedding. Runs lights, fans and one AC. Fuel not included."),
    ("Arc welding machine", "Power Tools", "fair", 1300, 6000, "Industrial Area, Gujrat", 32.5550, 74.0950,
     ["welder.jpg"], "Welding machine for gates, grills and metal repairs. Welding rods and helmet available on request. Experience needed."),
    ("Aluminium step ladder 8 ft", "Ladders and Access", "good", 350, 2000, "Civil Lines, Gujrat", 32.5745, 74.0815,
     ["step_ladder.jpg"], "Strong 8 foot step ladder for painting, fan cleaning and changing lights. Folds flat for carrying."),
    ("Petrol lawn mower", "Garden Tools", "good", 1000, 6000, "Model Town, Gujrat", 32.5800, 74.0720,
     ["lawn_mower.jpg"], "Lawn mower for cutting grass in gardens and small lawns. Grass bag included."),
    ("Heavy duty wheelbarrow", "Garden Tools", "fair", 250, 1500, "Shadman Colony, Gujrat", 32.5630, 74.0700,
     ["wheelbarrow.jpg"], "Wheelbarrow for carrying sand, bricks, soil and garden waste. Solid tyre, no puncture."),
    ("Socket wrench set 20 pieces", "Hand Tools", "good", 300, 2000, "Jinnah Road, Gujrat", 32.5728, 74.0770,
     ["socket_set.jpg"], "Metric socket set for car and motorbike repairs. Ratchet handle and extension bar included."),
    ("Screwdriver and tool rack set", "Hand Tools", "good", 200, 1000, "Satellite Town, Gujrat", 32.5610, 74.0880,
     ["screwdriver_set.jpg"], "Full set of flat and star screwdrivers, pliers and spanners for small home repairs."),
    ("Mechanic tool box", "Hand Tools", "good", 400, 2500, "GT Road, Gujrat", 32.5660, 74.0840,
     ["tool_box.jpg"], "Tray tool box with hammer, spanners, pliers, measuring tape and screwdrivers. Everything for basic repairs."),
]


def copy_photo(name: str) -> str:
    target = UPLOAD_DIR / f"seed_{name}"
    if not target.exists():
        shutil.copy(PHOTOS / name, target)
    return f"/uploads/seed_{name}"


def add_sample_data(db):
    if db.query(User).first():
        return
    print("Adding sample data...")
    password = hash_password("Demo@1234")
    admin = User(full_name="Admin", email="admin@demo.test", phone="03000000000",
                 password_hash=password, role="admin")
    owner = User(full_name="Ali Raza", email="owner@demo.test", phone="03001234567", password_hash=password)
    renter = User(full_name="Sara Khan", email="renter@demo.test", phone="03007654321", password_hash=password)
    owner2 = User(full_name="Bilal Ahmed", email="bilal@demo.test", phone="03111234567", password_hash=password)
    db.add_all([admin, owner, renter, owner2])

    categories = {name: Category(name=name, is_prohibited=(name == "Weapons")) for name in CATEGORIES}
    db.add_all(categories.values())
    db.flush()
    for word in ["pistol", "gun", "rifle", "explosive", "fireworks", "drugs"]:
        db.add(ProhibitedItem(keyword=word, rule_type="prohibited", created_by=admin.user_id,
                              note="Weapons, explosives and illegal items can't be rented."))

    listings = []
    for i, (title, cat, cond, rate, dep, area, lat, lng, photos, text) in enumerate(ITEMS):
        listing = Listing(owner_id=(owner if i % 3 else owner2).user_id, category_id=categories[cat].category_id,
                          title=title, description=text, condition=cond, daily_rate=rate, deposit=dep,
                          area_text=area, pickup_lat=lat, pickup_lng=lng, status="active",
                          available_from=date.today() - timedelta(days=60),
                          created_at=datetime.now() - timedelta(days=30 - i))
        db.add(listing)
        db.flush()
        for n, photo in enumerate(photos):
            db.add(ListingImage(listing_id=listing.listing_id, url=copy_photo(photo), sort_order=n))
        listings.append(listing)
    listings[-1].status = "pending_review"       # one item for the admin to approve
    db.flush()
    for listing in listings:
        db.refresh(listing)
        ai.save_listing_embedding(db, listing)

    # a finished rental with reviews, so ratings and earnings are not empty
    drill = listings[0]
    start = date.today() - timedelta(days=12)
    done = Booking(listing_id=drill.listing_id, renter_id=renter.user_id, start_date=start,
                   end_date=start + timedelta(days=2), status="completed",
                   picked_up_at=datetime.now() - timedelta(days=12),
                   returned_at=datetime.now() - timedelta(days=9),
                   **quote(db, drill, start, start + timedelta(days=2)))
    db.add(done)
    db.flush()
    db.add(Payment(booking_id=done.booking_id, kind="charge", amount=done.total_amount,
                   status="succeeded", receipt_no="RE-SAMPLE-0001"))
    db.add(Payment(booking_id=done.booking_id, kind="deposit_refund", amount=done.deposit,
                   status="succeeded", receipt_no="RE-SAMPLE-0002"))
    db.add(EarningsEntry(owner_id=drill.owner_id, booking_id=done.booking_id, amount=done.rental_fee))
    for reviewer, reviewee, stars, text in [
            (renter, drill.owner_id, 5, "Drill worked perfectly and pickup was easy."),
            (db.get(User, drill.owner_id), renter.user_id, 5, "Returned on time and clean.")]:
        review = Review(booking_id=done.booking_id, reviewer_id=reviewer.user_id,
                        reviewee_id=reviewee, rating=stars, comment=text)
        db.add(review)
        db.flush()
        update_ratings(db, review)

    # a new request waiting for the owner's answer
    washer = listings[7]
    start = date.today() + timedelta(days=3)
    db.add(Booking(listing_id=washer.listing_id, renter_id=renter.user_id, start_date=start,
                   end_date=start + timedelta(days=1), **quote(db, washer, start, start + timedelta(days=1))))
    db.commit()
    print("Sample data added. Password for all sample accounts: Demo@1234")
