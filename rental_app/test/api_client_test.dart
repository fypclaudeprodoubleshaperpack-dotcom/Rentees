import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:rental_app/api/rental_api.dart';

const base = 'http://test/api/';

Map<String, dynamic> productJson({String? hour = '10.00'}) => {
      'id': 5,
      'title': 'Canon R6',
      'description': '',
      'category': 1,
      'category_name': 'Cameras',
      'city': 'Dubai',
      'address': '',
      'latitude': null,
      'longitude': null,
      'stock': 1,
      'price_1_hour': hour,
      'price_5_hours': '40.00',
      'price_12_hours': null,
      'price_1_day': '120.00',
      'offered_plans': ['hour_1', 'hours_5', 'day_1'],
      'min_price': '10.00',
      'security_deposit': '200.00',
      'status': 'approved',
      'rejection_reason': '',
      'is_available': true,
      'images': [
        {'id': 1, 'image': 'http://x/a.jpg', 'is_primary': false},
        {'id': 2, 'image': 'http://x/b.jpg', 'is_primary': true},
      ],
      'renter': {'id': 3, 'full_name': 'Rita', 'phone': '', 'avatar': null, 'city': 'Dubai'},
      'avg_rating': 4.5,
      'review_count': 2,
      'is_favorite': true,
      'created_at': '2026-12-01T10:00:00Z',
      'updated_at': '2026-12-01T10:00:00Z',
    };

Map<String, dynamic> userJson(String role) => {
      'id': 1,
      'email': 'a@x.com',
      'full_name': 'A',
      'phone': '',
      'role': role,
      'avatar': null,
      'address': '',
      'city': '',
      'is_approved': role != 'renter',
      'is_active': true,
      'date_joined': '2026-12-01T10:00:00Z',
    };

http.Response jsonRes(Object body, [int status = 200]) => http.Response(
      jsonEncode(body),
      status,
      headers: {'content-type': 'application/json'},
    );

void main() {
  group('models', () {
    test('product parses the four plan prices and cover image', () {
      final p = Product.fromJson(productJson());
      expect(p.offeredPlans, [RentalPlan.hour1, RentalPlan.hours5, RentalPlan.day1]);
      expect(p.priceFor(RentalPlan.day1), 120.0);
      expect(p.priceFor(RentalPlan.hours12), isNull);
      expect(p.securityDeposit, 200.0);
      expect(p.coverImage, 'http://x/b.jpg');
      expect(p.renter!.fullName, 'Rita');
      expect(p.status, ProductStatus.approved);
    });

    test('product input sends set and cleared prices', () {
      final f = ProductInput(
        title: 'Tent',
        prices: {RentalPlan.day1: 25, RentalPlan.hour1: null},
      ).toFields();
      expect(f['price_1_day'], '25.00');
      expect(f.containsKey('price_1_hour'), isTrue);
      expect(f['price_1_hour'], isNull);
      expect(f.containsKey('price_5_hours'), isFalse);
    });

    test('order input uses wire values and UTC time', () {
      final j = OrderInput(
        productId: 5,
        plan: RentalPlan.hours12,
        planQuantity: 2,
        startTime: DateTime.utc(2026, 12, 10, 9),
      ).toJson();
      expect(j['plan'], 'hours_12');
      expect(j['start_time'], '2026-12-10T09:00:00.000Z');
      expect(j['payment_method'], 'cash');
    });
  });

  group('errors', () {
    test('field errors and detail', () {
      final e = ApiException.fromBody(400, {
        'email': ['An account with this email already exists.'],
      });
      expect(e.fieldError('email'), contains('already exists'));
      expect(e.message, contains('already exists'));

      final d = ApiException.fromBody(403, {'detail': 'Renter access only.'});
      expect(d.isForbidden, isTrue);
      expect(d.message, 'Renter access only.');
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
            return jsonRes({'user': userJson('customer'), 'access': 'A1', 'refresh': 'R1'});
          }
          authHeader = req.headers['Authorization'];
          return jsonRes(userJson('customer'));
        }),
      );
      final user = await api.auth.login(' a@x.com ', 'pw');
      expect(user.isCustomer, isTrue);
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
          return jsonRes({'unread': 3});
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

    test('query building skips nulls and uses wire values', () async {
      Uri? seen;
      final api = RentalApi(
        baseUrl: base,
        tokenStore: MemoryTokenStore(),
        httpClient: MockClient((req) async {
          seen = req.url;
          return jsonRes({'count': 1, 'next': null, 'previous': null, 'results': [productJson()]});
        }),
      );
      final page = await api.catalog.products(
          const ProductQuery(plan: RentalPlan.hours5, maxPrice: 50, search: ' tent '));
      expect(page.results.single.title, 'Canon R6');
      expect(page.hasMore, isFalse);
      expect(seen!.queryParameters['plan'], 'hours_5');
      expect(seen!.queryParameters['max_price'], '50.0');
      expect(seen!.queryParameters['search'], 'tent');
      expect(seen!.queryParameters.containsKey('category'), isFalse);
    });

    test('product with images is sent as multipart', () async {
      late http.BaseRequest seen;
      final api = RentalApi(
        baseUrl: base,
        tokenStore: MemoryTokenStore(),
        httpClient: MockClient.streaming((req, body) async {
          seen = req;
          await body.drain<void>();
          return http.StreamedResponse(
              Stream.value(utf8.encode(jsonEncode(productJson()))), 201);
        }),
      );
      await api.renter.createProduct(
        ProductInput(title: 'Tent', categoryId: 1, prices: {RentalPlan.day1: 25}),
        images: [UploadFile([1, 2, 3], 'tent.png')],
      );
      final mp = seen as http.MultipartRequest;
      expect(mp.fields['price_1_day'], '25.00');
      expect(mp.fields['category'], '1');
      expect(mp.files.single.field, 'uploaded_images');
      expect(mp.files.single.contentType.mimeType, 'image/png');
    });
  });
}
