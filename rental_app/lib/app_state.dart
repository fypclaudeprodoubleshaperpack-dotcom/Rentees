import 'package:flutter/foundation.dart';

import 'api/rental_api.dart';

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
    refreshUnread();
  }

  Future<void> login(String email, String password) async {
    user = await api.auth.login(email, password);
    notifyListeners();
    refreshUnread();
  }

  Future<void> register({
    required String email,
    required String password,
    required String fullName,
    required UserRole role,
    required UploadFile idCardFront,
    required UploadFile idCardBack,
    String phone = '',
    String city = '',
  }) async {
    user = await api.auth.register(
      email: email,
      password: password,
      fullName: fullName,
      role: role,
      idCardFront: idCardFront,
      idCardBack: idCardBack,
      phone: phone,
      city: city,
    );
    notifyListeners();
  }

  Future<void> uploadIdCard(UploadFile front, UploadFile back) async {
    user = await api.auth.uploadIdCard(front, back);
    notifyListeners();
  }

  Future<void> logout() async {
    await api.auth.logout();
    user = null;
    unread = 0;
    notifyListeners();
  }

  /// Reload the profile (e.g. to see if a renter has been approved).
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
