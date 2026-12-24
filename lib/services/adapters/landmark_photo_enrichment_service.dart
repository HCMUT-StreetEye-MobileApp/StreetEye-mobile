import 'dart:async';
import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import '../../models/p1_landmark_models.dart';
import '../../models/p1_route_models.dart';
import '../radar/geofence_engine.dart';

class _KartaViewCandidate {
  const _KartaViewCandidate({
    required this.id,
    required this.location,
    required this.fieldOfView,
    required this.heading,
    required this.lowThumbUrl,
    required this.procUrl,
    required this.shotDate,
    required this.distanceMeters,
  });

  final String id;
  final GeoPoint location;
  final int fieldOfView;
  final double? heading;
  final String? lowThumbUrl;
  final String? procUrl;
  final DateTime? shotDate;
  final double distanceMeters;

  bool get is360 => fieldOfView >= 350;
}

/// Enriches route maneuvers strictly with **real road-level & 360° panorama
/// street imagery** from KartaView 2.0 (`api.kartaview.org` + `cdn.kartaview.org`).
///
/// Design principles:
/// - **Zero irrelevant photos:** No Wikipedia/Wikimedia tourist buildings, logos,
///   or unrelated landmarks — if a turn has no eligible street-level capture, it
///   stays clean text-only guidance (TASK-06 fallback).
/// - **Priority 1:** True 360° road panoramas (`fieldOfView >= 350`) within 140 m.
/// - **Priority 2:** Forward-facing dashcam street photos within 100 m whose
///   heading aligns within `±60°` of the maneuver's `approachBearing`.
/// - **Never overwrites** usable images already returned by P5 backend.
/// - Zero API key required; serves JPEGs via `cdn.kartaview.org/pr:sharp/<b64url>`
///   with full CORS support (`ACAO: *`).
class LandmarkPhotoEnrichmentService {
  LandmarkPhotoEnrichmentService({
    http.Client? client,
    this.timeout = const Duration(seconds: 7),
    this.maxManeuversPerRoute = 12,
    this.minSpacingMeters = 150,
    this.batchSize = 4,
    this.max360RadiusMeters = 140,
    this.maxDashcamRadiusMeters = 100,
    this.maxHeadingDiffDeg = 60,
  }) : _client = client ?? http.Client();

  final http.Client _client;
  final Duration timeout;
  final int maxManeuversPerRoute;
  final double minSpacingMeters;
  final int batchSize;
  final double max360RadiusMeters;
  final double maxDashcamRadiusMeters;
  final double maxHeadingDiffDeg;

  final Map<String, List<_KartaViewCandidate>> _gridCache = {};
  final Map<String, Future<List<_KartaViewCandidate>>> _inFlightGrid = {};

  Map<String, String>? get _headers =>
      kIsWeb ? null : const {'User-Agent': 'StreetEyeMobile/1.0 (HCMUT CO3043)'};

  String _gridKey(GeoPoint pt) =>
      '${pt.latitude.toStringAsFixed(4)}_${pt.longitude.toStringAsFixed(4)}';

  /// Wraps a raw `storageXX.openstreetcam.org` URL inside KartaView's CORS-enabled
  /// CDN proxy (`https://cdn.kartaview.org/pr:sharp/<base64url-without-padding>`).
  static String buildCdnUrl(String rawStorageUrl) {
    final trimmed = rawStorageUrl.trim();
    if (trimmed.isEmpty) return '';
    final uri = Uri.tryParse(trimmed);
    if (uri != null && uri.host == 'cdn.kartaview.org') {
      return trimmed;
    }
    final encoded =
        base64Url.encode(utf8.encode(trimmed)).replaceAll('=', '');
    return 'https://cdn.kartaview.org/pr:sharp/$encoded';
  }

  /// Enriches [existingCues] with genuine road-level / 360° street photos.
  /// Streams partial updates via [onBatchUpdate] after each batch completes.
  Future<List<EnrichedTurnCue>> enrichRouteCues({
    required PlannedRouteOption route,
    required List<EnrichedTurnCue> existingCues,
    bool isOffline = false,
    void Function(List<EnrichedTurnCue> partial)? onBatchUpdate,
  }) async {
    if (isOffline || route.maneuvers.isEmpty) return existingCues;

    final now = DateTime.now().toUtc();
    final cueById = <String, EnrichedTurnCue>{
      for (final c in existingCues) c.maneuverId: c,
    };

    final selected = selectKeyManeuvers(route.maneuvers);
    final toFetch = <RouteManeuver>[];
    for (final m in selected) {
      final existing = cueById[m.maneuverId];
      if (existing != null &&
          existing.selectUsableImage(isOffline: false, now: now) != null) {
        continue; // Never overwrite P5 backend images
      }
      toFetch.add(m);
    }

    final foundById = <String, LandmarkImageInfo>{};
    for (var i = 0; i < toFetch.length; i += batchSize) {
      final batch = toFetch.sublist(
        i,
        (i + batchSize).clamp(0, toFetch.length),
      );
      var batchFoundAny = false;
      await Future.wait(batch.map((m) async {
        final candidates = await _fetchCandidates(m.location);
        final best = _selectBestStreetPhoto(
          candidates,
          maneuver: m,
          now: now,
        );
        if (best != null) {
          foundById[m.maneuverId] = best;
          batchFoundAny = true;
        }
      }));
      if (batchFoundAny && onBatchUpdate != null) {
        onBatchUpdate(_mergeResults(route, existingCues, foundById, now));
      }
    }

    return _mergeResults(route, existingCues, foundById, now);
  }

  List<EnrichedTurnCue> _mergeResults(
    PlannedRouteOption route,
    List<EnrichedTurnCue> existingCues,
    Map<String, LandmarkImageInfo> foundById,
    DateTime now,
  ) {
    final updated = <EnrichedTurnCue>[];
    final seenIds = <String>{};

    for (final cue in existingCues) {
      seenIds.add(cue.maneuverId);
      final found = foundById[cue.maneuverId];
      if (found != null &&
          cue.selectUsableImage(isOffline: false, now: now) == null) {
        // Keep clean road/turn name — never inject unrelated landmark titles.
        updated.add(EnrichedTurnCue(
          maneuverId: cue.maneuverId,
          landmarkNameVi: cue.roadName ?? cue.landmarkNameVi,
          instructionVi: cue.instructionVi,
          location: cue.location,
          approachBearing: cue.approachBearing,
          exitBearing: cue.exitBearing,
          bearingToleranceDeg: cue.bearingToleranceDeg,
          cueId: cue.cueId,
          landmarkId: cue.landmarkId,
          roadName: cue.roadName,
          images: [found],
        ));
      } else {
        updated.add(cue);
      }
    }

    for (final m in route.maneuvers) {
      if (seenIds.contains(m.maneuverId)) continue;
      final found = foundById[m.maneuverId];
      if (found != null) {
        updated.add(EnrichedTurnCue(
          maneuverId: m.maneuverId,
          landmarkNameVi: m.roadName ?? m.instructionVi,
          instructionVi: m.instructionVi,
          location: m.location,
          approachBearing: m.approachBearing ?? 0,
          exitBearing: m.exitBearing,
          roadName: m.roadName,
          images: [found],
        ));
      }
    }

    return updated;
  }

  LandmarkImageInfo? _selectBestStreetPhoto(
    List<_KartaViewCandidate> rawCandidates, {
    required RouteManeuver maneuver,
    required DateTime now,
  }) {
    if (rawCandidates.isEmpty) return null;

    final scored360 = <_KartaViewCandidate>[];
    final scoredDashcam = <({_KartaViewCandidate candidate, double headingDiff})>[];

    for (final c in rawCandidates) {
      final rawUrl = c.lowThumbUrl ?? c.procUrl;
      if (rawUrl == null || rawUrl.isEmpty) continue;

      final dist = GeofenceEngine.haversineMeters(
        maneuver.location.latitude,
        maneuver.location.longitude,
        c.location.latitude,
        c.location.longitude,
      );

      if (c.is360) {
        if (dist <= max360RadiusMeters) {
          scored360.add(c);
        }
        continue;
      }

      // Regular dashcam: strict radius + heading alignment against maneuver approachBearing
      if (dist > maxDashcamRadiusMeters || c.heading == null) continue;
      final diff = maneuver.approachBearing != null
          ? GeofenceEngine.angularDifference(c.heading!, maneuver.approachBearing!)
          : 0.0;
      if (diff <= maxHeadingDiffDeg) {
        scoredDashcam.add((candidate: c, headingDiff: diff));
      }
    }

    if (scored360.isNotEmpty) {
      scored360.sort((a, b) {
        final da = GeofenceEngine.haversineMeters(
          maneuver.location.latitude,
          maneuver.location.longitude,
          a.location.latitude,
          a.location.longitude,
        );
        final db = GeofenceEngine.haversineMeters(
          maneuver.location.latitude,
          maneuver.location.longitude,
          b.location.latitude,
          b.location.longitude,
        );
        final distCmp = da.compareTo(db);
        if (distCmp.abs() > 0 && (da - db).abs() > 25) return distCmp;
        final ta = a.shotDate?.millisecondsSinceEpoch ?? 0;
        final tb = b.shotDate?.millisecondsSinceEpoch ?? 0;
        return tb.compareTo(ta);
      });
      return _toImageInfo(scored360.first, now);
    }

    if (scoredDashcam.isNotEmpty) {
      scoredDashcam.sort((a, b) {
        final da = GeofenceEngine.haversineMeters(
          maneuver.location.latitude,
          maneuver.location.longitude,
          a.candidate.location.latitude,
          a.candidate.location.longitude,
        );
        final db = GeofenceEngine.haversineMeters(
          maneuver.location.latitude,
          maneuver.location.longitude,
          b.candidate.location.latitude,
          b.candidate.location.longitude,
        );
        final scoreA = da + a.headingDiff * 1.2;
        final scoreB = db + b.headingDiff * 1.2;
        return scoreA.compareTo(scoreB);
      });
      return _toImageInfo(scoredDashcam.first.candidate, now);
    }

    return null;
  }

  static LandmarkImageInfo _toImageInfo(_KartaViewCandidate c, DateTime now) {
    final fastRaw = c.lowThumbUrl ?? c.procUrl!;
    final cdnFast = buildCdnUrl(fastRaw);
    final cdnFull = (c.procUrl != null && c.procUrl!.isNotEmpty)
        ? buildCdnUrl(c.procUrl!)
        : null;
    return LandmarkImageInfo(
      imageId: 'kartaview::${c.id}',
      source: LandmarkImageSource.kartaview,
      url: cdnFast,
      fullResUrl: cdnFull,
      isPanorama360: c.is360,
      compassAngle: c.heading,
      attribution: c.is360
          ? '© KartaView 360° · Street View'
          : '© KartaView · Ảnh mặt đường',
      urlExpiresAt: now.add(const Duration(hours: 6)),
      offlineAllowed: false,
    );
  }

  /// Picks up to [maxManeuversPerRoute] representative maneuvers, always
  /// including the final destination maneuver and spacing turns >= [minSpacingMeters].
  List<RouteManeuver> selectKeyManeuvers(List<RouteManeuver> maneuvers) {
    if (maneuvers.isEmpty) return const [];
    if (maneuvers.length <= maxManeuversPerRoute) return List.of(maneuvers);

    final last = maneuvers.last;
    final candidates = maneuvers.sublist(0, maneuvers.length - 1);
    final spaced = <RouteManeuver>[];
    for (final m in candidates) {
      final farFromLast = GeofenceEngine.haversineMeters(
            m.location.latitude,
            m.location.longitude,
            last.location.latitude,
            last.location.longitude,
          ) >=
          minSpacingMeters;
      if (!farFromLast) continue;
      if (spaced.isEmpty ||
          GeofenceEngine.haversineMeters(
                spaced.last.location.latitude,
                spaced.last.location.longitude,
                m.location.latitude,
                m.location.longitude,
              ) >=
              minSpacingMeters) {
        spaced.add(m);
      }
    }

    final budget = (maxManeuversPerRoute - 1).clamp(0, spaced.length);
    final chosen = <RouteManeuver>[];
    if (budget > 0 && spaced.isNotEmpty) {
      if (spaced.length <= budget) {
        chosen.addAll(spaced);
      } else {
        final step = (spaced.length - 1) / (budget - 1 == 0 ? 1 : budget - 1);
        for (var i = 0; i < budget; i++) {
          final idx = budget == 1
              ? 0
              : (i * step).round().clamp(0, spaced.length - 1);
          final candidate = spaced[idx];
          if (!chosen.any((c) => c.maneuverId == candidate.maneuverId)) {
            chosen.add(candidate);
          }
        }
      }
    }
    chosen.add(last);
    return chosen;
  }

  Future<List<_KartaViewCandidate>> _fetchCandidates(GeoPoint point) {
    final key = _gridKey(point);
    final cached = _gridCache[key];
    if (cached != null) return Future.value(cached);
    final inFlight = _inFlightGrid[key];
    if (inFlight != null) return inFlight;

    final future = () async {
      try {
        final uri = Uri.https('api.kartaview.org', '/2.0/photo/', {
          'lat': point.latitude.toStringAsFixed(6),
          'lng': point.longitude.toStringAsFixed(6),
          'radius': max360RadiusMeters.round().toString(),
        });
        final resp = await _client.get(uri, headers: _headers).timeout(timeout);
        if (resp.statusCode != 200) {
          _gridCache[key] = const [];
          return const <_KartaViewCandidate>[];
        }
        final decoded = jsonDecode(utf8.decode(resp.bodyBytes));
        final parsed = _parseKartaViewResponse(decoded, point);
        _gridCache[key] = parsed;
        return parsed;
      } on Object {
        _gridCache[key] = const [];
        return const <_KartaViewCandidate>[];
      }
    }();
    _inFlightGrid[key] = future;
    return future.whenComplete(() => _inFlightGrid.remove(key));
  }

  static List<_KartaViewCandidate> _parseKartaViewResponse(
    Object? raw,
    GeoPoint origin,
  ) {
    if (raw is! Map || raw['result'] is! Map) return const [];
    final data = (raw['result'] as Map)['data'];
    if (data is! List) return const [];

    final out = <_KartaViewCandidate>[];
    for (final entry in data) {
      if (entry is! Map) continue;
      final id = entry['id']?.toString().trim() ?? '';
      if (id.isEmpty) continue;

      final lat = _parseDouble(entry['lat']);
      final lng = _parseDouble(entry['lng']);
      if (lat == null || lng == null) continue;

      final fov = _parseDouble(entry['fieldOfView'])?.round() ?? 0;
      final heading = _parseDouble(entry['heading']);
      final lth = entry['fileurlLTh']?.toString().trim();
      final proc = entry['fileurlProc']?.toString().trim();
      if ((lth == null || lth.isEmpty) && (proc == null || proc.isEmpty)) {
        continue;
      }

      DateTime? shotDate;
      final rawDate = entry['shotDate']?.toString().trim();
      if (rawDate != null && rawDate.isNotEmpty) {
        shotDate = DateTime.tryParse(rawDate.replaceFirst(' ', 'T'));
      }

      final dist = GeofenceEngine.haversineMeters(
        origin.latitude,
        origin.longitude,
        lat,
        lng,
      );

      out.add(_KartaViewCandidate(
        id: id,
        location: GeoPoint(latitude: lat, longitude: lng),
        fieldOfView: fov,
        heading: heading,
        lowThumbUrl: (lth != null && lth.isNotEmpty) ? lth : null,
        procUrl: (proc != null && proc.isNotEmpty) ? proc : null,
        shotDate: shotDate,
        distanceMeters: dist,
      ));
    }
    return out;
  }

  static double? _parseDouble(Object? raw) {
    if (raw is num) return raw.toDouble();
    if (raw is String) return double.tryParse(raw.trim());
    return null;
  }

  void close() => _client.close();
}
