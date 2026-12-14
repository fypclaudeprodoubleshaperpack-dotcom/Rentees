"""Database engine, sessions and shared column types (SQLAlchemy 2)."""
from datetime import date, datetime, time, timedelta, timezone as dt_timezone

from sqlalchemy import DateTime, create_engine, event
from sqlalchemy.orm import DeclarativeBase, sessionmaker
from sqlalchemy.types import TypeDecorator

from .config import settings

UTC = dt_timezone.utc


def make_engine(url):
    kwargs = {"future": True, "pool_pre_ping": True}
    if url.startswith("sqlite"):
        kwargs["connect_args"] = {"check_same_thread": False}
    engine = create_engine(url, **kwargs)
    if url.startswith("sqlite"):
        @event.listens_for(engine, "connect")
        def _fk_on(conn, _):  # SQLite ignores foreign keys unless asked
            conn.execute("PRAGMA foreign_keys=ON")
    return engine


engine = make_engine(settings.DATABASE_URL)
SessionLocal = sessionmaker(bind=engine, autoflush=False, expire_on_commit=False)


class Base(DeclarativeBase):
    pass


def get_db():
    """FastAPI dependency: one session per request, rolled back on errors."""
    db = SessionLocal()
    try:
        yield db
    except Exception:
        db.rollback()
        raise
    finally:
        db.close()


class UTCDateTime(TypeDecorator):
    """Aware datetimes in Python, stored as UTC in the database (works the
    same on PostgreSQL and SQLite)."""

    impl = DateTime
    cache_ok = True

    def process_bind_param(self, value, dialect):
        if value is None:
            return None
        if value.tzinfo is None:
            raise ValueError("naive datetime")
        return value.astimezone(UTC).replace(tzinfo=None)

    def process_result_value(self, value, dialect):
        return None if value is None else value.replace(tzinfo=UTC)


# ---------------------------------------------------------------- time helpers

def now():
    return datetime.now(UTC)


def localtime(dt):
    return dt.astimezone(settings.tz)


def localdate(dt=None):
    return localtime(dt or now()).date()


def make_aware(naive):
    """A naive local date-time (server time zone) -> aware datetime."""
    return naive.replace(tzinfo=settings.tz)


def day_start(d: date):
    """Midnight at the start of local day d."""
    return make_aware(datetime.combine(d, time.min))


def days_of(start, end):
    """First and last local day touched by [start, end)."""
    return localtime(start).date(), localtime(end - timedelta(microseconds=1)).date()
