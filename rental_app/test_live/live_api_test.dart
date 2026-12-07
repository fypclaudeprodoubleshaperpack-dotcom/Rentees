// End-to-end test against a running Django server.
// NOT part of `flutter test` (lives outside test/). Run with:
//
//   flutter test test_live/live_api_test.dart \
//     --dart-define=API_URL=http://127.0.0.1:8000/api/ \
//     --dart-define=ADMIN_EMAIL=admin@example.com \
//     --dart-define=ADMIN_PASSWORD=...
//
// It creates a renter, a customer, a product and an order on that server.
// Use a test database, never production.
import 'package:flutter_test/flutter_test.dart';
import 'package:rental_app/api/rental_api.dart';

const url = String.fromEnvironment('API_URL', defaultValue: 'http://127.0.0.1:8000/api/');
const adminEmail = String.fromEnvironment('ADMIN_EMAIL');
const adminPassword = String.fromEnvironment('ADMIN_PASSWORD');
const pw = 'Live-Test-pass-123';

// 1x1 PNG
const png = [
  137, 80, 78, 71, 13, 10, 26, 10, 0, 0, 0, 13, 73, 72, 68, 82, 0, 0, 0, 1, 0, 0, 0, 1, 8, 6,
  0, 0, 0, 31, 21, 196, 137, 0, 0, 0, 13, 73, 68, 65, 84, 120, 156, 99, 248, 207, 192, 240,
  31, 0, 5, 0, 1, 255, 137, 153, 61, 29, 0, 0, 0, 0, 73, 69, 78, 68, 174, 66, 96, 130,
];

UploadFile idSide(String side) => UploadFile(png, 'id_$side.png');

RentalApi newApi() => RentalApi(baseUrl: url, tokenStore: MemoryTokenStore());

void main() {
  final stamp = DateTime.now().millisecondsSinceEpoch;
  final admin = newApi(), renter = newApi(), customer = newApi(), guest = newApi();

  test('full rental flow: admin, renter, customer', () async {
    expect(adminEmail, isNotEmpty, reason: 'pass --dart-define=ADMIN_EMAIL=...');
    await admin.auth.login(adminEmail, adminPassword);

    // renter registers and must wait for approval
    final r = await renter.auth.register(
      email: 'renter$stamp@test.local', password: pw, fullName: 'Live Renter',
      role: UserRole.renter, phone: '0500000000', city: 'Dubai',
      idCardFront: idSide('front'), idCardBack: idSide('back'),
    );
    expect(r.isRenter, isTrue);
    expect(r.isApproved, isFalse);
    expect(r.hasIdCard, isTrue);
    final category = (await guest.catalog.categories()).first;
    final input = ProductInput(
      title: 'Live Camera $stamp', categoryId: category.id, city: 'Dubai', stock: 1,
      prices: {RentalPlan.hour1: 10, RentalPlan.hours5: 40, RentalPlan.hours12: 80, RentalPlan.day1: 120},
      securityDeposit: 200,
    );
    await expectLater(renter.renter.createProduct(input),
        throwsA(isA<ApiException>().having((e) => e.isForbidden, 'forbidden', true)));

    // only an admin can open the ID card photos
    expect(await admin.admin.idCard(r.id, IdCardSide.front), isNotEmpty);
    await expectLater(renter.admin.idCard(r.id, IdCardSide.front),
        throwsA(isA<ApiException>().having((e) => e.isForbidden, 'forbidden', true)));

    // admin approves renter
    expect((await admin.admin.approveUser(r.id)).isApproved, isTrue);

    // renter lists a product with a photo
    final created = await renter.renter.createProduct(input, images: [UploadFile(png, 'cam.png')]);
    expect(created.status, ProductStatus.pending);
    expect(created.images, hasLength(1));
    expect(created.offeredPlans, hasLength(4));

    // admin approves the product from the review queue
    final queue = await admin.admin.products(const ProductQuery(status: ProductStatus.pending));
    expect(queue.results.map((p) => p.id), contains(created.id));
    await admin.admin.approveProduct(created.id);

    // customer finds it, gets a quote, orders
    final c = await customer.auth.register(
      email: 'cust$stamp@test.local', password: pw, fullName: 'Live Customer', role: UserRole.customer,
      idCardFront: idSide('front'), idCardBack: idSide('back'),
    );
    expect(c.isCustomer, isTrue);
    final found = await customer.catalog.products(ProductQuery(search: 'Live Camera $stamp'));
    expect(found.count, 1);
    final start = DateTime.now().add(const Duration(days: 1));
    final quote = await customer.catalog.quote(created.id,
        plan: RentalPlan.hours5, planQuantity: 2, startTime: start);
    expect(quote.subtotal, 80);
    expect(quote.totalAmount, 280);
    expect(quote.isAvailable, isTrue);

    await customer.customer.addFavorite(created.id);
    expect((await customer.catalog.product(created.id)).isFavorite, isTrue);

    // a new customer must wait for admin approval before ordering
    final orderInput = OrderInput(
      productId: created.id, plan: RentalPlan.hours5, planQuantity: 2, startTime: start,
      customerNote: 'Please charge the battery',
    );
    expect(c.isApproved, isFalse);
    await expectLater(customer.customer.placeOrder(orderInput),
        throwsA(isA<ApiException>().having((e) => e.isForbidden, 'forbidden', true)));
    expect((await admin.admin.approveUser(c.id)).isApproved, isTrue);

    var order = await customer.customer.placeOrder(orderInput);
    expect(order.status, OrderStatus.pending);
    expect(order.duration, const Duration(hours: 10));
    expect(order.canCancel, isTrue);

    // renter runs the order through its life cycle
    expect(await renter.notifications.unreadCount(), greaterThan(0));
    order = await renter.renter.accept(order.id, note: 'Pick up at 9am');
    expect(order.status, OrderStatus.accepted);
    await expectLater(renter.renter.complete(order.id),
        throwsA(isA<ApiException>().having((e) => e.isValidation, '400', true)));
    order = await renter.renter.start(order.id);
    order = await renter.renter.markPaid(order.id);
    expect(order.paymentStatus, PaymentStatus.paid);
    order = await renter.renter.complete(order.id);
    expect(order.status, OrderStatus.completed);

    final dash = await renter.renter.dashboard();
    expect(dash.earningsTotal, 80);

    // customer reviews
    order = await customer.customer.order(order.id);
    expect(order.canReview, isTrue);
    final review = await customer.customer.review(order.id, rating: 5, comment: 'Great camera');
    expect(review.rating, 5);
    expect((await guest.catalog.product(created.id)).avgRating, 5);

    // admin sees it all
    final adminDash = await admin.admin.dashboard();
    expect(adminDash.ordersTotal, greaterThan(0));
    final orders = await admin.admin.orders(search: order.orderNumber);
    expect(orders.results.single.status, OrderStatus.completed);

    // validation errors come back per field
    try {
      await customer.auth.register(
          email: 'cust$stamp@test.local', password: pw, fullName: 'Dup', role: UserRole.customer,
          idCardFront: idSide('front'), idCardBack: idSide('back'));
      fail('duplicate email accepted');
    } on ApiException catch (e) {
      expect(e.fieldError('email'), isNotNull);
    }

    // logout invalidates the session
    await customer.auth.logout();
    expect(await customer.auth.restoreSession(), isNull);
  });
}
