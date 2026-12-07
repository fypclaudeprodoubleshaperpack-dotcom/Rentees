import 'dart:typed_data';

import 'api_client.dart';
import 'inputs.dart';
import 'models.dart';

typedef _Json = Map<String, dynamic>;

Paginated<T> _page<T>(dynamic j, T Function(_Json) f) =>
    Paginated.fromJson(j as _Json, f);

List<T> _list<T>(dynamic j, T Function(_Json) f) =>
    (j as List).map((e) => f(e as _Json)).toList();

/// Sends JSON, or multipart when there are files.
Future<dynamic> _save(
  ApiClient c,
  String method,
  String path,
  Map<String, dynamic> fields, {
  Map<String, List<UploadFile>> files = const {},
}) {
  final hasFiles = files.values.any((l) => l.isNotEmpty);
  if (hasFiles) return c.multipart(method, path, fields: fields, files: files);
  return method == 'POST' ? c.post(path, body: fields) : c.patch(path, body: fields);
}

// =================================================================== auth

class AuthApi {
  AuthApi(this._c);
  final ApiClient _c;

  /// Register as a renter or customer. Logs the user in.
  /// Photos of both sides of a government-issued ID card are mandatory.
  Future<User> register({
    required String email,
    required String password,
    required String fullName,
    required UserRole role,
    required UploadFile idCardFront,
    required UploadFile idCardBack,
    String phone = '',
    String address = '',
    String city = '',
  }) async {
    assert(role != UserRole.admin, 'Admins are created by other admins.');
    final j = await _c.multipart('POST', 'auth/register/', auth: false, fields: {
      'email': email.trim(),
      'password': password,
      'full_name': fullName.trim(),
      'role': role.wire,
      'phone': phone,
      'address': address,
      'city': city,
    }, files: {
      'id_card_front': [idCardFront],
      'id_card_back': [idCardBack],
    });
    return _store(j);
  }

  /// Upload both sides of your ID card (accounts made before it was
  /// required, or clearer photos while waiting for approval).
  Future<User> uploadIdCard(UploadFile front, UploadFile back) async =>
      User.fromJson(await _c.multipart('POST', 'auth/me/id-card/', files: {
        'id_card_front': [front],
        'id_card_back': [back],
      }) as _Json);

  Future<User> login(String email, String password) async {
    final j = await _c.post('auth/login/', auth: false,
        body: {'email': email.trim(), 'password': password});
    return _store(j);
  }

  Future<User> _store(dynamic j) async {
    final r = AuthResult.fromJson(j as _Json);
    await _c.tokens.save(access: r.access, refresh: r.refresh);
    return r.user;
  }

  /// Call on app start: returns the logged-in user, or null if
  /// there is no saved session (show the login screen).
  Future<User?> restoreSession() async {
    if (await _c.tokens.readRefresh() == null) return null;
    try {
      return await me();
    } catch (_) {
      await _c.tokens.clear();
      return null;
    }
  }

  Future<void> logout() async {
    final refresh = await _c.tokens.readRefresh();
    try {
      if (refresh != null) await _c.post('auth/logout/', body: {'refresh': refresh});
    } catch (_) {
      // log out locally even if the server call fails
    } finally {
      await _c.tokens.clear();
    }
  }

  Future<User> me() async => User.fromJson(await _c.get('auth/me/') as _Json);

  Future<User> updateProfile({
    String? fullName,
    String? phone,
    String? address,
    String? city,
    String? fcmToken,
    UploadFile? avatar,
  }) async {
    final fields = {
      'full_name': ?fullName,
      'phone': ?phone,
      'address': ?address,
      'city': ?city,
      'fcm_token': ?fcmToken,
    };
    final j = await _save(_c, 'PATCH', 'auth/me/', fields,
        files: {if (avatar != null) 'avatar': [avatar]});
    return User.fromJson(j as _Json);
  }

  Future<void> changePassword(String oldPassword, String newPassword) => _c.post(
        'auth/change-password/',
        body: {'old_password': oldPassword, 'new_password': newPassword},
      );
}

// =================================================================== public catalogue

class CatalogApi {
  CatalogApi(this._c);
  final ApiClient _c;

  Future<List<Category>> categories({String? search}) async =>
      _list(await _c.get('categories/', query: {'search': search}), Category.fromJson);

  Future<Paginated<Product>> products([ProductQuery q = const ProductQuery()]) async =>
      _page(await _c.get('products/', query: q.toQuery()), Product.fromJson);

  Future<Product> product(int id) async =>
      Product.fromJson(await _c.get('products/$id/') as _Json);

  /// Price breakdown and whether the item is free for that time.
  Future<Quote> quote(
    int productId, {
    required RentalPlan plan,
    int planQuantity = 1,
    int units = 1,
    DateTime? startTime,
  }) async =>
      Quote.fromJson(await _c.get('products/$productId/quote/', query: {
        'plan': plan,
        'plan_quantity': planQuantity,
        'units': units,
        'start_time': startTime,
      }) as _Json);

  Future<Paginated<Review>> reviews(int productId, {int page = 1}) async =>
      _page(await _c.get('products/$productId/reviews/', query: {'page': page}),
          Review.fromJson);
}

// =================================================================== customer

class CustomerApi {
  CustomerApi(this._c);
  final ApiClient _c;

  Future<Order> placeOrder(OrderInput input) async =>
      Order.fromJson(await _c.post('orders/', body: input.toJson()) as _Json);

  Future<Paginated<Order>> orders({
    OrderStatus? status,
    String? search,
    int page = 1,
    int pageSize = 20,
  }) async =>
      _page(
          await _c.get('orders/', query: {
            'status': status,
            'search': search,
            'page': page,
            'page_size': pageSize,
          }),
          Order.fromJson);

  Future<Order> order(int id) async => Order.fromJson(await _c.get('orders/$id/') as _Json);

  Future<Order> cancel(int id, {String reason = ''}) async =>
      Order.fromJson(await _c.post('orders/$id/cancel/', body: {'note': reason}) as _Json);

  Future<Review> review(int orderId, {required int rating, String comment = ''}) async =>
      Review.fromJson(await _c.post('orders/$orderId/review/',
          body: {'rating': rating, 'comment': comment}) as _Json);

  Future<Paginated<Favorite>> favorites({int page = 1}) async =>
      _page(await _c.get('favorites/', query: {'page': page}), Favorite.fromJson);

  Future<void> addFavorite(int productId) =>
      _c.post('favorites/', body: {'product': productId});

  Future<void> removeFavorite(int productId) => _c.delete('favorites/$productId/');
}

// =================================================================== renter

class RenterApi {
  RenterApi(this._c);
  final ApiClient _c;

  Future<RenterDashboard> dashboard() async =>
      RenterDashboard.fromJson(await _c.get('renter/dashboard/') as _Json);

  // ---------------- products

  Future<Paginated<Product>> products([ProductQuery q = const ProductQuery()]) async =>
      _page(await _c.get('renter/products/', query: q.toQuery()), Product.fromJson);

  Future<Product> product(int id) async =>
      Product.fromJson(await _c.get('renter/products/$id/') as _Json);

  /// Needs: title, categoryId and at least one price. Photos optional.
  Future<Product> createProduct(ProductInput input, {List<UploadFile> images = const []}) async =>
      Product.fromJson(await _save(_c, 'POST', 'renter/products/', input.toFields(),
          files: {'uploaded_images': images}) as _Json);

  /// Changing details or prices sends the product back for admin approval.
  Future<Product> updateProduct(int id, ProductInput input,
          {List<UploadFile> newImages = const []}) async =>
      Product.fromJson(await _save(_c, 'PATCH', 'renter/products/$id/', input.toFields(),
          files: {'uploaded_images': newImages}) as _Json);

  /// Fails with 400 if the product has orders — use setAvailable(false) instead.
  Future<void> deleteProduct(int id) => _c.delete('renter/products/$id/');

  Future<Product> setAvailable(int id, bool available) =>
      updateProduct(id, ProductInput(isAvailable: available));

  Future<ProductImage> addImage(int productId, UploadFile image, {bool primary = false}) async =>
      ProductImage.fromJson(await _c.multipart('POST', 'renter/products/$productId/images/',
          fields: {'is_primary': primary}, files: {'image': [image]}) as _Json);

  Future<void> deleteImage(int productId, int imageId) =>
      _c.delete('renter/products/$productId/images/$imageId/');

  Future<ProductImage> setPrimaryImage(int productId, int imageId) async =>
      ProductImage.fromJson(
          await _c.post('renter/products/$productId/images/$imageId/primary/') as _Json);

  // ---------------- orders

  Future<Paginated<Order>> orders({
    OrderStatus? status,
    int? productId,
    String? search,
    int page = 1,
    int pageSize = 20,
  }) async =>
      _page(
          await _c.get('renter/orders/', query: {
            'status': status,
            'product': productId,
            'search': search,
            'page': page,
            'page_size': pageSize,
          }),
          Order.fromJson);

  Future<Order> order(int id) async =>
      Order.fromJson(await _c.get('renter/orders/$id/') as _Json);

  Future<Order> _act(int id, String action, String note) async =>
      Order.fromJson(await _c.post('renter/orders/$id/$action/', body: {'note': note}) as _Json);

  Future<Order> accept(int id, {String note = ''}) => _act(id, 'accept', note);
  Future<Order> reject(int id, {String reason = ''}) => _act(id, 'reject', reason);

  /// Item handed over to the customer.
  Future<Order> start(int id, {String note = ''}) => _act(id, 'start', note);

  /// Item returned.
  Future<Order> complete(int id, {String note = ''}) => _act(id, 'complete', note);
  Future<Order> cancel(int id, {String reason = ''}) => _act(id, 'cancel', reason);
  Future<Order> markPaid(int id) => _act(id, 'mark-paid', '');
}

// =================================================================== admin

class AdminApi {
  AdminApi(this._c);
  final ApiClient _c;

  Future<AdminDashboard> dashboard() async =>
      AdminDashboard.fromJson(await _c.get('admin/dashboard/') as _Json);

  // ---------------- users

  Future<Paginated<User>> users({
    UserRole? role,
    bool? isActive,
    bool? isApproved,
    String? search,
    String? ordering,
    int page = 1,
    int pageSize = 20,
  }) async =>
      _page(
          await _c.get('admin/users/', query: {
            'role': role,
            'is_active': isActive,
            'is_approved': isApproved,
            'search': search,
            'ordering': ordering,
            'page': page,
            'page_size': pageSize,
          }),
          User.fromJson);

  Future<User> user(int id) async => User.fromJson(await _c.get('admin/users/$id/') as _Json);

  Future<User> createUser({
    required String email,
    required String password,
    required String fullName,
    required UserRole role,
    String phone = '',
    String city = '',
  }) async =>
      User.fromJson(await _c.post('admin/users/', body: {
        'email': email,
        'password': password,
        'full_name': fullName,
        'role': role.wire,
        'phone': phone,
        'city': city,
      }) as _Json);

  /// Keys are API field names: full_name, phone, role, city, address,
  /// is_active, is_approved, password.
  Future<User> updateUser(int id, Map<String, dynamic> fields) async =>
      User.fromJson(await _c.patch('admin/users/$id/', body: fields) as _Json);

  Future<void> deleteUser(int id) => _c.delete('admin/users/$id/');

  Future<User> _userAct(int id, String a) async =>
      User.fromJson(await _c.post('admin/users/$id/$a/') as _Json);

  /// Photo of a user's ID card (admins only; never cached on the server side).
  Future<Uint8List> idCard(int id, IdCardSide side) =>
      _c.getBytes('admin/users/$id/id-card/${side.wire}/');

  Future<User> approveUser(int id) => _userAct(id, 'approve');
  Future<User> unapproveUser(int id) => _userAct(id, 'unapprove');
  Future<User> blockUser(int id) => _userAct(id, 'block');
  Future<User> unblockUser(int id) => _userAct(id, 'unblock');

  // ---------------- categories

  Future<List<Category>> categories({String? search}) async =>
      _list(await _c.get('admin/categories/', query: {'search': search}), Category.fromJson);

  Future<Category> createCategory({
    required String name,
    String description = '',
    int sortOrder = 0,
    bool isActive = true,
    UploadFile? icon,
  }) async =>
      Category.fromJson(await _save(_c, 'POST', 'admin/categories/', {
        'name': name,
        'description': description,
        'sort_order': sortOrder,
        'is_active': isActive,
      }, files: {if (icon != null) 'icon': [icon]}) as _Json);

  Future<Category> updateCategory(
    int id, {
    String? name,
    String? description,
    int? sortOrder,
    bool? isActive,
    UploadFile? icon,
  }) async =>
      Category.fromJson(await _save(_c, 'PATCH', 'admin/categories/$id/', {
        'name': ?name,
        'description': ?description,
        'sort_order': ?sortOrder,
        'is_active': ?isActive,
      }, files: {if (icon != null) 'icon': [icon]}) as _Json);

  /// Fails with 400 if the category has products — deactivate it instead.
  Future<void> deleteCategory(int id) => _c.delete('admin/categories/$id/');

  // ---------------- products

  /// Use `ProductQuery(status: ProductStatus.pending)` for the review queue.
  Future<Paginated<Product>> products([ProductQuery q = const ProductQuery()]) async =>
      _page(await _c.get('admin/products/', query: q.toQuery()), Product.fromJson);

  Future<Product> product(int id) async =>
      Product.fromJson(await _c.get('admin/products/$id/') as _Json);

  Future<Product> updateProduct(int id, ProductInput input,
          {ProductStatus? status, List<UploadFile> newImages = const []}) async =>
      Product.fromJson(await _save(_c, 'PATCH', 'admin/products/$id/',
          {...input.toFields(), if (status != null) 'status': status.wire},
          files: {'uploaded_images': newImages}) as _Json);

  Future<void> deleteProduct(int id) => _c.delete('admin/products/$id/');

  Future<Product> approveProduct(int id) async =>
      Product.fromJson(await _c.post('admin/products/$id/approve/') as _Json);

  Future<Product> rejectProduct(int id, {String reason = ''}) async =>
      Product.fromJson(
          await _c.post('admin/products/$id/reject/', body: {'reason': reason}) as _Json);

  // ---------------- orders

  Future<Paginated<Order>> orders({
    OrderStatus? status,
    PaymentStatus? paymentStatus,
    int? customerId,
    int? renterId,
    int? productId,
    String? search,
    String? ordering,
    int page = 1,
    int pageSize = 20,
  }) async =>
      _page(
          await _c.get('admin/orders/', query: {
            'status': status,
            'payment_status': paymentStatus,
            'customer': customerId,
            'renter': renterId,
            'product': productId,
            'search': search,
            'ordering': ordering,
            'page': page,
            'page_size': pageSize,
          }),
          Order.fromJson);

  Future<Order> order(int id) async =>
      Order.fromJson(await _c.get('admin/orders/$id/') as _Json);

  /// Status changes follow the order rules (pending→accepted→active→completed).
  Future<Order> updateOrder(
    int id, {
    OrderStatus? status,
    PaymentStatus? paymentStatus,
    PaymentMethod? paymentMethod,
    String? note,
  }) async =>
      Order.fromJson(await _c.patch('admin/orders/$id/', body: {
        if (status != null) 'status': status.wire,
        if (paymentStatus != null) 'payment_status': paymentStatus.wire,
        if (paymentMethod != null) 'payment_method': paymentMethod.wire,
        'note': ?note,
      }) as _Json);

  Future<Order> cancelOrder(int id, {String reason = ''}) async =>
      Order.fromJson(await _c.post('admin/orders/$id/cancel/', body: {'note': reason}) as _Json);

  Future<void> deleteOrder(int id) => _c.delete('admin/orders/$id/');

  // ---------------- reviews

  Future<Paginated<Review>> reviews({int? productId, int? rating, int page = 1}) async =>
      _page(
          await _c.get('admin/reviews/',
              query: {'product': productId, 'rating': rating, 'page': page}),
          Review.fromJson);

  Future<void> deleteReview(int id) => _c.delete('admin/reviews/$id/');
}

// =================================================================== notifications

class NotificationsApi {
  NotificationsApi(this._c);
  final ApiClient _c;

  Future<Paginated<AppNotification>> list({bool? unreadOnly, int page = 1}) async =>
      _page(
          await _c.get('notifications/', query: {
            'is_read': unreadOnly == true ? false : null,
            'page': page,
          }),
          AppNotification.fromJson);

  Future<int> unreadCount() async =>
      ((await _c.get('notifications/unread-count/')) as _Json)['unread'] as int;

  Future<AppNotification> markRead(int id) async =>
      AppNotification.fromJson(await _c.post('notifications/$id/read/') as _Json);

  Future<void> markAllRead() => _c.post('notifications/read-all/');
}
