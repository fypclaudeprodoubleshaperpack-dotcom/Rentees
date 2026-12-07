from django.core.management.base import BaseCommand
from django.utils import timezone

from accounts.models import User
from catalog.models import Product
from rentals import demo
from rentals.models import Order


def pkr(v):
    return "-" if v is None else f"PKR {v:,.0f}"


class Command(BaseCommand):
    help = "Print the sample logins, items and orders (what is in the database now)."

    def add_arguments(self, parser):
        parser.add_argument("--api", default="http://127.0.0.1:8000", help="Backend address to show.")

    def handle(self, *args, api="http://127.0.0.1:8000", **options):
        out, bold = self.stdout.write, self.style.MIGRATE_HEADING
        api = api.rstrip("/")

        out(bold("\nSAMPLE LOGINS") + f"   (password for all: {demo.PASSWORD})")
        for email, *_rest, note in demo.ACCOUNTS:
            u = User.objects.filter(email=email).first()
            if not u:
                continue
            role = u.get_role_display()
            if u.role == "renter" and not u.is_approved:
                role += " (not approved)"
            out(f"  {role:<24} {email:<22} {note}")

        out(bold("\nITEMS FOR RENT") + "   1 hour / 5 hours / 12 hours / 1 day, deposit")
        for p in Product.objects.select_related("renter").order_by("status", "id"):
            prices = " / ".join(pkr(getattr(p, f)) for f in
                                ("price_1_hour", "price_5_hours", "price_12_hours", "price_1_day"))
            status = "" if p.status == Product.Status.APPROVED else f"  [{p.get_status_display()}]"
            out(f"  {p.title:<28} {prices}, deposit {pkr(p.security_deposit)}{status}")

        orders = Order.objects.select_related("product", "customer").order_by("start_time")
        if orders:
            out(bold("\nORDERS"))
            for o in orders:
                out(f"  {o.order_number:<14} {o.product.title:<26} {o.get_status_display():<28} "
                    f"{pkr(o.total_amount):>13}  {timezone.localtime(o.start_time):%d %b %H:%M}  {o.customer.email}")

        out(bold("\nLINKS"))
        out(f"  API:          {api}/api/")
        out(f"  API docs:     {api}/api/docs/")
        out(f"  Django admin: {api}/django-admin/  (admin@demo.test)\n")
