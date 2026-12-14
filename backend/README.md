# RentEase API (FastAPI + PostgreSQL)

REST API for **RentEase: An App for Item Rental and Resource Sharing** (the FYP document).
People in one community lend and borrow everyday items by the hour or by the day. It is built with the stack the
document names, using simple, common libraries: **FastAPI**, Pydantic, **SQLAlchemy 2** with **Alembic**
migrations, PyJWT, Pillow and **firebase-admin** (push notifications).

There are two kinds of account:

| Role | Can do |
|---|---|
| **user** | One account is both **owner** and **renter**. List items, browse and search (keyword or AI), book, pay (sandbox), hand over and return items, raise disputes, review, report |
| **admin** | Review listings, suspend or reactivate users, handle reports and disputes, manage categories and prohibited items, change system settings, see statistics and the audit log |

Auth is **JWT** (`Authorization: Bearer <access>`, access token 15 minutes, refresh tokens rotate).
Interactive docs: **`/api/docs/`** (Swagger) lists every endpoint; the OpenAPI schema is at `/api/schema/`.

---

## Quick start: run everything with sample data

From the project folder (`Rental APP`), double-click **`run.bat`**, or in PowerShell:

```powershell
.\run.ps1
```

It installs the Python packages, downloads a private PostgreSQL 17 on the first run (into
`%LOCALAPPDATA%\RentalApp`, port 5433, database `rentease_db`), creates the tables, adds sample data,
starts the API on http://127.0.0.1:8000 (which also serves the React admin dashboard at `/admin/`) and serves the Flutter web app:

| Front end | Link | Sample login |
|---|---|---|
| RentEase app (owners and renters) | http://127.0.0.1:8081/?portal=app | renter@demo.test |
| Admin dashboard (React) | http://127.0.0.1:8000/admin/ | admin@demo.test |

All sample passwords are `Demo-pass-2026`. Other sample accounts: `owner@demo.test` (owns most items)
and `newuser@demo.test` (no history, so gets "popular" recommendations). Never run `seed_demo` on a
real database.

| Option | Does |
|---|---|
| `-App android` | Also run the app on an Android emulator or USB phone |
| `-App none` | Start the API only |
| `-NoBrowser` | Don't open the browser; just print the links |
| `-Reset` | Empty the database and start again from fresh sample data |
| `-Database sqlite` | Quick try without PostgreSQL (`backend\rentease.sqlite3`) |
| `-Database external` | Use your own PostgreSQL server, as set in `backend\.env` |

## Admin dashboard (React)

The web admin dashboard named in the documentation is a React 18 app in `admin_web/`. React, ReactDOM and
`htm` (JSX-like templates) are bundled in `admin_web/vendor/`, so it needs no Node.js or build step: the API
serves it at **http://127.0.0.1:8000/admin/**. It covers the statistics dashboard, users (suspend and
reactivate), listing review (approve, reject, remove), bookings, payments, reports, disputes (deposit
decisions), categories and prohibited items, system settings and the audit log.

The sample items are hardware tools with real photos from `app/demo_images/` (Creative Commons; see
`app/demo_images/CREDITS.md`). If your database already has the older sample data, run `.\run.ps1 -Reset`
once to reload it.

## Manual setup

```powershell
cd backend
python -m venv .venv
.venv\Scripts\activate
pip install -r requirements.txt
copy .env.example .env          # then set POSTGRES_PASSWORD and SECRET_KEY
psql -U postgres -c "CREATE DATABASE rentease_db;"
python manage.py migrate        # Alembic: creates or updates the tables
python manage.py seed_demo      # optional sample data
python manage.py runserver 0.0.0.0:8000      # uvicorn; add --reload while developing
python manage.py createsuperuser             # an admin account for a real database
```

Tests (36, each on a fresh SQLite database, a few seconds): `python -m pytest`

After changing `app/models.py`, make a migration with
`alembic revision --autogenerate -m "what changed"` and apply it with `python manage.py migrate`.

Scheduled jobs (expire unanswered requests and unpaid approvals, release deposits after the dispute
window, pickup and return reminders) run by themselves on incoming requests at most once a minute.
On a server you can also run `python manage.py process_due_tasks` from cron or Task Scheduler.

## Push notifications (Firebase Cloud Messaging)

Every notification is saved and shown in the app's list. It is also pushed to the user's phones and
browsers when Firebase is set up; without it the server only logs the push and everything else works.

1. Create a project at https://console.firebase.google.com and add a **Web app** (and an **Android app**
   with package `com.rentalapp.rental_app`).
2. Server: *Project settings > Service accounts > Generate new private key*. Save the JSON file outside git
   and set `FIREBASE_CREDENTIALS=C:\path\to\that-file.json` in `backend\.env`.
3. App: pass the web app's settings when building (or set them as environment variables before `run.ps1`):
   `--dart-define=FIREBASE_API_KEY=… --dart-define=FIREBASE_APP_ID=… --dart-define=FIREBASE_SENDER_ID=…
   --dart-define=FIREBASE_PROJECT_ID=…` and, for the web, `--dart-define=FIREBASE_VAPID_KEY=…`
   (*Cloud Messaging > Web Push certificates*). For background pushes on the web, put the same values in
   `rental_app/web/firebase-messaging-sw.js`.

The app sends its token to `auth/device-token/` after login; tokens Firebase reports as invalid are deleted.

---

## How a rental works

```
requested ─approve─▶ approved ─pay─▶ confirmed ─hand over + confirm pickup─▶ active ─confirm return─▶ returned
    │                   │                │                                                              │
    ├ reject ▶ rejected  ├ unpaid ▶ expired├ cancel ▶ cancelled (refund by policy)          no dispute in 48 h │ dispute
    └ no answer 48 h ▶ expired                                                                  ▼            ▼
                                                                                        completed ◀ admin resolves ◀ disputed
```

* **Price**: each listing has a **price per hour** and a **price per day**. A booking runs from an exact
  pickup time to a return time (started hours count as whole hours). Every full 24 hours costs the day
  price, the hours left over cost the hourly price, but never more than one more day. Then
  `service fee = 10 %` of the rental, plus the refundable **deposit**. Examples with 80/hour and 500/day:
  * 3 hours = 3 × 80 = 240 + 24 + 3000 deposit = **PKR 3264**
  * 1 day 2 hours = 500 + 160 = 660
  * 7 hours = 560, more than a day, so charged as 1 day = 500
  * 3 days (the document's example) = 1500 + 150 + 3000 = **PKR 4650**
* Times of approved, confirmed and active bookings cannot be booked again, but the same day can hold several
  bookings (10:00–14:00 and 14:00–17:00). Owner-blocked dates block whole days.
* Handover is possible from the pickup day. A return more than 15 minutes after the return time is marked late.
* The exact pickup address and phone numbers are shown only once the booking is paid (confirmed).
  Before that, the map position is rounded to about 1 km and the app's map (OpenStreetMap) shows only a
  1 km circle; afterwards it shows the exact pickup point.
* **Payment** is a sandbox that works like Stripe Checkout: `pay/` returns a `cs_test_…` session,
  the app shows a test checkout page, and the result arrives as an HMAC-signed webhook
  (`X-RentEase-Signature`). Webhooks are idempotent. Successful charges get an `RE-…` receipt.
* **Cancellation**: full refund before the start date or when the owner cancels. If the renter cancels
  on or after the start date: deposit back plus 50 % of the rental fee (the rest goes to the owner).
* **Handover**: owner records the pickup condition (notes and photos), renter confirms, booking is active.
  The owner confirms the return with a return report; late returns are marked.
* **Disputes**: within 48 hours of the return either side can open one with photos. The admin decides:
  full refund, partial deduction or full deduction of the deposit.
* After completion both sides can review each other once (1–5 stars).

## Listings and moderation

Listings are `draft → pending_review → active` (or `rejected`), and the owner can `pause` / `resume`.
Editing an active listing sends it back to review. Prohibited categories (e.g. Weapons) and prohibited
keywords are refused when the item is saved; restricted keywords are allowed but shown to the admin.
Photos: up to 8 per listing, 8 MB each, resized to at most 1280 px.

## Search and recommendations ("AI")

* `mode=keyword`: plain text search in title, description and category.
* `mode=ai`: semantic search without any external service. Each listing gets a TF-IDF vector
  enriched with a small synonym and concept list ("make holes in the wall" finds a drill). The score
  is 70 % cosine similarity and 30 % keyword match. If it fails, keyword search is used.
* `listings/recommended/` mixes the user's bookings, favourites, recent views, budget, ratings and
  distance. New users get popular listings.
* Distance filters (`lat`, `lng`, `radius_km`) use the Haversine formula.

---

## Endpoints (all under `/api/`)

| Area | Paths |
|---|---|
| Auth | `auth/register/` (`full_name, email, phone, password`), `auth/login/`, `auth/token/refresh/`, `auth/logout/`, `auth/me/` (GET, PATCH with `photo`, DELETE with `password`), `auth/change-password/`, `auth/addresses/`, `auth/device-token/` |
| Browse | `categories/`, `prohibited-items/`, `listings/` (filters `q, mode, category, condition, min_price, max_price, start_date, end_date, lat, lng, radius_km, sort`), `listings/{id}/`, `…/availability/`, `…/reviews/`, `…/similar/`, `listings/recommended/`, `favourites/`, `recent-views/`, `users/{id}/`, `users/{id}/reviews/` |
| My items | `my/listings/` (multipart with `photos`), `my/listings/{id}/submit/`, `pause/`, `resume/`, `photos/`, `photos/{image_id}/`, `blocks/`, `blocks/{block_id}/` |
| Bookings | `bookings/` (`listing, start_time, end_time` as ISO date-times, `?role=owner\|renter&status=`), `bookings/quote/`, `bookings/{id}/approve/`, `reject/`, `cancel-preview/`, `cancel/`, `pay/`, `hand-over/`, `confirm-pickup/`, `confirm-return/`, `dispute/`, `review/` |
| Money | `payments/`, `payments/sandbox/{session_id}/`, `payments/webhook/`, `earnings/` |
| Other | `notifications/`, `notifications/unread-count/`, `notifications/{id}/read/`, `notifications/read-all/`, `reports/` |
| Admin | `admin/stats/`, `admin/settings/`, `admin/users/` (+ `suspend/`, `reactivate/`), `admin/listings/` (+ `approve/`, `reject/`, `remove/`), `admin/categories/`, `admin/prohibited-items/`, `admin/bookings/`, `admin/payments/`, `admin/reports/` (+ `resolve/`), `admin/disputes/` (+ `review/`, `resolve/`), `admin/audit-logs/` |

Every booking detail has an `actions` list (e.g. `["pay", "cancel"]`) that says what the current user
may do next, so the app shows only those buttons.

Lists are paginated: `{count, next, previous, results}` with `?page=2`. Errors are
`{"field": ["message"]}` or `{"detail": "message"}`. Login and register are limited to 10 per minute,
booking requests to 20 per hour.

## Settings

`.env` (see `.env.example`): database, `JWT_ACCESS_MINUTES`, `PAYMENT_WEBHOOK_SECRET`,
`LISTINGS_REQUIRE_REVIEW`, `TIME_ZONE`. Business numbers are changed by the admin in the app
(`admin/settings/`): service fee rate, payment window, request timeout, dispute window,
minimum booking hours, maximum booking days and the late-cancellation refund rate.

Before going live: `DEBUG=False`, a long random `SECRET_KEY` and `PAYMENT_WEBHOOK_SECRET`,
your front-end address in `CORS_ALLOWED_ORIGINS`, HTTPS, and persistent storage for `media/`.

## What is simplified compared with the document

| Document | Here |
|---|---|
| FastAPI, PostgreSQL | **Same**: FastAPI + SQLAlchemy 2 + Alembic on PostgreSQL |
| Firebase push | **Same**: FCM through firebase-admin (needs your Firebase project, see above) |
| Google Maps | OpenStreetMap maps in the app (flutter_map): no API key or billing account needed |
| Stripe | A payment-provider sandbox with the same checkout + signed webhook flow, without real money |
| PostGIS, pgvector | Distance (Haversine) and the AI vectors (TF-IDF with a concept list) are computed in Python |
| Sentence-transformer embeddings | TF-IDF vectors; `MODEL_NAME` in `app/services/search.py` is the place to swap in a model |
| Celery / Redis | Timed rules run from a middleware at most once a minute, or `process_due_tasks` from cron |
| Riverpod, GoRouter, Dio; React admin | Provider, Navigator and http; the admin dashboard is part of the Flutter app |

## Project layout

```
manage.py           commands: migrate, seed_demo, demo_details, process_due_tasks, createsuperuser, runserver
app/main.py         the FastAPI app: routers, CORS, /media, docs, timed-rules middleware
app/config.py       settings from .env          app/db.py       engine, sessions, UTC times
app/models.py       all tables (SQLAlchemy)     app/security.py passwords, JWT with refresh rotation, rate limits
app/serializers.py  JSON sent back              app/common.py   request bodies, pagination
app/routers/        auth, catalog (listings), rentals (bookings, payments, notifications), admin
app/services/       bookings.py (all rental rules), search.py (AI search), availability.py, rules.py,
                    notify.py (settings, notifications, audit log), push.py (Firebase)
app/demo.py         sample data
migrations/         Alembic migrations
tests/              pytest tests of the main flows
```
