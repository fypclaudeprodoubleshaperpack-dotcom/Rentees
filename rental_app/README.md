# RentEase (Flutter app)

Android and web app for the RentEase API in [`../backend`](../backend/README.md).
It uses only simple packages: `http`, `provider`, `flutter_secure_storage`, `image_picker`, `intl`,
`flutter_map` + `latlong2` (OpenStreetMap maps, no API key) and `firebase_core` + `firebase_messaging`
(push notifications).

After login it opens:

* the **RentEase app** for normal users. One account is both owner and renter. Five tabs:
  **Home · Saved · My Items · Bookings · Profile**.
* the **Admin dashboard** for admins: Dashboard, Listings, Users, Bookings, Reports, Disputes,
  Catalog and Settings. It uses a side rail on wide screens and a drawer on phones.

## Run it

Quickest: run `run.bat` (or `.\run.ps1`) in the project folder above this one. It starts the database
and API with sample data and serves this app twice:

| Front end | Link | Sample login |
|---|---|---|
| RentEase app | http://127.0.0.1:8081/?portal=app | renter@demo.test |
| Admin dashboard (React, served by the API) | http://127.0.0.1:8000/admin/ | admin@demo.test |

The password is `Demo-pass-2026`. `owner@demo.test` owns most sample items. `.\run.ps1 -App android`
also runs the app on an emulator or phone.

By hand: start the backend (`python manage.py runserver 0.0.0.0:8000`), then run `flutter run`.
On a real phone use your PC's Wi-Fi address: `flutter run --dart-define=API_URL=http://192.168.x.x:8000/api/`.
Prices show in PKR. Change that with `--dart-define=CURRENCY=USD`.

**Push notifications** need your own Firebase project: build with `--dart-define=FIREBASE_API_KEY=…`,
`FIREBASE_APP_ID`, `FIREBASE_SENDER_ID`, `FIREBASE_PROJECT_ID` (and `FIREBASE_VAPID_KEY` on the web), and fill
in `web/firebase-messaging-sw.js` for background pushes on the web. See the backend README. Without these
values push is off and the in-app notification list still works.

**Maps** use OpenStreetMap tiles (© OpenStreetMap contributors). They need internet access but no key.

## What each screen does

| Screen | Use cases from the document |
|---|---|
| Register / Log in | name, email, phone, password, accept the terms; clear message for suspended accounts |
| Home | keyword or **AI search**, category chips, filters (dates, price, condition, distance from a saved address, sort), "Recommended for you" / "Popular" |
| Listing page | photos, price per hour and per day, deposit, **map** (a 1 km circle, or the exact point once your booking is paid), owner and rating, reviews, similar items, save, report, **Book** |
| Request booking | pickup day and time, then how long: 1, 2, 3 or 5 hours, 1, 2 or 3 days, a week, or any return time. Taken times are shown, live price breakdown (hours × hourly price, days × daily price, whichever is cheaper), policies to accept, message to the owner |
| Booking page | timeline, price, pickup address and **map** after payment, and only the buttons the server allows: approve or reject, pay (sandbox checkout), cancel with a refund preview, hand over or confirm pickup or return with notes and photos, dispute, review |
| My Items | your listings with their status (draft, waiting for review, active, paused, rejected), add or edit with photos, a price per hour and per day, the pickup point **chosen on a map**, blocked dates, pause, resume, delete |
| Bookings | "As renter" and "As owner" lists |
| Profile | edit details and photo, addresses, payments and receipts, earnings, my reviews, policies, change password, dark mode, delete account |
| Notifications | the bell shows unread; tap one to open its booking |
| Admin | statistics, listing review queue (approve, reject with a reason, remove), suspend or reactivate users, all bookings, reports, dispute decisions (full refund, partial or full deduction), categories and prohibited keywords, system settings, audit log |

```
lib/
  main.dart            app start: login, admin dashboard or user app
  app_state.dart       logged-in user, unread count (provider)
  push.dart            Firebase Cloud Messaging (off until configured)
  api/                 RentalApi: auth, listings, myListings, bookings, money, notifications, reports, admin
  util/                money, dates and status labels; portal (which front end)
  widgets/             cards, paged lists, photo picker, dialogs, brand, maps (map_view.dart)
  screens/auth/        login, register
  screens/user/        shell with 5 tabs, home, saved, my items, listing form, bookings, profile
  screens/shared/      listing page, booking request, booking page, notifications, report dialog
  screens/admin/       shell, dashboard, listings, users, bookings, reports and disputes, catalog, settings
```

## Using the API client

```dart
import 'package:rental_app/api/rental_api.dart';

final api = RentalApi(baseUrl: RentalApi.configuredUrl, onSessionExpired: goToLogin);

await api.auth.register(fullName: 'Sara', email: e, phone: '03001234567', password: p);
final user = await api.auth.login(e, p);           // user.isAdmin -> admin dashboard

final page = await api.listings.search(ListingQuery(q: 'something to make holes', mode: SearchMode.ai));
final quote = await api.bookings.quote(listingId, pickup, pickup.add(Duration(hours: 3)));
// quote.days, quote.hours, quote.total
var b = await api.bookings.request(listingId, pickup, pickup.add(Duration(hours: 3)));
if (b.can(BookingAction.pay)) {
  final session = await api.bookings.pay(b.id);    // sandbox checkout session
  await api.bookings.completeCheckout(session, true);
}
```

Every call throws `ApiException` on failure: `e.message`, `e.fieldError('email')`, `e.isNetworkError`,
`e.isForbidden`. Tokens are stored encrypted and refreshed automatically.

## Tests

```powershell
flutter test
```

Unit and screen tests use a fake server, so they need no backend. The end-to-end test runs against a
running backend with the sample data and creates users, a listing and a booking there. Use a test
database only:

```powershell
flutter test test_live/live_api_test.dart --dart-define=API_URL=http://127.0.0.1:8000/api/
```
