// End-to-end test against a running RentEase API server with the demo data.
// NOT part of `flutter test` (lives outside test/). Run with:
//
//   flutter test test_live/live_api_test.dart \
//     --dart-define=API_URL=http://127.0.0.1:8000/api/ \
//     --dart-define=ADMIN_EMAIL=admin@demo.test \
//     --dart-define=ADMIN_PASSWORD=Demo-pass-2026
//
// It registers two users, lists an item and books it on that server.
// Use a test database, never production.
import 'package:flutter_test/flutter_test.dart';
import 'package:rental_app/api/rental_api.dart';

const url = String.fromEnvironment('API_URL', defaultValue: 'http://127.0.0.1:8000/api/');
const adminEmail = String.fromEnvironment('ADMIN_EMAIL', defaultValue: 'admin@demo.test');
const adminPassword = String.fromEnvironment('ADMIN_PASSWORD', defaultValue: 'Demo-pass-2026');
const pw = 'Live-Test-pass-123';

// 1x1 PNG
const png = [
  137, 80, 78, 71, 13, 10, 26, 10, 0, 0, 0, 13, 73, 72, 68, 82, 0, 0, 0, 1, 0, 0, 0, 1, 8, 6,
  0, 0, 0, 31, 21, 196, 137, 0, 0, 0, 13, 73, 68, 65, 84, 120, 156, 99, 248, 207, 192, 240,
  31, 0, 5, 0, 1, 255, 137, 153, 61, 29, 0, 0, 0, 0, 73, 69, 78, 68, 174, 66, 96, 130,
];

RentalApi newApi() => RentalApi(baseUrl: url, tokenStore: MemoryTokenStore());

void main() {
  final stamp = DateTime.now().millisecondsSinceEpoch;
  final admin = newApi(), owner = newApi(), renter = newApi(), guest = newApi();

  test('full RentEase flow: list, review, book, pay, hand over, return', () async {
    await admin.auth.login(adminEmail, adminPassword);

    // the same kind of account can list and rent
    await owner.auth.register(email: 'owner$stamp@test.local', password: pw, fullName: 'Live Owner', phone: '03001112222');
    final r = await renter.auth.register(
        email: 'renter$stamp@test.local', password: pw, fullName: 'Live Renter', phone: '03003334444');
    expect(r.isAdmin, isFalse);

    // prohibited words are refused
    final category = (await guest.listings.categories()).firstWhere((c) => !c.isProhibited);
    final input = ListingInput(
      title: 'Live drill $stamp', description: 'Cordless drill for home jobs', categoryId: category.id,
      condition: ItemCondition.good, hourlyRate: 80, dailyRate: 500, deposit: 3000,
      pickupAddress: 'House 1, Street 2, Civil Lines', areaText: 'Civil Lines, Gujrat',
      latitude: 32.5731, longitude: 74.0789,
    );
    await expectLater(
      owner.myListings.create(ListingInput(
          title: 'Pistol for rent', description: 'gun', categoryId: category.id, hourlyRate: 20, dailyRate: 100, deposit: 0,
          pickupAddress: 'x', areaText: 'x')),
      throwsA(isA<ApiException>()),
    );

    // a new listing waits for admin review
    final created = await owner.myListings.create(input, photos: [UploadFile(png, 'drill.png')]);
    expect(created.status, ListingStatus.pendingReview);
    expect(created.images, hasLength(1));
    final queue = await admin.admin.listings(status: ListingStatus.pendingReview);
    expect(queue.results.map((l) => l.id), contains(created.id));
    expect((await admin.admin.approveListing(created.id)).status, ListingStatus.active);

    // the renter finds it with AI search; the public copy hides the exact address
    final found = await renter.listings.search(ListingQuery(q: 'drill $stamp', mode: SearchMode.ai));
    expect(found.results.map((l) => l.id), contains(created.id));
    final public = await renter.listings.get(created.id);
    expect(public.pickupAddress, isNull);

    // by the hour: 80 x 3 = 240, + 10% = 24, + deposit 3000 = 3264
    final start = DateTime.now().add(const Duration(minutes: 1));
    final short = await renter.bookings.quote(created.id, start, start.add(const Duration(hours: 3)));
    expect((short.days, short.hours), (0, 3));
    expect(short.total, 3264);

    // by the day, the document's example: 500 x 3 = 1500, + 10% = 150, + deposit 3000 = 4650
    final end = start.add(const Duration(days: 3));
    final q = await renter.bookings.quote(created.id, start, end);
    expect((q.days, q.hours), (3, 0));
    expect(q.total, 4650);

    // request -> approve -> pay in the sandbox
    var b = await renter.bookings.request(created.id, start, end, message: 'Need it for the weekend');
    expect(b.status, BookingStatus.requested);
    b = await owner.bookings.approve(b.id);
    expect(b.status, BookingStatus.approved);
    final session = await renter.bookings.pay(b.id);
    expect(session, startsWith('cs_test_'));
    final paid = await renter.bookings.completeCheckout(session, true);
    expect(paid.status, PaymentStatus.succeeded);
    b = await renter.bookings.get(b.id);
    expect(b.status, BookingStatus.confirmed);
    expect(b.pickupAddress, contains('Civil Lines')); // shared after payment

    // owner hands over, renter confirms pickup, owner confirms return
    b = await owner.bookings.handOver(b.id, 'No scratches', [UploadFile(png, 'pickup.png')]);
    b = await renter.bookings.confirmPickup(b.id, 'Looks good', const []);
    expect(b.status, BookingStatus.active);
    b = await owner.bookings.confirmReturn(b.id, 'Returned fine', const []);
    expect(b.status, BookingStatus.returned);
    expect(b.can(BookingAction.dispute), isTrue);

    // duplicate email is refused
    try {
      await guest.auth.register(email: 'owner$stamp@test.local', password: pw, fullName: 'X', phone: '03009998888');
      fail('duplicate email accepted');
    } on ApiException catch (e) {
      expect(e.fieldError('email'), isNotNull);
    }

    // logout ends the session
    await renter.auth.logout();
    expect(await renter.auth.restoreSession(), isNull);
  });
}
