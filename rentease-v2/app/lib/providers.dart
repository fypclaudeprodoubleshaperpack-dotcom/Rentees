// Riverpod providers: the app's shared state.
//
// - sessionProvider: who is logged in (null = nobody).
// - The FutureProviders load data from the server. A screen "watches" one,
//   and calling ref.invalidate(provider) loads it again (for example after a change).

import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'api.dart';
import 'models.dart';

User? startUser;   // filled in main.dart before the app opens

class Session extends Notifier<User?> {
  @override
  User? build() {
    api.onLoggedOut = () => state = null;
    return startUser;
  }

  void loggedIn(User user) => state = user;

  Future<void> logout() async {
    await api.logout();
    state = null;
  }
}

final sessionProvider = NotifierProvider<Session, User?>(Session.new);

/// The open main tab: 0 Home, 1 Search, 2 Bookings, 3 Alerts, 4 Profile.
class TabIndex extends Notifier<int> {
  @override
  int build() {
    ref.watch(sessionProvider.select((user) => user?.id));   // back to Home for a new user
    return 0;
  }

  void open(int tab) => state = tab;
}

final tabProvider = NotifierProvider<TabIndex, int>(TabIndex.new);

/// What another page asked the Search tab to look for (words or a category).
class SearchRequest {
  final String q;
  final int? category;
  const SearchRequest(this.q, this.category);
}

class SearchRequests extends Notifier<SearchRequest> {
  @override
  SearchRequest build() {
    ref.watch(sessionProvider.select((user) => user?.id));
    return const SearchRequest('', null);
  }

  void open(String q, int? category) => state = SearchRequest(q, category);
}

final searchRequestProvider = NotifierProvider<SearchRequests, SearchRequest>(SearchRequests.new);

final categoriesProvider = FutureProvider((ref) => api.categories());

/// Where the user is: their default saved address, or the centre of Gujrat.
final myPlaceProvider = FutureProvider<(double, double)>((ref) async {
  ref.watch(sessionProvider);
  try {
    final list = await api.addresses();
    final main = list.firstWhere((a) => a['is_default'] == true, orElse: () => list.isEmpty ? null : list.first);
    if (main != null) return ((main['lat'] as num).toDouble(), (main['lng'] as num).toDouble());
  } catch (_) {}
  return (32.5731, 74.0789);
});

final recommendationsProvider = FutureProvider.autoDispose((ref) async {
  final place = await ref.watch(myPlaceProvider.future);
  return api.recommendations(place.$1, place.$2);
});

/// Newest items, for the category rows on the home page.
final newestProvider = FutureProvider.autoDispose((ref) async {
  final place = await ref.watch(myPlaceProvider.future);
  return api.search({'lat': place.$1, 'lng': place.$2, 'sort': 'newest'});
});

final recentProvider = FutureProvider.autoDispose((ref) => api.recent());
final favouritesProvider = FutureProvider.autoDispose((ref) => api.favourites());
final myListingsProvider = FutureProvider.autoDispose((ref) => api.myListings());
final listingProvider = FutureProvider.autoDispose.family<Listing, String>((ref, id) => api.listing(id));

/// role is "renter" (things I rent) or "owner" (requests for my items)
final myBookingsProvider = FutureProvider.autoDispose.family<List<Booking>, String>((ref, role) => api.myBookings(role));
final bookingProvider = FutureProvider.autoDispose.family<Booking, String>((ref, id) => api.booking(id));

final notificationsProvider = FutureProvider.autoDispose((ref) => api.notifications());
final unreadProvider = FutureProvider.autoDispose((ref) => api.unreadCount());
final addressesProvider = FutureProvider.autoDispose((ref) => api.addresses());
