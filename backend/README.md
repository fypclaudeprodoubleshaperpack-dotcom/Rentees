# Rental App API (Django + PostgreSQL)

REST API for the Android Flutter rental app. Three roles:

| Role | Can do |
|---|---|
| **Admin** | Everything: users (approve / block renters & customers), categories, all products (approve / reject), all orders, reviews, dashboard |
| **Renter** | Register, log in, list products with prices for **1 hour, 5 hours, 12 hours, 1 day**, upload photos, accept / reject / start / complete orders, dashboard with earnings |
| **Customer** | Register, log in, browse & search, get a price quote, place orders, cancel, review, favorites |

Auth is **JWT** (`Authorization: Bearer <access>`). Interactive docs: **`/api/docs/`** (Swagger) — every endpoint, request body and response is listed there and can be tried in the browser.

---

## Quick start: run everything with sample data

From the project folder (`Rental APP`), double-click **`run.bat`**, or in PowerShell:

```powershell
.\run.ps1
```

One script does everything. It needs only Python and Flutter installed:

1. **Python packages:** sets up the virtual environment and packages.
2. **PostgreSQL 17:** on the first run, downloads it (about 330 MB, a plain zip from EnterpriseDB) into `%LOCALAPPDATA%\RentalApp`. No installer, no admin rights, no Windows service. It creates the database server with a random password (saved in `%LOCALAPPDATA%\RentalApp\postgres-password.txt`) and the `rental_db` database, then starts it on `127.0.0.1:5433`. Port 5433 avoids clashing with another PostgreSQL on 5432, and only this PC can reach it. PostgreSQL stops again when you stop the script.
3. **Tables and sample data:** creates the tables and adds sample users, items and orders.
4. **API and front ends:** starts the API and serves the app as three front ends, which it opens in your browser:

| Front end | Link | Sample login |
|---|---|---|
| Marketplace (customers) | http://127.0.0.1:8081/?portal=market | customer@demo.test |
| Renter portal | http://127.0.0.1:8082/?portal=renter | renter@demo.test |
| Admin panel | http://127.0.0.1:8083/?portal=admin | admin@demo.test |

Each opens with its sample login filled in (password `Demo-pass-2026`), and each is a separate site to the browser, so all three can be logged in at once. At the end the script prints all of these links, plus the API, API docs and Django admin links, the sample items (PKR prices) and orders. Press Enter in that window to stop everything.

The web app is only rebuilt when the Flutter code changed, so later starts are quick.

| Option | Does |
|---|---|
| `-App android` | Also run the app on a running Android emulator or USB phone |
| `-App none` | Start the API only |
| `-NoBrowser` | Don't open the browser; just print the links |
| `-Reset` | Empty the database and start again from fresh sample data |
| `-Database sqlite` | Quick try without PostgreSQL (a single file, `backend\db.sqlite3`) |
| `-Database external` | Use your own PostgreSQL server, as set in `backend\.env` |
| `-Port` / `-WebPort` / `-DbPort` | Use other ports (API, the first of the three front ends, PostgreSQL) |

To remove the script's PostgreSQL and all its data, stop the script and delete the `%LOCALAPPDATA%\RentalApp` folder. The next run sets it up again.

The sample data alone: `python manage.py seed_demo` (adds it once; safe to run again) and `python manage.py demo_details` (prints it). The sample passwords are public, so never run `seed_demo` on a real database.

## 1. Setup (Windows / PowerShell)

### a) PostgreSQL
Either install PostgreSQL from https://www.postgresql.org/download/windows/ and create a database:

```powershell
psql -U postgres -c "CREATE DATABASE rental_db;"
```

or, if you have Docker, just run PostgreSQL in a container:

```powershell
docker compose up -d db
```

### b) The API

```powershell
cd backend
python -m venv .venv
.venv\Scripts\activate
pip install -r requirements.txt
copy .env.example .env        # then edit .env: POSTGRES_PASSWORD, DJANGO_SECRET_KEY
python manage.py migrate
python manage.py createsuperuser   # this is your Admin login for the app
python manage.py runserver 0.0.0.0:8000
```

Open http://localhost:8000/api/docs/ to check it works.
Django's built-in admin site is at http://localhost:8000/django-admin/.

### c) Run the tests

```powershell
$env:USE_SQLITE="1"; python manage.py test
```

---

## 2. Connecting the Flutter app

| Where the app runs | Base URL |
|---|---|
| Android emulator | `http://10.0.2.2:8000/api/` |
| Real phone on the same Wi‑Fi | `http://<your PC's IP>:8000/api/` (add that IP to `DJANGO_ALLOWED_HOSTS`) |
| Production | `https://your-domain.com/api/` |

Plain `http://` on Android needs `android:usesCleartextTraffic="true"` on `<application>` in `AndroidManifest.xml` (development only; use HTTPS in production).

**Token flow:** `login` / `register` return `{access, refresh, user}`. Send `access` in the `Authorization: Bearer` header. When a call returns **401**, call `token/refresh/` with the refresh token, store the new `access` **and** new `refresh` (they rotate), and retry. Use `user.role` to open the Admin, Renter or Customer screens.

**Lists are paginated:** `{count, next, previous, results}` — use `?page=2&page_size=20`. (Categories are not paginated.)
**Errors:** `400` returns `{"field": ["message"]}` or `{"detail": "message"}`; `403` = wrong role / renter not approved yet.
**Images:** send `multipart/form-data`. Image URLs come back as full URLs.

---

## 3. Endpoints

### Auth — `/api/auth/`
| Method | Path | Who | Body / notes |
|---|---|---|---|
| POST | `register/` | anyone | **multipart**: `email, password, full_name, role` (`renter` or `customer`), `id_card_front`, `id_card_back` (mandatory photos of a government-issued ID card, max 8 MB each), optional `phone, address, city` |
| POST | `login/` | anyone | `email, password` → `{access, refresh, user}` |
| POST | `token/refresh/` | anyone | `refresh` → new `{access, refresh}` |
| POST | `logout/` | logged in | `refresh` (blacklists it) |
| GET / PATCH | `me/` | logged in | profile; PATCH `full_name, phone, avatar (file), address, city, fcm_token` |
| POST | `me/id-card/` | renter / customer | **multipart** `id_card_front, id_card_back`. For accounts with no ID card yet, or to resend photos while not approved. The account then waits for admin approval again. Ordering and listing products need an ID card **and** approval (403 otherwise) |
| POST | `change-password/` | logged in | `old_password, new_password` |

### Public catalogue (no login needed)
| Method | Path | Notes |
|---|---|---|
| GET | `/api/categories/` | active categories with `product_count` |
| GET | `/api/products/` | filters: `search, category, city, renter, plan, min_price, max_price, ordering` (e.g. `ordering=price_1_day`, `-avg_rating`, `-created_at`). `min/max_price` use the price of `plan` (default `day_1`) |
| GET | `/api/products/{id}/` | full product: 4 prices, `offered_plans`, images, renter, `avg_rating`, `is_favorite` |
| GET | `/api/products/{id}/quote/?plan=day_1&plan_quantity=2&units=1&start_time=2026-12-10T10:00:00Z` | price breakdown + `is_available` for that time |
| GET | `/api/products/{id}/reviews/` | reviews |

**Rental plans:** `hour_1` (1 h), `hours_5` (5 h), `hours_12` (12 h), `day_1` (24 h).
An order is `plan × plan_quantity` long, e.g. `day_1 × 3` = 3 days.
Price = `plan price × plan_quantity × units` + `security_deposit × units`.

### Customer
| Method | Path | Notes |
|---|---|---|
| POST | `/api/orders/` | `product, plan, plan_quantity, units, start_time`, optional `payment_method (cash/card/online), delivery_address, contact_phone, customer_note` |
| GET | `/api/orders/` | my orders; filter `status, payment_status, plan, product` |
| GET | `/api/orders/{id}/` | detail incl. `can_cancel`, `can_review` |
| POST | `/api/orders/{id}/cancel/` | optional `note` (reason). Allowed while pending or accepted |
| POST | `/api/orders/{id}/review/` | `rating (1-5), comment` — completed orders only, once |
| GET / POST | `/api/favorites/` | POST `{product}` |
| DELETE | `/api/favorites/{product_id}/` | remove |

### Renter
| Method | Path | Notes |
|---|---|---|
| GET | `/api/renter/dashboard/` | product & order counts, earnings, unpaid amount, recent orders, `is_approved` |
| GET / POST | `/api/renter/products/` | POST (approved renters): `title, category, description, city, address, latitude, longitude, stock, price_1_hour, price_5_hours, price_12_hours, price_1_day, security_deposit, is_available`, optional `uploaded_images` (multiple files). At least one price is required; leave a price empty if that plan isn't offered |
| GET / PATCH / DELETE | `/api/renter/products/{id}/` | changing details/prices sends the product back to `pending` for admin review; `is_available` and `stock` don't |
| POST | `/api/renter/products/{id}/images/` | multipart `image`, optional `is_primary` |
| DELETE | `/api/renter/products/{id}/images/{image_id}/` | |
| POST | `/api/renter/products/{id}/images/{image_id}/primary/` | set cover photo |
| GET | `/api/renter/orders/` | orders for my products |
| POST | `/api/renter/orders/{id}/accept/` · `reject/` · `start/` · `complete/` · `cancel/` | optional `note` |
| POST | `/api/renter/orders/{id}/mark-paid/` | |

### Admin — `/api/admin/` (role `admin` only)
| Method | Path | Notes |
|---|---|---|
| GET | `dashboard/` | users by role, renters waiting approval, products by status, orders by status, revenue |
| CRUD | `users/` | filter `role, is_active, is_approved, city`; search name/email/phone |
| POST | `users/{id}/approve/` · `unapprove/` · `block/` · `unblock/` | |
| GET | `users/{id}/id-card/front/` · `id-card/back/` | the user's ID card photo (image bytes, not cached). Files live in `PRIVATE_MEDIA_ROOT`, never under `/media/`; user JSON only has `has_id_card` |
| CRUD | `categories/` | multipart for `icon` |
| GET / PATCH / DELETE | `products/` , `products/{id}/` | all statuses; filter `status=pending` for the review queue |
| POST | `products/{id}/approve/` · `products/{id}/reject/` | reject body: `reason` |
| GET / PATCH / DELETE | `orders/` , `orders/{id}/` | PATCH `status, payment_status, payment_method, renter_note, note` |
| POST | `orders/{id}/cancel/` | |
| GET / DELETE | `reviews/` | |

### Notifications (everyone)
| Method | Path |
|---|---|
| GET | `/api/notifications/` (filter `is_read`) |
| GET | `/api/notifications/unread-count/` |
| POST | `/api/notifications/{id}/read/` |
| POST | `/api/notifications/read-all/` |

Notifications are created automatically (new order, accepted, rejected, started, completed, cancelled, product approved/rejected, new review). They are stored in the database; to also send phone push messages, add Firebase Cloud Messaging to `notify()` in `rentals/models.py` using the user's `fcm_token`.

---

## 4. Order lifecycle

```
pending ──accept──▶ accepted ──start──▶ active ──complete──▶ completed ──▶ review
   │                   │
   ├─reject──▶ rejected└─cancel──▶ cancelled
   └─cancel──▶ cancelled
```

* A product's `stock` is how many identical units the renter has. Accepted and active orders hold stock for their time window; a new order or an accept is refused if the time overlaps and no units are free.
* Payments are recorded (`payment_status`), not charged — there is no payment gateway yet. Cash on pickup works as is; for online payment add a gateway (e.g. Stripe) later.

## 5. Settings (`.env`)

| Variable | Default | Meaning |
|---|---|---|
| `RENTERS_REQUIRE_APPROVAL` | `1` | new renters must be approved by admin before listing |
| `CUSTOMERS_REQUIRE_APPROVAL` | `1` | new customers must be approved by admin (after checking their ID card) before placing orders |
| `PRODUCTS_REQUIRE_APPROVAL` | `1` | products are hidden until admin approves them |
| `JWT_ACCESS_MINUTES` / `JWT_REFRESH_DAYS` | `60` / `30` | token lifetimes |
| `USE_SQLITE` | `0` | `1` = SQLite instead of PostgreSQL (testing only) |

Before going live: set `DJANGO_DEBUG=False`, a long random `DJANGO_SECRET_KEY`, your domain in `DJANGO_ALLOWED_HOSTS`, serve over HTTPS, and store `media/` (uploaded photos) on persistent storage.

## 6. Project layout

```
config/     settings, root urls, admin urls, permissions, pagination
accounts/   User model (email login, role), auth endpoints, admin user management
catalog/    Category, Product (4 rental prices), ProductImage, Favorite, pricing/quote logic
rentals/    Order, Review, Notification, order status rules (services.py), dashboards, tests
```
