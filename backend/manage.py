"""Commands for the RentEase API.

    python manage.py migrate                 create or update the database tables (Alembic)
    python manage.py seed_demo [--details]   add sample users, items and bookings
    python manage.py demo_details            print the sample logins and items
    python manage.py process_due_tasks       expiry, auto-complete and reminders (for cron)
    python manage.py createsuperuser         make an admin account
    python manage.py runserver [host:port]   start the API (uvicorn)
"""
import argparse
import getpass
import os
import sys
from pathlib import Path

BASE_DIR = Path(__file__).resolve().parent
sys.path.insert(0, str(BASE_DIR))


def migrate(args):
    from alembic import command
    from alembic.config import Config

    cfg = Config(str(BASE_DIR / "alembic.ini"))
    cfg.set_main_option("script_location", str(BASE_DIR / "migrations"))
    command.upgrade(cfg, args.revision)
    print("Database is up to date.")


def seed_demo(args):
    from app import demo
    from app.db import SessionLocal

    with SessionLocal() as db:
        print("Sample data added." if demo.seed(db) else "Sample data already there, nothing added.")
        if args.details:
            print(demo.details(db))


def demo_details(args):
    from app import demo
    from app.db import SessionLocal

    with SessionLocal() as db:
        print(demo.details(db, args.api))


def process_due_tasks(args):
    from app.main import run_due_tasks_now

    print(run_due_tasks_now())


def createsuperuser(args):
    from sqlalchemy import select

    from app.db import SessionLocal
    from app.errors import ValidationError
    from app.models import Role, User
    from app.security import hash_password, validate_password

    email = (args.email or input("Email: ")).strip().lower()
    name = args.name or input("Full name: ").strip() or "Admin"
    password = os.getenv("RENTEASE_ADMIN_PASSWORD") or getpass.getpass("Password: ")
    try:
        validate_password(password, email, name)
    except ValidationError as e:
        sys.exit(" ".join(e.detail["password"]))
    with SessionLocal() as db:
        if db.scalar(select(User).where(User.email == email)):
            sys.exit("An account with this email already exists.")
        db.add(User(email=email, full_name=name, phone=args.phone or "", password=hash_password(password),
                    role=Role.ADMIN))
        db.commit()
    print(f"Admin {email} created.")


def runserver(args):
    import uvicorn

    host, _, port = args.addr.rpartition(":")
    uvicorn.run("app.main:app", host=host or "127.0.0.1", port=int(port or 8000), reload=args.reload,
                app_dir=str(BASE_DIR))


def main():
    p = argparse.ArgumentParser(description="RentEase API commands")
    sub = p.add_subparsers(dest="command", required=True)

    s = sub.add_parser("migrate", help="create or update the database tables")
    s.add_argument("revision", nargs="?", default="head")
    s.set_defaults(run=migrate)

    s = sub.add_parser("seed_demo", help="add sample data (local and test databases only)")
    s.add_argument("--details", action="store_true", help="print the sample logins and items afterwards")
    s.set_defaults(run=seed_demo)

    s = sub.add_parser("demo_details", help="print the sample logins, items and bookings")
    s.add_argument("--api", default="http://127.0.0.1:8000")
    s.set_defaults(run=demo_details)

    s = sub.add_parser("process_due_tasks", help="expire, complete and remind (run from cron)")
    s.set_defaults(run=process_due_tasks)

    s = sub.add_parser("createsuperuser", help="make an admin account")
    s.add_argument("--email")
    s.add_argument("--name")
    s.add_argument("--phone")
    s.set_defaults(run=createsuperuser)

    s = sub.add_parser("runserver", help="start the API")
    s.add_argument("addr", nargs="?", default="127.0.0.1:8000")
    s.add_argument("--reload", action="store_true", help="restart when the code changes")
    s.set_defaults(run=runserver)

    args = p.parse_args()
    args.run(args)


if __name__ == "__main__":
    main()
