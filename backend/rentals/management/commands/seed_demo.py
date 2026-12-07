from django.core.management import call_command
from django.core.management.base import BaseCommand

from rentals import demo


class Command(BaseCommand):
    help = "Add sample users, products and orders for trying the app. Local/test databases only."

    def add_arguments(self, parser):
        parser.add_argument("--details", action="store_true", help="Print the sample logins and items afterwards.")

    def handle(self, *args, details=False, **options):
        if demo.seed():
            self.stdout.write(self.style.SUCCESS("Sample data added."))
        else:
            self.stdout.write("Sample data already there, nothing added.")
        if details:
            call_command("demo_details", stdout=self.stdout)
