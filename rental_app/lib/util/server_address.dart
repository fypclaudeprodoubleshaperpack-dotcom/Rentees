import 'package:flutter/foundation.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:http/http.dart' as http;

import '../api/rental_api.dart';

/// The address of the RentEase API the app talks to.
///
/// It starts as the build-time `API_URL` and can be changed on the login
/// screen (for an installed APK: the PC's Wi-Fi address, e.g.
/// http://192.168.1.5:8000/api/). The choice is remembered on the phone.
class ServerAddress {
  static const _key = 'rentease_server_url';
  static const _storage = FlutterSecureStorage();

  /// Changing it rebuilds the app with a new API client (see main.dart).
  static final current = ValueNotifier<String>(RentalApi.configuredUrl);

  static Future<void> load() async {
    try {
      final saved = await _storage.read(key: _key);
      if (saved != null && saved.isNotEmpty) current.value = saved;
    } catch (_) {
      // keep the build-time address
    }
  }

  static Future<void> save(String url) async {
    final u = normalize(url);
    await _storage.write(key: _key, value: u);
    current.value = u;
  }

  /// "192.168.1.5:8000" → "http://192.168.1.5:8000/api/"
  static String normalize(String input) {
    var u = input.trim();
    if (u.isEmpty) return RentalApi.configuredUrl;
    if (!u.startsWith('http://') && !u.startsWith('https://')) u = 'http://$u';
    if (u.endsWith('/')) u = u.substring(0, u.length - 1);
    if (!u.endsWith('/api')) u = '$u/api';
    return '$u/';
  }

  /// Whether the API answers at [url] (within a few seconds).
  static Future<bool> reachable(String url) async {
    try {
      final r = await http.get(Uri.parse('${normalize(url)}categories/')).timeout(const Duration(seconds: 6));
      return r.statusCode == 200;
    } catch (_) {
      return false;
    }
  }
}
