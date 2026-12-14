import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:rental_app/api/rental_api.dart';

const base = 'http://test/api/';

Map<String, dynamic> userJson({String role = 'user', String status = 'active'}) => {
      'id': 'u-1',
      'email': 'a@x.com',
      'full_name': 'Sara Renter',
      'phone': '03001234567',
      'role': role,
      'status': status,
      'photo': null,
      'avg_rating': '4.50',
      'review_count': 2,
      'date_joined': '2026-12-01T10:00:00Z',
    };

Map<String, dynamic> listingJson() => {
      'id': 'l-1',
      'title': 'Bosch drill',
      'description': 'Cordless drill with two batteries',
      'category': 1,
      'category_name': 'Tools',
      'condition': 'good',
      'hourly_rate': '80.00',
      'daily_rate': '500.00',
      'deposit': '3000.00',
      'area_text': 'Civil Lines, Gujrat',
      'status': 'active',
      'latitude': 32.57,
      'longitude': 74.08,
      'cover': 'http://x/a.jpg',
      'avg_rating': '4.00',
      'review_count': 1,
      'owner': {'id': 'u-2', 'full_name': 'Ali Owner', 'photo': null, 'avg_rating': '5.00', 'review_count': 3},
      'is_favourite': true,
      'images': [
        {'id': 1, 'image': 'http://x/a.jpg'},
      ],
      'blocks': [
        {'id': 1, 'start_date': '2026-12-20', 'end_date': '2026-12-22'},
      ],
      'available_from': '2026-12-01',
      'available_to': null,
    };

Map<String, dynamic> bookingJson({String status = 'approved', List<String> actions = const ['pay', 'cancel']}) => {
      'id': 'b-1',
      'reference': 'BK-1001',
      'listing': {'id': 'l-1', 'title': 'Bosch drill', 'area_text': 'Civil Lines', 'cover': null},
      'renter': {'id': 'u-1', 'full_name': 'Sara Renter', 'photo': null, 'avg_rating': null, 'review_count': 0},
      'owner': {'id': 'u-2', 'full_name': 'Ali Owner', 'photo': null, 'avg_rating': null, 'review_count': 0},
      'my_role': 'renter',
      'start_time': '2026-12-15T05:00:00Z',
      'end_time': '2026-12-18T05:00:00Z',
      'total_hours': 72,
      'days': 3,
      'hours': 0,
      'hourly_rate': '80.00',
      'daily_rate': '500.00',
      'rental_fee': '1500.00',
      'service_fee': '150.00',
      'deposit': '3000.00',
      'total_amount': '4650.00',
      'status': status,
      'actions': actions,
      'pickup_address': null,
    };

http.Response jsonRes(Object body, [int status = 200]) => http.Response(
      jsonEncode(body),
      status,
      headers: {'content-type': 'application/json'},
    );

void main() {
  group('models', () {
    test('user parses role, status and rating', () {
      final u = User.fromJson(userJson());
      expect(u.isAdmin, isFalse);
      expect(u.status, UserStatus.active);
      expect(u.avgRating, 4.5);
      expect(User.fromJson(userJson(role: 'admin')).isAdmin, isTrue);
    });

    test('listing parses prices, owner, images and blocks', () {
      final l = Listing.fromJson(listingJson());
      expect(l.hourlyRate, 80);
      expect(l.dailyRate, 500);
      expect(l.deposit, 3000);
      expect(l.condition, ItemCondition.good);
      expect(l.owner!.fullName, 'Ali Owner');
      expect(l.images.single.url, 'http://x/a.jpg');
      expect(l.blocks.single.startDate, DateTime(2026, 12, 20));
      expect(l.availableTo, isNull);
      expect(l.isFavourite, isTrue);
      expect(l.copyWith(isFavourite: false).isFavourite, isFalse);
    });

    test('booking follows the document price example and server actions', () {
      final b = Booking.fromJson(bookingJson());
      // 500 x 3 days = 1500, + 10% fee 150, + deposit 3000 = 4650
      expect(b.rentalFee, 1500);
      expect(b.serviceFee, 150);
      expect(b.total, 4650);
      expect(b.status, BookingStatus.approved);
      expect(b.startTime, DateTime.utc(2026, 12, 15, 5).toLocal());
      expect((b.days, b.hours), (3, 0));
      expect(b.can(BookingAction.pay), isTrue);
      expect(b.can(BookingAction.approve), isFalse);
      expect(b.iAmOwner, isFalse);
      expect(b.otherParty.fullName, 'Ali Owner');
    });

    test('unknown actions from the server are ignored', () {
      final b = Booking.fromJson(bookingJson(actions: ['hand_over', 'something_new']));
      expect(b.actions, [BookingAction.handOver]);
    });

    test('listing input sends wire values and can clear the end date', () {
      final f = ListingInput(
        title: 'Tent',
        categoryId: 2,
        condition: ItemCondition.newItem,
        hourlyRate: 40,
        dailyRate: 250,
        availableFrom: DateTime(2026, 12, 1),
        clearAvailableTo: true,
        submit: false,
      ).toFields();
      expect(f['condition'], 'new');
      expect(f['daily_rate'], '250.00');
      expect(f['hourly_rate'], '40.00');
      expect(f['available_from'], '2026-12-01');
      expect(f.containsKey('available_to'), isTrue);
      expect(f['available_to'], isNull);
      expect(f['submit'], false);
      expect(f.containsKey('deposit'), isFalse);
    });
  });

  group('errors', () {
    test('field errors and detail', () {
      final e = ApiException.fromBody(400, {
        'email': ['An account with this email already exists.'],
      });
      expect(e.fieldError('email'), contains('already exists'));
      expect(e.message, contains('already exists'));

      final d = ApiException.fromBody(403, {'detail': 'Admins only.'});
      expect(d.isForbidden, isTrue);
      expect(d.message, 'Admins only.');
    });

    test('server error with html body gets a friendly message', () {
      final e = ApiException.fromBody(500, '<html>${'x' * 400}</html>');
      expect(e.message, startsWith('Server error'));
    });
  });

  group('client', () {
    test('login stores tokens and sends Bearer header', () async {
      final store = MemoryTokenStore();
      String? authHeader;
      final api = RentalApi(
        baseUrl: base,
        tokenStore: store,
        httpClient: MockClient((req) async {
          if (req.url.path.endsWith('/auth/login/')) {
            expect(jsonDecode(req.body)['email'], 'a@x.com');
            return jsonRes({'user': userJson(), 'access': 'A1', 'refresh': 'R1'});
          }
          authHeader = req.headers['Authorization'];
          return jsonRes(userJson());
        }),
      );
      final user = await api.auth.login(' a@x.com ', 'pw');
      expect(user.fullName, 'Sara Renter');
      expect(await store.readAccess(), 'A1');
      await api.auth.me();
      expect(authHeader, 'Bearer A1');
    });

    test('expired access token is refreshed once and the call retried', () async {
      final store = MemoryTokenStore();
      await store.save(access: 'OLD', refresh: 'R1');
      var refreshCalls = 0;
      final api = RentalApi(
        baseUrl: base,
        tokenStore: store,
        httpClient: MockClient((req) async {
          if (req.url.path.endsWith('/auth/token/refresh/')) {
            refreshCalls++;
            return jsonRes({'access': 'NEW', 'refresh': 'R2'});
          }
          if (req.headers['Authorization'] == 'Bearer OLD') {
            return jsonRes({'detail': 'Token expired'}, 401);
          }
          return jsonRes({'count': 3});
        }),
      );
      // two calls at once share one refresh
      final results = await Future.wait([
        api.notifications.unreadCount(),
        api.notifications.unreadCount(),
      ]);
      expect(results, [3, 3]);
      expect(refreshCalls, 1);
      expect(await store.readAccess(), 'NEW');
      expect(await store.readRefresh(), 'R2');
    });

    test('dead refresh token clears session and calls onSessionExpired', () async {
      final store = MemoryTokenStore();
      await store.save(access: 'OLD', refresh: 'DEAD');
      var expired = false;
      final api = RentalApi(
        baseUrl: base,
        tokenStore: store,
        onSessionExpired: () => expired = true,
        httpClient: MockClient((req) async => jsonRes({'detail': 'nope'}, 401)),
      );
      await expectLater(api.auth.me(), throwsA(isA<ApiException>()));
      expect(expired, isTrue);
      expect(await store.readRefresh(), isNull);
    });

    test('search query skips nulls and sends the AI mode', () async {
      Uri? seen;
      final api = RentalApi(
        baseUrl: base,
        tokenStore: MemoryTokenStore(),
        httpClient: MockClient((req) async {
          seen = req.url;
          return jsonRes({'count': 1, 'next': null, 'previous': null, 'results': [listingJson()]});
        }),
      );
      final page = await api.listings.search(
          ListingQuery(q: ' something to make holes ', mode: SearchMode.ai, maxPrice: 600, startDate: DateTime(2026, 12, 15)));
      expect(page.results.single.title, 'Bosch drill');
      expect(page.hasMore, isFalse);
      expect(seen!.path, '/api/listings/');
      expect(seen!.queryParameters['q'], 'something to make holes');
      expect(seen!.queryParameters['mode'], 'ai');
      expect(seen!.queryParameters['max_price'], '600.0');
      expect(seen!.queryParameters['start_date'], '2026-12-15');
      expect(seen!.queryParameters.containsKey('category'), isFalse);
    });

    test('listing with photos is sent as multipart', () async {
      late http.BaseRequest seen;
      final api = RentalApi(
        baseUrl: base,
        tokenStore: MemoryTokenStore(),
        httpClient: MockClient.streaming((req, body) async {
          seen = req;
          await body.drain<void>();
          return http.StreamedResponse(Stream.value(utf8.encode(jsonEncode(listingJson()))), 201);
        }),
      );
      await api.myListings.create(
        ListingInput(title: 'Tent', categoryId: 1, dailyRate: 25),
        photos: [UploadFile([1, 2, 3], 'tent.png')],
      );
      final mp = seen as http.MultipartRequest;
      expect(mp.url.path, '/api/my/listings/');
      expect(mp.fields['daily_rate'], '25.00');
      expect(mp.fields['category'], '1');
      expect(mp.files.single.field, 'photos');
      expect(mp.files.single.contentType.mimeType, 'image/png');
    });

    test('booking request posts listing and exact times in UTC', () async {
      Map<String, dynamic>? sent;
      final api = RentalApi(
        baseUrl: base,
        tokenStore: MemoryTokenStore(),
        httpClient: MockClient((req) async {
          sent = jsonDecode(req.body) as Map<String, dynamic>;
          return jsonRes(bookingJson(status: 'requested', actions: ['cancel']), 201);
        }),
      );
      final start = DateTime.utc(2026, 12, 15, 5);
      final b = await api.bookings.request('l-1', start.toLocal(), start.add(const Duration(hours: 3)).toLocal(),
          message: 'Hi');
      expect(sent!['listing'], 'l-1');
      expect(sent!['start_time'], '2026-12-15T05:00:00.000Z');
      expect(sent!['end_time'], '2026-12-15T08:00:00.000Z');
      expect(b.status, BookingStatus.requested);
    });
  });
}
