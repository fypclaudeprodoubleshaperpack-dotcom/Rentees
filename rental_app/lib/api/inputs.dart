import 'models.dart';

enum SearchMode { keyword, ai }

enum ListingSort {
  relevance('relevance', 'Best match'),
  newest('newest', 'Newest'),
  priceLow('price_low', 'Price: low to high'),
  priceHigh('price_high', 'Price: high to low'),
  rating('rating', 'Top rated'),
  distance('distance', 'Nearest');

  const ListingSort(this.wire, this.label);
  final String wire;
  final String label;
}

/// Search and filters for active listings (UC-06, UC-07).
class ListingQuery {
  const ListingQuery({
    this.q = '',
    this.mode = SearchMode.keyword,
    this.categoryId,
    this.condition,
    this.minPrice,
    this.maxPrice,
    this.startDate,
    this.endDate,
    this.latitude,
    this.longitude,
    this.radiusKm,
    this.sort,
  });

  final String q;
  final SearchMode mode;
  final int? categoryId;
  final ItemCondition? condition;
  final double? minPrice;
  final double? maxPrice;

  /// Only items free on every day from [startDate] to [endDate].
  final DateTime? startDate;
  final DateTime? endDate;
  final double? latitude;
  final double? longitude;
  final double? radiusKm;
  final ListingSort? sort;

  bool get hasFilters =>
      categoryId != null || condition != null || minPrice != null || maxPrice != null ||
      startDate != null || radiusKm != null || (sort != null && sort != ListingSort.newest);

  Map<String, dynamic> toQuery(int page) => {
        if (q.trim().isNotEmpty) 'q': q.trim(),
        if (q.trim().isNotEmpty) 'mode': mode.name,
        'category': categoryId,
        'condition': condition?.wire,
        'min_price': minPrice,
        'max_price': maxPrice,
        if (startDate != null) 'start_date': dayWire(startDate!),
        if (endDate != null) 'end_date': dayWire(endDate!),
        'lat': latitude,
        'lng': longitude,
        'radius_km': latitude == null ? null : radiusKm,
        'sort': sort?.wire,
        'page': page,
      };

  ListingQuery copyWith({
    String? q,
    SearchMode? mode,
    int? Function()? categoryId,
    ItemCondition? Function()? condition,
    double? Function()? minPrice,
    double? Function()? maxPrice,
    DateTime? Function()? startDate,
    DateTime? Function()? endDate,
    double? Function()? latitude,
    double? Function()? longitude,
    double? Function()? radiusKm,
    ListingSort? Function()? sort,
  }) =>
      ListingQuery(
        q: q ?? this.q,
        mode: mode ?? this.mode,
        categoryId: categoryId != null ? categoryId() : this.categoryId,
        condition: condition != null ? condition() : this.condition,
        minPrice: minPrice != null ? minPrice() : this.minPrice,
        maxPrice: maxPrice != null ? maxPrice() : this.maxPrice,
        startDate: startDate != null ? startDate() : this.startDate,
        endDate: endDate != null ? endDate() : this.endDate,
        latitude: latitude != null ? latitude() : this.latitude,
        longitude: longitude != null ? longitude() : this.longitude,
        radiusKm: radiusKm != null ? radiusKm() : this.radiusKm,
        sort: sort != null ? sort() : this.sort,
      );
}

/// The owner's listing form (UC-05). For updates only non-null fields are sent.
class ListingInput {
  ListingInput({
    this.categoryId,
    this.title,
    this.description,
    this.condition,
    this.hourlyRate,
    this.dailyRate,
    this.deposit,
    this.pickupAddress,
    this.areaText,
    this.latitude,
    this.longitude,
    this.availableFrom,
    this.availableTo,
    this.clearAvailableTo = false,
    this.submit = true,
  });

  final int? categoryId;
  final String? title;
  final String? description;
  final ItemCondition? condition;
  final double? hourlyRate;
  final double? dailyRate;
  final double? deposit;
  final String? pickupAddress;
  final String? areaText;
  final double? latitude;
  final double? longitude;
  final DateTime? availableFrom;
  final DateTime? availableTo;
  final bool clearAvailableTo;

  /// false keeps a new listing as a draft.
  final bool submit;

  Map<String, dynamic> toFields() => {
        'category': ?categoryId,
        'title': ?title,
        'description': ?description,
        'condition': ?condition?.wire,
        'hourly_rate': ?hourlyRate?.toStringAsFixed(2),
        'daily_rate': ?dailyRate?.toStringAsFixed(2),
        'deposit': ?deposit?.toStringAsFixed(2),
        'pickup_address': ?pickupAddress,
        'area_text': ?areaText,
        'latitude': ?latitude?.toStringAsFixed(6),
        'longitude': ?longitude?.toStringAsFixed(6),
        if (availableFrom != null) 'available_from': dayWire(availableFrom!),
        if (availableTo != null) 'available_to': dayWire(availableTo!),
        if (clearAvailableTo && availableTo == null) 'available_to': null,
        'submit': submit,
      };
}
