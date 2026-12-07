import 'models.dart';

/// Filters for product lists (public browse, renter's own, admin).
class ProductQuery {
  const ProductQuery({
    this.search,
    this.categoryId,
    this.city,
    this.renterId,
    this.plan,
    this.minPrice,
    this.maxPrice,
    this.ordering,
    this.status,
    this.isAvailable,
    this.page = 1,
    this.pageSize = 20,
  });

  final String? search;
  final int? categoryId;
  final String? city;
  final int? renterId;

  /// Only products offering this plan; also the plan [minPrice]/[maxPrice] apply to.
  final RentalPlan? plan;
  final double? minPrice;
  final double? maxPrice;

  /// e.g. `price_1_day`, `-price_1_day`, `-avg_rating`, `-created_at`.
  final String? ordering;

  /// Renter / admin lists only.
  final ProductStatus? status;
  final bool? isAvailable;
  final int page;
  final int pageSize;

  Map<String, dynamic> toQuery() => {
        'search': (search?.trim().isEmpty ?? true) ? null : search!.trim(),
        'category': categoryId,
        'city': city,
        'renter': renterId,
        'plan': plan,
        'min_price': minPrice,
        'max_price': maxPrice,
        'ordering': ordering,
        'status': status,
        'is_available': isAvailable,
        'page': page,
        'page_size': pageSize,
      };

  ProductQuery copyWith({int? page}) => ProductQuery(
        search: search,
        categoryId: categoryId,
        city: city,
        renterId: renterId,
        plan: plan,
        minPrice: minPrice,
        maxPrice: maxPrice,
        ordering: ordering,
        status: status,
        isAvailable: isAvailable,
        page: page ?? this.page,
        pageSize: pageSize,
      );
}

/// Product create / update form for renters (and admin edits).
///
/// For updates only the non-null fields are sent. In [prices], a plan
/// with a value sets its price, a plan mapped to `null` removes it
/// (no longer offered), and a plan not in the map is left unchanged.
class ProductInput {
  ProductInput({
    this.title,
    this.description,
    this.categoryId,
    this.city,
    this.address,
    this.latitude,
    this.longitude,
    this.stock,
    this.prices = const {},
    this.securityDeposit,
    this.isAvailable,
  });

  final String? title;
  final String? description;
  final int? categoryId;
  final String? city;
  final String? address;
  final double? latitude;
  final double? longitude;
  final int? stock;
  final Map<RentalPlan, double?> prices;
  final double? securityDeposit;
  final bool? isAvailable;

  /// Fields map; values are JSON-friendly. Missing = unchanged.
  Map<String, dynamic> toFields() {
    final m = <String, dynamic>{
      if (title != null) 'title': title,
      if (description != null) 'description': description,
      if (categoryId != null) 'category': categoryId,
      if (city != null) 'city': city,
      if (address != null) 'address': address,
      if (latitude != null) 'latitude': latitude!.toStringAsFixed(6),
      if (longitude != null) 'longitude': longitude!.toStringAsFixed(6),
      if (stock != null) 'stock': stock,
      if (securityDeposit != null) 'security_deposit': securityDeposit!.toStringAsFixed(2),
      if (isAvailable != null) 'is_available': isAvailable,
    };
    prices.forEach((plan, price) {
      m[plan.priceField] = price?.toStringAsFixed(2);
    });
    return m;
  }
}

/// What a customer sends to place an order.
class OrderInput {
  OrderInput({
    required this.productId,
    required this.plan,
    required this.startTime,
    this.planQuantity = 1,
    this.units = 1,
    this.paymentMethod = PaymentMethod.cash,
    this.deliveryAddress,
    this.contactPhone,
    this.customerNote,
  });

  final int productId;
  final RentalPlan plan;

  /// e.g. plan = day1, planQuantity = 3 -> 3 days.
  final int planQuantity;

  /// Number of items.
  final int units;
  final DateTime startTime;
  final PaymentMethod paymentMethod;
  final String? deliveryAddress;
  final String? contactPhone;
  final String? customerNote;

  Map<String, dynamic> toJson() => {
        'product': productId,
        'plan': plan.wire,
        'plan_quantity': planQuantity,
        'units': units,
        'start_time': startTime.toUtc().toIso8601String(),
        'payment_method': paymentMethod.wire,
        if (deliveryAddress != null) 'delivery_address': deliveryAddress,
        if (contactPhone != null) 'contact_phone': contactPhone,
        if (customerNote != null) 'customer_note': customerNote,
      };
}
