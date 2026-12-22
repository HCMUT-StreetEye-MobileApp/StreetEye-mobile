import '../../models/p1_hazard_models.dart';
import '../../models/p1_landmark_models.dart';
import '../../models/p1_route_models.dart';
import '../offline/route_snapshot.dart';

/// Parsed result extracted defensively from P5 `RouteSnapshot` JSON.
class EnrichedSnapshotData {
  const EnrichedSnapshotData({
    required this.hazards,
    required this.turnCues,
    required this.cueFallbackReasons,
    required this.warnings,
    this.skippedMalformedHazards = 0,
    this.skippedMalformedCues = 0,
  });

  final List<EnrichedHazard> hazards;
  final List<EnrichedTurnCue> turnCues;
  final Map<String, LandmarkFallbackReason> cueFallbackReasons;
  final List<String> warnings;
  final int skippedMalformedHazards;
  final int skippedMalformedCues;

  bool get hasOfflineImageWarning =>
      warnings.contains('NO_OFFLINE_IMAGE') ||
      warnings.contains('LANDMARK_IMAGES_UNAVAILABLE');
}

/// Defensively parses raw backend JSON without mutating P3/P4's core models.
///
/// Rationale: P4 stores the entire raw JSON inside `RouteSnapshot.json`.
/// By enriching through this adapter, P1 gets `images[]`, `attribution`,
/// `cue_fallbacks`, `status`, `confidence_score`, and `photos` while keeping
/// `radar_models.dart` and P4's SQLite tests untouched.
abstract final class SnapshotEnrichmentAdapter {
  /// Parses a full `RouteSnapshot` (or raw snapshot JSON map) safely.
  static EnrichedSnapshotData parseSnapshotJson(
    Object? rawPayload, {
    List<RouteManeuver> plannedManeuvers = const [],
    String? apiBaseUrl,
  }) {
    if (rawPayload is! Map) {
      return const EnrichedSnapshotData(
        hazards: [],
        turnCues: [],
        cueFallbackReasons: {},
        warnings: [],
      );
    }

    final json = Map<String, dynamic>.from(rawPayload);
    final hazards = <EnrichedHazard>[];
    var skippedHazards = 0;

    final rawHazards = json['hazards'];
    if (rawHazards is List) {
      for (final item in rawHazards) {
        final parsed = parseHazard(item, apiBaseUrl: apiBaseUrl);
        if (parsed != null) {
          hazards.add(parsed);
        } else {
          skippedHazards++;
        }
      }
    }

    final fallbackMap = <String, LandmarkFallbackReason>{};
    final rawFallbacks = json['cue_fallbacks'];
    if (rawFallbacks is List) {
      for (final item in rawFallbacks) {
        if (item is! Map) continue;
        final id = item['maneuver_id'];
        final reason = item['reason'];
        if (id is String && id.isNotEmpty) {
          fallbackMap[id] = switch (reason) {
            'MISSING_BEARING' => LandmarkFallbackReason.missingBearing,
            _ => LandmarkFallbackReason.noEligibleCue,
          };
        }
      }
    }

    final turnCues = <EnrichedTurnCue>[];
    var skippedCues = 0;
    final matchedManeuverIds = <String>{};

    final maneuverLookup = {
      for (final m in plannedManeuvers) m.maneuverId: m,
    };

    final rawCues = json['turn_cues'];
    if (rawCues is List) {
      for (final item in rawCues) {
        final parsed = parseMatchedCue(
          item,
          maneuverLookup: maneuverLookup,
          apiBaseUrl: apiBaseUrl,
        );
        if (parsed != null) {
          turnCues.add(parsed);
          matchedManeuverIds.add(parsed.maneuverId);
        } else {
          skippedCues++;
        }
      }
    }

    // For maneuvers reported in `cue_fallbacks` (or unmatched), synthesize
    // text-only cues from the planned route maneuver so rider still gets guidance.
    for (final m in plannedManeuvers) {
      if (matchedManeuverIds.contains(m.maneuverId)) continue;
      final reason = fallbackMap[m.maneuverId] ??
          LandmarkFallbackReason.noEligibleCue;
      turnCues.add(EnrichedTurnCue(
        maneuverId: m.maneuverId,
        landmarkNameVi: m.roadName ?? m.direction.labelVi,
        instructionVi: m.instructionVi,
        location: m.location,
        approachBearing: m.approachBearing ?? 0,
        exitBearing: m.exitBearing,
        roadName: m.roadName,
        images: const [],
        serverFallbackReason: reason,
      ));
    }

    final warnings = <String>[];
    final rawWarnings = json['warnings'];
    if (rawWarnings is List) {
      for (final w in rawWarnings) {
        if (w is String && w.isNotEmpty) warnings.add(w);
      }
    }

    return EnrichedSnapshotData(
      hazards: hazards,
      turnCues: turnCues,
      cueFallbackReasons: fallbackMap,
      warnings: warnings,
      skippedMalformedHazards: skippedHazards,
      skippedMalformedCues: skippedCues,
    );
  }

  static EnrichedSnapshotData fromRouteSnapshot(
    RouteSnapshot snapshot, {
    List<RouteManeuver> plannedManeuvers = const [],
    String? apiBaseUrl,
  }) =>
      parseSnapshotJson(
        snapshot.json,
        plannedManeuvers: plannedManeuvers,
        apiBaseUrl: apiBaseUrl,
      );

  /// Parses `GET /api/v1/hazards` response payload defensively.
  static List<EnrichedHazard> parseHazardListResponse(
    Object? rawPayload, {
    String? apiBaseUrl,
  }) {
    if (rawPayload is! Map) return const [];
    final list = rawPayload['hazards'];
    if (list is! List) return const [];
    final result = <EnrichedHazard>[];
    for (final item in list) {
      final parsed = parseHazard(item, apiBaseUrl: apiBaseUrl);
      if (parsed != null) result.add(parsed);
    }
    return result;
  }

  /// Parses a single `Hazard` object. Returns `null` if ID or coordinates are invalid.
  static EnrichedHazard? parseHazard(Object? raw, {String? apiBaseUrl}) {
    if (raw is! Map) return null;
    final id = raw['hazard_id'];
    if (id is! String || id.trim().isEmpty) return null;

    final loc = _parsePosition(raw['location']);
    if (loc == null) return null;

    final photos = <HazardEvidencePhoto>[];
    final rawPhotos = raw['photos'];
    if (rawPhotos is List) {
      for (final p in rawPhotos) {
        if (p is! Map) continue;
        final reportId = p['report_id'];
        final photoNo = p['photo_no'];
        final rawUrl = p['url'];
        if (reportId is String &&
            photoNo is num &&
            rawUrl is String &&
            rawUrl.trim().isNotEmpty) {
          photos.add(HazardEvidencePhoto(
            reportId: reportId,
            photoNo: photoNo.toInt(),
            url: _resolveUrl(rawUrl, apiBaseUrl),
            caption: p['caption'] is String ? p['caption'] as String : null,
            urlExpiresAt: _parseDate(p['url_expires_at']),
          ));
        }
      }
    }

    final status = raw['status'] is String
        ? raw['status'] as String
        : (raw['warning_label'] == 'unverified' ? 'pending' : 'active');

    return EnrichedHazard(
      id: id,
      category: HazardCategory.parse(
        raw['hazard_type'] is String ? raw['hazard_type'] as String : null,
      ),
      severity: raw['severity'] is String ? raw['severity'] as String : 'unknown',
      location: loc,
      alertEligible: raw['alert_eligible'] == true,
      status: status,
      warningLabel:
          raw['warning_label'] is String ? raw['warning_label'] as String : null,
      roadRef: raw['road_ref'] is String ? raw['road_ref'] as String : null,
      directionBearing: _parseNum(raw['direction_bearing']),
      confidenceScore: _parseNum(raw['confidence_score']),
      isDisputed: raw['is_disputed'] == true,
      lastObservedAt: _parseDate(raw['last_observed_at']),
      expiresAt: _parseDate(raw['expires_at']),
      photos: photos,
    );
  }

  /// Parses one `{ maneuver_id, cue: {...} }` entry from `RouteSnapshot.turn_cues`.
  static EnrichedTurnCue? parseMatchedCue(
    Object? raw, {
    Map<String, RouteManeuver> maneuverLookup = const {},
    String? apiBaseUrl,
  }) {
    if (raw is! Map) return null;
    final maneuverId = raw['maneuver_id'];
    final cue = raw['cue'];
    if (maneuverId is! String || maneuverId.isEmpty || cue is! Map) {
      return null;
    }

    final loc = _parsePosition(cue['turn_location']);
    if (loc == null) return null;

    final approach = _parseNum(cue['approach_bearing']);
    if (approach == null) return null;

    final images = parseLandmarkImages(cue['images'], apiBaseUrl: apiBaseUrl);
    final planned = maneuverLookup[maneuverId];

    final landmarkName = (cue['landmark_name_vi'] is String &&
            (cue['landmark_name_vi'] as String).trim().isNotEmpty)
        ? (cue['landmark_name_vi'] as String).trim()
        : (planned?.roadName ?? 'Ngã rẽ phía trước');

    final instruction = (cue['instruction_vi'] is String &&
            (cue['instruction_vi'] as String).trim().isNotEmpty)
        ? (cue['instruction_vi'] as String).trim()
        : (planned?.instructionVi ?? 'Chuẩn bị chuyển hướng');

    return EnrichedTurnCue(
      maneuverId: maneuverId,
      cueId: cue['cue_id'] is String ? cue['cue_id'] as String : null,
      landmarkId:
          cue['landmark_id'] is String ? cue['landmark_id'] as String : null,
      landmarkNameVi: landmarkName,
      instructionVi: instruction,
      location: loc,
      approachBearing: approach,
      exitBearing: _parseNum(cue['exit_bearing']) ?? planned?.exitBearing,
      bearingToleranceDeg: _parseNum(cue['bearing_tolerance_deg']) ?? 30,
      roadName: planned?.roadName,
      images: images,
    );
  }

  /// Parses `GET /api/v1/landmarks/:id` response -> map of `cue_id` to `images`.
  static Map<String, List<LandmarkImageInfo>> parseLandmarkDetailImages(
    Object? rawPayload, {
    String? apiBaseUrl,
  }) {
    if (rawPayload is! Map) return const {};
    final rawCues = rawPayload['turn_cues'];
    if (rawCues is! List) return const {};
    final map = <String, List<LandmarkImageInfo>>{};
    for (final cue in rawCues) {
      if (cue is! Map) continue;
      final cueId = cue['cue_id'];
      if (cueId is! String || cueId.isEmpty) continue;
      map[cueId] = parseLandmarkImages(cue['images'], apiBaseUrl: apiBaseUrl);
    }
    return map;
  }

  static List<LandmarkImageInfo> parseLandmarkImages(
    Object? rawList, {
    String? apiBaseUrl,
  }) {
    if (rawList is! List) return const [];
    final images = <LandmarkImageInfo>[];
    for (final item in rawList) {
      if (item is! Map) continue;
      final rawUrl = item['url'];
      if (rawUrl is! String || rawUrl.trim().isEmpty) continue;
      final imageId =
          item['image_id'] is String ? item['image_id'] as String : rawUrl;
      final attribution = (item['attribution'] is String &&
              (item['attribution'] as String).trim().isNotEmpty)
          ? (item['attribution'] as String).trim()
          : 'StreetEye';
      images.add(LandmarkImageInfo(
        imageId: imageId,
        source: LandmarkImageSource.parse(
          item['image_source'] is String ? item['image_source'] as String : null,
        ),
        url: _resolveUrl(rawUrl, apiBaseUrl),
        attribution: attribution,
        displayOrder: (_parseNum(item['display_order']) ?? 1).toInt(),
        urlExpiresAt: _parseDate(item['url_expires_at']),
        offlineAllowed: item['offline_allowed'] == true,
        offlineExpiresAt: _parseDate(item['offline_expires_at']),
        compassAngle: _parseNum(item['compass_angle']),
      ));
    }
    images.sort((a, b) => a.displayOrder.compareTo(b.displayOrder));
    return images;
  }

  static GeoPoint? _parsePosition(Object? raw) {
    if (raw is! Map) return null;
    final lat = _parseNum(raw['latitude']);
    final lng = _parseNum(raw['longitude']);
    if (lat == null || lng == null) return null;
    if (!lat.isFinite || !lng.isFinite) return null;
    if (lat < -90 || lat > 90 || lng < -180 || lng > 180) return null;
    return GeoPoint(latitude: lat, longitude: lng);
  }

  static double? _parseNum(Object? raw) {
    if (raw is num && raw.isFinite) return raw.toDouble();
    return null;
  }

  static DateTime? _parseDate(Object? raw) {
    if (raw is! String || raw.trim().isEmpty) return null;
    return DateTime.tryParse(raw);
  }

  static String _resolveUrl(String url, String? apiBaseUrl) {
    final trimmed = url.trim();
    if (trimmed.startsWith('http://') || trimmed.startsWith('https://')) {
      return trimmed;
    }
    if (apiBaseUrl != null && trimmed.startsWith('/')) {
      return Uri.parse(apiBaseUrl).resolve(trimmed).toString();
    }
    return trimmed;
  }
}
