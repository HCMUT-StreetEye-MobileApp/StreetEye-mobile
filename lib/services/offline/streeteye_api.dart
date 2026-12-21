import 'dart:async';
import 'dart:convert';
import 'package:http/http.dart' as http;
import 'route_snapshot.dart';

class ApiException implements Exception {
  const ApiException(this.statusCode);

  final int statusCode;

  /// Other 4xx answers mean the request itself is wrong, so repeating it is pointless.
  bool get canRetry => statusCode >= 500 || statusCode == 408 || statusCode == 429;

  @override
  String toString() => 'ApiException: HTTP $statusCode';
}

class StreetEyeApi {
  StreetEyeApi({http.Client? client, String? baseUrl, this.timeout = const Duration(seconds: 60)})
      : _client = client ?? http.Client(),
        _baseUrl = Uri.parse(baseUrl ?? defaultBaseUrl);

  static const defaultBaseUrl = String.fromEnvironment(
    'STREETEYE_API',
    defaultValue: 'https://streeteye-api.onrender.com',
  );

  final http.Client _client;
  final Uri _baseUrl;

  /// Render's free plan sleeps when idle and needs around 20 seconds to wake up.
  final Duration timeout;

  Future<RouteSnapshot> createRouteSnapshot(RouteRequest request) async {
    final response = await _client
        .post(
          _baseUrl.resolve('/api/v1/route-snapshots'),
          headers: {'Content-Type': 'application/json'},
          body: jsonEncode(request.toJson()),
        )
        .timeout(timeout);
    if (response.statusCode != 200) throw ApiException(response.statusCode);
    return RouteSnapshot.fromJson(jsonDecode(utf8.decode(response.bodyBytes)));
  }

  void close() => _client.close();
}
