import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';

import 'api/rental_api.dart';

/// Push notifications with Firebase Cloud Messaging (FR-11).
///
/// Firebase needs your own project. Give its web/Android app settings at
/// build time, for example:
///
///   flutter run --dart-define=FIREBASE_API_KEY=... --dart-define=FIREBASE_APP_ID=...
///     --dart-define=FIREBASE_SENDER_ID=... --dart-define=FIREBASE_PROJECT_ID=...
///     --dart-define=FIREBASE_VAPID_KEY=...   (web only)
///
/// Without them push is simply off: the notification list in the app
/// still shows everything.
class Push {
  Push._();

  static const _apiKey = String.fromEnvironment('FIREBASE_API_KEY');
  static const _appId = String.fromEnvironment('FIREBASE_APP_ID');
  static const _senderId = String.fromEnvironment('FIREBASE_SENDER_ID');
  static const _projectId = String.fromEnvironment('FIREBASE_PROJECT_ID');
  static const _vapidKey = String.fromEnvironment('FIREBASE_VAPID_KEY');

  static bool get configured => _apiKey.isNotEmpty && _appId.isNotEmpty && _senderId.isNotEmpty && _projectId.isNotEmpty;

  /// Shows pushes that arrive while the app is open.
  static final messengerKey = GlobalKey<ScaffoldMessengerState>();

  static bool _started = false;

  /// Ask for permission, send this device's token to the API and listen for
  /// messages. [onMessage] runs for each push received while the app is open.
  static Future<void> register(RentalApi api, {VoidCallback? onMessage}) async {
    if (!configured) return;
    try {
      if (Firebase.apps.isEmpty) {
        await Firebase.initializeApp(
          options: const FirebaseOptions(
            apiKey: _apiKey,
            appId: _appId,
            messagingSenderId: _senderId,
            projectId: _projectId,
          ),
        );
      }
      final fm = FirebaseMessaging.instance;
      final perm = await fm.requestPermission();
      if (perm.authorizationStatus == AuthorizationStatus.denied) return;
      // registration tokens (not the newer installation ids) are what the
      // server's firebase-admin sends to
      // ignore: deprecated_member_use
      final token = await fm.getToken(vapidKey: kIsWeb && _vapidKey.isNotEmpty ? _vapidKey : null);
      if (token != null) await api.auth.registerDevice(token);
      if (_started) return;
      _started = true;
      // ignore: deprecated_member_use
      fm.onTokenRefresh.listen((t) => api.auth.registerDevice(t).catchError((_) {}));
      FirebaseMessaging.onMessage.listen((m) {
        final n = m.notification;
        if (n != null) {
          messengerKey.currentState?.showSnackBar(SnackBar(
            content: Text([n.title, n.body].whereType<String>().join('\n')),
            behavior: SnackBarBehavior.floating,
          ));
        }
        onMessage?.call();
      });
    } catch (e) {
      // push must never stop the app from working
      debugPrint('Push notifications are off: $e');
    }
  }
}
