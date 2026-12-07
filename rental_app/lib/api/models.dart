// Data classes for every response of the Rental API.
// Money comes from Django as strings ("120.00"); it is parsed to double here.

// ---------------------------------------------------------------- helpers

double? _decN(dynamic v) {
  if (v == null || v == '') return null;
  if (v is num) return v.toDouble();
  return double.tryParse(v.toString());
}

double _dec(dynamic v) => _decN(v) ?? 0;

DateTime? _dateN(dynamic v) =>
    v == null ? null : DateTime.parse(v as String).toLocal();

DateTime _date(dynamic v) => DateTime.parse(v as String).toLocal();

T _enum<T extends Enum>(List<T> values, String? wire, T fallback) =>
    values.firstWhere((e) => (e as dynamic).wire == wire, orElse: () => fallback);

// ---------------------------------------------------------------- enums

enum UserRole {
  admin('admin'),
  renter('renter'),
  customer('customer');

  const UserRole(this.wire);
  final String wire;
  static UserRole parse(String? v) => _enum(values, v, customer);
}

/// The four rental periods a renter can price.
enum RentalPlan {
  hour1('hour_1', 1, '1 hour'),
  hours5('hours_5', 5, '5 hours'),
  hours12('hours_12', 12, '12 hours'),
  day1('day_1', 24, '1 day');

  const RentalPlan(this.wire, this.hours, this.label);
  final String wire;
  final int hours;
  final String label;
  static RentalPlan parse(String? v) => _enum(values, v, day1);

  /// Name of the matching price field on Product, e.g. `price_1_day`.
  String get priceField => switch (this) {
        hour1 => 'price_1_hour',
        hours5 => 'price_5_hours',
        hours12 => 'price_12_hours',
        day1 => 'price_1_day',
      };
}

enum ProductStatus {
  pending('pending'),
  approved('approved'),
  rejected('rejected');

  const ProductStatus(this.wire);
  final String wire;
  static ProductStatus parse(String? v) => _enum(values, v, pending);
}

enum OrderStatus {
  pending('pending'),
  accepted('accepted'),
  rejected('rejected'),
  active('active'),
  completed('completed'),
  cancelled('cancelled');

  const OrderStatus(this.wire);
  final String wire;
  static OrderStatus parse(String? v) => _enum(values, v, pending);

  bool get isClosed =>
      this == rejected || this == cancelled || this == completed;
}

enum PaymentStatus {
  unpaid('unpaid'),
  paid('paid'),
  refunded('refunded');

  const PaymentStatus(this.wire);
  final String wire;
  static PaymentStatus parse(String? v) => _enum(values, v, unpaid);
}

enum PaymentMethod {
  cash('cash'),
  card('card'),
  online('online');

  const PaymentMethod(this.wire);
  final String wire;
  static PaymentMethod parse(String? v) => _enum(values, v, cash);
}

// ---------------------------------------------------------------- paging

class Paginated<T> {
  Paginated({
    required this.count,
    required this.results,
    this.next,
    this.previous,
  });

  final int count;
  final String? next;
  final String? previous;
  final List<T> results;

  bool get hasMore => next != null;

  factory Paginated.fromJson(
    Map<String, dynamic> json,
    T Function(Map<String, dynamic>) item,
  ) =>
      Paginated(
        count: json['count'] as int,
        next: json['next'] as String?,
        previous: json['previous'] as String?,
        results: (json['results'] as List)
            .map((e) => item(e as Map<String, dynamic>))
            .toList(),
      );
}

// ---------------------------------------------------------------- users

class User {
  User({
    required this.id,
    required this.email,
    required this.fullName,
    required this.role,
    this.phone = '',
    this.avatar,
    this.address = '',
    this.city = '',
    this.isApproved = true,
    this.isActive = true,
    this.dateJoined,
    this.lastLogin,
    this.productCount,
    this.orderCount,
    this.hasIdCard = false,
  });

  final int id;
  final String email;
  final String fullName;
  final UserRole role;
  final String phone;
  final String? avatar;
  final String address;
  final String city;

  /// Renters can list products only once an admin approves them.
  final bool isApproved;
  final bool isActive;
  final DateTime? dateJoined;
  final DateTime? lastLogin;

  /// Only filled in admin user lists.
  final int? productCount;
  final int? orderCount;

  /// Both sides of a government-issued ID card were uploaded at sign-up.
  final bool hasIdCard;

  bool get isAdmin => role == UserRole.admin;
  bool get isRenter => role == UserRole.renter;
  bool get isCustomer => role == UserRole.customer;

  factory User.fromJson(Map<String, dynamic> j) => User(
        id: j['id'] as int,
        email: j['email'] as String,
        fullName: j['full_name'] as String? ?? '',
        role: UserRole.parse(j['role'] as String?),
        phone: j['phone'] as String? ?? '',
        avatar: j['avatar'] as String?,
        address: j['address'] as String? ?? '',
        city: j['city'] as String? ?? '',
        isApproved: j['is_approved'] as bool? ?? true,
        isActive: j['is_active'] as bool? ?? true,
        dateJoined: _dateN(j['date_joined']),
        lastLogin: _dateN(j['last_login']),
        productCount: j['product_count'] as int?,
        orderCount: j['order_count'] as int?,
        hasIdCard: j['has_id_card'] as bool? ?? false,
      );
}

/// Side of an ID card photo.
enum IdCardSide {
  front,
  back;

  String get wire => name;
}

/// What one user can see about another (renter on a product, customer on an order).
class PublicUser {
  PublicUser({
    required this.id,
    required this.fullName,
    this.phone = '',
    this.avatar,
    this.city = '',
  });

  final int id;
  final String fullName;
  final String phone;
  final String? avatar;
  final String city;

  factory PublicUser.fromJson(Map<String, dynamic> j) => PublicUser(
        id: j['id'] as int,
        fullName: j['full_name'] as String? ?? '',
        phone: j['phone'] as String? ?? '',
        avatar: j['avatar'] as String?,
        city: j['city'] as String? ?? '',
      );
}

/// Returned by login and register.
class AuthResult {
  AuthResult({required this.user, required this.access, required this.refresh});

  final User user;
  final String access;
  final String refresh;

  factory AuthResult.fromJson(Map<String, dynamic> j) => AuthResult(
        user: User.fromJson(j['user'] as Map<String, dynamic>),
        access: j['access'] as String,
        refresh: j['refresh'] as String,
      );
}

// ---------------------------------------------------------------- catalogue

class Category {
  Category({
    required this.id,
    required this.name,
    required this.slug,
    this.description = '',
    this.icon,
    this.isActive = true,
    this.sortOrder = 0,
    this.productCount = 0,
  });

  final int id;
  final String name;
  final String slug;
  final String description;
  final String? icon;
  final bool isActive;
  final int sortOrder;
  final int productCount;

  factory Category.fromJson(Map<String, dynamic> j) => Category(
        id: j['id'] as int,
        name: j['name'] as String,
        slug: j['slug'] as String? ?? '',
        description: j['description'] as String? ?? '',
        icon: j['icon'] as String?,
        isActive: j['is_active'] as bool? ?? true,
        sortOrder: j['sort_order'] as int? ?? 0,
        productCount: j['product_count'] as int? ?? 0,
      );
}

class ProductImage {
  ProductImage({required this.id, required this.image, this.isPrimary = false});

  final int id;
  final String image;
  final bool isPrimary;

  factory ProductImage.fromJson(Map<String, dynamic> j) => ProductImage(
        id: j['id'] as int,
        image: j['image'] as String,
        isPrimary: j['is_primary'] as bool? ?? false,
      );
}

class Product {
  Product({
    required this.id,
    required this.title,
    required this.categoryId,
    required this.categoryName,
    required this.prices,
    required this.status,
    this.description = '',
    this.city = '',
    this.address = '',
    this.latitude,
    this.longitude,
    this.stock = 1,
    this.minPrice,
    this.securityDeposit = 0,
    this.rejectionReason = '',
    this.isAvailable = true,
    this.images = const [],
    this.renter,
    this.avgRating,
    this.reviewCount = 0,
    this.isFavorite = false,
    this.createdAt,
    this.updatedAt,
  });

  final int id;
  final String title;
  final String description;
  final int categoryId;
  final String categoryName;
  final String city;
  final String address;
  final double? latitude;
  final double? longitude;
  final int stock;

  /// Price per plan. A plan the renter does not offer is missing from the map.
  final Map<RentalPlan, double> prices;
  final double? minPrice;
  final double securityDeposit;
  final ProductStatus status;
  final String rejectionReason;
  final bool isAvailable;
  final List<ProductImage> images;
  final PublicUser? renter;
  final double? avgRating;
  final int reviewCount;
  final bool isFavorite;
  final DateTime? createdAt;
  final DateTime? updatedAt;

  List<RentalPlan> get offeredPlans =>
      RentalPlan.values.where(prices.containsKey).toList();

  double? priceFor(RentalPlan plan) => prices[plan];

  String? get coverImage {
    if (images.isEmpty) return null;
    return images
        .firstWhere((i) => i.isPrimary, orElse: () => images.first)
        .image;
  }

  factory Product.fromJson(Map<String, dynamic> j) {
    final prices = <RentalPlan, double>{};
    for (final plan in RentalPlan.values) {
      final p = _decN(j[plan.priceField]);
      if (p != null) prices[plan] = p;
    }
    return Product(
      id: j['id'] as int,
      title: j['title'] as String,
      description: j['description'] as String? ?? '',
      categoryId: j['category'] as int,
      categoryName: j['category_name'] as String? ?? '',
      city: j['city'] as String? ?? '',
      address: j['address'] as String? ?? '',
      latitude: _decN(j['latitude']),
      longitude: _decN(j['longitude']),
      stock: j['stock'] as int? ?? 1,
      prices: prices,
      minPrice: _decN(j['min_price']),
      securityDeposit: _dec(j['security_deposit']),
      status: ProductStatus.parse(j['status'] as String?),
      rejectionReason: j['rejection_reason'] as String? ?? '',
      isAvailable: j['is_available'] as bool? ?? true,
      images: (j['images'] as List? ?? [])
          .map((e) => ProductImage.fromJson(e as Map<String, dynamic>))
          .toList(),
      renter: j['renter'] == null
          ? null
          : PublicUser.fromJson(j['renter'] as Map<String, dynamic>),
      avgRating: _decN(j['avg_rating']),
      reviewCount: j['review_count'] as int? ?? 0,
      isFavorite: j['is_favorite'] as bool? ?? false,
      createdAt: _dateN(j['created_at']),
      updatedAt: _dateN(j['updated_at']),
    );
  }
}

/// Price + availability for a planned rental (from `products/{id}/quote/`).
class Quote {
  Quote({
    required this.plan,
    required this.planHours,
    required this.planQuantity,
    required this.units,
    required this.unitPrice,
    required this.subtotal,
    required this.securityDeposit,
    required this.totalAmount,
    required this.startTime,
    required this.endTime,
    required this.availableUnits,
    required this.isAvailable,
  });

  final RentalPlan plan;
  final int planHours;
  final int planQuantity;
  final int units;
  final double unitPrice;
  final double subtotal;
  final double securityDeposit;
  final double totalAmount;
  final DateTime startTime;
  final DateTime endTime;
  final int availableUnits;
  final bool isAvailable;

  factory Quote.fromJson(Map<String, dynamic> j) => Quote(
        plan: RentalPlan.parse(j['plan'] as String?),
        planHours: j['plan_hours'] as int,
        planQuantity: j['plan_quantity'] as int,
        units: j['units'] as int,
        unitPrice: _dec(j['unit_price']),
        subtotal: _dec(j['subtotal']),
        securityDeposit: _dec(j['security_deposit']),
        totalAmount: _dec(j['total_amount']),
        startTime: _date(j['start_time']),
        endTime: _date(j['end_time']),
        availableUnits: j['available_units'] as int,
        isAvailable: j['is_available'] as bool,
      );
}

class Favorite {
  Favorite({required this.id, required this.productId, this.product, this.createdAt});

  final int id;
  final int productId;
  final Product? product;
  final DateTime? createdAt;

  factory Favorite.fromJson(Map<String, dynamic> j) => Favorite(
        id: j['id'] as int,
        productId: j['product'] as int,
        product: j['product_detail'] == null
            ? null
            : Product.fromJson(j['product_detail'] as Map<String, dynamic>),
        createdAt: _dateN(j['created_at']),
      );
}

// ---------------------------------------------------------------- orders

class OrderProduct {
  OrderProduct({required this.id, required this.title, this.city = '', this.image});

  final int id;
  final String title;
  final String city;
  final String? image;

  factory OrderProduct.fromJson(Map<String, dynamic> j) => OrderProduct(
        id: j['id'] as int,
        title: j['title'] as String,
        city: j['city'] as String? ?? '',
        image: j['image'] as String?,
      );
}

class Review {
  Review({
    required this.id,
    required this.orderId,
    required this.productId,
    this.productTitle = '',
    required this.rating,
    this.comment = '',
    this.customer,
    this.createdAt,
  });

  final int id;
  final int orderId;
  final int productId;
  final String productTitle;
  final int rating;
  final String comment;
  final PublicUser? customer;
  final DateTime? createdAt;

  factory Review.fromJson(Map<String, dynamic> j) => Review(
        id: j['id'] as int,
        orderId: j['order'] as int,
        productId: j['product'] as int,
        productTitle: j['product_title'] as String? ?? '',
        rating: j['rating'] as int,
        comment: j['comment'] as String? ?? '',
        customer: j['customer'] == null
            ? null
            : PublicUser.fromJson(j['customer'] as Map<String, dynamic>),
        createdAt: _dateN(j['created_at']),
      );
}

class Order {
  Order({
    required this.id,
    required this.orderNumber,
    required this.product,
    required this.customer,
    required this.renter,
    required this.plan,
    required this.planQuantity,
    required this.units,
    required this.startTime,
    required this.endTime,
    required this.unitPrice,
    required this.subtotal,
    required this.securityDeposit,
    required this.totalAmount,
    required this.status,
    required this.statusDisplay,
    required this.paymentMethod,
    required this.paymentStatus,
    this.deliveryAddress = '',
    this.contactPhone = '',
    this.customerNote = '',
    this.renterNote = '',
    this.cancelReason = '',
    this.review,
    this.canCancel = false,
    this.canReview = false,
    this.createdAt,
    this.acceptedAt,
    this.startedAt,
    this.completedAt,
    this.cancelledAt,
  });

  final int id;
  final String orderNumber;
  final OrderProduct product;
  final PublicUser customer;
  final PublicUser renter;
  final RentalPlan plan;
  final int planQuantity;
  final int units;
  final DateTime startTime;
  final DateTime endTime;
  final double unitPrice;
  final double subtotal;
  final double securityDeposit;
  final double totalAmount;
  final OrderStatus status;
  final String statusDisplay;
  final PaymentMethod paymentMethod;
  final PaymentStatus paymentStatus;
  final String deliveryAddress;
  final String contactPhone;
  final String customerNote;
  final String renterNote;
  final String cancelReason;
  final Review? review;
  final bool canCancel;
  final bool canReview;
  final DateTime? createdAt;
  final DateTime? acceptedAt;
  final DateTime? startedAt;
  final DateTime? completedAt;
  final DateTime? cancelledAt;

  Duration get duration => endTime.difference(startTime);

  factory Order.fromJson(Map<String, dynamic> j) => Order(
        id: j['id'] as int,
        orderNumber: j['order_number'] as String,
        product: OrderProduct.fromJson(j['product'] as Map<String, dynamic>),
        customer: PublicUser.fromJson(j['customer'] as Map<String, dynamic>),
        renter: PublicUser.fromJson(j['renter'] as Map<String, dynamic>),
        plan: RentalPlan.parse(j['plan'] as String?),
        planQuantity: j['plan_quantity'] as int,
        units: j['units'] as int,
        startTime: _date(j['start_time']),
        endTime: _date(j['end_time']),
        unitPrice: _dec(j['unit_price']),
        subtotal: _dec(j['subtotal']),
        securityDeposit: _dec(j['security_deposit']),
        totalAmount: _dec(j['total_amount']),
        status: OrderStatus.parse(j['status'] as String?),
        statusDisplay: j['status_display'] as String? ?? '',
        paymentMethod: PaymentMethod.parse(j['payment_method'] as String?),
        paymentStatus: PaymentStatus.parse(j['payment_status'] as String?),
        deliveryAddress: j['delivery_address'] as String? ?? '',
        contactPhone: j['contact_phone'] as String? ?? '',
        customerNote: j['customer_note'] as String? ?? '',
        renterNote: j['renter_note'] as String? ?? '',
        cancelReason: j['cancel_reason'] as String? ?? '',
        review: j['review'] == null
            ? null
            : Review.fromJson(j['review'] as Map<String, dynamic>),
        canCancel: j['can_cancel'] as bool? ?? false,
        canReview: j['can_review'] as bool? ?? false,
        createdAt: _dateN(j['created_at']),
        acceptedAt: _dateN(j['accepted_at']),
        startedAt: _dateN(j['started_at']),
        completedAt: _dateN(j['completed_at']),
        cancelledAt: _dateN(j['cancelled_at']),
      );
}

// ---------------------------------------------------------------- notifications

class AppNotification {
  AppNotification({
    required this.id,
    required this.title,
    this.body = '',
    this.orderId,
    this.isRead = false,
    this.createdAt,
  });

  final int id;
  final String title;
  final String body;
  final int? orderId;
  final bool isRead;
  final DateTime? createdAt;

  factory AppNotification.fromJson(Map<String, dynamic> j) => AppNotification(
        id: j['id'] as int,
        title: j['title'] as String,
        body: j['body'] as String? ?? '',
        orderId: j['order'] as int?,
        isRead: j['is_read'] as bool? ?? false,
        createdAt: _dateN(j['created_at']),
      );
}

// ---------------------------------------------------------------- dashboards

Map<OrderStatus, int> _statusCounts(Map<String, dynamic>? j) => {
      for (final s in OrderStatus.values) s: (j?[s.wire] as int?) ?? 0,
    };

class RenterDashboard {
  RenterDashboard({
    required this.isApproved,
    required this.productsTotal,
    required this.productsByStatus,
    required this.orders,
    required this.earningsTotal,
    required this.earningsThisMonth,
    required this.unpaidAmount,
    required this.recentOrders,
  });

  final bool isApproved;
  final int productsTotal;
  final Map<ProductStatus, int> productsByStatus;
  final Map<OrderStatus, int> orders;
  final double earningsTotal;
  final double earningsThisMonth;
  final double unpaidAmount;
  final List<Order> recentOrders;

  factory RenterDashboard.fromJson(Map<String, dynamic> j) {
    final p = j['products'] as Map<String, dynamic>;
    return RenterDashboard(
      isApproved: j['is_approved'] as bool,
      productsTotal: p['total'] as int? ?? 0,
      productsByStatus: {
        for (final s in ProductStatus.values) s: (p[s.wire] as int?) ?? 0,
      },
      orders: _statusCounts(j['orders'] as Map<String, dynamic>?),
      earningsTotal: _dec(j['earnings_total']),
      earningsThisMonth: _dec(j['earnings_this_month']),
      unpaidAmount: _dec(j['unpaid_amount']),
      recentOrders: (j['recent_orders'] as List)
          .map((e) => Order.fromJson(e as Map<String, dynamic>))
          .toList(),
    );
  }
}

class AdminDashboard {
  AdminDashboard({
    required this.users,
    required this.productsByStatus,
    required this.productsTotal,
    required this.orders,
    required this.ordersTotal,
    required this.ordersToday,
    required this.revenueTotal,
    required this.revenueToday,
    required this.recentOrders,
  });

  /// Keys: total, admins, renters, customers, renters_waiting_approval,
  /// customers_waiting_approval,
  /// blocked, new_last_7_days.
  final Map<String, int> users;
  final Map<ProductStatus, int> productsByStatus;
  final int productsTotal;
  final Map<OrderStatus, int> orders;
  final int ordersTotal;
  final int ordersToday;
  final double revenueTotal;
  final double revenueToday;
  final List<Order> recentOrders;

  int get rentersWaitingApproval => users['renters_waiting_approval'] ?? 0;
  int get customersWaitingApproval => users['customers_waiting_approval'] ?? 0;
  int get accountsWaitingApproval => rentersWaitingApproval + customersWaitingApproval;
  int get productsWaitingApproval => productsByStatus[ProductStatus.pending] ?? 0;

  factory AdminDashboard.fromJson(Map<String, dynamic> j) {
    final p = j['products'] as Map<String, dynamic>;
    final o = j['orders'] as Map<String, dynamic>;
    return AdminDashboard(
      users: (j['users'] as Map<String, dynamic>)
          .map((k, v) => MapEntry(k, (v as num).toInt())),
      productsByStatus: {
        for (final s in ProductStatus.values) s: (p[s.wire] as int?) ?? 0,
      },
      productsTotal: p['total'] as int? ?? 0,
      orders: _statusCounts(o),
      ordersTotal: o['total'] as int? ?? 0,
      ordersToday: o['today'] as int? ?? 0,
      revenueTotal: _dec(j['revenue_total']),
      revenueToday: _dec(j['revenue_today']),
      recentOrders: (j['recent_orders'] as List)
          .map((e) => Order.fromJson(e as Map<String, dynamic>))
          .toList(),
    );
  }
}
