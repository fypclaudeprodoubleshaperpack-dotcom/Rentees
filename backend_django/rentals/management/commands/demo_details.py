from django.utils import timezone
from django.core.management.base import BaseCommand

from accounts.models import User
from catalog.models import Listing
from rentals import demo
from rentals.models import Booking


def pkr(v):
    return "-" if v is None else f"PKR {v:,.0f}"


class Command(BaseCommand):
    help = "Print the sample logins, items and bookings (what is in the database now)."

    def add_arguments(self, parser):
        parser.add_argument("--api", default="http://127.0.0.1:8000", help="Backend address to show.")

    def handle(self, *args, api="http://127.0.0.1:8000", **options):
        out, bold = self.stdout.write, self.style.MIGRATE_HEADING
        api = api.rstrip("/")

        out(bold("\nSAMPLE LOGINS") + f"   (password for all: {demo.PASSWORD})")
        for email, _name, _phone, _admin, note in demo.ACCOUNTS:
            u = User.objects.filter(email=email).first()
            if u:
                out(f"  {u.get_role_display():<6} {email:<20} {note}")

        out(bold("\nITEMS FOR RENT") + "   hourly and daily rate, deposit")
        for item in Listing.objects.select_related("owner").exclude(status="deleted").order_by("status", "title"):
            st = "" if item.status == Listing.Status.ACTIVE else f"  [{item.get_status_display()}]"
            out(f"  {item.title:<34} {pkr(item.hourly_rate):>9}/h {pkr(item.daily_rate):>10}/day  deposit {pkr(item.deposit):>11}  "
                f"{item.owner.full_name}{st}")

        bookings = Booking.objects.select_related("listing", "renter").order_by("start_time")
        if bookings:
            out(bold("\nBOOKINGS"))
            for b in bookings:
                out(f"  {b.reference:<12} {b.listing.title:<34} {b.get_status_display():<30} "
                    f"{pkr(b.total_amount):>11}  {timezone.localtime(b.start_time):%d %b %H:%M} +{b.days}d {b.hours}h  {b.renter.email}")

        out(bold("\nLINKS"))
        out(f"  API:          {api}/api/")
        out(f"  API docs:     {api}/api/docs/")
        out(f"  Django admin: {api}/django-admin/  (admin@demo.test)\n")
