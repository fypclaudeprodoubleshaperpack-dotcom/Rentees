"""RentEase API (FastAPI).

Run with `python manage.py runserver` (or `uvicorn app.main:app`).
Interactive docs: /api/docs/
"""
import logging
import threading
import time
from pathlib import Path

from fastapi import FastAPI
from fastapi.middleware.cors import CORSMiddleware
from fastapi.staticfiles import StaticFiles
from starlette.concurrency import run_in_threadpool

from . import errors
from .config import settings
from .db import SessionLocal
from .routers import admin, auth, catalog, rentals

logging.basicConfig(level=settings.LOG_LEVEL, format="%(asctime)s %(levelname)s %(name)s: %(message)s")
log = logging.getLogger("rentease")

app = FastAPI(
    title="RentEase API",
    description="REST API of RentEase, the item rental and resource sharing app.",
    version="3.0.0",
    docs_url="/api/docs/",
    redoc_url=None,
    openapi_url="/api/schema/",
)
errors.install(app)

app.add_middleware(
    CORSMiddleware,
    allow_origins=settings.CORS_ORIGINS or ["*"],
    allow_origin_regex=None if settings.CORS_ORIGINS else ".*",
    allow_credentials=False,
    allow_methods=["*"],
    allow_headers=["*"],
)

for r in (auth.router, catalog.router, rentals.router, admin.router):
    app.include_router(r)

settings.MEDIA_ROOT.mkdir(parents=True, exist_ok=True)
app.mount(settings.MEDIA_URL.rstrip("/"), StaticFiles(directory=settings.MEDIA_ROOT), name="media")


# The web admin dashboard (React, in admin_web/), served at /admin/.
ADMIN_WEB = Path(__file__).resolve().parent.parent / "admin_web"
if ADMIN_WEB.is_dir():
    app.mount("/admin", StaticFiles(directory=ADMIN_WEB, html=True), name="admin")


@app.get("/", include_in_schema=False)
def home():
    return {"name": "RentEase API", "docs": "/api/docs/", "admin_dashboard": "/admin/"}


# ---------------------------------------------------------------- timed rules

_last = 0.0
_running = threading.Lock()


def run_due_tasks_now():
    from .services.bookings import run_due_tasks

    with SessionLocal() as db:
        return run_due_tasks(db)


def _due_tasks():
    if not _running.acquire(blocking=False):
        return
    try:
        run_due_tasks_now()
    except Exception:
        log.exception("due tasks failed")
    finally:
        _running.release()


@app.middleware("http")
async def due_tasks(request, call_next):
    """Runs the timed booking rules (expiry, auto-complete, reminders) at
    most once every DUE_TASKS_INTERVAL seconds, after a request. This keeps
    the project free of a separate worker process; in production, also run
    `python manage.py process_due_tasks` from cron."""
    global _last
    response = await call_next(request)
    interval = settings.DUE_TASKS_INTERVAL
    if interval and time.monotonic() - _last > interval:
        _last = time.monotonic()
        await run_in_threadpool(_due_tasks)
    return response
