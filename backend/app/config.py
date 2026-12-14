"""Settings of the RentEase API.

Everything comes from environment variables, or a `.env` file next to
manage.py (see `.env.example`).
"""
import os
from datetime import timedelta
from pathlib import Path
from zoneinfo import ZoneInfo

from dotenv import load_dotenv

BASE_DIR = Path(__file__).resolve().parent.parent
load_dotenv(BASE_DIR / ".env")


def env_bool(name, default=False):
    return os.getenv(name, str(default)).strip().lower() in ("1", "true", "yes", "on")


def env_list(name, default=""):
    return [v.strip() for v in os.getenv(name, default).split(",") if v.strip()]


class Settings:
    def __init__(self):
        self.SECRET_KEY = os.getenv("SECRET_KEY") or os.getenv(
            "DJANGO_SECRET_KEY", "dev-only-insecure-key-change-me-before-deploying-0123456789")
        self.DEBUG = env_bool("DEBUG", env_bool("DJANGO_DEBUG", True))
        self.CORS_ORIGINS = env_list("CORS_ALLOWED_ORIGINS")

        # PostgreSQL by default. USE_SQLITE=1 only for quick tries and tests.
        if os.getenv("DATABASE_URL"):
            self.DATABASE_URL = os.environ["DATABASE_URL"]
        elif env_bool("USE_SQLITE", False):
            self.DATABASE_URL = f"sqlite:///{(BASE_DIR / 'rentease.sqlite3').as_posix()}"
        else:
            self.DATABASE_URL = (
                f"postgresql+psycopg://{os.getenv('POSTGRES_USER', 'postgres')}:{os.getenv('POSTGRES_PASSWORD', '')}"
                f"@{os.getenv('POSTGRES_HOST', 'localhost')}:{os.getenv('POSTGRES_PORT', '5432')}"
                f"/{os.getenv('POSTGRES_DB', 'rentease_db')}"
            )

        self.TIME_ZONE = os.getenv("TIME_ZONE", "UTC")
        self.MEDIA_ROOT = Path(os.getenv("MEDIA_ROOT", BASE_DIR / "media"))
        self.MEDIA_URL = "/media/"
        # largest photo accepted, and photos per listing / report
        self.MAX_UPLOAD_BYTES = 8 * 1024 * 1024
        self.MAX_PHOTOS = 8

        # JWT access tokens are short; refresh tokens rotate on every use
        self.ACCESS_TOKEN_LIFETIME = timedelta(minutes=int(os.getenv("JWT_ACCESS_MINUTES", "15")))
        self.REFRESH_TOKEN_LIFETIME = timedelta(days=int(os.getenv("JWT_REFRESH_DAYS", "30")))
        self.PASSWORD_ITERATIONS = int(os.getenv("PASSWORD_ITERATIONS", "600000"))

        # login/registration and booking requests are rate limited (NFR-03)
        self.THROTTLE_AUTH = os.getenv("THROTTLE_AUTH", "10/min")
        self.THROTTLE_BOOKING = os.getenv("THROTTLE_BOOKING", "20/hour")

        # new and changed listings wait for an admin (FR-03)
        self.LISTINGS_REQUIRE_REVIEW = env_bool("LISTINGS_REQUIRE_REVIEW", True)
        # shared secret of the sandbox payment provider's signed webhooks
        self.PAYMENT_WEBHOOK_SECRET = os.getenv("PAYMENT_WEBHOOK_SECRET", "sandbox-webhook-secret-change-me")
        # expiry, auto-complete and reminders run at most this often (seconds), 0 = off
        self.DUE_TASKS_INTERVAL = int(os.getenv("DUE_TASKS_INTERVAL", "60"))

        # Firebase Cloud Messaging: path to the service-account JSON file.
        # Empty = push is only logged; the in-app notification list always works.
        self.FIREBASE_CREDENTIALS = os.getenv("FIREBASE_CREDENTIALS", "")

        self.LOG_LEVEL = os.getenv("LOG_LEVEL", "INFO")

    @property
    def tz(self):
        return ZoneInfo(self.TIME_ZONE)


settings = Settings()
