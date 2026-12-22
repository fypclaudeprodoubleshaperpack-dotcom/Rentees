"""
Database connection.

The address of the database comes from the .env file (DATABASE_URL).
If there is no .env file we use a small SQLite file so the project still runs.
"""
import os

from dotenv import load_dotenv
from sqlalchemy import create_engine
from sqlalchemy.orm import DeclarativeBase, sessionmaker

load_dotenv()

DATABASE_URL = os.getenv("DATABASE_URL", "sqlite:///rentease.db")

if DATABASE_URL.startswith("sqlite"):
    engine = create_engine(DATABASE_URL, connect_args={"check_same_thread": False})
else:
    engine = create_engine(DATABASE_URL)

SessionLocal = sessionmaker(bind=engine, expire_on_commit=False)


class Base(DeclarativeBase):
    pass


def get_db():
    """Gives one database session to an API request and closes it afterwards."""
    db = SessionLocal()
    try:
        yield db
    finally:
        db.close()
