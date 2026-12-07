import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:rental_app/api/rental_api.dart';
import 'package:rental_app/main.dart';

Map<String, dynamic> user(String role, {bool approved = true, bool idCard = true}) => {
      'id': 1,
      'email': '$role@x.com',
      'full_name': 'Sam ${role[0].toUpperCase()}${role.substring(1)}',
      'phone': '050',
      'role': role,
      'avatar': null,
      'address': '',
      'city': 'Dubai',
      'is_approved': approved,
      'is_active': true,
      'has_id_card': role != 'admin' && idCard,
      'date_joined': '2026-12-01T10:00:00Z',
    };

final product = {
  'id': 5,
  'title': 'Canon R6',
  'description': 'Full frame camera',
  'category': 1,
  'category_name': 'Cameras',
  'city': 'Dubai',
  'address': '',
  'latitude': null,
  'longitude': null,
  'stock': 1,
  'price_1_hour': '10.00',
  'price_5_hours': '40.00',
  'price_12_hours': null,
  'price_1_day': '120.00',
  'min_price': '10.00',
  'security_deposit': '200.00',
  'status': 'approved',
  'rejection_reason': '',
  'is_available': true,
  'images': [],
  'renter': {'id': 3, 'full_name': 'Rita', 'phone': '', 'avatar': null, 'city': 'Dubai'},
  'avg_rating': 4.5,
  'review_count': 2,
  'is_favorite': false,
  'created_at': '2026-12-01T10:00:00Z',
  'updated_at': '2026-12-01T10:00:00Z',
};

Map<String, dynamic> page(List items) => {'count': items.length, 'next': null, 'previous': null, 'results': items};

/// Tiny fake of the Django API. [me] is who logs in.
http.Client fakeServer(Map<String, dynamic> me) => MockClient((req) async {
      final p = req.url.path.replaceFirst('/api/', '');
      Object body = switch (p) {
        'auth/login/' => {'user': me, 'access': 'a', 'refresh': 'r'},
        'auth/me/' => me,
        'categories/' => [
            {'id': 1, 'name': 'Cameras', 'slug': 'cameras', 'is_active': true, 'sort_order': 0, 'product_count': 1},
          ],
        'products/' || 'renter/products/' || 'admin/products/' => page([product]),
        'products/5/' => product,
        'products/5/reviews/' => page([]),
        'notifications/unread-count/' => {'unread': 2},
        'renter/dashboard/' => {
            'is_approved': me['is_approved'],
            'products': {'total': 1, 'approved': 1},
            'orders': {'pending': 3},
            'earnings_total': '500.00',
            'earnings_this_month': '120.00',
            'unpaid_amount': '0',
            'recent_orders': [],
          },
        'admin/dashboard/' => {
            'users': {
              'total': 3, 'admins': 1, 'renters': 1, 'customers': 1,
              'renters_waiting_approval': 3, 'customers_waiting_approval': 2, 'blocked': 0, 'new_last_7_days': 2,
            },
            'products': {'pending': 6, 'approved': 1, 'rejected': 0, 'total': 7},
            'orders': {'pending': 1, 'total': 1, 'today': 1},
            'revenue_total': '1000.00',
            'revenue_today': '0',
            'recent_orders': [],
          },
        _ => page([]),
      };
      return http.Response(jsonEncode(body), 200, headers: {'content-type': 'application/json'});
    });

Future<void> loginAs(WidgetTester tester, Map<String, dynamic> me) async {
  // a typical phone: 360 x 800 logical pixels
  tester.view.physicalSize = const Size(1080, 2400);
  tester.view.devicePixelRatio = 3;
  addTearDown(tester.view.reset);
  final api = RentalApi(baseUrl: 'http://test/api/', tokenStore: MemoryTokenStore(), httpClient: fakeServer(me));
  await tester.pumpWidget(RentalApp(api: api));
  await tester.pumpAndSettle();
  expect(find.text('Log in'), findsOneWidget);
  await tester.enterText(find.widgetWithText(TextFormField, 'Email'), me['email'] as String);
  await tester.enterText(find.widgetWithText(TextFormField, 'Password'), 'secret-pass');
  await tester.tap(find.text('Log in'));
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('customer logs in, browses, opens a product with its four prices', (tester) async {
    await loginAs(tester, user('customer'));
    expect(find.text('Find something to rent'), findsOneWidget);
    expect(find.text('Canon R6'), findsOneWidget);
    expect(find.text('Cameras'), findsWidgets); // category chip
    expect(find.text('2'), findsOneWidget); // unread badge

    await tester.tap(find.text('Canon R6'));
    await tester.pumpAndSettle();
    expect(find.text('1 hour'), findsOneWidget);
    expect(find.text('12 hours'), findsOneWidget);
    expect(find.text('—'), findsOneWidget); // 12 h not offered
    expect(find.textContaining('Rent now'), findsOneWidget);

    await tester.tap(find.textContaining('Rent now'));
    await tester.pumpAndSettle();
    expect(find.text('Book rental'), findsOneWidget);
  });

  testWidgets('unapproved customer can browse but not order yet', (tester) async {
    await loginAs(tester, user('customer', approved: false));
    expect(find.textContaining('checking your ID card'), findsOneWidget);
    expect(find.text('Canon R6'), findsOneWidget);

    await tester.ensureVisible(find.text('Canon R6'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Canon R6'));
    await tester.pumpAndSettle();
    await tester.tap(find.textContaining('Rent now'));
    await tester.pumpAndSettle();
    final button = tester.widget<FilledButton>(find.widgetWithText(FilledButton, 'Waiting for account approval'));
    expect(button.onPressed, isNull);
  });

  testWidgets('existing user without an ID card must upload one first', (tester) async {
    await loginAs(tester, user('customer', idCard: false));
    expect(find.text('Verify your identity'), findsWidgets);
    expect(find.text('Find something to rent'), findsNothing);

    await tester.ensureVisible(find.text('Submit ID card'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Submit ID card'));
    await tester.pumpAndSettle();
    expect(find.text('Add the front photo'), findsOneWidget);
    expect(find.text('Add the back photo'), findsOneWidget);
  });

  testWidgets('unapproved renter sees the approval banner and no Add button', (tester) async {
    await loginAs(tester, user('renter', approved: false));
    expect(find.textContaining('waiting for admin approval'), findsOneWidget);
    expect(find.text('PKR 500'), findsOneWidget);

    await tester.tap(find.text('My items'));
    await tester.pumpAndSettle();
    expect(find.text('Add item'), findsNothing);
  });

  testWidgets('approved renter can open the new product form', (tester) async {
    await loginAs(tester, user('renter'));
    await tester.tap(find.text('My items'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Add item'));
    await tester.pumpAndSettle();
    expect(find.text('New item'), findsOneWidget);
    expect(find.text('5 hours'), findsOneWidget);
    expect(find.text('Submit for approval'), findsOneWidget);
  });

  testWidgets('admin sees what needs attention and can log out', (tester) async {
    await loginAs(tester, user('admin'));
    expect(find.text('RentEase'), findsOneWidget);
    expect(find.text('Accounts Waiting Approval'), findsOneWidget);
    expect(find.text('5'), findsOneWidget); // 3 renters + 2 customers

    await tester.tap(find.text('Products Waiting Approval'));
    await tester.pumpAndSettle();
    expect(find.text('Waiting approval'), findsWidgets);

    await tester.tap(find.text('More'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('My profile'));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('Log out'));
    await tester.tap(find.text('Log out'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, 'Yes'));
    await tester.pumpAndSettle();
    expect(find.text('Log in'), findsOneWidget);
  });
}
