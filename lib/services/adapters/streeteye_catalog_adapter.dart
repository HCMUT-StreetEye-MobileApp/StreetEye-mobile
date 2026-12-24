import 'dart:async';
import 'dart:convert';
import 'package:http/http.dart' as http;
import '../../models/p1_hazard_models.dart';
import '../../models/p1_landmark_models.dart';
import '../../models/p1_route_models.dart';
import '../offline/streeteye_api.dart';
import 'snapshot_enrichment_adapter.dart';

/// Read-side catalog contract between P1 UI and P5 Backend (or local Mock).
abstract interface class StreetEyeCatalogAdapter {
  /// Loads visible hazards inside a map viewport (`GET /api/v1/hazards`).
  Future<List<EnrichedHazard>> fetchViewportHazards(
    GeoBounds bounds, {
    required String dataMode,
  });

  /// Requests hazards & turn cues along a candidate route for Route Preview.
  Future<EnrichedSnapshotData> fetchRoutePreviewData(
    PlannedRouteOption route, {
    bool requestOnlineImages = true,
  });

  /// Supplements online-only landmark images (e.g. Mapillary `offline_allowed: false`)
  /// via `GET /api/v1/landmarks/:id`, respecting backend no-offline-storage policy.
  Future<Map<String, List<LandmarkImageInfo>>> fetchOnlineLandmarkImages(
    String landmarkId, {
    required String dataMode,
  });

  void close();
}

/// Live implementation talking to P5's Express + PostGIS API.
class LiveStreetEyeCatalogAdapter implements StreetEyeCatalogAdapter {
  LiveStreetEyeCatalogAdapter({
    required String baseUrl,
    http.Client? client,
    this.timeout = const Duration(seconds: 30),
  })  : _baseUrl = Uri.parse(baseUrl),
        _client = client ?? http.Client();

  final Uri _baseUrl;
  final http.Client _client;
  final Duration timeout;

  @override
  Future<List<EnrichedHazard>> fetchViewportHazards(
    GeoBounds bounds, {
    required String dataMode,
  }) async {
    final uri = _baseUrl.resolve('/api/v1/hazards').replace(queryParameters: {
      'data_mode': dataMode,
      'min_longitude': bounds.minLng.toStringAsFixed(6),
      'min_latitude': bounds.minLat.toStringAsFixed(6),
      'max_longitude': bounds.maxLng.toStringAsFixed(6),
      'max_latitude': bounds.maxLat.toStringAsFixed(6),
      'limit': '200',
    });

    final response = await _client.get(uri).timeout(timeout);
    if (response.statusCode != 200) {
      throw ApiException(response.statusCode);
    }
    final decoded = jsonDecode(utf8.decode(response.bodyBytes));
    return SnapshotEnrichmentAdapter.parseHazardListResponse(
      decoded,
      apiBaseUrl: _baseUrl.toString(),
    );
  }

  @override
  Future<EnrichedSnapshotData> fetchRoutePreviewData(
    PlannedRouteOption route, {
    bool requestOnlineImages = true,
  }) async {
    final req = route.toRouteRequest().toJson();
    req['offline'] = !requestOnlineImages;

    final response = await _client
        .post(
          _baseUrl.resolve('/api/v1/route-snapshots'),
          headers: const {'Content-Type': 'application/json'},
          body: jsonEncode(req),
        )
        .timeout(timeout);
    if (response.statusCode != 200) {
      throw ApiException(response.statusCode);
    }
    final decoded = jsonDecode(utf8.decode(response.bodyBytes));
    return SnapshotEnrichmentAdapter.parseSnapshotJson(
      decoded,
      plannedManeuvers: route.maneuvers,
      apiBaseUrl: _baseUrl.toString(),
    );
  }

  @override
  Future<Map<String, List<LandmarkImageInfo>>> fetchOnlineLandmarkImages(
    String landmarkId, {
    required String dataMode,
  }) async {
    final uri = _baseUrl
        .resolve('/api/v1/landmarks/${Uri.encodeComponent(landmarkId)}')
        .replace(queryParameters: {'data_mode': dataMode});
    final response = await _client.get(uri).timeout(timeout);
    if (response.statusCode != 200) {
      throw ApiException(response.statusCode);
    }
    final decoded = jsonDecode(utf8.decode(response.bodyBytes));
    return SnapshotEnrichmentAdapter.parseLandmarkDetailImages(
      decoded,
      apiBaseUrl: _baseUrl.toString(),
    );
  }

  @override
  void close() => _client.close();
}

/// Deterministic mock catalog aligned with Figma v0.3 & `demo.json` (Q10 & ĐHQG).
///
/// Allows full standalone verification of TASK-01 and TASK-06 when
/// `STREETEYE_USE_MOCK_DATA=true` or when offline during demos.
class MockStreetEyeCatalogAdapter implements StreetEyeCatalogAdapter {
  MockStreetEyeCatalogAdapter({this.simulatedDelay = const Duration(milliseconds: 250)});

  final Duration simulatedDelay;

  static final List<EnrichedHazard> q10PrimaryHazards = [
    const EnrichedHazard(
      id: 'mock-q10-pothole-1',
      category: HazardCategory.pothole,
      severity: 'high',
      location: GeoPoint(latitude: 10.7702, longitude: 106.6590),
      alertEligible: true,
      status: 'active',
      roadRef: 'Lý Thường Kiệt',
      confidenceScore: 84,
      photos: [
        HazardEvidencePhoto(
          reportId: 'mock-q10-pothole-1',
          photoNo: 1,
          url: 'asset://assets/images/hazard_pothole_hcmc.png',
          caption: 'Ảnh minh họa hiện trường · mẫu kiểm thử',
        ),
      ],
    ),
    const EnrichedHazard(
      id: 'mock-q10-roadwork-1',
      category: HazardCategory.roadwork,
      severity: 'medium',
      location: GeoPoint(latitude: 10.7712, longitude: 106.6601),
      alertEligible: true,
      status: 'pending',
      warningLabel: 'unverified',
      roadRef: 'Tô Hiến Thành',
      photos: [
        HazardEvidencePhoto(
          reportId: 'mock-q10-roadwork-1',
          photoNo: 1,
          url: 'asset://assets/images/hazard_roadwork_hcmc.png',
          caption: 'Ảnh minh họa hiện trường · mẫu kiểm thử',
        ),
      ],
    ),
    const EnrichedHazard(
      id: 'mock-q10-flood-1',
      category: HazardCategory.flood,
      severity: 'high',
      location: GeoPoint(latitude: 10.7722, longitude: 106.6604),
      alertEligible: true,
      status: 'active',
      roadRef: 'Thành Thái',
      confidenceScore: 78,
      photos: [
        HazardEvidencePhoto(
          reportId: 'mock-q10-flood-1',
          photoNo: 1,
          url: 'asset://assets/images/hazard_flood_hcmc.png',
          caption: 'Ảnh minh họa hiện trường · mẫu kiểm thử',
        ),
      ],
    ),
  ];

  static final List<EnrichedHazard> q10AlternativeHazards = [
    const EnrichedHazard(
      id: 'mock-q10-alt-pothole-1',
      category: HazardCategory.pothole,
      severity: 'low',
      location: GeoPoint(latitude: 10.7695, longitude: 106.6612),
      alertEligible: true,
      status: 'active',
      roadRef: '3 Tháng 2',
      confidenceScore: 72,
      photos: [
        HazardEvidencePhoto(
          reportId: 'mock-q10-alt-pothole-1',
          photoNo: 1,
          url: 'asset://assets/images/hazard_pothole_hcmc.png',
          caption: 'Ảnh minh họa hiện trường · mẫu kiểm thử',
        ),
      ],
    ),
  ];

  static final List<EnrichedHazard> dhqgHazards = [
    const EnrichedHazard(
      id: 'mock-dhqg-pothole-1',
      category: HazardCategory.pothole,
      severity: 'low',
      location: GeoPoint(latitude: 10.8800, longitude: 106.7990),
      alertEligible: true,
      status: 'active',
      roadRef: 'Đường nội khu ĐHQG',
      confidenceScore: 75,
      photos: [
        HazardEvidencePhoto(
          reportId: 'mock-dhqg-pothole-1',
          photoNo: 1,
          url: 'asset://assets/images/hazard_pothole_hcmc.png',
          caption: 'Ảnh minh họa hiện trường · mẫu kiểm thử',
        ),
      ],
    ),
    const EnrichedHazard(
      id: 'mock-dhqg-roadwork-1',
      category: HazardCategory.roadwork,
      severity: 'medium',
      location: GeoPoint(latitude: 10.8810, longitude: 106.8000),
      alertEligible: true,
      status: 'pending',
      warningLabel: 'unverified',
      roadRef: 'Khu đô thị ĐHQG',
      photos: [
        HazardEvidencePhoto(
          reportId: 'mock-dhqg-roadwork-1',
          photoNo: 1,
          url: 'asset://assets/images/hazard_roadwork_hcmc.png',
          caption: 'Ảnh minh họa hiện trường · mẫu kiểm thử',
        ),
      ],
    ),
  ];

  /// Sample turn cues covering BOTH photo-backed landmark and missing-photo fallback.
  static List<EnrichedTurnCue> sampleTurnCuesFor(String routeRevision) {
    final expiresAt = DateTime.now().toUtc().add(const Duration(hours: 2));
    if (routeRevision.contains('dhqg')) {
      return [
        EnrichedTurnCue(
          maneuverId: 'turn-1',
          cueId: 'mock-cue-dhqg-1',
          landmarkId: 'mock-lm-dhqg-1',
          landmarkNameVi: 'Cổng chính ĐHQG TP.HCM',
          instructionVi: 'Rẽ trái ngay sau bảng chỉ dẫn cổng ĐHQG',
          location: const GeoPoint(latitude: 10.8800, longitude: 106.8000),
          approachBearing: 90,
          exitBearing: 0,
          roadName: 'Đường vào ĐHQG',
          images: const [], // Intentionally tests text fallback cleanly
          serverFallbackReason: LandmarkFallbackReason.missingImage,
        ),
      ];
    }
    return [
      EnrichedTurnCue(
        maneuverId: 'q10-turn-1',
        cueId: 'mock-cue-q10-1',
        landmarkId: 'mock-lm-q10-1',
        landmarkNameVi: 'Cây xăng Petrolimex bên phải',
        instructionVi: 'Rẽ ngay sau cây xăng bên phải',
        location: const GeoPoint(latitude: 10.7706, longitude: 106.6600),
        approachBearing: 0,
        exitBearing: 90,
        roadName: 'Tô Hiến Thành',
        images: [
          LandmarkImageInfo(
            imageId: 'mock-img-q10-1',
            source: LandmarkImageSource.teamSeed,
            url: 'asset://assets/images/landmark_petrolimex_q10.png',
            attribution: '© Mapillary · minh họa',
            urlExpiresAt: expiresAt,
            offlineAllowed: false,
          ),
        ],
      ),
      const EnrichedTurnCue(
        maneuverId: 'q10-turn-2',
        cueId: 'mock-cue-q10-2',
        landmarkId: 'mock-lm-q10-2',
        landmarkNameVi: 'Cổng ĐH Bách Khoa – Lý Thường Kiệt',
        instructionVi: 'Rẽ trái vào cổng ĐH Bách Khoa',
        location: GeoPoint(latitude: 10.7720, longitude: 106.6602),
        approachBearing: 90,
        exitBearing: 0,
        roadName: 'Lý Thường Kiệt',
        images: [],
        serverFallbackReason: LandmarkFallbackReason.missingImage,
      ),
    ];
  }

  @override
  Future<List<EnrichedHazard>> fetchViewportHazards(
    GeoBounds bounds, {
    required String dataMode,
  }) async {
    if (simulatedDelay > Duration.zero) await Future<void>.delayed(simulatedDelay);
    final all = [...q10PrimaryHazards, ...q10AlternativeHazards, ...dhqgHazards];
    return [
      for (final h in all)
        if (h.location.latitude >= bounds.minLat - 0.05 &&
            h.location.latitude <= bounds.maxLat + 0.05 &&
            h.location.longitude >= bounds.minLng - 0.05 &&
            h.location.longitude <= bounds.maxLng + 0.05)
          h,
    ];
  }

  @override
  Future<EnrichedSnapshotData> fetchRoutePreviewData(
    PlannedRouteOption route, {
    bool requestOnlineImages = true,
  }) async {
    if (simulatedDelay > Duration.zero) await Future<void>.delayed(simulatedDelay);
    final hazards = route.routeRevision.contains('dhqg')
        ? dhqgHazards
        : (route.isAlternative ? q10AlternativeHazards : q10PrimaryHazards);
    final cues = sampleTurnCuesFor(route.routeRevision);
    return EnrichedSnapshotData(
      hazards: hazards,
      turnCues: cues,
      cueFallbackReasons: const {},
      warnings: requestOnlineImages ? const [] : const ['NO_OFFLINE_IMAGE'],
    );
  }

  @override
  Future<Map<String, List<LandmarkImageInfo>>> fetchOnlineLandmarkImages(
    String landmarkId, {
    required String dataMode,
  }) async {
    return const {};
  }

  @override
  void close() {}
}
