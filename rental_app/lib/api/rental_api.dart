/// Rental App API client.
///
/// ```dart
/// final api = RentalApi(baseUrl: RentalApi.emulatorUrl);
/// final user = await api.auth.login(email, password);
/// switch (user.role) { ... }               // open admin / renter / customer UI
/// final page = await api.catalog.products(const ProductQuery(search: 'camera'));
/// ```
library;

import 'package:http/http.dart' as http;

import 'api_client.dart';
import 'services.dart';
import 'token_store.dart';

export 'api_client.dart' show UploadFile;
export 'api_exception.dart';
export 'inputs.dart';
export 'models.dart';
export 'services.dart';
export 'token_store.dart';

class RentalApi {
  RentalApi({
    required String baseUrl,
    TokenStore? tokenStore,
    http.Client? httpClient,
    void Function()? onSessionExpired,
  }) : client = ApiClient(
          baseUrl: baseUrl,
          tokenStore: tokenStore,
          httpClient: httpClient,
        ) {
    client.onSessionExpired = onSessionExpired;
    auth = AuthApi(client);
    catalog = CatalogApi(client);
    customer = CustomerApi(client);
    renter = RenterApi(client);
    admin = AdminApi(client);
    notifications = NotificationsApi(client);
  }

  /// Django running on this PC, seen from the Android emulator.
  static const emulatorUrl = 'http://10.0.2.2:8000/api/';

  /// Set at build time: `flutter run --dart-define=API_URL=https://example.com/api/`
  static const configuredUrl =
      String.fromEnvironment('API_URL', defaultValue: emulatorUrl);

  final ApiClient client;
  late final AuthApi auth;
  late final CatalogApi catalog;
  late final CustomerApi customer;
  late final RenterApi renter;
  late final AdminApi admin;
  late final NotificationsApi notifications;

  /// Called when the saved login has expired — send the user to the login screen.
  set onSessionExpired(void Function()? cb) => client.onSessionExpired = cb;

  void close() => client.close();
}
