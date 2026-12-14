/// RentEase API client.
///
/// ```dart
/// final api = RentalApi(baseUrl: RentalApi.emulatorUrl);
/// final user = await api.auth.login(email, password);
/// final page = await api.listings.search(const ListingQuery(q: 'drill'));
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
  }) : client = ApiClient(baseUrl: baseUrl, tokenStore: tokenStore, httpClient: httpClient) {
    client.onSessionExpired = onSessionExpired;
    auth = AuthApi(client);
    listings = ListingsApi(client);
    myListings = MyListingsApi(client);
    bookings = BookingsApi(client);
    money = MoneyApi(client);
    notifications = NotificationsApi(client);
    reports = ReportsApi(client);
    admin = AdminApi(client);
  }

  /// The API running on this PC, seen from the Android emulator.
  static const emulatorUrl = 'http://10.0.2.2:8000/api/';

  /// Set at build time: `flutter run --dart-define=API_URL=https://example.com/api/`
  static const configuredUrl = String.fromEnvironment('API_URL', defaultValue: emulatorUrl);

  final ApiClient client;
  late final AuthApi auth;
  late final ListingsApi listings;
  late final MyListingsApi myListings;
  late final BookingsApi bookings;
  late final MoneyApi money;
  late final NotificationsApi notifications;
  late final ReportsApi reports;
  late final AdminApi admin;

  /// Called when the saved login has expired: send the user to the login screen.
  set onSessionExpired(void Function()? cb) => client.onSessionExpired = cb;

  void close() => client.close();
}
