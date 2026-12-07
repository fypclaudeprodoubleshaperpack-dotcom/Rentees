# Rental App (Flutter, Android)

Android app for the Django Rental API in [`../backend`](../backend/README.md).
One app, three roles: after login it opens the Admin, Renter or Customer screens.

## Run it

Quickest: run `run.bat` (or `.\run.ps1`) in the project folder above this one. It installs and starts PostgreSQL, starts the API with sample data and serves this app as three web front ends:

| Front end | Link |
|---|---|
| Marketplace (customers) | http://127.0.0.1:8081/?portal=market |
| Renter portal | http://127.0.0.1:8082/?portal=renter |
| Admin panel | http://127.0.0.1:8083/?portal=admin |

Use `.\run.ps1 -App android` to also run it on an emulator or phone.

The `?portal=` part only changes the login screen: its title, the sign-up default, and no sign-up on the admin panel. Any role can still log in anywhere. Builds made with `--dart-define=DEMO_LOGINS=true` (the run script does this) also fill in the sample login. Never use that flag for a release.

By hand:

1. Start the backend: `python manage.py runserver 0.0.0.0:8000` (see the backend README).
2. Start an Android emulator (Android Studio → Device Manager), or plug in a phone with USB debugging.
3. Run the app:

```powershell
flutter run
```

On a real phone use your PC's Wi-Fi IP address: `flutter run --dart-define=API_URL=http://192.168.x.x:8000/api/`.
Prices show in PKR (Pakistani rupees) by default. To change that, build with `--dart-define=CURRENCY=USD` or edit `lib/util/format.dart`.

## Screens

| Role | Tabs | What they do |
|---|---|---|
| **Customer** | Browse · My rentals · Saved · Profile | Search, category chips, filters (plan, max price, city, sort) → product page with 4 plan prices, photos, reviews → **Book**: pick plan, how many, items, start date/time, live price & availability → order page (cancel, review) |
| **Renter** | Dashboard · My items · Orders · Profile | Earnings and order counts; "waiting for approval" banner until an admin approves; add/edit items with photos (gallery or camera) and the 1 h / 5 h / 12 h / 1 day prices; show/hide switch; accept → hand over → complete, reject, mark paid |
| **Admin** | Dashboard · Users · Products · Orders · More | What needs attention (renters and products waiting); approve/block/delete users and add users; product review queue (approve/reject with reason, hide, delete); all orders with status and payment changes; categories and reviews |

Every role has notifications (the bell shows the unread count; tap one to open its order), a profile page (photo, details, password) and log out.

```
lib/
  main.dart              app start, theme, picks the role's screens
  app_state.dart         logged-in user + API (provider)
  util/format.dart       money, dates, status labels/colours
  widgets/               shared widgets: paged lists, cards, dialogs
  screens/auth/          login, register
  screens/customer/      browse, booking, my rentals, saved
  screens/renter/        dashboard, my items, product form, orders
  screens/admin/         dashboard, users, products, orders, categories, reviews
  screens/shared/        product page, order page, notifications, profile
```

## API client

```
lib/api/
  rental_api.dart     <- import this one file
  api_client.dart     HTTP, JWT header, automatic token refresh, multipart uploads
  services.dart       AuthApi, CatalogApi, CustomerApi, RenterApi, AdminApi, NotificationsApi
  models.dart         User, Product, Quote, Order, Review, Category, dashboards, enums
  inputs.dart         ProductQuery, ProductInput, OrderInput
  api_exception.dart  ApiException (message + per-field errors)
  token_store.dart    SecureTokenStore (encrypted, default) / MemoryTokenStore
```

## Setup

```dart
import 'package:rental_app/api/rental_api.dart';

final api = RentalApi(
  baseUrl: RentalApi.configuredUrl,       // http://10.0.2.2:8000/api/ unless overridden
  onSessionExpired: () => goToLogin(),    // refresh token expired -> log in again
);
```

| Running on | Base URL |
|---|---|
| Android emulator | `http://10.0.2.2:8000/api/` (default) |
| Real phone, same Wi‑Fi | `flutter run --dart-define=API_URL=http://192.168.x.x:8000/api/` |
| Production | `flutter build apk --dart-define=API_URL=https://your-domain.com/api/` |

Start Django with `python manage.py runserver 0.0.0.0:8000` so the phone or emulator can reach it.
`AndroidManifest.xml` already has the INTERNET permission and allows plain `http://` for development. Turn `usesCleartextTraffic` off once you use HTTPS.

## Login and roles

```dart
// app start
final user = await api.auth.restoreSession();      // null -> show login
// login / register
final user = await api.auth.login(email, password);
final user = await api.auth.register(
    email: e, password: p, fullName: n, role: UserRole.renter); // or UserRole.customer

switch (user.role) {
  case UserRole.admin:    // admin screens
  case UserRole.renter:   // if (!user.isApproved) show "waiting for approval"
  case UserRole.customer: // shop screens
}
await api.auth.logout();
```

Tokens are saved encrypted and refreshed automatically when they expire. You never handle them yourself.

## Errors

Every call throws `ApiException` on failure:

```dart
try {
  await api.auth.register(...);
} on ApiException catch (e) {
  if (e.isNetworkError) showSnack('No connection');
  emailError = e.fieldError('email');   // show under the field
  showSnack(e.message);                 // or a general message
}
```

`isForbidden` (403) means the user has the wrong role or the renter isn't approved yet.

## Customer

```dart
final cats  = await api.catalog.categories();
final page  = await api.catalog.products(ProductQuery(
    search: 'camera', categoryId: 2, city: 'Lahore',
    plan: RentalPlan.day1, maxPrice: 150, ordering: 'price_1_day', page: 1));
// page.results, page.count, page.hasMore -> load next with q.copyWith(page: 2)

final p = await api.catalog.product(id);
p.offeredPlans;                 // e.g. [RentalPlan.hour1, RentalPlan.day1]
p.priceFor(RentalPlan.hours5);  // double? (null = not offered)

final q = await api.catalog.quote(id,
    plan: RentalPlan.day1, planQuantity: 3, startTime: pickedDateTime);
q.totalAmount; q.isAvailable; q.endTime;

final order = await api.customer.placeOrder(OrderInput(
    productId: id, plan: RentalPlan.day1, planQuantity: 3, startTime: pickedDateTime));
await api.customer.orders(status: OrderStatus.pending);
await api.customer.cancel(order.id, reason: 'Changed plans');   // if order.canCancel
await api.customer.review(order.id, rating: 5, comment: 'Great'); // if order.canReview
await api.customer.addFavorite(id); await api.customer.favorites();
```

## Renter

```dart
final dash = await api.renter.dashboard();     // earnings, counts, recent orders

// photos from image_picker:
final files = [for (final x in picked) await UploadFile.fromPath(x.path)];
final product = await api.renter.createProduct(
  ProductInput(
    title: 'Canon R6', categoryId: 2, city: 'Lahore', stock: 1, securityDeposit: 20000,
    prices: {RentalPlan.hour1: 10, RentalPlan.hours5: 40,
             RentalPlan.hours12: 80, RentalPlan.day1: 120},
  ),
  images: files,
);                                   // status = pending until admin approves

await api.renter.updateProduct(id, ProductInput(prices: {RentalPlan.hour1: null})); // stop offering 1 hour
await api.renter.setAvailable(id, false);
await api.renter.addImage(id, file); await api.renter.deleteImage(id, imageId);

await api.renter.orders(status: OrderStatus.pending);
await api.renter.accept(orderId, note: 'Pick up at 9');
await api.renter.reject(orderId, reason: 'Not available');
await api.renter.start(orderId);     // handed over
await api.renter.markPaid(orderId);
await api.renter.complete(orderId);  // returned
```

## Admin

```dart
final d = await api.admin.dashboard();  // d.rentersWaitingApproval, d.productsWaitingApproval, revenue…
await api.admin.users(role: UserRole.renter, isApproved: false);
await api.admin.approveUser(id); await api.admin.blockUser(id); await api.admin.unblockUser(id);
await api.admin.products(const ProductQuery(status: ProductStatus.pending));
await api.admin.approveProduct(id); await api.admin.rejectProduct(id, reason: 'Blurry photos');
await api.admin.createCategory(name: 'Cameras', icon: iconFile);
await api.admin.orders(status: OrderStatus.active);
await api.admin.updateOrder(id, status: OrderStatus.cancelled, note: 'Fraud');
await api.admin.reviews(); await api.admin.deleteReview(id);
```

## Notifications (all roles)

```dart
await api.notifications.unreadCount();   // badge
await api.notifications.list();
await api.notifications.markRead(id);
await api.notifications.markAllRead();
```

## Tests

```powershell
flutter test
```

Unit and screen tests use a fake server, so no backend is needed. The screen tests log in as each role on a phone-sized screen and check the right screens and buttons appear.

The end-to-end test runs against a real backend and creates users, a product and an order there. Use a test database only:

```powershell
flutter test test_live/live_api_test.dart --dart-define=API_URL=http://127.0.0.1:8000/api/ --dart-define=ADMIN_EMAIL=you@example.com --dart-define=ADMIN_PASSWORD=yourpassword
```
