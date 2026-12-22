"""
RentEase server. Start it with:   uvicorn main:app --reload --host 0.0.0.0

  API documentation (Swagger):  http://127.0.0.1:8000/docs
  Admin dashboard:              http://127.0.0.1:8000/admin
  User app (after run.ps1):     http://127.0.0.1:8000/app/
"""
import asyncio
from contextlib import asynccontextmanager
from pathlib import Path

from fastapi import FastAPI
from fastapi.middleware.cors import CORSMiddleware
from fastapi.responses import RedirectResponse
from fastapi.staticfiles import StaticFiles

import ai
import rules
from database import Base, SessionLocal, engine
from routes import accounts, admin, bookings, listings, notifications, payments
from seed import add_sample_data


async def every_minute():
    """Runs the time rules: expiry, deposit return and reminders."""
    while True:
        with SessionLocal() as db:
            try:
                rules.run_timed_rules(db)
            except Exception as error:
                print("Timed rules failed:", error)
        await asyncio.sleep(60)


@asynccontextmanager
async def lifespan(app: FastAPI):
    Base.metadata.create_all(engine)     # make the tables if they don't exist yet
    with SessionLocal() as db:
        add_sample_data(db)              # only the first time (empty database)
        ai.fill_missing_embeddings(db)   # AI vectors for search (if the model is installed)
    task = asyncio.create_task(every_minute())
    yield
    task.cancel()


app = FastAPI(title="RentEase API", lifespan=lifespan)

# Lets the app run in a browser on this computer (flutter run -d chrome).
app.add_middleware(
    CORSMiddleware,
    allow_origin_regex=r"http://(localhost|127\.0\.0\.1)(:\d+)?",
    allow_methods=["*"],
    allow_headers=["*"],
)

app.include_router(accounts.router)
app.include_router(listings.router)
app.include_router(bookings.router)
app.include_router(payments.router)
app.include_router(notifications.router)
app.include_router(admin.router)

app.mount("/uploads", StaticFiles(directory="uploads"), name="uploads")
app.mount("/static", StaticFiles(directory="static"), name="static")


class AppFiles(StaticFiles):
    """The user app. "no-cache" makes the browser check for a newer build every time."""
    async def get_response(self, path, scope):
        response = await super().get_response(path, scope)
        response.headers["Cache-Control"] = "no-cache"
        return response


# the user app, built by run.ps1 into app/build/web: open http://127.0.0.1:8000/app/
APP_DIR = Path(__file__).parent.parent / "app" / "build" / "web"
if APP_DIR.exists():
    app.mount("/app", AppFiles(directory=APP_DIR, html=True), name="app")


@app.get("/", include_in_schema=False)
def home():
    return RedirectResponse("/admin")
