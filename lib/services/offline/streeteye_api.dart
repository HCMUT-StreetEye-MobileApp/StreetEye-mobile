import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';
import 'package:http/http.dart' as http;
import '../contributions/contribution.dart';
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

  /// Fetches public client config (`GET /api/v1/config`).
  Future<ApiClientConfig> fetchConfig() async {
    final response = await _client.get(_baseUrl.resolve('/api/v1/config')).timeout(timeout);
    if (response.statusCode != 200) throw ApiException(response.statusCode);
    return ApiClientConfig.fromJson(jsonDecode(utf8.decode(response.bodyBytes)));
  }

  /// Fetches the current status of the rider's own report (`GET /api/v1/reports/{id}`).
  Future<ContributionResponse> getReportStatus(String reportId, String accessToken) async {
    final path = '/api/v1/reports/${Uri.encodeComponent(reportId)}';
    final response = await _client
        .get(
          _baseUrl.resolve(path),
          headers: {'Authorization': 'Bearer $accessToken'},
        )
        .timeout(timeout);
    return ContributionResponse.from(response);
  }

  /// Updates an `unknown` quick report once within the edit window
  /// (`PATCH /api/v1/reports/{id}`).
  Future<ContributionResponse> patchReportType(
    String reportId,
    HazardType hazardType,
    String accessToken,
  ) async {
    if (hazardType == HazardType.unknown) {
      throw ArgumentError.value(hazardType, 'hazardType', 'Cannot patch to unknown');
    }
    final path = '/api/v1/reports/${Uri.encodeComponent(reportId)}';
    final response = await _client
        .patch(
          _baseUrl.resolve(path),
          headers: {
            'Content-Type': 'application/json',
            'Authorization': 'Bearer $accessToken',
          },
          body: jsonEncode({'hazard_type': hazardType.name}),
        )
        .timeout(timeout);
    return ContributionResponse.from(response);
  }

  /// Uploads raw evidence photo bytes (`POST /api/v1/reports/{id}/photos`).
  /// Reusing [idempotencyKey] across retries prevents duplicate photos.
  Future<ContributionResponse> uploadReportPhoto({
    required String reportId,
    required Uint8List bytes,
    required String contentType,
    required String idempotencyKey,
    required String accessToken,
  }) async {
    final path = '/api/v1/reports/${Uri.encodeComponent(reportId)}/photos';
    final response = await _client
        .post(
          _baseUrl.resolve(path),
          headers: {
            'Content-Type': contentType,
            'Idempotency-Key': idempotencyKey,
            'Authorization': 'Bearer $accessToken',
          },
          body: bytes,
        )
        .timeout(timeout);
    return ContributionResponse.from(response);
  }

  void close() => _client.close();
}

/// Subset of `GET /api/v1/config` used by the mobile report flow.
class ApiClientConfig {
  const ApiClientConfig({
    this.reportTypeEditWindowSeconds = defaultEditWindowSeconds,
  });

  static const defaultEditWindowSeconds = 1800;

  factory ApiClientConfig.fromJson(Object? raw) {
    if (raw is! Map) return const ApiClientConfig();
    final experimental = raw['experimental'];
    final seconds = experimental is Map ? experimental['report_type_edit_window_seconds'] : null;
    if (seconds is int && seconds > 0) {
      return ApiClientConfig(reportTypeEditWindowSeconds: seconds);
    }
    return const ApiClientConfig();
  }

  final int reportTypeEditWindowSeconds;
}

/// Parsed response from `GET /api/v1/reports/{id}`.
class RemoteReportStatus {
  const RemoteReportStatus({
    required this.reportId,
    required this.clientEventId,
    required this.hazardType,
    required this.originalHazardType,
    required this.eligibility,
    required this.eligibleForAlert,
    this.hazardId,
    this.editableUntil,
    this.correctedAt,
    this.photos = const [],
  });

  final String reportId;
  final String clientEventId;
  final HazardType hazardType;
  final HazardType originalHazardType;
  final String eligibility;
  final bool eligibleForAlert;
  final String? hazardId;
  final DateTime? editableUntil;
  final DateTime? correctedAt;
  final List<RemoteReportPhoto> photos;

  bool canEditTypeAt(DateTime now) {
    if (hazardType != HazardType.unknown || correctedAt != null) return false;
    final until = editableUntil;
    if (until == null) return false;
    return now.isBefore(until);
  }

  static RemoteReportStatus? tryParse(String body) {
    try {
      final decoded = jsonDecode(body);
      if (decoded is! Map) return null;
      final receipt = decoded['receipt'];
      final classification = decoded['classification'];
      if (receipt is! Map || classification is! Map) return null;
      final reportId = receipt['report_id'];
      final clientEventId = receipt['client_event_id'];
      if (reportId is! String || clientEventId is! String) return null;
      final photosRaw = decoded['photos'];
      final photos = <RemoteReportPhoto>[
        if (photosRaw is List)
          for (final item in photosRaw)
            if (item is Map && item['photo_no'] is int)
              RemoteReportPhoto(
                photoNo: item['photo_no'] as int,
                moderationStatus: (item['moderation_status'] as String?) ?? 'pending',
                url: item['url'] as String?,
                urlExpiresAt: _parseTime(item['url_expires_at']),
              ),
      ];
      return RemoteReportStatus(
        reportId: reportId,
        clientEventId: clientEventId,
        hazardType: _parseHazardType(classification['hazard_type']),
        originalHazardType: _parseHazardType(classification['original_hazard_type']),
        eligibility: (classification['eligibility'] ?? receipt['eligibility'] ?? 'unknown').toString(),
        eligibleForAlert: receipt['eligible_for_alert'] == true,
        hazardId: (classification['hazard_id'] ?? receipt['hazard_id']) as String?,
        editableUntil: _parseTime(classification['editable_until']),
        correctedAt: _parseTime(classification['corrected_at']),
        photos: photos,
      );
    } on FormatException {
      return null;
    }
  }

  static HazardType _parseHazardType(Object? raw) => switch (raw) {
        'pothole' => HazardType.pothole,
        'flood' => HazardType.flood,
        'roadwork' => HazardType.roadwork,
        _ => HazardType.unknown,
      };

  static DateTime? _parseTime(Object? raw) =>
      raw is String ? DateTime.tryParse(raw)?.toUtc() : null;
}

class RemoteReportPhoto {
  const RemoteReportPhoto({
    required this.photoNo,
    required this.moderationStatus,
    this.url,
    this.urlExpiresAt,
  });

  final int photoNo;
  final String moderationStatus;
  final String? url;
  final DateTime? urlExpiresAt;
}

/// Parsed response from `PATCH /api/v1/reports/{id}`.
class ReportClassificationResponse {
  const ReportClassificationResponse({
    required this.reportId,
    required this.hazardType,
    required this.originalHazardType,
    required this.eligibility,
    this.correctedAt,
    this.editableUntil,
    this.hazardId,
  });

  final String reportId;
  final HazardType hazardType;
  final HazardType originalHazardType;
  final String eligibility;
  final DateTime? correctedAt;
  final DateTime? editableUntil;
  final String? hazardId;

  static ReportClassificationResponse? tryParse(String body) {
    try {
      final decoded = jsonDecode(body);
      if (decoded is! Map) return null;
      final reportId = decoded['report_id'];
      if (reportId is! String || reportId.isEmpty) return null;
      return ReportClassificationResponse(
        reportId: reportId,
        hazardType: RemoteReportStatus._parseHazardType(decoded['hazard_type']),
        originalHazardType: RemoteReportStatus._parseHazardType(decoded['original_hazard_type']),
        eligibility: (decoded['eligibility'] ?? 'unknown').toString(),
        correctedAt: RemoteReportStatus._parseTime(decoded['corrected_at']),
        editableUntil: RemoteReportStatus._parseTime(decoded['editable_until']),
        hazardId: decoded['hazard_id'] as String?,
      );
    } on FormatException {
      return null;
    }
  }
}

/// Parsed response from `POST /api/v1/reports/{id}/photos`.
class PhotoUploadResponse {
  const PhotoUploadResponse({
    required this.reportId,
    required this.photoNo,
    required this.moderationStatus,
  });

  final String reportId;
  final int photoNo;
  final String moderationStatus;

  static PhotoUploadResponse? tryParse(String body) {
    try {
      final decoded = jsonDecode(body);
      if (decoded is! Map) return null;
      final reportId = decoded['report_id'];
      final photoNo = decoded['photo_no'];
      if (reportId is! String || reportId.isEmpty || photoNo is! int) return null;
      return PhotoUploadResponse(
        reportId: reportId,
        photoNo: photoNo,
        moderationStatus: (decoded['moderation_status'] as String?) ?? 'pending',
      );
    } on FormatException {
      return null;
    }
  }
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
