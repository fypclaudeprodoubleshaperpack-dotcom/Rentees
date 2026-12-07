/// Any failed API call. Show [message] to the user; use [fieldErrors]
/// to put messages under form fields (keys are the API field names,
/// e.g. `email`, `start_time`, `price_1_day`).
class ApiException implements Exception {
  ApiException(this.statusCode, this.message, [this.fieldErrors = const {}]);

  /// 0 = no connection / timeout.
  final int statusCode;
  final String message;
  final Map<String, List<String>> fieldErrors;

  bool get isNetworkError => statusCode == 0;
  bool get isUnauthorized => statusCode == 401;

  /// Wrong role, or a renter not approved yet.
  bool get isForbidden => statusCode == 403;
  bool get isNotFound => statusCode == 404;
  bool get isValidation => statusCode == 400;

  String? fieldError(String field) => fieldErrors[field]?.first;

  /// Builds an exception from Django REST Framework's error body:
  /// `{"detail": "..."}`, `{"field": ["..."]}` or `["..."]`.
  factory ApiException.fromBody(int status, dynamic body) {
    final fields = <String, List<String>>{};
    String? message;

    List<String> asList(dynamic v) => v is List
        ? v.map((e) => e is Map ? e.values.join(' ') : e.toString()).toList()
        : [v.toString()];

    if (body is Map) {
      body.forEach((key, value) {
        final k = key.toString();
        if (k == 'detail' || k == 'non_field_errors') {
          message ??= asList(value).join(' ');
        } else {
          fields[k] = asList(value);
        }
      });
    } else if (body is List && body.isNotEmpty) {
      message = asList(body).join(' ');
    } else if (body is String && body.isNotEmpty && body.length < 300) {
      message = body;
    }

    message ??= fields.isNotEmpty
        ? fields.values.first.first
        : _defaultMessage(status);
    return ApiException(status, message!, fields);
  }

  static String _defaultMessage(int status) => switch (status) {
        400 => 'Please check the form and try again.',
        401 => 'Please log in again.',
        403 => 'You are not allowed to do this.',
        404 => 'Not found.',
        >= 500 => 'Server error. Please try again later.',
        _ => 'Something went wrong ($status).',
      };

  @override
  String toString() => 'ApiException($statusCode): $message';
}
