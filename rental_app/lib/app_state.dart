import 'package:flutter/foundation.dart';

import 'api/rental_api.dart';
import 'push.dart';

/// Who is logged in, plus the API. Provided at the top of the widget tree.
class AppState extends ChangeNotifier {
  AppState(this.api) {
    api.onSessionExpired = () {
      user = null;
      notifyListeners();
    };
  }

  final RentalApi api;
  User? user;
  bool ready = false;
  int unread = 0;

  Future<void> init() async {
    try {
      user = await api.auth.restoreSession();
    } finally {
      ready = true;
      notifyListeners();
    }
    _signedIn();
  }

  /// Unread count, and push notifications for this device.
  void _signedIn() {
    if (user == null) return;
    refreshUnread();
    Push.register(api, onMessage: refreshUnread);
  }

  Future<void> login(String email, String password) async {
    user = await api.auth.login(email, password);
    notifyListeners();
    _signedIn();
  }

  Future<void> register({
    required String email,
    required String password,
    required String fullName,
    required String phone,
  }) async {
    user = await api.auth.register(email: email, password: password, fullName: fullName, phone: phone);
    notifyListeners();
    _signedIn();
  }

  Future<void> logout() async {
    await api.auth.logout();
    signedOut();
  }

  /// After the account was deleted (tokens already cleared).
  void signedOut() {
    user = null;
    unread = 0;
    notifyListeners();
  }

  Future<void> refreshUser() async {
    user = await api.auth.me();
    notifyListeners();
  }

  void setUser(User u) {
    user = u;
    notifyListeners();
  }

  Future<void> refreshUnread() async {
    if (user == null) return;
    try {
      final n = await api.notifications.unreadCount();
      if (n != unread) {
        unread = n;
        notifyListeners();
      }
    } catch (_) {
      // badge only; ignore network errors
    }
  }
}
