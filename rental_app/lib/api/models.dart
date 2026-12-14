// Data classes for the RentEase API. Field names follow the JSON keys.
typedef Json = Map<String, dynamic>;

double? _decN(dynamic v) {
  if (v == null) return null;
  if (v is num) return v.toDouble();
  return double.tryParse(v.toString());
}

double _dec(dynamic v) => _decN(v) ?? 0;

DateTime? _dateN(dynamic v) => v == null ? null : DateTime.tryParse(v.toString())?.toLocal();

/// A plain date ("2026-12-12"), with no time zone shift.
DateTime? _dayN(dynamic v) {
  if (v == null) return null;
  final d = DateTime.tryParse(v.toString());
  return d == null ? null : DateTime(d.year, d.month, d.day);
}

String dayWire(DateTime d) =>
    '${d.year.toString().padLeft(4, '0')}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';

/// An exact moment, sent in UTC ("2026-12-15T05:00:00.000Z").
String timeWire(DateTime t) => t.toUtc().toIso8601String();

T _enum<T extends WireEnum>(List<T> values, String? v, T fallback) =>
    values.firstWhere((e) => e.wire == v, orElse: () => fallback);

List<T> _list<T>(dynamic v, T Function(Json) f) =>
    v is List ? v.map((e) => f(e as Json)).toList() : <T>[];

abstract interface class WireEnum {
  String get wire;
}

// ---------------------------------------------------------------- enums

enum UserRole implements WireEnum {
  user('user'),
  admin('admin');

  const UserRole(this.wire);
  @override
  final String wire;
  static UserRole parse(String? v) => _enum(values, v, user);
}

enum UserStatus implements WireEnum {
  active('active'),
  suspended('suspended'),
  deleted('deleted');

  const UserStatus(this.wire);
  @override
  final String wire;
  static UserStatus parse(String? v) => _enum(values, v, active);
}

enum ListingStatus implements WireEnum {
  draft('draft'),
  pendingReview('pending_review'),
  active('active'),
  paused('paused'),
  rejected('rejected'),
  deleted('deleted');

  const ListingStatus(this.wire);
  @override
  final String wire;
  static ListingStatus parse(String? v) => _enum(values, v, draft);
}

enum ItemCondition implements WireEnum {
  newItem('new'),
  good('good'),
  fair('fair');

  const ItemCondition(this.wire);
  @override
  final String wire;
  static ItemCondition parse(String? v) => _enum(values, v, good);
}

enum BookingStatus implements WireEnum {
  requested('requested'),
  approved('approved'),
  confirmed('confirmed'),
  active('active'),
  returned('returned'),
  disputed('disputed'),
  completed('completed'),
  rejected('rejected'),
  cancelled('cancelled'),
  expired('expired');

  const BookingStatus(this.wire);
  @override
  final String wire;
  static BookingStatus parse(String? v) => _enum(values, v, requested);

  bool get isOpen => const [requested, approved, confirmed, active, returned, disputed].contains(this);
}

enum PaymentKind implements WireEnum {
  charge('charge'),
  rentalRefund('rental_refund'),
  depositRefund('deposit_refund');

  const PaymentKind(this.wire);
  @override
  final String wire;
  static PaymentKind parse(String? v) => _enum(values, v, charge);
}

enum PaymentStatus implements WireEnum {
  pending('pending'),
  succeeded('succeeded'),
  failed('failed'),
  expired('expired');

  const PaymentStatus(this.wire);
  @override
  final String wire;
  static PaymentStatus parse(String? v) => _enum(values, v, pending);
}

enum ReportStatus implements WireEnum {
  open('open'),
  actionTaken('action_taken'),
  dismissed('dismissed');

  const ReportStatus(this.wire);
  @override
  final String wire;
  static ReportStatus parse(String? v) => _enum(values, v, open);
}

enum DisputeStatus implements WireEnum {
  open('open'),
  underReview('under_review'),
  resolved('resolved');

  const DisputeStatus(this.wire);
  @override
  final String wire;
  static DisputeStatus parse(String? v) => _enum(values, v, open);
}

enum DisputeDecision implements WireEnum {
  fullRefund('full_refund'),
  partialDeduction('partial_deduction'),
  fullDeduction('full_deduction');

  const DisputeDecision(this.wire);
  @override
  final String wire;
  static DisputeDecision? parse(String? v) =>
      (v == null || v.isEmpty) ? null : _enum(values, v, fullRefund);
}

// ---------------------------------------------------------------- paging

class Paginated<T> {
  Paginated({required this.count, required this.results, this.next, this.previous, this.extra = const {}});

  final int count;
  final String? next;
  final String? previous;
  final List<T> results;

  /// Other keys of the response, e.g. `search_mode`.
  final Json extra;

  bool get hasMore => next != null;

  factory Paginated.fromJson(Json json, T Function(Json) item) => Paginated(
        count: json['count'] as int,
        next: json['next'] as String?,
        previous: json['previous'] as String?,
        results: (json['results'] as List).map((e) => item(e as Json)).toList(),
        extra: {
          for (final e in json.entries)
            if (!const ['count', 'next', 'previous', 'results'].contains(e.key)) e.key: e.value,
        },
      );
}

// ---------------------------------------------------------------- users

class User {
  User({
    required this.id,
    required this.email,
    required this.fullName,
    required this.phone,
    required this.role,
    required this.status,
    this.photo,
    this.avgRating,
    this.reviewCount = 0,
    this.dateJoined,
    this.listingCount,
    this.bookingCount,
  });

  final String id;
  final String email;
  final String fullName;
  final String phone;
  final UserRole role;
  final UserStatus status;
  final String? photo;
  final double? avgRating;
  final int reviewCount;
  final DateTime? dateJoined;

  /// Admin lists only.
  final int? listingCount;
  final int? bookingCount;

  bool get isAdmin => role == UserRole.admin;

  factory User.fromJson(Json j) => User(
        id: j['id'].toString(),
        email: j['email'] as String? ?? '',
        fullName: j['full_name'] as String? ?? '',
        phone: j['phone'] as String? ?? '',
        role: UserRole.parse(j['role'] as String?),
        status: UserStatus.parse(j['status'] as String?),
        photo: j['photo'] as String?,
        avgRating: _decN(j['avg_rating']),
        reviewCount: j['review_count'] as int? ?? 0,
        dateJoined: _dateN(j['date_joined']),
        listingCount: j['listing_count'] as int?,
        bookingCount: j['booking_count'] as int?,
      );
}

/// Another user as others see them. [phone] only after a booking is confirmed.
class PublicUser {
  PublicUser({required this.id, required this.fullName, this.photo, this.avgRating, this.reviewCount = 0, this.phone});

  final String id;
  final String fullName;
  final String? photo;
  final double? avgRating;
  final int reviewCount;
  final String? phone;

  factory PublicUser.fromJson(Json j) => PublicUser(
        id: j['id'].toString(),
        fullName: j['full_name'] as String? ?? '',
        photo: j['photo'] as String?,
        avgRating: _decN(j['avg_rating']),
        reviewCount: j['review_count'] as int? ?? 0,
        phone: j['phone'] as String?,
      );
}

class AuthResult {
  AuthResult({required this.user, required this.access, required this.refresh});

  final User user;
  final String access;
  final String refresh;

  factory AuthResult.fromJson(Json j) => AuthResult(
        user: User.fromJson(j['user'] as Json),
        access: j['access'] as String,
        refresh: j['refresh'] as String,
      );
}

class Address {
  Address({
    required this.id,
    required this.label,
    required this.addressText,
    this.areaText = '',
    this.latitude,
    this.longitude,
    this.isDefault = false,
  });

  final String id;
  final String label;
  final String addressText;
  final String areaText;
  final double? latitude;
  final double? longitude;
  final bool isDefault;

  factory Address.fromJson(Json j) => Address(
        id: j['id'].toString(),
        label: j['label'] as String? ?? '',
        addressText: j['address_text'] as String? ?? '',
        areaText: j['area_text'] as String? ?? '',
        latitude: _decN(j['latitude']),
        longitude: _decN(j['longitude']),
        isDefault: j['is_default'] as bool? ?? false,
      );
}

// ---------------------------------------------------------------- catalogue

class Category {
  Category({
    required this.id,
    required this.name,
    this.description = '',
    this.isProhibited = false,
    this.isActive = true,
    this.sortOrder = 0,
    this.listingCount,
  });

  final int id;
  final String name;
  final String description;
  final bool isProhibited;
  final bool isActive;
  final int sortOrder;
  final int? listingCount;

  factory Category.fromJson(Json j) => Category(
        id: j['id'] as int,
        name: j['name'] as String,
        description: j['description'] as String? ?? '',
        isProhibited: j['is_prohibited'] as bool? ?? false,
        isActive: j['is_active'] as bool? ?? true,
        sortOrder: j['sort_order'] as int? ?? 0,
        listingCount: j['listing_count'] as int?,
      );
}

class ProhibitedRule {
  ProhibitedRule({required this.id, required this.keyword, required this.restricted, this.note = ''});

  final int id;
  final String keyword;

  /// false = prohibited (cannot be listed), true = restricted (checked by the admin).
  final bool restricted;
  final String note;

  factory ProhibitedRule.fromJson(Json j) => ProhibitedRule(
        id: j['id'] as int,
        keyword: j['keyword'] as String,
        restricted: j['rule_type'] == 'restricted',
        note: j['note'] as String? ?? '',
      );
}

class ProhibitedList {
  ProhibitedList({required this.rules, required this.categories});

  final List<ProhibitedRule> rules;
  final List<String> categories;

  factory ProhibitedList.fromJson(Json j) => ProhibitedList(
        rules: _list(j['rules'], ProhibitedRule.fromJson),
        categories: (j['prohibited_categories'] as List? ?? []).cast<String>(),
      );
}

class ListingImage {
  ListingImage({required this.id, required this.url});

  final String id;
  final String url;

  factory ListingImage.fromJson(Json j) => ListingImage(id: j['id'].toString(), url: j['image'] as String);
}

class DateBlock {
  DateBlock({required this.id, required this.startDate, required this.endDate});

  final String id;
  final DateTime startDate;
  final DateTime endDate;

  factory DateBlock.fromJson(Json j) => DateBlock(
        id: j['id'].toString(),
        startDate: _dayN(j['start_date'])!,
        endDate: _dayN(j['end_date'])!,
      );
}

/// A listing. List results fill the short fields; the detail view also
/// fills [description], [images] and the rest.
class Listing {
  Listing({
    required this.id,
    required this.title,
    required this.categoryId,
    required this.categoryName,
    required this.condition,
    required this.hourlyRate,
    required this.dailyRate,
    required this.deposit,
    required this.areaText,
    required this.status,
    this.latitude,
    this.longitude,
    this.cover,
    this.avgRating,
    this.reviewCount = 0,
    this.owner,
    this.isFavourite = false,
    this.distanceKm,
    this.matchScore,
    this.description = '',
    this.images = const [],
    this.blocks = const [],
    this.availableFrom,
    this.availableTo,
    this.pickupAddress,
    this.exactLatitude,
    this.exactLongitude,
    this.rejectReason = '',
    this.flaggedKeywords = '',
    this.isOwn = false,
    this.viewCount = 0,
    this.createdAt,
    this.ownerEmail,
  });

  final String id;
  final String title;
  final int categoryId;
  final String categoryName;
  final ItemCondition condition;
  final double hourlyRate;
  final double dailyRate;
  final double deposit;
  final String areaText;
  final ListingStatus status;

  /// Approximate (about 1 km), safe to show publicly.
  final double? latitude;
  final double? longitude;
  final String? cover;
  final double? avgRating;
  final int reviewCount;
  final PublicUser? owner;
  final bool isFavourite;
  final double? distanceKm;
  final double? matchScore;

  final String description;
  final List<ListingImage> images;
  final List<DateBlock> blocks;
  final DateTime? availableFrom;
  final DateTime? availableTo;

  /// Only for the owner and the renter of a confirmed booking.
  final String? pickupAddress;
  final double? exactLatitude;
  final double? exactLongitude;
  final String rejectReason;
  final String flaggedKeywords;
  final bool isOwn;
  final int viewCount;
  final DateTime? createdAt;
  final String? ownerEmail;

  Listing copyWith({bool? isFavourite}) => Listing(
        id: id, title: title, categoryId: categoryId, categoryName: categoryName, condition: condition,
        hourlyRate: hourlyRate, dailyRate: dailyRate, deposit: deposit, areaText: areaText, status: status,
        latitude: latitude,
        longitude: longitude, cover: cover, avgRating: avgRating, reviewCount: reviewCount, owner: owner,
        isFavourite: isFavourite ?? this.isFavourite, distanceKm: distanceKm, matchScore: matchScore,
        description: description, images: images, blocks: blocks, availableFrom: availableFrom,
        availableTo: availableTo, pickupAddress: pickupAddress, exactLatitude: exactLatitude,
        exactLongitude: exactLongitude, rejectReason: rejectReason,
        flaggedKeywords: flaggedKeywords, isOwn: isOwn, viewCount: viewCount, createdAt: createdAt,
        ownerEmail: ownerEmail,
      );

  factory Listing.fromJson(Json j) => Listing(
        id: j['id'].toString(),
        title: j['title'] as String? ?? '',
        categoryId: j['category'] as int? ?? 0,
        categoryName: j['category_name'] as String? ?? '',
        condition: ItemCondition.parse(j['condition'] as String?),
        hourlyRate: _dec(j['hourly_rate']),
        dailyRate: _dec(j['daily_rate']),
        deposit: _dec(j['deposit']),
        areaText: j['area_text'] as String? ?? '',
        status: ListingStatus.parse(j['status'] as String?),
        latitude: _decN(j['latitude']),
        longitude: _decN(j['longitude']),
        cover: j['cover'] as String?,
        avgRating: _decN(j['avg_rating']),
        reviewCount: j['review_count'] as int? ?? 0,
        owner: j['owner'] is Json ? PublicUser.fromJson(j['owner'] as Json) : null,
        isFavourite: j['is_favourite'] as bool? ?? false,
        distanceKm: _decN(j['distance_km']),
        matchScore: _decN(j['match_score']),
        description: j['description'] as String? ?? '',
        images: _list(j['images'], ListingImage.fromJson),
        blocks: _list(j['blocks'], DateBlock.fromJson),
        availableFrom: _dayN(j['available_from']),
        availableTo: _dayN(j['available_to']),
        pickupAddress: j['pickup_address'] as String?,
        exactLatitude: _decN(j['exact_latitude']),
        exactLongitude: _decN(j['exact_longitude']),
        rejectReason: j['reject_reason'] as String? ?? '',
        flaggedKeywords: j['flagged_keywords'] as String? ?? '',
        isOwn: j['is_own'] as bool? ?? false,
        viewCount: j['view_count'] as int? ?? 0,
        createdAt: _dateN(j['created_at']),
        ownerEmail: j['owner_email'] as String?,
      );
}

/// A time the item cannot be booked: from [start] up to (not including) [end].
class UnavailableRange {
  UnavailableRange(this.start, this.end, this.reason);

  final DateTime start;
  final DateTime end;
  final String reason;

  bool overlaps(DateTime from, DateTime to) => from.isBefore(end) && to.isAfter(start);

  /// True when the whole day [d] is taken.
  bool coversDay(DateTime d) {
    final day = DateTime(d.year, d.month, d.day);
    return !start.isAfter(day) && !end.isBefore(day.add(const Duration(days: 1)));
  }
}

class Availability {
  Availability({required this.availableFrom, this.availableTo, required this.unavailable});

  final DateTime availableFrom;
  final DateTime? availableTo;
  final List<UnavailableRange> unavailable;

  /// Can the item be booked from [from] until [to]?
  bool isFree(DateTime from, DateTime to) {
    final first = DateTime(from.year, from.month, from.day);
    final lastMoment = to.subtract(const Duration(microseconds: 1));
    final last = DateTime(lastMoment.year, lastMoment.month, lastMoment.day);
    if (first.isBefore(availableFrom)) return false;
    if (availableTo != null && last.isAfter(availableTo!)) return false;
    return !unavailable.any((r) => r.overlaps(from, to));
  }

  /// Can any part of day [d] still be booked? (false: grey it out in the calendar)
  bool dayHasRoom(DateTime d) {
    final day = DateTime(d.year, d.month, d.day);
    if (day.isBefore(availableFrom)) return false;
    if (availableTo != null && day.isAfter(availableTo!)) return false;
    return !unavailable.any((r) => r.coversDay(day));
  }

  /// Bookings and blocks that touch day [d], for "Taken 10:00–14:00".
  List<UnavailableRange> on(DateTime d) {
    final day = DateTime(d.year, d.month, d.day);
    return unavailable.where((r) => r.overlaps(day, day.add(const Duration(days: 1)))).toList();
  }

  factory Availability.fromJson(Json j) => Availability(
        availableFrom: _dayN(j['available_from'])!,
        availableTo: _dayN(j['available_to']),
        unavailable: [
          for (final r in (j['unavailable'] as List? ?? []))
            UnavailableRange(_dateN(r['start'])!, _dateN(r['end'])!, r['reason'] as String? ?? ''),
        ],
      );
}

class Policy {
  Policy({required this.cancellation, required this.damage, required this.deposit});

  final String cancellation;
  final String damage;
  final String deposit;

  factory Policy.fromJson(Json? j) => Policy(
        cancellation: j?['cancellation'] as String? ?? '',
        damage: j?['damage'] as String? ?? '',
        deposit: j?['deposit'] as String? ?? '',
      );
}

class Quote {
  Quote({
    required this.totalHours,
    required this.days,
    required this.hours,
    required this.hourlyRate,
    required this.dailyRate,
    required this.rentalFee,
    required this.serviceFeeRate,
    required this.serviceFee,
    required this.deposit,
    required this.total,
    required this.isAvailable,
    required this.isOwnListing,
    required this.policy,
  });

  /// Billed as [days] whole days plus [hours] hours (the cheaper mix).
  final int totalHours;
  final int days;
  final int hours;
  final double hourlyRate;
  final double dailyRate;
  final double rentalFee;
  final double serviceFeeRate;
  final double serviceFee;
  final double deposit;
  final double total;
  final bool isAvailable;
  final bool isOwnListing;
  final Policy policy;

  factory Quote.fromJson(Json j) => Quote(
        totalHours: j['total_hours'] as int? ?? 0,
        days: j['days'] as int? ?? 0,
        hours: j['hours'] as int? ?? 0,
        hourlyRate: _dec(j['hourly_rate']),
        dailyRate: _dec(j['daily_rate']),
        rentalFee: _dec(j['rental_fee']),
        serviceFeeRate: _dec(j['service_fee_rate']),
        serviceFee: _dec(j['service_fee']),
        deposit: _dec(j['deposit']),
        total: _dec(j['total_amount']),
        isAvailable: j['is_available'] as bool? ?? false,
        isOwnListing: j['is_own_listing'] as bool? ?? false,
        policy: Policy.fromJson(j['policy'] as Json?),
      );
}

class Recommendations {
  Recommendations(this.kind, this.results);

  /// "personal" or "popular" (new users).
  final String kind;
  final List<Listing> results;

  factory Recommendations.fromJson(Json j) =>
      Recommendations(j['kind'] as String? ?? 'popular', _list(j['results'], Listing.fromJson));
}

// ---------------------------------------------------------------- bookings

class ListingSummary {
  ListingSummary({required this.id, required this.title, this.areaText = '', this.cover});

  final String id;
  final String title;
  final String areaText;
  final String? cover;

  factory ListingSummary.fromJson(Json j) => ListingSummary(
        id: j['id'].toString(),
        title: j['title'] as String? ?? '',
        areaText: j['area_text'] as String? ?? '',
        cover: j['cover'] as String?,
      );
}

class ConditionReport {
  ConditionReport({
    required this.id,
    required this.isPickup,
    required this.notes,
    required this.photos,
    required this.createdByName,
    required this.byOwner,
    this.createdAt,
  });

  final String id;
  final bool isPickup;
  final String notes;
  final List<String> photos;
  final String createdByName;
  final bool byOwner;
  final DateTime? createdAt;

  factory ConditionReport.fromJson(Json j) => ConditionReport(
        id: j['id'].toString(),
        isPickup: j['stage'] == 'pickup',
        notes: j['notes'] as String? ?? '',
        photos: (j['photos'] as List? ?? []).cast<String>(),
        createdByName: j['created_by_name'] as String? ?? '',
        byOwner: j['by_owner'] as bool? ?? false,
        createdAt: _dateN(j['created_at']),
      );
}

class Payment {
  Payment({
    required this.id,
    required this.bookingId,
    required this.bookingReference,
    required this.listingTitle,
    required this.kind,
    required this.amount,
    required this.status,
    this.providerRef = '',
    this.receiptNo,
    this.createdAt,
  });

  final String id;
  final String bookingId;
  final String bookingReference;
  final String listingTitle;
  final PaymentKind kind;
  final double amount;
  final PaymentStatus status;
  final String providerRef;
  final String? receiptNo;
  final DateTime? createdAt;

  bool get isRefund => kind != PaymentKind.charge;

  factory Payment.fromJson(Json j) => Payment(
        id: j['id'].toString(),
        bookingId: j['booking'].toString(),
        bookingReference: j['booking_reference'] as String? ?? '',
        listingTitle: j['listing_title'] as String? ?? '',
        kind: PaymentKind.parse(j['kind'] as String?),
        amount: _dec(j['amount']),
        status: PaymentStatus.parse(j['status'] as String?),
        providerRef: j['provider_ref'] as String? ?? '',
        receiptNo: j['receipt_no'] as String?,
        createdAt: _dateN(j['created_at']),
      );
}

class Dispute {
  Dispute({
    required this.id,
    required this.bookingId,
    required this.raisedByName,
    required this.description,
    required this.evidence,
    required this.status,
    this.decision,
    this.deductionAmount,
    this.deposit = 0,
    this.adminNote = '',
    this.createdAt,
    this.booking,
  });

  final String id;
  final String bookingId;
  final String raisedByName;
  final String description;
  final List<String> evidence;
  final DisputeStatus status;
  final DisputeDecision? decision;
  final double? deductionAmount;
  final double deposit;
  final String adminNote;
  final DateTime? createdAt;

  /// Admin list only.
  final Booking? booking;

  factory Dispute.fromJson(Json j) => Dispute(
        id: j['id'].toString(),
        bookingId: (j['booking'] is Json ? (j['booking'] as Json)['id'] : j['booking']).toString(),
        raisedByName: j['raised_by_name'] as String? ?? '',
        description: j['description'] as String? ?? '',
        evidence: (j['evidence'] as List? ?? []).cast<String>(),
        status: DisputeStatus.parse(j['status'] as String?),
        decision: DisputeDecision.parse(j['decision'] as String?),
        deductionAmount: _decN(j['deduction_amount']),
        deposit: _dec(j['deposit']),
        adminNote: j['admin_note'] as String? ?? '',
        createdAt: _dateN(j['created_at']),
        booking: j['booking'] is Json ? Booking.fromJson(j['booking'] as Json) : null,
      );
}

class Review {
  Review({
    required this.id,
    required this.reviewer,
    required this.revieweeId,
    required this.revieweeName,
    required this.rating,
    this.comment = '',
    this.createdAt,
  });

  final String id;
  final PublicUser reviewer;
  final String revieweeId;
  final String revieweeName;
  final int rating;
  final String comment;
  final DateTime? createdAt;

  factory Review.fromJson(Json j) => Review(
        id: j['id'].toString(),
        reviewer: PublicUser.fromJson(j['reviewer'] as Json),
        revieweeId: j['reviewee'].toString(),
        revieweeName: j['reviewee_name'] as String? ?? '',
        rating: j['rating'] as int? ?? 0,
        comment: j['comment'] as String? ?? '',
        createdAt: _dateN(j['created_at']),
      );
}

/// Buttons the server allows on a booking for the current user.
enum BookingAction { approve, reject, cancel, pay, handOver, confirmPickup, confirmReturn, dispute, review }

BookingAction? _action(String s) => switch (s) {
      'approve' => BookingAction.approve,
      'reject' => BookingAction.reject,
      'cancel' => BookingAction.cancel,
      'pay' => BookingAction.pay,
      'hand_over' => BookingAction.handOver,
      'confirm_pickup' => BookingAction.confirmPickup,
      'confirm_return' => BookingAction.confirmReturn,
      'dispute' => BookingAction.dispute,
      'review' => BookingAction.review,
      _ => null,
    };

class Booking {
  Booking({
    required this.id,
    required this.reference,
    required this.listing,
    required this.renter,
    required this.owner,
    required this.myRole,
    required this.startTime,
    required this.endTime,
    required this.days,
    required this.hours,
    required this.hourlyRate,
    required this.dailyRate,
    required this.rentalFee,
    required this.serviceFee,
    required this.deposit,
    required this.total,
    required this.status,
    this.paymentDueAt,
    this.pickedUpAt,
    this.returnedAt,
    this.completedAt,
    this.isLate = false,
    this.createdAt,
    this.renterMessage = '',
    this.note = '',
    this.pickupAddress,
    this.pickupLatitude,
    this.pickupLongitude,
    this.conditionReports = const [],
    this.payments = const [],
    this.dispute,
    this.reviews = const [],
    this.actions = const [],
    this.disputeDeadline,
    this.checkoutSession,
    this.handedOverAt,
    this.policy,
  });

  final String id;
  final String reference;
  final ListingSummary listing;
  final PublicUser renter;
  final PublicUser owner;

  /// "renter", "owner" or "admin".
  final String? myRole;
  /// Pickup time and return time (local).
  final DateTime startTime;
  final DateTime endTime;

  /// Billed as [days] whole days plus [hours] hours.
  final int days;
  final int hours;
  final double hourlyRate;
  final double dailyRate;
  final double rentalFee;
  final double serviceFee;
  final double deposit;
  final double total;
  final BookingStatus status;
  final DateTime? paymentDueAt;
  final DateTime? pickedUpAt;
  final DateTime? returnedAt;
  final DateTime? completedAt;
  final bool isLate;
  final DateTime? createdAt;

  // detail only
  final String renterMessage;
  final String note;
  final String? pickupAddress;
  final double? pickupLatitude;
  final double? pickupLongitude;
  final List<ConditionReport> conditionReports;
  final List<Payment> payments;
  final Dispute? dispute;
  final List<Review> reviews;
  final List<BookingAction> actions;
  final DateTime? disputeDeadline;
  final String? checkoutSession;
  final DateTime? handedOverAt;
  final Policy? policy;

  bool get iAmOwner => myRole == 'owner';
  PublicUser get otherParty => iAmOwner ? renter : owner;
  bool can(BookingAction a) => actions.contains(a);

  factory Booking.fromJson(Json j) {
    final pickup = j['pickup_address'];
    return Booking(
      id: j['id'].toString(),
      reference: j['reference'] as String? ?? '',
      listing: ListingSummary.fromJson(j['listing'] as Json),
      renter: PublicUser.fromJson(j['renter'] as Json),
      owner: PublicUser.fromJson(j['owner'] as Json),
      myRole: j['my_role'] as String?,
      startTime: _dateN(j['start_time'])!,
      endTime: _dateN(j['end_time'])!,
      days: j['days'] as int? ?? 0,
      hours: j['hours'] as int? ?? 0,
      hourlyRate: _dec(j['hourly_rate']),
      dailyRate: _dec(j['daily_rate']),
      rentalFee: _dec(j['rental_fee']),
      serviceFee: _dec(j['service_fee']),
      deposit: _dec(j['deposit']),
      total: _dec(j['total_amount']),
      status: BookingStatus.parse(j['status'] as String?),
      paymentDueAt: _dateN(j['payment_due_at']),
      pickedUpAt: _dateN(j['picked_up_at']),
      returnedAt: _dateN(j['returned_at']),
      completedAt: _dateN(j['completed_at']),
      isLate: j['is_late'] as bool? ?? false,
      createdAt: _dateN(j['created_at']),
      renterMessage: j['renter_message'] as String? ?? '',
      note: j['note'] as String? ?? '',
      pickupAddress: pickup is Json ? pickup['address'] as String? : null,
      pickupLatitude: pickup is Json ? _decN(pickup['latitude']) : null,
      pickupLongitude: pickup is Json ? _decN(pickup['longitude']) : null,
      conditionReports: _list(j['condition_reports'], ConditionReport.fromJson),
      payments: _list(j['payments'], Payment.fromJson),
      dispute: j['dispute'] is Json ? Dispute.fromJson(j['dispute'] as Json) : null,
      reviews: _list(j['reviews'], Review.fromJson),
      actions: [for (final a in (j['actions'] as List? ?? [])) ?_action(a as String)],
      disputeDeadline: _dateN(j['dispute_deadline']),
      checkoutSession: j['checkout_session'] as String?,
      handedOverAt: _dateN(j['handed_over_at']),
      policy: j['policy'] is Json ? Policy.fromJson(j['policy'] as Json) : null,
    );
  }
}

class CancelPreview {
  CancelPreview({required this.allowed, required this.paid, required this.totalRefund, required this.policy});

  final bool allowed;
  final bool paid;
  final double totalRefund;
  final String policy;

  factory CancelPreview.fromJson(Json j) => CancelPreview(
        allowed: j['allowed'] as bool? ?? false,
        paid: j['paid'] as bool? ?? false,
        totalRefund: _dec(j['total_refund']),
        policy: j['policy'] as String? ?? '',
      );
}

class CheckoutSession {
  CheckoutSession({required this.sessionId, required this.amount, required this.description, required this.testCards});

  final String sessionId;
  final double amount;
  final String description;
  final Map<String, String> testCards;

  factory CheckoutSession.fromJson(Json j) => CheckoutSession(
        sessionId: j['session_id'] as String,
        amount: _dec(j['amount']),
        description: j['description'] as String? ?? '',
        testCards: (j['test_cards'] as Map? ?? {}).map((k, v) => MapEntry(k.toString(), v.toString())),
      );
}

class EarningsEntry {
  EarningsEntry({required this.id, required this.bookingReference, required this.listingTitle, required this.amount, this.note = '', this.createdAt});

  final String id;
  final String bookingReference;
  final String listingTitle;
  final double amount;
  final String note;
  final DateTime? createdAt;

  factory EarningsEntry.fromJson(Json j) => EarningsEntry(
        id: j['id'].toString(),
        bookingReference: j['booking_reference'] as String? ?? '',
        listingTitle: j['listing_title'] as String? ?? '',
        amount: _dec(j['amount']),
        note: j['note'] as String? ?? '',
        createdAt: _dateN(j['created_at']),
      );
}

class Earnings {
  Earnings({required this.total, required this.upcoming, required this.entries});

  final double total;
  final double upcoming;
  final List<EarningsEntry> entries;

  factory Earnings.fromJson(Json j) => Earnings(
        total: _dec(j['total']),
        upcoming: _dec(j['upcoming']),
        entries: _list(j['entries'], EarningsEntry.fromJson),
      );
}

class AppNotification {
  AppNotification({
    required this.id,
    required this.type,
    required this.title,
    required this.message,
    required this.isRead,
    this.bookingId,
    this.createdAt,
  });

  final String id;
  final String type;
  final String title;
  final String message;
  final bool isRead;
  final String? bookingId;
  final DateTime? createdAt;

  factory AppNotification.fromJson(Json j) => AppNotification(
        id: j['id'].toString(),
        type: j['type'] as String? ?? '',
        title: j['title'] as String? ?? '',
        message: j['message'] as String? ?? '',
        isRead: j['is_read'] as bool? ?? false,
        bookingId: j['booking']?.toString(),
        createdAt: _dateN(j['created_at']),
      );
}

// ---------------------------------------------------------------- admin

class AdminReport {
  AdminReport({
    required this.id,
    required this.reporter,
    required this.isListing,
    required this.targetId,
    required this.targetName,
    required this.targetStatus,
    required this.reason,
    required this.status,
    this.adminNote = '',
    this.createdAt,
  });

  final String id;
  final PublicUser reporter;
  final bool isListing;
  final String targetId;
  final String targetName;
  final String? targetStatus;
  final String reason;
  final ReportStatus status;
  final String adminNote;
  final DateTime? createdAt;

  factory AdminReport.fromJson(Json j) => AdminReport(
        id: j['id'].toString(),
        reporter: PublicUser.fromJson(j['reporter'] as Json),
        isListing: j['target_type'] == 'listing',
        targetId: j['target_id'].toString(),
        targetName: j['target_name'] as String? ?? '',
        targetStatus: j['target_status'] as String?,
        reason: j['reason'] as String? ?? '',
        status: ReportStatus.parse(j['status'] as String?),
        adminNote: j['admin_note'] as String? ?? '',
        createdAt: _dateN(j['created_at']),
      );
}

class SystemSetting {
  SystemSetting({required this.key, required this.value, required this.description});

  final String key;
  final String value;
  final String description;

  factory SystemSetting.fromJson(Json j) => SystemSetting(
        key: j['key'] as String,
        value: j['value'] as String,
        description: j['description'] as String? ?? '',
      );
}

class AuditEntry {
  AuditEntry({required this.adminName, required this.action, required this.targetType, required this.targetId, required this.details, this.createdAt});

  final String adminName;
  final String action;
  final String targetType;
  final String targetId;
  final Json details;
  final DateTime? createdAt;

  factory AuditEntry.fromJson(Json j) => AuditEntry(
        adminName: j['admin_name'] as String? ?? '—',
        action: j['action'] as String? ?? '',
        targetType: j['target_type'] as String? ?? '',
        targetId: j['target_id'] as String? ?? '',
        details: (j['details'] as Map?)?.cast<String, dynamic>() ?? {},
        createdAt: _dateN(j['created_at']),
      );
}

/// Platform statistics for the admin dashboard.
class AdminStats {
  AdminStats(this.raw);

  final Json raw;

  Map<String, int> _counts(String key) =>
      ((raw[key] as Map?) ?? {}).map((k, v) => MapEntry(k.toString(), (v as num).toInt()));

  Map<String, int> get users => _counts('users');
  Map<String, int> get listings => _counts('listings');
  Map<String, int> get bookings => _counts('bookings');
  int get openReports => raw['open_reports'] as int? ?? 0;
  int get openDisputes => raw['open_disputes'] as int? ?? 0;
  int get newUsers7d => raw['new_users_7d'] as int? ?? 0;
  int get newBookings7d => raw['new_bookings_7d'] as int? ?? 0;
  double get paymentsTotal => _dec(raw['payments_total']);
  double get refundsTotal => _dec(raw['refunds_total']);
  double get serviceFeesTotal => _dec(raw['service_fees_total']);
  double get ownerEarningsTotal => _dec(raw['owner_earnings_total']);
  List<(String, int)> get topCategories => [
        for (final c in (raw['top_categories'] as List? ?? []))
          ((c['category__name'] as String?) ?? '', (c['n'] as num).toInt()),
      ];
}
