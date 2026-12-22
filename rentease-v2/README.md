# RentEase (version 2)

Peer-to-peer rental marketplace: a Flutter app for owners and renters, a FastAPI server,
a PostgreSQL database and a web admin dashboard. Version 1 is kept in `../rentease-v1`.

## Folders

```
rentease-v2/
  run.bat              double-click to start the server
  server/              Python FastAPI server
    main.py            starts everything
    database.py        database connection (.env -> DATABASE_URL)
    models.py          the 23 tables of the data dictionary (Chapter 3.9.4)
    security.py        passwords, login tokens, refresh-token rotation, rate limit
    rules.py           booking engine: price, double-booking check, cancel, refunds, expiry
    ai.py              semantic search and recommendations
    helpers.py         notifications, audit log, photo upload, JSON helpers
    seed.py            sample users and items (first run only)
    routes/            API addresses, one file per part of the system
      accounts.py      register, login, profile, addresses
      listings.py      listings, search, favourites, recommendations
      bookings.py      bookings, handover/return, reviews, disputes, reports
      payments.py      sandbox payments and webhook
      notifications.py in-app notifications
      admin.py         admin dashboard pages
    templates/         admin dashboard HTML pages
    static/admin.css   admin dashboard colours
    tests/             automated tests (pytest)
  app/                 Flutter app (open this folder in Android Studio)
    lib/main.dart      start of the app and the list of screens
    lib/api.dart       every call to the server (Dio)
    lib/models.dart    User, Listing, Booking classes
    lib/providers.dart shared state (Riverpod)
    lib/layout.dart    page layout: header, search box, category tiles, item rows and grids
    lib/widgets.dart   small shared widgets (item card, price, status) and the colours
    lib/screens/       all screens
```

VS Code hides the generated folders (`app/android`, `app/web`, `build`, `.dart_tool`, ...).
The list is in `.vscode/settings.json`.

## How to run

1. Double-click `run.bat`. It starts everything and opens the user app in the browser at
   http://127.0.0.1:8000/app/ (the first time it installs the Python packages, and after a change
   in `app/` it builds the app again, 1-3 minutes). With a phone on USB: `.\run.ps1 -Phone`.
2. Open the `app` folder in Android Studio, pick the emulator or your phone, press Run.
3. In the app, the server address is on the login screen:
   - Emulator: `10.0.2.2:8000`
   - Phone on USB (after `run.ps1 -Phone`): `127.0.0.1:8000`

### Run in a browser
Start the server first, then in VS Code open this folder, go to Run and Debug, pick
**RentEase (Chrome)** and press F5. Or in a terminal:
```
cd app
flutter run -d chrome --web-port=5200 --no-web-resources-cdn --dart-define=SERVER=http://127.0.0.1:8000
```
For Opera, Edge or Firefox, start it like this and open http://localhost:5200 yourself:
```
flutter run --release -d web-server --web-hostname=127.0.0.1 --web-port=5200 --no-web-resources-cdn --dart-define=SERVER=http://127.0.0.1:8000
```
`--no-web-resources-cdn` keeps all files on this computer. Without it the page stays blank
when an ad blocker, VPN or bad internet stops gstatic.com.

| Who | Email | Password |
|---|---|---|
| Admin (web) | admin@demo.test | Demo@1234 |
| Owner | owner@demo.test | Demo@1234 |
| Renter | renter@demo.test | Demo@1234 |

- Admin dashboard: http://127.0.0.1:8000/admin
- API documentation (Swagger): http://127.0.0.1:8000/docs
- Start again with fresh sample data: `.\run.ps1 -Reset`

### Database
`run.ps1` uses PostgreSQL. To use your own PostgreSQL, copy `server/.env.example` to
`server/.env` and put your details in `DATABASE_URL`. With no PostgreSQL the server
uses a SQLite file so it still runs.

### AI search
The AI model (sentence-transformers, `all-MiniLM-L6-v2`) is optional:
`server\.venv\Scripts\pip install -r server\requirements-ai.txt`
Without it, search uses keywords only (FR-12.5).
Measure it with `python evaluate_search.py` (Precision@5 and Recall@5).

## Making live changes

- **App:** change a text or colour in `app/lib/...`, save, and press Hot Reload (⚡) in
  Android Studio. The change shows on the phone in a second.
  Example: the green colour is `green` in `lib/widgets.dart`.
- **Server:** the server restarts by itself when you save a `.py` file (`--reload`).
  Example: the service fee is in the admin Settings page, or `DEFAULT_SETTINGS` in `helpers.py`.
- **Admin pages:** edit a file in `server/templates/` and refresh the browser.

## Tests
```
cd server
.venv\Scripts\python -m pytest
```
They check prices, double booking, permissions, repeat-safe payments and token rotation.

## Where the requirements are

| Requirement | Code |
|---|---|
| FR-01 accounts, tokens, delete account | `routes/accounts.py`, `security.py` |
| FR-02 roles, ownership checks, rate limit | `security.py`, `my_listing()` / `my_booking()` |
| FR-03 listings, photos, review by admin, prohibited items | `routes/listings.py` |
| FR-04 categories, prohibited list | `routes/admin.py` |
| FR-05 search, filters, map, favourites, recently viewed | `routes/listings.py`, `screens/listing_screens.dart` |
| FR-06 booking engine, no overlaps, expiry, cancel | `rules.py`, `routes/bookings.py` |
| FR-07 sandbox payment, signed webhook, receipts, earnings | `routes/payments.py` |
| FR-08 pickup, return, condition reports, deposit return | `routes/bookings.py`, `rules.complete()` |
| FR-09 reviews and ratings | `routes/bookings.py`, `rules.update_ratings()` |
| FR-10 reports, disputes, audit log | `routes/bookings.py`, `routes/admin.py` |
| FR-11 notifications and reminders | `helpers.notify()`, `rules.run_timed_rules()` |
| FR-12, FR-13 AI search and recommendations | `ai.py` |
| FR-14 admin dashboard | `routes/admin.py`, `templates/` |

## Differences from the design document (kept simple on purpose)

- Locations are saved as latitude/longitude numbers and distance uses the haversine
  formula, instead of PostGIS. Embeddings are saved as a JSON list instead of pgvector.
  Both work on a normal PostgreSQL install with no extensions.
- Tables are created by SQLAlchemy at start (`create_all`) instead of Alembic migrations.
- Photos are saved in `server/uploads` instead of S3 object storage.
- The admin dashboard is plain HTML pages (the proposal allows "a simple
  template-based web interface") instead of React.
- Push notifications: the phone token table and endpoint exist; sending through
  Firebase needs a Firebase project and is not set up. In-app notifications work.
