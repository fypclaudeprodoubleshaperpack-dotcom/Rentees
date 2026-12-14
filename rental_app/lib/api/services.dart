import 'api_client.dart';
import 'inputs.dart';
import 'models.dart';

Paginated<T> _page<T>(dynamic j, T Function(Json) f) => Paginated.fromJson(j as Json, f);

List<T> _list<T>(dynamic j, T Function(Json) f) => (j as List).map((e) => f(e as Json)).toList();

/// Sends JSON, or multipart when there are files.
Future<dynamic> _save(
  ApiClient c,
  String method,
  String path,
  Map<String, dynamic> fields, {
  Map<String, List<UploadFile>> files = const {},
}) {
  if (files.values.any((l) => l.isNotEmpty)) {
    return c.multipart(method, path, fields: fields, files: files);
  }
  return method == 'POST' ? c.post(path, body: fields) : c.patch(path, body: fields);
}

// =================================================================== auth

class AuthApi {
  AuthApi(this._c);
  final ApiClient _c;

  /// UC-01: name, email, phone and password. Logs the user in.
  Future<User> register({
    required String email,
    required String password,
    required String fullName,
    required String phone,
  }) async =>
      _store(await _c.post('auth/register/', auth: false, body: {
        'email': email.trim(),
        'password': password,
        'full_name': fullName.trim(),
        'phone': phone.trim(),
      }));

  Future<User> login(String email, String password) async =>
      _store(await _c.post('auth/login/', auth: false, body: {'email': email.trim(), 'password': password}));

  Future<User> _store(dynamic j) async {
    final r = AuthResult.fromJson(j as Json);
    await _c.tokens.save(access: r.access, refresh: r.refresh);
    return r.user;
  }

  /// On app start: the logged-in user, or null (show the login screen).
  Future<User?> restoreSession() async {
    if (await _c.tokens.readRefresh() == null) return null;
    try {
      return await me();
    } catch (_) {
      await _c.tokens.clear();
      return null;
    }
  }

  Future<void> logout() async {
    final refresh = await _c.tokens.readRefresh();
    try {
      if (refresh != null) await _c.post('auth/logout/', body: {'refresh': refresh});
    } catch (_) {
      // log out locally even if the server call fails
    } finally {
      await _c.tokens.clear();
    }
  }

  Future<User> me() async => User.fromJson(await _c.get('auth/me/') as Json);

  Future<User> updateProfile({String? fullName, String? phone, UploadFile? photo}) async {
    final j = await _save(_c, 'PATCH', 'auth/me/', {'full_name': ?fullName, 'phone': ?phone},
        files: {if (photo != null) 'photo': [photo]});
    return User.fromJson(j as Json);
  }

  /// Logs out other sessions; keeps this one with new tokens.
  Future<User> changePassword(String oldPassword, String newPassword) async => _store(
      await _c.post('auth/change-password/', body: {'old_password': oldPassword, 'new_password': newPassword}));

  /// UC-04. Fails while a booking is in progress.
  Future<void> deleteAccount(String password) async {
    await _c.deleteWithBody('auth/me/', {'password': password});
    await _c.tokens.clear();
  }

  Future<List<Address>> addresses() async => _list(await _c.get('auth/addresses/'), Address.fromJson);

  Future<Address> saveAddress({
    String? id,
    required String label,
    required String addressText,
    String areaText = '',
    double? latitude,
    double? longitude,
    bool isDefault = false,
  }) async {
    final body = {
      'label': label,
      'address_text': addressText,
      'area_text': areaText,
      'latitude': latitude?.toStringAsFixed(6),
      'longitude': longitude?.toStringAsFixed(6),
      'is_default': isDefault,
    };
    final j = id == null ? await _c.post('auth/addresses/', body: body) : await _c.patch('auth/addresses/$id/', body: body);
    return Address.fromJson(j as Json);
  }

  Future<void> deleteAddress(String id) => _c.delete('auth/addresses/$id/');

  Future<void> registerDevice(String fcmToken) => _c.post('auth/device-token/', body: {'fcm_token': fcmToken});
}

// =================================================================== listings

class ListingsApi {
  ListingsApi(this._c);
  final ApiClient _c;

  Future<List<Category>> categories() async => _list(await _c.get('categories/', auth: true), Category.fromJson);

  Future<ProhibitedList> prohibitedItems() async => ProhibitedList.fromJson(await _c.get('prohibited-items/') as Json);

  /// Search; `extra['search_mode']` says whether AI or keyword search ran.
  Future<Paginated<Listing>> search(ListingQuery q, {int page = 1}) async =>
      _page(await _c.get('listings/', query: q.toQuery(page)), Listing.fromJson);

  Future<Listing> get(String id) async => Listing.fromJson(await _c.get('listings/$id/') as Json);

  Future<Recommendations> recommended({int limit = 10}) async =>
      Recommendations.fromJson(await _c.get('listings/recommended/', query: {'limit': limit}) as Json);

  Future<List<Listing>> similar(String id) async => _list(await _c.get('listings/$id/similar/'), Listing.fromJson);

  Future<Availability> availability(String id) async =>
      Availability.fromJson(await _c.get('listings/$id/availability/') as Json);

  Future<Paginated<Review>> reviews(String id, {int page = 1}) async =>
      _page(await _c.get('listings/$id/reviews/', query: {'page': page}), Review.fromJson);

  Future<Paginated<Listing>> favourites({int page = 1}) async =>
      _page(await _c.get('favourites/', query: {'page': page}), Listing.fromJson);

  Future<void> setFavourite(String listingId, bool on) =>
      on ? _c.post('favourites/', body: {'listing': listingId}) : _c.delete('favourites/$listingId/');

  Future<List<Listing>> recentlyViewed() async => _list(await _c.get('recent-views/'), Listing.fromJson);

  Future<List<Review>> userReviews(String userId) async => _list(await _c.get('users/$userId/reviews/'), Review.fromJson);
}

class MyListingsApi {
  MyListingsApi(this._c);
  final ApiClient _c;

  Future<Paginated<Listing>> list({ListingStatus? status, int page = 1}) async =>
      _page(await _c.get('my/listings/', query: {'status': status?.wire, 'page': page}), Listing.fromJson);

  Future<Listing> get(String id) async => Listing.fromJson(await _c.get('my/listings/$id/') as Json);

  Future<Listing> create(ListingInput input, {List<UploadFile> photos = const []}) async =>
      Listing.fromJson(await _save(_c, 'POST', 'my/listings/', input.toFields(), files: {'photos': photos}) as Json);

  Future<Listing> update(String id, ListingInput input, {List<UploadFile> photos = const []}) async =>
      Listing.fromJson(await _save(_c, 'PATCH', 'my/listings/$id/', input.toFields(), files: {'photos': photos}) as Json);

  Future<void> delete(String id) => _c.delete('my/listings/$id/');

  Future<Listing> _act(String id, String a) async => Listing.fromJson(await _c.post('my/listings/$id/$a/') as Json);
  Future<Listing> submit(String id) => _act(id, 'submit');
  Future<Listing> pause(String id) => _act(id, 'pause');
  Future<Listing> resume(String id) => _act(id, 'resume');

  Future<Listing> deletePhoto(String id, String imageId) async =>
      Listing.fromJson(await _c.delete('my/listings/$id/photos/$imageId/') as Json);

  Future<List<DateBlock>> addBlock(String id, DateTime start, DateTime end) async => _list(
      await _c.post('my/listings/$id/blocks/', body: {'start_date': dayWire(start), 'end_date': dayWire(end)}),
      DateBlock.fromJson);

  Future<List<DateBlock>> deleteBlock(String id, String blockId) async =>
      _list(await _c.delete('my/listings/$id/blocks/$blockId/'), DateBlock.fromJson);
}

// =================================================================== bookings

class BookingsApi {
  BookingsApi(this._c);
  final ApiClient _c;

  /// [role]: "renter" (my rentals) or "owner" (requests on my items).
  Future<Paginated<Booking>> list({String? role, List<BookingStatus>? statuses, int page = 1}) async => _page(
      await _c.get('bookings/', query: {
        'role': role,
        if (statuses != null) 'status': statuses.map((s) => s.wire).join(','),
        'page': page,
      }),
      Booking.fromJson);

  Future<Booking> get(String id) async => Booking.fromJson(await _c.get('bookings/$id/') as Json);

  /// Price for renting from [start] (pickup) until [end] (return).
  Future<Quote> quote(String listingId, DateTime start, DateTime end) async => Quote.fromJson(await _c.post(
      'bookings/quote/',
      body: {'listing': listingId, 'start_time': timeWire(start), 'end_time': timeWire(end)}) as Json);

  /// UC-10.
  Future<Booking> request(String listingId, DateTime start, DateTime end, {String message = ''}) async =>
      Booking.fromJson(await _c.post('bookings/', body: {
        'listing': listingId,
        'start_time': timeWire(start),
        'end_time': timeWire(end),
        'message': message,
      }) as Json);

  Future<Booking> _act(String id, String a, [Map<String, dynamic>? body]) async =>
      Booking.fromJson(await _c.post('bookings/$id/$a/', body: body) as Json);

  Future<Booking> approve(String id) => _act(id, 'approve');
  Future<Booking> reject(String id, String reason) => _act(id, 'reject', {'reason': reason});
  Future<CancelPreview> cancelPreview(String id) async =>
      CancelPreview.fromJson(await _c.get('bookings/$id/cancel-preview/') as Json);
  Future<Booking> cancel(String id, String reason) => _act(id, 'cancel', {'reason': reason});

  /// UC-13: returns the sandbox checkout session id.
  Future<String> pay(String id) async =>
      ((await _c.post('bookings/$id/pay/')) as Json)['checkout_session'] as String;

  Future<CheckoutSession> checkout(String sessionId) async =>
      CheckoutSession.fromJson(await _c.get('payments/sandbox/$sessionId/') as Json);

  /// Complete the test payment: success = true pays, false fails.
  Future<Payment> completeCheckout(String sessionId, bool success) async => Payment.fromJson(
      await _c.post('payments/sandbox/$sessionId/', body: {'outcome': success ? 'success' : 'fail'}) as Json);

  Future<Booking> _condition(String id, String a, String notes, List<UploadFile> photos) async =>
      Booking.fromJson(await _c.multipart('POST', 'bookings/$id/$a/', fields: {'notes': notes}, files: {'photos': photos}) as Json);

  Future<Booking> handOver(String id, String notes, List<UploadFile> photos) => _condition(id, 'hand-over', notes, photos);
  Future<Booking> confirmPickup(String id, String notes, List<UploadFile> photos) =>
      _condition(id, 'confirm-pickup', notes, photos);
  Future<Booking> confirmReturn(String id, String notes, List<UploadFile> photos) =>
      _condition(id, 'confirm-return', notes, photos);

  Future<Booking> dispute(String id, String description, List<UploadFile> photos) async => Booking.fromJson(
      await _c.multipart('POST', 'bookings/$id/dispute/', fields: {'description': description}, files: {'photos': photos})
          as Json);

  Future<Booking> review(String id, int rating, String comment) =>
      _act(id, 'review', {'rating': rating, 'comment': comment});
}

// =================================================================== money

class MoneyApi {
  MoneyApi(this._c);
  final ApiClient _c;

  Future<Paginated<Payment>> payments({int page = 1}) async =>
      _page(await _c.get('payments/', query: {'page': page}), Payment.fromJson);

  Future<Earnings> earnings() async => Earnings.fromJson(await _c.get('earnings/') as Json);
}

// =================================================================== notifications / reports

class NotificationsApi {
  NotificationsApi(this._c);
  final ApiClient _c;

  Future<Paginated<AppNotification>> list({int page = 1}) async =>
      _page(await _c.get('notifications/', query: {'page': page}), AppNotification.fromJson);

  Future<int> unreadCount() async => ((await _c.get('notifications/unread-count/')) as Json)['count'] as int;

  Future<void> markRead(String id) => _c.post('notifications/$id/read/');

  Future<void> markAllRead() => _c.post('notifications/read-all/');
}

class ReportsApi {
  ReportsApi(this._c);
  final ApiClient _c;

  /// UC-17. [isListing] false = report a user.
  Future<void> report({required bool isListing, required String targetId, required String reason}) => _c.post(
      'reports/',
      body: {'target_type': isListing ? 'listing' : 'user', 'target_id': targetId, 'reason': reason});
}

// =================================================================== admin

class AdminApi {
  AdminApi(this._c);
  final ApiClient _c;

  Future<AdminStats> stats() async => AdminStats(await _c.get('admin/stats/') as Json);

  Future<Paginated<User>> users({String? search, UserStatus? status, int page = 1}) async => _page(
      await _c.get('admin/users/', query: {'search': search, 'status': status?.wire, 'role': 'user', 'page': page}),
      User.fromJson);

  Future<User> suspendUser(String id, String reason) async =>
      User.fromJson(await _c.post('admin/users/$id/suspend/', body: {'reason': reason}) as Json);

  Future<User> reactivateUser(String id) async => User.fromJson(await _c.post('admin/users/$id/reactivate/') as Json);

  Future<Paginated<Listing>> listings({ListingStatus? status, String? search, int page = 1}) async => _page(
      await _c.get('admin/listings/', query: {'status': status?.wire, 'search': search, 'page': page}), Listing.fromJson);

  Future<Listing> approveListing(String id) async => Listing.fromJson(await _c.post('admin/listings/$id/approve/') as Json);

  Future<Listing> rejectListing(String id, String reason) async =>
      Listing.fromJson(await _c.post('admin/listings/$id/reject/', body: {'reason': reason}) as Json);

  Future<Listing> removeListing(String id, String reason) async =>
      Listing.fromJson(await _c.post('admin/listings/$id/remove/', body: {'reason': reason}) as Json);

  Future<List<Category>> categories() async => _list(await _c.get('admin/categories/'), Category.fromJson);

  Future<Category> saveCategory({int? id, required String name, String description = '', bool isProhibited = false, bool isActive = true}) async {
    final body = {'name': name, 'description': description, 'is_prohibited': isProhibited, 'is_active': isActive};
    final j = id == null ? await _c.post('admin/categories/', body: body) : await _c.patch('admin/categories/$id/', body: body);
    return Category.fromJson(j as Json);
  }

  Future<void> deleteCategory(int id) => _c.delete('admin/categories/$id/');

  Future<List<ProhibitedRule>> rules() async => _list(await _c.get('admin/prohibited-items/'), ProhibitedRule.fromJson);

  Future<void> addRule(String keyword, bool restricted, String note) => _c.post('admin/prohibited-items/',
      body: {'keyword': keyword, 'rule_type': restricted ? 'restricted' : 'prohibited', 'note': note});

  Future<void> deleteRule(int id) => _c.delete('admin/prohibited-items/$id/');

  Future<Paginated<Booking>> bookings({List<BookingStatus>? statuses, String? search, int page = 1}) async => _page(
      await _c.get('admin/bookings/', query: {
        if (statuses != null) 'status': statuses.map((s) => s.wire).join(','),
        'search': search,
        'page': page,
      }),
      Booking.fromJson);

  Future<Booking> booking(String id) async => Booking.fromJson(await _c.get('admin/bookings/$id/') as Json);

  Future<Paginated<Payment>> payments({String? search, int page = 1}) async =>
      _page(await _c.get('admin/payments/', query: {'search': search, 'page': page}), Payment.fromJson);

  Future<Paginated<AdminReport>> reports({ReportStatus? status, int page = 1}) async =>
      _page(await _c.get('admin/reports/', query: {'status': status?.wire, 'page': page}), AdminReport.fromJson);

  /// [action]: none, remove_listing or suspend_user.
  Future<AdminReport> resolveReport(String id, {required bool actionTaken, String action = 'none', String note = ''}) async =>
      AdminReport.fromJson(await _c.post('admin/reports/$id/resolve/', body: {
        'status': actionTaken ? 'action_taken' : 'dismissed',
        'action': action,
        'note': note,
      }) as Json);

  Future<Paginated<Dispute>> disputes({DisputeStatus? status, int page = 1}) async =>
      _page(await _c.get('admin/disputes/', query: {'status': status?.wire, 'page': page}), Dispute.fromJson);

  Future<Dispute> reviewDispute(String id) async => Dispute.fromJson(await _c.post('admin/disputes/$id/review/') as Json);

  Future<Dispute> resolveDispute(String id, DisputeDecision decision, {double? deduction, String note = ''}) async =>
      Dispute.fromJson(await _c.post('admin/disputes/$id/resolve/', body: {
        'decision': decision.wire,
        'deduction_amount': deduction?.toStringAsFixed(2),
        'note': note,
      }) as Json);

  Future<List<SystemSetting>> settings() async => _list(await _c.get('admin/settings/'), SystemSetting.fromJson);

  Future<List<SystemSetting>> updateSettings(Map<String, String> values) async =>
      _list(await _c.patch('admin/settings/', body: values), SystemSetting.fromJson);

  Future<Paginated<AuditEntry>> auditLog({int page = 1}) async =>
      _page(await _c.get('admin/audit-logs/', query: {'page': page}), AuditEntry.fromJson);
}
