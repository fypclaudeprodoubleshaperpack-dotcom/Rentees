import 'dart:convert';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:rental_app/api/rental_api.dart';
import 'package:rental_app/main.dart';

Map<String, dynamic> user(String role) => {
      'id': role == 'admin' ? 'u-9' : 'u-1',
      'email': '$role@demo.test',
      'full_name': role == 'admin' ? 'Admin' : 'Sara Renter',
      'phone': '03001234567',
      'role': role,
      'status': 'active',
      'photo': null,
      'avg_rating': null,
      'review_count': 0,
      'date_joined': '2026-12-01T10:00:00Z',
    };

final owner = {'id': 'u-2', 'full_name': 'Ali Owner', 'photo': null, 'avg_rating': '5.00', 'review_count': 3};

final listing = {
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
  'cover': null,
  'avg_rating': null,
  'review_count': 0,
  'owner': owner,
  'is_favourite': false,
  'images': [],
  'blocks': [],
  'available_from': '2026-12-01',
  'available_to': null,
};

final booking = {
  'id': 'b-1',
  'reference': 'BK-1001',
  'listing': {'id': 'l-1', 'title': 'Bosch drill', 'area_text': 'Civil Lines', 'cover': null},
  'renter': {'id': 'u-1', 'full_name': 'Sara Renter', 'photo': null, 'avg_rating': null, 'review_count': 0},
  'owner': owner,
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
  'status': 'approved',
  'actions': ['pay', 'cancel'],
};

Map<String, dynamic> page(List items) => {'count': items.length, 'next': null, 'previous': null, 'results': items};

/// Tiny fake of the Django API. [me] is who logs in.
http.Client fakeServer(Map<String, dynamic> me) => MockClient((req) async {
      final p = req.url.path.replaceFirst('/api/', '');
      Object body = switch (p) {
        'auth/login/' => {'user': me, 'access': 'a', 'refresh': 'r'},
        'auth/me/' => me,
        'auth/addresses/' || 'recent-views/' || 'listings/l-1/similar/' || 'admin/categories/' => [],
        'categories/' => [
            {'id': 1, 'name': 'Tools', 'description': '', 'is_prohibited': false, 'is_active': true, 'sort_order': 0},
          ],
        'prohibited-items/' => {'rules': [], 'prohibited_categories': ['Weapons']},
        'listings/' || 'my/listings/' || 'admin/listings/' => page([listing]),
        'listings/recommended/' => {'kind': 'popular', 'results': [listing]},
        'listings/l-1/' => listing,
        'listings/l-1/availability/' => {'available_from': '2026-12-01', 'available_to': null, 'unavailable': []},
        'bookings/' => page([booking]),
        'bookings/quote/' => {
            'total_hours': 3, 'days': 0, 'hours': 3, 'hourly_rate': '80.00', 'daily_rate': '500.00',
            'rental_fee': '240.00', 'service_fee_rate': '0.10', 'service_fee': '24.00', 'deposit': '3000.00',
            'total_amount': '3264.00', 'is_available': true, 'is_own_listing': false,
            'policy': {'cancellation': 'Free before pickup.', 'damage': 'Repairs come from the deposit.', 'deposit': 'Refunded.'},
          },
        'notifications/unread-count/' => {'count': 2},
        'admin/stats/' => {
            'users': {'active': 3, 'suspended': 1},
            'listings': {'active': 8, 'pending_review': 2},
            'bookings': {'completed': 1, 'disputed': 1},
            'open_reports': 1,
            'open_disputes': 1,
            'payments_total': '4650.00',
            'service_fees_total': '150.00',
            'owner_earnings_total': '1500.00',
            'top_categories': [
              {'category__name': 'Tools', 'n': 3},
            ],
          },
        _ => page([]),
      };
      return http.Response(jsonEncode(body), 200, headers: {'content-type': 'application/json'});
    });

Future<void> loginAs(WidgetTester tester, Map<String, dynamic> me, {Size size = const Size(1080, 2400)}) async {
  // default: a typical phone, 360 x 800 logical pixels
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 3;
  addTearDown(tester.view.reset);
  final api = RentalApi(baseUrl: 'http://test/api/', tokenStore: MemoryTokenStore(), httpClient: fakeServer(me));
  await tester.pumpWidget(RentalApp(api: api));
  await tester.pumpAndSettle();
  expect(find.widgetWithText(FilledButton, 'Log in'), findsOneWidget);
  await tester.enterText(find.widgetWithText(TextFormField, 'Email'), me['email'] as String);
  await tester.enterText(find.widgetWithText(TextFormField, 'Password'), 'secret-pass');
  await tester.tap(find.widgetWithText(FilledButton, 'Log in'));
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('user logs in, sees listings and opens one to book', (tester) async {
    await loginAs(tester, user('user'));
    for (final tab in ['Home', 'Saved', 'My Items', 'Bookings', 'Profile']) {
      expect(find.text(tab), findsWidgets);
    }
    expect(find.text('Bosch drill'), findsWidgets);
    expect(find.text('AI search'), findsOneWidget);

    await tester.tap(find.text('Bosch drill').first);
    await tester.pumpAndSettle();
    expect(find.text('About this item'), findsOneWidget);
    expect(find.textContaining('80 / hour'), findsWidgets);
    expect(find.textContaining('500 / day'), findsWidgets);

    await tester.tap(find.text('Book'));
    await tester.pumpAndSettle();
    expect(find.text('Request booking'), findsOneWidget);
    expect(find.text('Pickup'), findsOneWidget);
    expect(find.text('3 hours'), findsOneWidget); // quick lengths; price and Send appear after picking one
    expect(find.text('1 day'), findsOneWidget);

    await tester.tap(find.text('3 hours'));
    await tester.pumpAndSettle();
    expect(find.text('PKR 80 × 3 hours'), findsOneWidget);
    expect(find.text('PKR 3,264'), findsOneWidget);
    expect(find.textContaining('Return by'), findsOneWidget);
  });

  testWidgets('one account is both owner and renter', (tester) async {
    await loginAs(tester, user('user'));

    await tester.tap(find.text('My Items'));
    await tester.pumpAndSettle();
    expect(find.text('Add item'), findsOneWidget);
    expect(find.text('Bosch drill'), findsWidgets);

    await tester.tap(find.text('Bookings').last);
    await tester.pumpAndSettle();
    expect(find.textContaining('Bosch drill'), findsWidgets);
  });

  testWidgets('admin gets the dashboard and can log out', (tester) async {
    await loginAs(tester, user('admin'), size: const Size(3840, 2400));
    expect(find.text('Waiting for you'), findsOneWidget);
    expect(find.text('Active listings'), findsOneWidget);
    expect(find.text('Open disputes'), findsWidgets);
    expect(find.text('Bosch drill'), findsNothing);

    await tester.tap(find.byTooltip('Log out'));
    await tester.pumpAndSettle();
    final yes = find.widgetWithText(FilledButton, 'Yes');
    if (yes.evaluate().isNotEmpty) {
      await tester.tap(yes);
      await tester.pumpAndSettle();
    }
    expect(find.widgetWithText(FilledButton, 'Log in'), findsOneWidget);
  });
}
