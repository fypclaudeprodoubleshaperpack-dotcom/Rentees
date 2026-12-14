import 'dart:async';
import 'dart:convert';
import 'dart:io' show File, SocketException;
import 'dart:typed_data';

import 'package:http/http.dart' as http;
import 'package:http_parser/http_parser.dart';

import 'api_exception.dart';
import 'token_store.dart';

/// A file to upload (listing photo, profile photo, condition or dispute photo).
/// Use [UploadFile.fromPath] with image_picker's `XFile.path`,
/// or the bytes constructor with `await xfile.readAsBytes()`.
class UploadFile {
  UploadFile(this.bytes, this.filename);

  final List<int> bytes;
  final String filename;

  static Future<UploadFile> fromPath(String path) async =>
      UploadFile(await File(path).readAsBytes(), path.split(RegExp(r'[\\/]')).last);

  MediaType get contentType {
    final ext = filename.split('.').last.toLowerCase();
    return switch (ext) {
      'png' => MediaType('image', 'png'),
      'webp' => MediaType('image', 'webp'),
      'gif' => MediaType('image', 'gif'),
      'heic' => MediaType('image', 'heic'),
      _ => MediaType('image', 'jpeg'),
    };
  }
}

/// Low-level HTTP: base URL, JSON, multipart, JWT header and
/// automatic token refresh. Use the services in `rental_api.dart`
/// instead of calling this directly.
class ApiClient {
  ApiClient({
    required String baseUrl,
    TokenStore? tokenStore,
    http.Client? httpClient,
    this.timeout = const Duration(seconds: 30),
  })  : baseUrl = baseUrl.endsWith('/') ? baseUrl : '$baseUrl/',
        tokens = tokenStore ?? SecureTokenStore(),
        _http = httpClient ?? http.Client();

  /// e.g. `http://10.0.2.2:8000/api/`
  final String baseUrl;
  final TokenStore tokens;
  final Duration timeout;
  final http.Client _http;

  /// Called when the refresh token is no longer valid (user must log in again).
  void Function()? onSessionExpired;

  Future<String?>? _refreshing;

  Uri uri(String path, [Map<String, dynamic>? query]) {
    final q = <String, dynamic>{};
    query?.forEach((k, v) {
      if (v == null) return;
      if (v is List) {
        q[k] = v.map(_param).toList();
      } else {
        q[k] = _param(v);
      }
    });
    final u = Uri.parse('$baseUrl$path');
    return q.isEmpty ? u : u.replace(queryParameters: q);
  }

  static String _param(dynamic v) {
    if (v is DateTime) return v.toUtc().toIso8601String();
    if (v is Enum) return (v as dynamic).wire as String;
    return v.toString();
  }

  // ------------------------------------------------------------- verbs

  Future<dynamic> get(String path, {Map<String, dynamic>? query, bool auth = true}) =>
      _send(() async => http.Request('GET', uri(path, query)), auth: auth);

  /// Raw bytes of a protected file, sent with the JWT.
  Future<Uint8List> getBytes(String path) async {
    Future<http.Response> run(String? access) =>
        _execute(http.Request('GET', uri(path)), access, accept: '*/*');
    var r = await run(await tokens.readAccess());
    if (r.statusCode == 401) {
      final fresh = await _refreshAccess();
      if (fresh != null) r = await run(fresh);
    }
    if (r.statusCode >= 200 && r.statusCode < 300) return r.bodyBytes;
    _decode(r); // throws ApiException for error statuses
    throw ApiException(r.statusCode, 'Unexpected response.');
  }

  Future<dynamic> post(String path, {Object? body, bool auth = true}) =>
      _send(() async => _json('POST', path, body), auth: auth);

  Future<dynamic> patch(String path, {Object? body, bool auth = true}) =>
      _send(() async => _json('PATCH', path, body), auth: auth);

  Future<dynamic> delete(String path, {bool auth = true}) =>
      _send(() async => http.Request('DELETE', uri(path)), auth: auth);

  Future<dynamic> deleteWithBody(String path, Object body) =>
      _send(() async => _json('DELETE', path, body), auth: true);

  /// Multipart request. Null field values are sent as empty strings,
  /// which the API reads as "no value" (e.g. clear a price).
  Future<dynamic> multipart(
    String method,
    String path, {
    Map<String, dynamic> fields = const {},
    Map<String, List<UploadFile>> files = const {},
    bool auth = true,
  }) =>
      _send(() async {
        final r = http.MultipartRequest(method, uri(path));
        fields.forEach((k, v) => r.fields[k] = v == null ? '' : _param(v));
        files.forEach((field, list) {
          for (final f in list) {
            r.files.add(http.MultipartFile.fromBytes(field, f.bytes,
                filename: f.filename, contentType: f.contentType));
          }
        });
        return r;
      }, auth: auth);

  http.Request _json(String method, String path, Object? body) {
    final r = http.Request(method, uri(path));
    r.headers['Content-Type'] = 'application/json';
    r.body = jsonEncode(body ?? {}, toEncodable: (o) {
      if (o is DateTime) return o.toUtc().toIso8601String();
      if (o is Enum) return (o as dynamic).wire;
      return o.toString();
    });
    return r;
  }

  // ------------------------------------------------------------- core

  Future<dynamic> _send(
    Future<http.BaseRequest> Function() build, {
    required bool auth,
  }) async {
    var response = await _execute(await build(), auth ? await tokens.readAccess() : null);

    if (response.statusCode == 401 && auth) {
      final fresh = await _refreshAccess();
      if (fresh != null) {
        response = await _execute(await build(), fresh);
      }
    }
    return _decode(response);
  }

  Future<http.Response> _execute(
    http.BaseRequest req,
    String? access, {
    String accept = 'application/json',
  }) async {
    req.headers['Accept'] = accept;
    if (access != null) req.headers['Authorization'] = 'Bearer $access';
    try {
      final streamed = await _http.send(req).timeout(timeout);
      return await http.Response.fromStream(streamed);
    } on SocketException {
      throw ApiException(0, 'No internet connection or the server is unreachable.');
    } on TimeoutException {
      throw ApiException(0, 'The server took too long to respond.');
    } on http.ClientException catch (e) {
      throw ApiException(0, 'Network error: ${e.message}');
    }
  }

  dynamic _decode(http.Response r) {
    final text = utf8.decode(r.bodyBytes);
    dynamic body;
    if (text.isNotEmpty) {
      try {
        body = jsonDecode(text);
      } on FormatException {
        body = text;
      }
    }
    if (r.statusCode >= 200 && r.statusCode < 300) return body;
    throw ApiException.fromBody(r.statusCode, body);
  }

  /// Gets a new access token with the refresh token. Concurrent 401s
  /// share one refresh call. Returns null if the session is over.
  Future<String?> _refreshAccess() {
    return _refreshing ??= () async {
      try {
        final refresh = await tokens.readRefresh();
        if (refresh == null) return null;
        final r = await _execute(
          _json('POST', 'auth/token/refresh/', {'refresh': refresh}),
          null,
        );
        if (r.statusCode != 200) {
          await tokens.clear();
          onSessionExpired?.call();
          return null;
        }
        final j = jsonDecode(r.body) as Map<String, dynamic>;
        final access = j['access'] as String;
        // refresh tokens rotate: keep the new one
        await tokens.save(access: access, refresh: (j['refresh'] as String?) ?? refresh);
        return access;
      } finally {
        _refreshing = null;
      }
    }();
  }

  void close() => _http.close();
}
