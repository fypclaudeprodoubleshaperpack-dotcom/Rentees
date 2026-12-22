// Data classes. Each one is filled from the JSON the server sends.

class User {
  final String id, name, email, phone, role;
  final String? photoUrl;
  final double? rating;

  User.fromJson(Map json)
      : id = json['user_id'],
        name = json['full_name'],
        email = json['email'],
        phone = json['phone'],
        role = json['role'],
        photoUrl = json['photo_url'],
        rating = (json['avg_rating'] as num?)?.toDouble();
}

class Listing {
  final Map json;   // everything the server sent, for less common fields
  final String id, ownerId, ownerName, title, description, category, condition, areaText, status;
  final int categoryId;
  final double dailyRate, deposit, lat, lng;
  final double? rating, ownerRating, distanceKm;
  final List<String> images;
  final String availableFrom;
  final String? availableTo, rejectReason;

  Listing.fromJson(this.json)
      : id = json['listing_id'],
        ownerId = json['owner_id'],
        ownerName = json['owner_name'],
        title = json['title'],
        description = json['description'],
        category = json['category'],
        categoryId = json['category_id'],
        condition = json['condition'],
        areaText = json['area_text'],
        status = json['status'],
        dailyRate = (json['daily_rate'] as num).toDouble(),
        deposit = (json['deposit'] as num).toDouble(),
        lat = (json['lat'] as num).toDouble(),
        lng = (json['lng'] as num).toDouble(),
        rating = (json['avg_rating'] as num?)?.toDouble(),
        ownerRating = (json['owner_rating'] as num?)?.toDouble(),
        distanceKm = (json['distance_km'] as num?)?.toDouble(),
        images = List<String>.from(json['images'] ?? []),
        availableFrom = json['available_from'],
        availableTo = json['available_to'],
        rejectReason = json['reject_reason'];

  // only in the detail screen
  List get reviews => json['reviews'] ?? [];
  List get busyDates => json['busy_dates'] ?? [];
  List get blocks => json['blocks'] ?? [];
  bool get isFavourite => json['is_favourite'] == true;
  bool get isMine => json['is_mine'] == true;
}

class Booking {
  final Map json;
  final String id, status, startDate, endDate, renterName;
  final Listing listing;
  final bool iAmOwner, isLate;
  final int days;
  final double rentalFee, serviceFee, deposit, total;
  final String? note, ownerPhone, renterPhone;

  Booking.fromJson(this.json)
      : id = json['booking_id'],
        status = json['status'],
        startDate = json['start_date'],
        endDate = json['end_date'],
        renterName = json['renter_name'],
        listing = Listing.fromJson(json['listing']),
        iAmOwner = json['i_am_owner'],
        isLate = json['is_late'],
        days = json['days'],
        rentalFee = (json['rental_fee'] as num).toDouble(),
        serviceFee = (json['service_fee'] as num).toDouble(),
        deposit = (json['deposit'] as num).toDouble(),
        total = (json['total_amount'] as num).toDouble(),
        note = json['note'],
        ownerPhone = json['owner_phone'],
        renterPhone = json['renter_phone'];

  // only in the detail screen
  List get conditionReports => json['condition_reports'] ?? [];
  Map? get myReview => json['my_review'];
  Map? get dispute => json['dispute'];
  String get policy => json['policy'] ?? '';
}
