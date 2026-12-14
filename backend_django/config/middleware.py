import logging
import time

from django.conf import settings

log = logging.getLogger("rentease.tasks")


class RunDueTasksMiddleware:
    """Runs the timed booking rules (expiry, auto-complete, reminders) at
    most once every DUE_TASKS_INTERVAL seconds, after a request. This keeps
    the project free of a separate worker process; for production, also
    run `manage.py process_due_tasks` from cron."""

    _last = 0.0

    def __init__(self, get_response):
        self.get_response = get_response

    def __call__(self, request):
        response = self.get_response(request)
        interval = settings.DUE_TASKS_INTERVAL
        if interval and time.monotonic() - RunDueTasksMiddleware._last > interval:
            RunDueTasksMiddleware._last = time.monotonic()
            try:
                from rentals.services import run_due_tasks

                run_due_tasks()
            except Exception:
                log.exception("due tasks failed")
        return response
