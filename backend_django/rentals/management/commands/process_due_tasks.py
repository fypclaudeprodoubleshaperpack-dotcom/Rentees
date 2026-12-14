from django.core.management.base import BaseCommand

from rentals.services import run_due_tasks


class Command(BaseCommand):
    help = ("Expire unanswered requests and unpaid approvals, complete bookings after the dispute "
            "window and send pickup/return reminders. Run every few minutes from cron.")

    def handle(self, *args, **options):
        done = run_due_tasks()
        self.stdout.write(", ".join(f"{k}: {v}" for k, v in done.items()))
