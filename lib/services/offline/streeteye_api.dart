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

  /// Sends a report or verification. [body] goes out exactly as given, so a
  /// resend matches the first attempt. Non-2xx answers are returned, not thrown;
  /// lost connections and timeouts throw.
  Future<ContributionResponse> postContribution(String path, String body, String accessToken) async {
    final response = await _client
        .post(
          _baseUrl.resolve(path),
          headers: {
            'Content-Type': 'application/json',
            'Authorization': 'Bearer $accessToken',
          },
          body: body,
        )
        .timeout(timeout);
    return ContributionResponse.from(response);
  }

  void close() => _client.close();
}

class ContributionResponse {
  const ContributionResponse({
    required this.statusCode,
    required this.body,
    this.replayed = false,
    this.errorCode,
    this.retryAfter,
  });

  factory ContributionResponse.from(http.Response response) {
    final body = utf8.decode(response.bodyBytes, allowMalformed: true);
    String? errorCode;
    if (response.statusCode >= 400) {
      try {
        final error = (jsonDecode(body) as Map)['error'] as Map;
        errorCode = error['code'] as String?;
      } on Object {
        errorCode = null;
      }
    }
    final seconds = int.tryParse(response.headers['retry-after'] ?? '');
    return ContributionResponse(
      statusCode: response.statusCode,
      body: body,
      replayed: response.headers['idempotency-replayed'] == 'true',
      errorCode: errorCode,
      retryAfter: seconds == null || seconds < 0 ? null : Duration(seconds: seconds),
    );
  }

  final int statusCode;
  final String body;

  /// True when the server had already stored this event and sent back the first receipt.
  final bool replayed;

  /// The `error.code` of an error answer, such as OUTSIDE_PILOT.
  final String? errorCode;
  final Duration? retryAfter;

  /// 201 for a new event, 200 when the server replays the receipt of a resend.
  bool get accepted => statusCode == 200 || statusCode == 201;

  /// Server trouble or rate limiting: the same request may succeed later.
  bool get canRetry => statusCode >= 500 || statusCode == 408 || statusCode == 429;
}
