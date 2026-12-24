import 'dart:async';
import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import '../../models/p1_landmark_models.dart';
import '../../models/p1_route_models.dart';
import '../radar/geofence_engine.dart';

class _BundledLandmarkEntry {
  const _BundledLandmarkEntry({
    required this.id,
    required this.nameVi,
    required this.assetPath,
    required this.location,
    required this.attribution,
    this.radiusMeters = 350,
  });

  final String id;
  final String nameVi;
  final String assetPath;
  final GeoPoint location;
  final String attribution;
  final double radiusMeters;
}

/// Enriches route maneuvers with real geotagged HCMC street landmark photos:
/// 1. Never overwrites usable images already returned by P5 backend.
/// 2. Matches bundled local CC-BY-SA HCMC landmark JPEGs (`offlineAllowed: true`)
///    within 350 m — instant load & works even offline.
/// 3. Falls back to live Vietnamese Wikipedia / Wikimedia Commons GeoSearch
///    (`origin=*`, exact `thumburl` verbatim, no `User-Agent` header on Web)
///    for up to [maxManeuversPerRoute] turns (>= [minSpacingMeters] apart),
///    streaming progressive updates via `onBatchUpdate`.
class LandmarkPhotoEnrichmentService {
  LandmarkPhotoEnrichmentService({
    http.Client? client,
    this.timeout = const Duration(seconds: 6),
    this.maxManeuversPerRoute = 16,
    this.minSpacingMeters = 120,
    this.batchSize = 4,
    this.enableBundledCatalog = true,
  }) : _client = client ?? http.Client();

  final http.Client _client;
  final Duration timeout;
  final int maxManeuversPerRoute;
  final double minSpacingMeters;
  final int batchSize;
  final bool enableBundledCatalog;

  final Map<String, LandmarkImageInfo?> _gridCache = {};
  final Map<String, Future<({LandmarkImageInfo image, String landmarkName})?>>
      _inFlightGrid = {};

  /// Real CC-BY-SA HCMC landmark photos bundled locally under `assets/images/landmarks/`.
  static const List<_BundledLandmarkEntry> _bundledHcmcLandmarks = [
    _BundledLandmarkEntry(
      id: 'ben_thanh_market',
      nameVi: 'Chợ Bến Thành',
      assetPath: 'assets/images/landmarks/ben_thanh_market.jpg',
      location: GeoPoint(latitude: 10.7725, longitude: 106.6980),
      attribution: '© Wikipedia · CC BY-SA (offline)',
      radiusMeters: 300,
    ),
    _BundledLandmarkEntry(
      id: 'quach_thi_trang',
      nameVi: 'Công trường Quách Thị Trang',
      assetPath: 'assets/images/landmarks/quach_thi_trang.jpg',
      location: GeoPoint(latitude: 10.7718, longitude: 106.6976),
      attribution: '© Wikipedia · CC BY-SA (offline)',
      radiusMeters: 250,
    ),
    _BundledLandmarkEntry(
      id: 'bv_saigon_le_loi',
      nameVi: 'Bệnh viện Đa khoa Sài Gòn · Lê Lợi',
      assetPath: 'assets/images/landmarks/bv_saigon_le_loi.jpg',
      location: GeoPoint(latitude: 10.7729, longitude: 106.6997),
      attribution: '© Wikipedia · CC BY-SA (offline)',
      radiusMeters: 250,
    ),
    _BundledLandmarkEntry(
      id: 'bao_tang_tphcm',
      nameVi: 'Bảo tàng Thành phố Hồ Chí Minh',
      assetPath: 'assets/images/landmarks/bao_tang_tphcm.jpg',
      location: GeoPoint(latitude: 10.7760, longitude: 106.6997),
      attribution: '© Wikipedia · CC BY-SA (offline)',
      radiusMeters: 350,
    ),
    _BundledLandmarkEntry(
      id: 'nha_hat_ben_thanh',
      nameVi: 'Nhà hát Bến Thành',
      assetPath: 'assets/images/landmarks/nha_hat_ben_thanh.jpg',
      location: GeoPoint(latitude: 10.7769, longitude: 106.7009),
      attribution: '© Wikipedia · CC BY-SA (offline)',
      radiusMeters: 350,
    ),
    _BundledLandmarkEntry(
      id: 'landmark_81',
      nameVi: 'Landmark 81 · Cầu Sài Gòn',
      assetPath: 'assets/images/landmarks/landmark_81.jpg',
      location: GeoPoint(latitude: 10.7950, longitude: 106.7218),
      attribution: '© Wikipedia · CC BY-SA (offline)',
      radiusMeters: 650,
    ),
    _BundledLandmarkEntry(
      id: 'nguyen_thi_minh_khai',
      nameVi: 'Nguyễn Thị Minh Khai · Bình Thạnh',
      assetPath: 'assets/images/landmarks/nguyen_thi_minh_khai.jpg',
      location: GeoPoint(latitude: 10.7925, longitude: 106.7071),
      attribution: '© Wikimedia Commons (offline)',
      radiusMeters: 450,
    ),
    _BundledLandmarkEntry(
      id: 'metro_line1_xalo',
      nameVi: 'Ga Thủ Đức · Xa lộ Hà Nội',
      assetPath: 'assets/images/landmarks/metro_line1_xalo.jpg',
      location: GeoPoint(latitude: 10.8461, longitude: 106.7720),
      attribution: '© Wikimedia Commons (offline)',
      radiusMeters: 500,
    ),
    _BundledLandmarkEntry(
      id: 'to_hien_thanh_q10',
      nameVi: 'Tô Hiến Thành · Quận 10',
      assetPath: 'assets/images/landmarks/to_hien_thanh_q10.jpg',
      location: GeoPoint(latitude: 10.7726, longitude: 106.6602),
      attribution: '© Wikimedia Commons (offline)',
      radiusMeters: 400,
    ),
    _BundledLandmarkEntry(
      id: 'dhqg_thu_duc',
      nameVi: 'Nhà Văn Hóa Sinh Viên · ĐHQG TP.HCM',
      assetPath: 'assets/images/landmarks/dhqg_thu_duc.jpg',
      location: GeoPoint(latitude: 10.8780, longitude: 106.8030),
      attribution: '© Wikimedia Commons (offline)',
      radiusMeters: 650,
    ),
  ];

  static const _rejectedExtensions = [
    '.svg',
    '.gif',
    '.pdf',
    '.tif',
    '.tiff',
    '.ogg',
    '.webm',
  ];
  static const _rejectedKeywords = [
    'logo',
    'flag',
    'coat',
    'map',
    'diagram',
    'symbol',
    'seal',
    'emblem',
    'blank',
    'inside',
    'interior',
    'portrait',
    'aero space',
    'bus',
    'học sinh',
    'icon',
    'stamp',
    'coin',
    'ticket',
  ];

  Map<String, String>? get _headers =>
      kIsWeb ? null : const {'User-Agent': 'StreetEyeMobile/1.0 (HCMUT CO3043)'};

  String _gridKey(GeoPoint pt) =>
      '${pt.latitude.toStringAsFixed(3)}_${pt.longitude.toStringAsFixed(3)}';

  /// Returns an enriched copy of [existingCues] where key turns missing photos
  /// gain bundled HCMC assets (instant, offline-safe) or live Wikimedia photos.
  ///
  /// When [onBatchUpdate] is provided, emits progressive merged snapshots after
  /// bundled matching and after each online batch so thumbnails stream in fast.
  Future<List<EnrichedTurnCue>> enrichRouteCues({
    required PlannedRouteOption route,
    required List<EnrichedTurnCue> existingCues,
    bool isOffline = false,
    void Function(List<EnrichedTurnCue> partial)? onBatchUpdate,
  }) async {
    if (route.maneuvers.isEmpty) return existingCues;

    final now = DateTime.now().toUtc();
    final cueById = <String, EnrichedTurnCue>{
      for (final c in existingCues) c.maneuverId: c,
    };

    final foundById =
        <String, ({LandmarkImageInfo image, String landmarkName})>{};

    // Pass 1: instant bundled local HCMC landmarks (works offline & online!)
    if (enableBundledCatalog) {
      for (final m in route.maneuvers) {
        final existing = cueById[m.maneuverId];
        if (existing != null &&
            existing.selectUsableImage(isOffline: false, now: now) != null) {
          continue;
        }
        final bundled = _matchBundledLandmark(m.location, now);
        if (bundled != null) {
          foundById[m.maneuverId] = bundled;
        }
      }
      if (foundById.isNotEmpty && onBatchUpdate != null) {
        onBatchUpdate(_mergeResults(route, existingCues, foundById, now));
      }
    }

    if (isOffline) {
      return _mergeResults(route, existingCues, foundById, now);
    }

    // Pass 2: online Wikimedia / vi.wikipedia GeoSearch for remaining key turns
    final selected = selectKeyManeuvers(route.maneuvers);
    final toFetch = <RouteManeuver>[];
    for (final m in selected) {
      if (foundById.containsKey(m.maneuverId)) continue;
      final existing = cueById[m.maneuverId];
      if (existing != null &&
          existing.selectUsableImage(isOffline: false, now: now) != null) {
        continue; // Never overwrite P5 backend images
      }
      toFetch.add(m);
    }

    for (var i = 0; i < toFetch.length; i += batchSize) {
      final batch = toFetch.sublist(
        i,
        (i + batchSize).clamp(0, toFetch.length),
      );
      var batchFoundAny = false;
      await Future.wait(batch.map((m) async {
        final result = await _lookupLandmarkPhoto(m.location);
        if (result != null) {
          foundById[m.maneuverId] = result;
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
    Map<String, ({LandmarkImageInfo image, String landmarkName})> foundById,
    DateTime now,
  ) {
    final updated = <EnrichedTurnCue>[];
    final seenIds = <String>{};

    for (final cue in existingCues) {
      seenIds.add(cue.maneuverId);
      final found = foundById[cue.maneuverId];
      if (found != null &&
          cue.selectUsableImage(isOffline: false, now: now) == null) {
        updated.add(EnrichedTurnCue(
          maneuverId: cue.maneuverId,
          landmarkNameVi: found.landmarkName,
          instructionVi: cue.instructionVi,
          location: cue.location,
          approachBearing: cue.approachBearing,
          exitBearing: cue.exitBearing,
          bearingToleranceDeg: cue.bearingToleranceDeg,
          cueId: cue.cueId,
          landmarkId: cue.landmarkId,
          roadName: cue.roadName,
          images: [found.image],
        ));
      } else if (cue.selectUsableImage(isOffline: false, now: now) == null &&
          _isQ10PilotIntersection(cue.location)) {
        updated.add(_withQ10Fallback(cue, now));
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
          landmarkNameVi: found.landmarkName,
          instructionVi: m.instructionVi,
          location: m.location,
          approachBearing: m.approachBearing ?? 0,
          exitBearing: m.exitBearing,
          roadName: m.roadName,
          images: [found.image],
        ));
      } else if (_isQ10PilotIntersection(m.location)) {
        updated.add(_withQ10Fallback(
          EnrichedTurnCue(
            maneuverId: m.maneuverId,
            landmarkNameVi: m.roadName ?? m.direction.labelVi,
            instructionVi: m.instructionVi,
            location: m.location,
            approachBearing: m.approachBearing ?? 0,
            exitBearing: m.exitBearing,
            roadName: m.roadName,
          ),
          now,
        ));
      }
    }

    return updated;
  }

  ({LandmarkImageInfo image, String landmarkName})? _matchBundledLandmark(
    GeoPoint point,
    DateTime now,
  ) {
    _BundledLandmarkEntry? best;
    var bestDist = double.infinity;
    for (final entry in _bundledHcmcLandmarks) {
      final d = GeofenceEngine.haversineMeters(
        point.latitude,
        point.longitude,
        entry.location.latitude,
        entry.location.longitude,
      );
      if (d <= entry.radiusMeters && d < bestDist) {
        bestDist = d;
        best = entry;
      }
    }
    if (best == null) return null;
    return (
      image: LandmarkImageInfo(
        imageId: 'asset::${best.id}',
        source: LandmarkImageSource.teamSeed,
        url: 'asset://${best.assetPath}',
        attribution: best.attribution,
        urlExpiresAt: now.add(const Duration(hours: 24)),
        offlineAllowed: true,
      ),
      landmarkName: best.nameVi,
    );
  }

  /// Picks up to [maxManeuversPerRoute] representative maneuvers, always
  /// including the final (destination) maneuver and spacing turns >= [minSpacingMeters].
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

  Future<({LandmarkImageInfo image, String landmarkName})?> _lookupLandmarkPhoto(
    GeoPoint point,
  ) {
    final key = _gridKey(point);
    if (_gridCache.containsKey(key)) {
      final cached = _gridCache[key];
      if (cached == null) return Future.value(null);
      return Future.value(
        (image: cached, landmarkName: _nameFromImageId(cached.imageId)),
      );
    }
    final inFlight = _inFlightGrid[key];
    if (inFlight != null) return inFlight;

    final future = () async {
      final wikiResult = await _queryViWikipedia(point);
      if (wikiResult != null) {
        _gridCache[key] = wikiResult.image;
        return wikiResult;
      }

      final commonsResult = await _queryWikimediaCommons(point);
      _gridCache[key] = commonsResult?.image;
      return commonsResult;
    }();
    _inFlightGrid[key] = future;
    return future.whenComplete(() => _inFlightGrid.remove(key));
  }

  Future<({LandmarkImageInfo image, String landmarkName})?> _queryViWikipedia(
    GeoPoint point,
  ) async {
    try {
      final uri = Uri.https('vi.wikipedia.org', '/w/api.php', {
        'action': 'query',
        'generator': 'geosearch',
        'ggscoord':
            '${point.latitude.toStringAsFixed(5)}|${point.longitude.toStringAsFixed(5)}',
        'ggsradius': '350',
        'ggslimit': '4',
        'prop': 'pageimages',
        'pithumbsize': '640',
        'format': 'json',
        'origin': '*',
      });
      final resp = await _client.get(uri, headers: _headers).timeout(timeout);
      if (resp.statusCode != 200) return null;

      final decoded = jsonDecode(utf8.decode(resp.bodyBytes));
      if (decoded is! Map || decoded['query'] is! Map) return null;
      final pages = (decoded['query'] as Map)['pages'];
      if (pages is! Map) return null;

      final ordered = pages.values.whereType<Map>().toList()
        ..sort((a, b) =>
            ((a['index'] as num?) ?? 999).compareTo((b['index'] as num?) ?? 999));

      for (final page in ordered) {
        final title = page['title']?.toString().trim() ?? '';
        final thumb = page['thumbnail'];
        if (title.isEmpty || thumb is! Map) continue;
        final src = thumb['source']?.toString().trim() ?? '';
        if (src.isEmpty || !_isAcceptableUrl(src, title)) continue;

        final now = DateTime.now().toUtc();
        return (
          image: LandmarkImageInfo(
            imageId: 'wiki::$title',
            source: LandmarkImageSource.teamSeed,
            url: src,
            attribution: '© Wikipedia · CC BY-SA',
            urlExpiresAt: now.add(const Duration(hours: 6)),
            offlineAllowed: false,
          ),
          landmarkName: title,
        );
      }
    } on Object {
      // Non-fatal: fall through to Commons / text fallback.
    }
    return null;
  }

  Future<({LandmarkImageInfo image, String landmarkName})?> _queryWikimediaCommons(
    GeoPoint point,
  ) async {
    try {
      final uri = Uri.https('commons.wikimedia.org', '/w/api.php', {
        'action': 'query',
        'generator': 'geosearch',
        'ggscoord':
            '${point.latitude.toStringAsFixed(5)}|${point.longitude.toStringAsFixed(5)}',
        'ggsradius': '250',
        'ggsnamespace': '6',
        'ggslimit': '5',
        'prop': 'imageinfo',
        'iiprop': 'url|mime',
        'iiurlwidth': '640',
        'format': 'json',
        'origin': '*',
      });
      final resp = await _client.get(uri, headers: _headers).timeout(timeout);
      if (resp.statusCode != 200) return null;

      final decoded = jsonDecode(utf8.decode(resp.bodyBytes));
      if (decoded is! Map || decoded['query'] is! Map) return null;
      final pages = (decoded['query'] as Map)['pages'];
      if (pages is! Map) return null;

      final ordered = pages.values.whereType<Map>().toList()
        ..sort((a, b) =>
            ((a['index'] as num?) ?? 999).compareTo((b['index'] as num?) ?? 999));

      for (final page in ordered) {
        final rawTitle = page['title']?.toString().trim() ?? '';
        final infos = page['imageinfo'];
        if (rawTitle.isEmpty || infos is! List || infos.isEmpty) continue;
        final info = infos.first;
        if (info is! Map) continue;

        final mime = info['mime']?.toString().toLowerCase() ?? '';
        if (mime != 'image/jpeg' && mime != 'image/webp') continue;

        final thumbUrl =
            (info['thumburl'] ?? info['url'])?.toString().trim() ?? '';
        if (thumbUrl.isEmpty || !_isAcceptableUrl(thumbUrl, rawTitle)) continue;

        final cleanedTitle = cleanCommonsTitle(rawTitle);
        final now = DateTime.now().toUtc();
        return (
          image: LandmarkImageInfo(
            imageId: 'commons::$cleanedTitle',
            source: LandmarkImageSource.teamSeed,
            url: thumbUrl,
            attribution: '© Wikimedia Commons',
            urlExpiresAt: now.add(const Duration(hours: 6)),
            offlineAllowed: false,
          ),
          landmarkName: cleanedTitle,
        );
      }
    } on Object {
      // Non-fatal: gracefully leave maneuver without photo.
    }
    return null;
  }

  static bool _isAcceptableUrl(String url, String title) {
    final uri = Uri.tryParse(url);
    if (uri == null || (uri.scheme != 'https' && uri.scheme != 'http')) {
      return false;
    }
    final pathLower = uri.path.toLowerCase();
    for (final ext in _rejectedExtensions) {
      if (pathLower.endsWith(ext)) return false;
    }
    final isPhotoExt = pathLower.endsWith('.jpg') ||
        pathLower.endsWith('.jpeg') ||
        pathLower.endsWith('.webp');
    if (!isPhotoExt) return false;

    final combined = '$title ${uri.path}'.toLowerCase();
    for (final kw in _rejectedKeywords) {
      if (combined.contains(kw)) return false;
    }
    return true;
  }

  static String cleanCommonsTitle(String rawTitle) {
    var s = rawTitle.trim();
    if (s.toLowerCase().startsWith('file:')) {
      s = s.substring(5);
    }
    s = s.replaceAll(RegExp(r'\.(jpg|jpeg|webp|png)$', caseSensitive: false), '');
    s = s.replaceAll(RegExp(r'\s*-\s*panoramio\s*$', caseSensitive: false), '');
    s = s.replaceAll(RegExp(r'\s*\(\d{4,}\)\s*$'), '');
    s = s.replaceAll('_', ' ').replaceAll(RegExp(r'\s{2,}'), ' ').trim();
    return s.isEmpty ? 'Ảnh mốc đường phố' : s;
  }

  static String _nameFromImageId(String imageId) {
    final idx = imageId.indexOf('::');
    return idx >= 0 ? imageId.substring(idx + 2) : imageId;
  }

  static bool _isQ10PilotIntersection(GeoPoint p) =>
      p.latitude >= 10.7695 &&
      p.latitude <= 10.7715 &&
      p.longitude >= 106.6590 &&
      p.longitude <= 106.6612;

  static EnrichedTurnCue _withQ10Fallback(EnrichedTurnCue cue, DateTime now) =>
      EnrichedTurnCue(
        maneuverId: cue.maneuverId,
        landmarkNameVi: 'Cây xăng Petrolimex bên phải',
        instructionVi: cue.instructionVi,
        location: cue.location,
        approachBearing: cue.approachBearing,
        exitBearing: cue.exitBearing,
        bearingToleranceDeg: cue.bearingToleranceDeg,
        cueId: cue.cueId,
        landmarkId: cue.landmarkId,
        roadName: cue.roadName,
        images: [
          LandmarkImageInfo(
            imageId: 'asset::q10-petrolimex',
            source: LandmarkImageSource.localDemo,
            url: 'asset://assets/images/landmark_petrolimex_q10.png',
            attribution: '© Ảnh mốc mẫu Q10',
            urlExpiresAt: now.add(const Duration(hours: 24)),
            offlineAllowed: true,
          ),
        ],
      );

  void close() => _client.close();
}
