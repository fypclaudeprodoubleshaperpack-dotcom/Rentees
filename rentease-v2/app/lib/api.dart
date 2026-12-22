// All calls to the RentEase server are in this one file.
//
// Dio sends the requests. An "interceptor" adds the login token to every
// request, and when the token is old (error 401) it gets a new one with the
// refresh token and tries again once.

import 'package:dio/dio.dart';
import 'package:image_picker/image_picker.dart' show XFile;
import 'package:shared_preferences/shared_preferences.dart';

import 'models.dart';

// Emulator: 10.0.2.2 is the computer. Phone on USB: 127.0.0.1 (after "adb reverse").
const defaultServer = String.fromEnvironment('SERVER', defaultValue: 'http://10.0.2.2:8000');

class Api {
  final dio = Dio(BaseOptions(connectTimeout: const Duration(seconds: 8)));
  late SharedPreferences prefs;
  String server = defaultServer;
  String? accessToken;
  String? refreshToken;
  void Function()? onLoggedOut;   // the session sets this, to go back to the login screen

  Future<void> start() async {
    prefs = await SharedPreferences.getInstance();
    server = prefs.getString('server') ?? defaultServer;
    accessToken = prefs.getString('access');
    refreshToken = prefs.getString('refresh');
    dio.options.baseUrl = '$server/api';
    dio.interceptors.add(InterceptorsWrapper(
      onRequest: (options, handler) {
        if (accessToken != null) options.headers['Authorization'] = 'Bearer $accessToken';
        handler.next(options);
      },
      onError: (error, handler) async {
        final path = error.requestOptions.path;
        final retried = error.requestOptions.extra['retried'] == true;
        if (error.response?.statusCode == 401 && refreshToken != null && !path.startsWith('/auth') && !retried) {
          if (await _refresh()) {
            final again = error.requestOptions..extra['retried'] = true;
            again.headers['Authorization'] = 'Bearer $accessToken';
            return handler.resolve(await dio.fetch(again));
          }
          await clearTokens();
          onLoggedOut?.call();
        }
        handler.next(error);
      },
    ));
  }

  Future<void> setServer(String address) async {
    var text = address.trim();
    if (!text.startsWith('http')) text = 'http://$text';
    server = text.endsWith('/') ? text.substring(0, text.length - 1) : text;
    dio.options.baseUrl = '$server/api';
    await prefs.setString('server', server);
  }

  /// Full address of a photo saved on the server.
  String photo(String path) => path.startsWith('http') ? path : '$server$path';

  /// A photo ready to upload. Sends the bytes, because a browser has no file paths.
  Future<MultipartFile> _photoFile(XFile photo) async =>
      MultipartFile.fromBytes(await photo.readAsBytes(), filename: photo.name);

  // ---------- login ----------

  Future<void> _saveTokens(Map data) async {
    accessToken = data['access_token'];
    refreshToken = data['refresh_token'];
    await prefs.setString('access', accessToken!);
    await prefs.setString('refresh', refreshToken!);
  }

  Future<void> clearTokens() async {
    accessToken = null;
    refreshToken = null;
    await prefs.remove('access');
    await prefs.remove('refresh');
  }

  Future<bool> _refresh() async {
    try {
      final r = await dio.post('/auth/refresh', data: {'refresh_token': refreshToken});
      await _saveTokens(r.data);
      return true;
    } catch (_) {
      return false;
    }
  }

  Future<User> login(String email, String password) async {
    final r = await dio.post('/auth/login', data: {'email': email, 'password': password});
    await _saveTokens(r.data);
    return User.fromJson(r.data['user']);
  }

  Future<User> register(String name, String email, String phone, String password) async {
    final r = await dio.post('/auth/register',
        data: {'full_name': name, 'email': email, 'phone': phone, 'password': password});
    await _saveTokens(r.data);
    return User.fromJson(r.data['user']);
  }

  Future<void> logout() async {
    try {
      await dio.post('/auth/logout', data: {'refresh_token': refreshToken});
    } catch (_) {}
    await clearTokens();
  }

  // ---------- profile ----------

  Future<User> me() async => User.fromJson((await dio.get('/me')).data);

  Future<User> updateProfile(String name, String phone) async =>
      User.fromJson((await dio.put('/me', data: {'full_name': name, 'phone': phone})).data);

  Future<User> updatePhoto(XFile photo) async {
    final form = FormData.fromMap({'photo': await _photoFile(photo)});
    return User.fromJson((await dio.post('/me/photo', data: form)).data);
  }

  Future<void> deleteAccount() => dio.delete('/me');

  Future<List> addresses() async => (await dio.get('/me/addresses')).data;
  Future<void> addAddress(Map data) => dio.post('/me/addresses', data: data);
  Future<void> deleteAddress(String id) => dio.delete('/me/addresses/$id');

  // ---------- listings ----------

  Future<List> categories() async => (await dio.get('/categories')).data;

  Future<List<Listing>> search(Map<String, dynamic> filters) async {
    filters.removeWhere((key, value) => value == null || value == '');
    final r = await dio.get('/listings', queryParameters: filters);
    return (r.data as List).map((e) => Listing.fromJson(e)).toList();
  }

  Future<List<Listing>> recommendations(double lat, double lng) async {
    final r = await dio.get('/recommendations', queryParameters: {'lat': lat, 'lng': lng});
    return (r.data as List).map((e) => Listing.fromJson(e)).toList();
  }

  Future<Listing> listing(String id) async => Listing.fromJson((await dio.get('/listings/$id')).data);

  Future<List<Listing>> _listings(String path) async =>
      ((await dio.get(path)).data as List).map((e) => Listing.fromJson(e)).toList();
  Future<List<Listing>> myListings() => _listings('/my/listings');
  Future<List<Listing>> favourites() => _listings('/my/favourites');
  Future<List<Listing>> recent() => _listings('/my/recent');

  Future<Listing> saveListing(String? id, Map data) async {
    final r = id == null ? await dio.post('/listings', data: data) : await dio.put('/listings/$id', data: data);
    return Listing.fromJson(r.data);
  }

  Future<void> addListingPhoto(String id, XFile photo) async {
    final form = FormData.fromMap({'photo': await _photoFile(photo)});
    await dio.post('/listings/$id/images', data: form);
  }

  Future<void> deleteListingPhoto(String id, int index) => dio.delete('/listings/$id/images/$index');
  Future<void> pauseListing(String id) => dio.post('/listings/$id/pause');
  Future<void> resumeListing(String id) => dio.post('/listings/$id/resume');
  Future<void> deleteListing(String id) => dio.delete('/listings/$id');
  Future<void> addBlock(String id, String start, String end) =>
      dio.post('/listings/$id/blocks', data: {'start_date': start, 'end_date': end});
  Future<void> deleteBlock(String blockId) => dio.delete('/blocks/$blockId');

  Future<void> setFavourite(String id, bool on) =>
      on ? dio.post('/listings/$id/favourite') : dio.delete('/listings/$id/favourite');

  Future<void> report(String type, String id, String reason) =>
      dio.post('/reports', data: {'target_type': type, 'target_id': id, 'reason': reason});

  // ---------- bookings ----------

  Future<Map> quote(String listingId, String start, String end) async =>
      (await dio.post('/bookings/quote', data: {'listing_id': listingId, 'start_date': start, 'end_date': end})).data;

  Future<Booking> requestBooking(String listingId, String start, String end) async => Booking.fromJson(
      (await dio.post('/bookings', data: {'listing_id': listingId, 'start_date': start, 'end_date': end})).data);

  Future<List<Booking>> myBookings(String role) async {
    final r = await dio.get('/my/bookings', queryParameters: {'role': role});
    return (r.data as List).map((e) => Booking.fromJson(e)).toList();
  }

  Future<Booking> booking(String id) async => Booking.fromJson((await dio.get('/bookings/$id')).data);

  /// approve, reject, cancel, pickup or return
  Future<void> bookingAction(String id, String action, {String reason = ''}) =>
      dio.post('/bookings/$id/$action', data: {'reason': reason});

  Future<void> conditionReport(String id, String stage, String notes, List<XFile> photos) async {
    final form = FormData.fromMap({
      'stage': stage,
      'notes': notes,
      'photos': [for (final p in photos) await _photoFile(p)],
    });
    await dio.post('/bookings/$id/condition', data: form);
  }

  Future<void> review(String id, int rating, String comment) =>
      dio.post('/bookings/$id/review', data: {'rating': rating, 'comment': comment});

  Future<void> dispute(String id, String description, List<XFile> photos) async {
    final form = FormData.fromMap({
      'description': description,
      'photos': [for (final p in photos) await _photoFile(p)],
    });
    await dio.post('/bookings/$id/dispute', data: form);
  }

  // ---------- payments (sandbox) ----------

  Future<Map> checkout(String bookingId) async => (await dio.post('/bookings/$bookingId/checkout')).data;

  Future<Map> sandboxPay(String paymentId, bool success) async =>
      (await dio.post('/payments/$paymentId/sandbox-pay', queryParameters: {'success': success})).data;

  Future<List> payments() async => (await dio.get('/my/payments')).data;
  Future<Map> earnings() async => (await dio.get('/my/earnings')).data;

  // ---------- notifications ----------

  Future<List> notifications() async => (await dio.get('/my/notifications')).data;
  Future<int> unreadCount() async => (await dio.get('/my/notifications/unread')).data['count'];
  Future<void> readAll() => dio.post('/notifications/read-all');
}

/// One Api object for the whole app.
final api = Api();

/// Turns any error into a short message for the user.
String errorText(Object error) {
  if (error is DioException) {
    final detail = error.response?.data is Map ? error.response!.data['detail'] : null;
    if (detail is String) return detail;
    if (detail is List && detail.isNotEmpty) {
      final field = (detail.first['loc'] as List).last;
      return 'Please check "$field": ${detail.first['msg']}';
    }
    if (error.response == null) return 'Can\'t reach the server. Check the server address and your internet.';
    return 'Server error (${error.response?.statusCode}).';
  }
  return error.toString();
}
