import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import '../../models/p1_route_models.dart';
import '../radar/geofence_engine.dart';

/// Destination search, reverse-geocoding & turn-by-turn routing abstraction for P1 (TASK-01).
abstract interface class RoutePlannerService {
  List<DestinationPlace> get pilotPresets;
  Future<List<DestinationPlace>> searchDestinations(String query);
  Future<DestinationPlace> reverseGeocode(GeoPoint point);
  Future<List<PlannedRouteOption>> planRoutes({
    required GeoPoint origin,
    required String originLabel,
    required DestinationPlace destination,
    required String dataMode,
  });
  void close();
}

/// Curated pilot destinations matching Assignment 2 Figma (Quận 10 & ĐHQG TP.HCM)
/// and backend `demo.json` coordinates.
abstract final class StreetEyePilotData {
  static const GeoPoint defaultQ10Origin =
      GeoPoint(latitude: 10.7642, longitude: 106.6562);
  static const GeoPoint defaultDhqgOrigin =
      GeoPoint(latitude: 10.8800, longitude: 106.7980);

  static const List<DestinationPlace> presets = [
    DestinationPlace(
      id: 'dest-hcmut-cs1',
      name: 'Trường ĐH Bách Khoa – Cơ sở 1',
      address: '268 Lý Thường Kiệt, Quận 10, TP.HCM',
      location: GeoPoint(latitude: 10.7726, longitude: 106.6602),
      regionKey: 'q10',
      isPilotPreset: true,
    ),
    DestinationPlace(
      id: 'dest-hcmut-cs2-dhqg',
      name: 'Khu đô thị ĐHQG TP.HCM – ĐH Bách Khoa CS2',
      address: 'Đông Hòa, Dĩ An, Khu đô thị ĐHQG TP.HCM',
      location: GeoPoint(latitude: 10.8820, longitude: 106.8000),
      regionKey: 'dhqg',
      isPilotPreset: true,
    ),
    DestinationPlace(
      id: 'dest-to-hien-thanh',
      name: 'Ngã tư Tô Hiến Thành – Thành Thái',
      address: 'Phường 14, Quận 10, TP.HCM',
      location: GeoPoint(latitude: 10.7718, longitude: 106.6620),
      regionKey: 'q10',
      isPilotPreset: true,
    ),
    DestinationPlace(
      id: 'dest-ky-tuc-xa-khu-a',
      name: 'Ký túc xá Khu A – ĐHQG TP.HCM',
      address: 'Linh Trung, Thủ Đức, TP.HCM',
      location: GeoPoint(latitude: 10.8784, longitude: 106.8062),
      regionKey: 'dhqg',
      isPilotPreset: true,
    ),
  ];

  /// Offline-safe demo routes so the rider can always test & navigate pilot zones.
  static List<PlannedRouteOption> fallbackRoutesFor({
    required DestinationPlace destination,
    required String originLabel,
    required String dataMode,
    bool isOfflineFallback = true,
  }) {
    if (destination.regionKey == 'dhqg') {
      return [
        PlannedRouteOption(
          id: 'route-dhqg-primary',
          routeRevision: 'demo-dhqg-1',
          label: 'Tuyến chính ĐHQG',
          summaryNote: 'Tuyến minh họa khu đô thị ĐHQG TP.HCM',
          distanceMeters: 440,
          durationSeconds: 300,
          originLabel: originLabel,
          destination: destination,
          dataMode: dataMode,
          isOfflineFallback: isOfflineFallback,
          geometry: const [
            GeoPoint(latitude: 10.8800, longitude: 106.7980),
            GeoPoint(latitude: 10.8800, longitude: 106.7990),
            GeoPoint(latitude: 10.8800, longitude: 106.8000),
            GeoPoint(latitude: 10.8810, longitude: 106.8000),
            GeoPoint(latitude: 10.8820, longitude: 106.8000),
          ],
          maneuvers: const [
            RouteManeuver(
              maneuverId: 'turn-1',
              location: GeoPoint(latitude: 10.8800, longitude: 106.8000),
              instructionVi: 'Rẽ trái tại mốc minh họa ĐHQG',
              roadName: 'Đường nội khu ĐHQG',
              approachBearing: 90,
              exitBearing: 0,
              distanceFromStartMeters: 220,
              segmentDistanceMeters: 220,
              afterTurnDistanceMeters: 220,
            ),
          ],
        ),
      ];
    }

    // Default Quận 10 pair matching Figma v0.3 (`route.png`: 15 phút vs 17 phút tránh ngập).
    return [
      PlannedRouteOption(
        id: 'route-q10-primary',
        routeRevision: 'demo-q10-1',
        label: 'Tuyến nhanh nhất',
        summaryNote: 'Qua Lý Thường Kiệt · Tô Hiến Thành',
        distanceMeters: 5100,
        durationSeconds: 15 * 60,
        originLabel: originLabel,
        destination: destination,
        dataMode: dataMode,
        isOfflineFallback: isOfflineFallback,
        geometry: const [
          GeoPoint(latitude: 10.7682, longitude: 106.6580),
          GeoPoint(latitude: 10.7700, longitude: 106.6580),
          GeoPoint(latitude: 10.7700, longitude: 106.6590),
          GeoPoint(latitude: 10.7700, longitude: 106.6600),
          GeoPoint(latitude: 10.7710, longitude: 106.6600),
          GeoPoint(latitude: 10.7720, longitude: 106.6600),
          GeoPoint(latitude: 10.7726, longitude: 106.6602),
        ],
        maneuvers: const [
          RouteManeuver(
            maneuverId: 'q10-turn-1',
            location: GeoPoint(latitude: 10.7700, longitude: 106.6600),
            instructionVi: 'Rẽ phải vào Tô Hiến Thành',
            roadName: 'Tô Hiến Thành',
            approachBearing: 90,
            exitBearing: 0,
            distanceFromStartMeters: 310,
            segmentDistanceMeters: 310,
            afterTurnDistanceMeters: 220,
          ),
          RouteManeuver(
            maneuverId: 'q10-turn-2',
            location: GeoPoint(latitude: 10.7720, longitude: 106.6600),
            instructionVi: 'Rẽ trái vào cổng ĐH Bách Khoa',
            roadName: 'Lý Thường Kiệt',
            approachBearing: 0,
            exitBearing: 270,
            distanceFromStartMeters: 530,
            segmentDistanceMeters: 220,
            afterTurnDistanceMeters: 80,
          ),
        ],
      ),
      PlannedRouteOption(
        id: 'route-q10-avoid-flood',
        routeRevision: 'demo-q10-alt-1',
        label: 'Tuyến khác · 17 phút',
        summaryNote: 'Tránh điểm ngập, thêm 2 phút',
        distanceMeters: 5600,
        durationSeconds: 17 * 60,
        originLabel: originLabel,
        destination: destination,
        dataMode: dataMode,
        isAlternative: true,
        isOfflineFallback: isOfflineFallback,
        geometry: const [
          GeoPoint(latitude: 10.7682, longitude: 106.6580),
          GeoPoint(latitude: 10.7685, longitude: 106.6612),
          GeoPoint(latitude: 10.7708, longitude: 106.6618),
          GeoPoint(latitude: 10.7726, longitude: 106.6602),
        ],
        maneuvers: const [
          RouteManeuver(
            maneuverId: 'q10-alt-turn-1',
            location: GeoPoint(latitude: 10.7685, longitude: 106.6612),
            instructionVi: 'Rẽ trái vào đường 3 Tháng 2',
            roadName: '3 Tháng 2',
            approachBearing: 90,
            exitBearing: 10,
            distanceFromStartMeters: 350,
            segmentDistanceMeters: 350,
            afterTurnDistanceMeters: 420,
          ),
        ],
      ),
    ];
  }
}

/// Live planner backed by OSRM + Nominatim (zero API key) with offline fallback.
class OsrmRoutePlannerService implements RoutePlannerService {
  OsrmRoutePlannerService({
    required this.osrmBaseUrl,
    this.useMockOnly = false,
    http.Client? client,
    this.timeout = const Duration(seconds: 12),
  }) : _client = client ?? http.Client();

  final String osrmBaseUrl;
  final bool useMockOnly;
  final http.Client _client;
  final Duration timeout;

  /// Avoid forbidden `User-Agent` header on Flutter Web (prevents CORS preflight failures).
  Map<String, String>? get _geocoderHeaders =>
      kIsWeb ? null : const {'User-Agent': 'StreetEyeMobile/1.0 (HCMUT CO3043)'};

  @override
  List<DestinationPlace> get pilotPresets => StreetEyePilotData.presets;

  @override
  Future<List<DestinationPlace>> searchDestinations(String query) async {
    final normalized = query.trim().toLowerCase();
    if (normalized.isEmpty) return pilotPresets;

    final localMatches = [
      for (final place in pilotPresets)
        if (place.name.toLowerCase().contains(normalized) ||
            place.address.toLowerCase().contains(normalized))
          place,
    ];

    if (useMockOnly || normalized.length < 2) {
      return localMatches;
    }

    // Primary: Photon (Komoot OSM geocoder) — fast, zero API key, full CORS support.
    try {
      final uri = Uri.https('photon.komoot.io', '/api/', {
        'q': query.trim(),
        'lat': '10.7726',
        'lon': '106.6602',
        'limit': '7',
        'lang': 'default',
      });
      final response = await _client
          .get(uri, headers: _geocoderHeaders)
          .timeout(const Duration(seconds: 8));

      if (response.statusCode == 200) {
        final raw = jsonDecode(utf8.decode(response.bodyBytes));
        final parsed = _parsePhotonFeatures(raw);
        if (parsed.isNotEmpty) {
          return [...localMatches, ...parsed];
        }
      }
    } on Object {
      // Fall through cleanly to local matches when offline.
    }

    return localMatches;
  }

  @override
  Future<DestinationPlace> reverseGeocode(GeoPoint point) async {
    final fallbackName =
        'Điểm đã chọn (${point.latitude.toStringAsFixed(4)}, ${point.longitude.toStringAsFixed(4)})';
    final fallbackPlace = DestinationPlace(
      id: 'pin-${point.latitude.toStringAsFixed(5)}-${point.longitude.toStringAsFixed(5)}',
      name: fallbackName,
      address:
          'Tọa độ ${point.latitude.toStringAsFixed(5)}, ${point.longitude.toStringAsFixed(5)}',
      location: point,
      regionKey: _inferRegionKey(point.latitude, point.longitude),
    );

    if (useMockOnly) return fallbackPlace;

    try {
      final uri = Uri.https('photon.komoot.io', '/reverse', {
        'lat': point.latitude.toStringAsFixed(6),
        'lon': point.longitude.toStringAsFixed(6),
        'lang': 'default',
      });
      final response = await _client
          .get(uri, headers: _geocoderHeaders)
          .timeout(const Duration(seconds: 6));

      if (response.statusCode == 200) {
        final raw = jsonDecode(utf8.decode(response.bodyBytes));
        final parsed = _parsePhotonFeatures(raw, overrideLocation: point);
        if (parsed.isNotEmpty) {
          return parsed.first;
        }
      }
    } on Object {
      // Keep coordinate label cleanly if reverse geocoding fails.
    }

    return fallbackPlace;
  }

  List<DestinationPlace> _parsePhotonFeatures(
    Object? raw, {
    GeoPoint? overrideLocation,
  }) {
    if (raw is! Map || raw['features'] is! List) return const [];
    final results = <DestinationPlace>[];
    for (final feature in raw['features'] as List) {
      if (feature is! Map) continue;
      final props = feature['properties'];
      final geom = feature['geometry'];
      if (props is! Map || geom is! Map || geom['coordinates'] is! List) {
        continue;
      }
      final coords = geom['coordinates'] as List;
      if (coords.length < 2 || coords[0] is! num || coords[1] is! num) {
        continue;
      }
      final point = overrideLocation ??
          GeoPoint(
            longitude: (coords[0] as num).toDouble(),
            latitude: (coords[1] as num).toDouble(),
          );

      final name = props['name']?.toString().trim() ?? '';
      final house = props['housenumber']?.toString().trim() ?? '';
      final street = props['street']?.toString().trim() ?? '';
      final district = props['district']?.toString().trim() ?? '';
      final city = props['city']?.toString().trim() ?? '';

      final streetFull = house.isNotEmpty && street.isNotEmpty
          ? '$house $street'
          : street;
      final title = name.isNotEmpty
          ? name
          : (streetFull.isNotEmpty
              ? streetFull
              : (district.isNotEmpty ? district : city));
      if (title.isEmpty) continue;

      final addressParts = <String>[
        if (streetFull.isNotEmpty && streetFull != title) streetFull,
        if (district.isNotEmpty && district != title) district,
        if (city.isNotEmpty && city != title) city,
      ];
      final address = addressParts.isNotEmpty
          ? addressParts.join(', ')
          : '${point.latitude.toStringAsFixed(5)}, ${point.longitude.toStringAsFixed(5)}';

      results.add(DestinationPlace(
        id: 'osm-${props['osm_id'] ?? '${point.latitude}_${point.longitude}'}',
        name: title,
        address: address,
        location: point,
        regionKey: _inferRegionKey(point.latitude, point.longitude),
      ));
    }
    return results;
  }

  @override
  Future<List<PlannedRouteOption>> planRoutes({
    required GeoPoint origin,
    required String originLabel,
    required DestinationPlace destination,
    required String dataMode,
  }) async {
    if (useMockOnly) {
      return StreetEyePilotData.fallbackRoutesFor(
        destination: destination,
        originLabel: originLabel,
        dataMode: dataMode,
        isOfflineFallback: false,
      );
    }

    final straightMeters = GeofenceEngine.haversineMeters(
      origin.latitude,
      origin.longitude,
      destination.location.latitude,
      destination.location.longitude,
    );
    if (straightMeters < 15) {
      return [
        PlannedRouteOption(
          id: 'arrived-${destination.id}',
          routeRevision: 'arrived-${destination.id}',
          label: 'Đã ở ngay điểm đến',
          summaryNote: 'Bạn đang đứng sát vị trí đã chọn',
          distanceMeters: straightMeters.clamp(1, 15),
          durationSeconds: 30,
          geometry: [origin, destination.location],
          maneuvers: [
            RouteManeuver(
              maneuverId: 'arrive-0',
              location: destination.location,
              instructionVi: 'Bạn đã đến ${destination.name}',
              roadName: destination.name,
            ),
          ],
          originLabel: originLabel,
          destination: destination,
          dataMode: dataMode,
        ),
      ];
    }

    try {
      final coords =
          '${origin.longitude},${origin.latitude};${destination.location.longitude},${destination.location.latitude}';
      final uri = Uri.parse(osrmBaseUrl)
          .resolve('/route/v1/driving/$coords')
          .replace(queryParameters: {
        'alternatives': 'true',
        'overview': 'full',
        'geometries': 'geojson',
        'steps': 'true',
      });

      final response = await _client.get(uri).timeout(timeout);
      if (response.statusCode != 200) {
        throw Exception('OSRM HTTP ${response.statusCode}');
      }
      final body = jsonDecode(utf8.decode(response.bodyBytes));
      if (body is! Map || body['routes'] is! List) {
        throw const FormatException('Unexpected OSRM response');
      }

      final parsedEntries = <({PlannedRouteOption route, Map<String, double> roadDistances})>[];
      final rawRoutes = body['routes'] as List;
      for (var i = 0; i < rawRoutes.length && i < 2; i++) {
        final r = rawRoutes[i];
        if (r is! Map) continue;
        final parsed = _parseOsrmRoute(
          r,
          index: i,
          originLabel: originLabel,
          destination: destination,
          dataMode: dataMode,
        );
        if (parsed != null) parsedEntries.add(parsed);
      }

      if (parsedEntries.isNotEmpty) {
        return _withDistinctViaSummaries(parsedEntries);
      }
    } on Object {
      // Fall back to curated demo routes when offline or OSRM unavailable.
    }

    return StreetEyePilotData.fallbackRoutesFor(
      destination: destination,
      originLabel: originLabel,
      dataMode: dataMode,
      isOfflineFallback: true,
    );
  }

  ({PlannedRouteOption route, Map<String, double> roadDistances})? _parseOsrmRoute(
    Map raw, {
    required int index,
    required String originLabel,
    required DestinationPlace destination,
    required String dataMode,
  }) {
    final geom = raw['geometry'];
    if (geom is! Map || geom['coordinates'] is! List) return null;
    final rawCoords = geom['coordinates'] as List;
    final points = <GeoPoint>[];
    for (final c in rawCoords) {
      if (c is List && c.length >= 2 && c[0] is num && c[1] is num) {
        points.add(GeoPoint(
          longitude: (c[0] as num).toDouble(),
          latitude: (c[1] as num).toDouble(),
        ));
      }
    }
    if (points.length < 2) return null;

    // Respect P5 backend limit: max_route_points = 2000.
    final thinned = _thinPoints(points, maxPoints: 1800);

    final maneuvers = <RouteManeuver>[];
    var cumulativeDist = 0.0;
    var prevStepDistance = 0.0;
    final roadDistances = <String, double>{};
    final legs = raw['legs'];
    if (legs is List) {
      var stepCounter = 0;
      for (final leg in legs) {
        if (leg is! Map || leg['steps'] is! List) continue;
        for (final step in leg['steps'] as List) {
          if (step is! Map) continue;
          final maneuver = step['maneuver'];
          if (maneuver is! Map || maneuver['location'] is! List) continue;
          final mLoc = maneuver['location'] as List;
          if (mLoc.length < 2 || mLoc[0] is! num || mLoc[1] is! num) continue;
          final roadName = step['name']?.toString().trim();
          final stepDist = (step['distance'] as num?)?.toDouble() ?? 0;
          if (roadName != null && roadName.isNotEmpty) {
            roadDistances[roadName] = (roadDistances[roadName] ?? 0) + stepDist;
          }
          final bearingBefore = (maneuver['bearing_before'] as num?)?.toDouble();
          final bearingAfter = (maneuver['bearing_after'] as num?)?.toDouble();
          final type = maneuver['type']?.toString() ?? '';
          final modifier = maneuver['modifier']?.toString() ?? '';

          if (type != 'depart' && maneuvers.length < 180) {
            stepCounter++;
            final instruction = _buildInstructionVi(
              type: type,
              modifier: modifier,
              roadName: roadName,
              bearingBefore: bearingBefore,
              bearingAfter: bearingAfter,
              destinationName: destination.name,
            );
            maneuvers.add(RouteManeuver(
              maneuverId: 'osrm-${destination.id}-r$index-m$stepCounter',
              location: GeoPoint(
                longitude: (mLoc[0] as num).toDouble(),
                latitude: (mLoc[1] as num).toDouble(),
              ),
              instructionVi: instruction,
              roadName: (roadName != null && roadName.isNotEmpty) ? roadName : null,
              approachBearing: bearingBefore,
              exitBearing: bearingAfter,
              distanceFromStartMeters: cumulativeDist,
              segmentDistanceMeters: prevStepDistance,
              afterTurnDistanceMeters: stepDist,
            ));
          }
          cumulativeDist += stepDist;
          prevStepDistance = stepDist;
        }
      }
    }

    final distanceMeters = (raw['distance'] as num?)?.toDouble() ?? cumulativeDist;
    final durationSeconds = ((raw['duration'] as num?)?.toDouble() ?? 600).round();
    final sortedRoads = roadDistances.entries.toList()
      ..sort((a, b) => b.value.compareTo(a.value));
    final viaSummary = sortedRoads.take(2).map((e) => e.key).join(' · ');

    return (
      route: PlannedRouteOption(
        id: 'osrm-${destination.id}-$index',
        routeRevision:
            'osrm-${destination.regionKey}-${destination.id}-r$index-${distanceMeters.round()}',
        label: index == 0 ? 'Tuyến nhanh nhất' : 'Tuyến thay thế',
        summaryNote: viaSummary.isNotEmpty
            ? 'Qua $viaSummary'
            : (index == 0 ? 'Tuyến đề xuất từ bản đồ' : 'Lộ trình thay thế'),
        distanceMeters: distanceMeters,
        durationSeconds: durationSeconds,
        geometry: thinned,
        maneuvers: maneuvers,
        originLabel: originLabel,
        destination: destination,
        dataMode: dataMode,
        isAlternative: index > 0,
      ),
      roadDistances: roadDistances,
    );
  }

  List<PlannedRouteOption> _withDistinctViaSummaries(
    List<({PlannedRouteOption route, Map<String, double> roadDistances})> entries,
  ) {
    if (entries.length < 2) return [entries.first.route];

    final out = <PlannedRouteOption>[];
    for (var i = 0; i < entries.length; i++) {
      final current = entries[i];
      final otherRoads = <String>{};
      for (var j = 0; j < entries.length; j++) {
        if (i == j) continue;
        otherRoads.addAll(entries[j].roadDistances.keys);
      }

      final uniqueRoads = current.roadDistances.entries
          .where((e) => !otherRoads.contains(e.key))
          .toList()
        ..sort((a, b) => b.value.compareTo(a.value));

      final chosen = uniqueRoads.isNotEmpty
          ? uniqueRoads.take(2).map((e) => e.key).toList()
          : (current.roadDistances.entries.toList()
                ..sort((a, b) => b.value.compareTo(a.value)))
              .take(2)
              .map((e) => e.key)
              .toList();

      final summary = chosen.isNotEmpty
          ? 'Qua ${chosen.join(' · ')}'
          : current.route.summaryNote;
      final r = current.route;
      out.add(PlannedRouteOption(
        id: r.id,
        routeRevision: r.routeRevision,
        label: r.label,
        summaryNote: summary,
        distanceMeters: r.distanceMeters,
        durationSeconds: r.durationSeconds,
        geometry: r.geometry,
        maneuvers: r.maneuvers,
        originLabel: r.originLabel,
        destination: r.destination,
        dataMode: r.dataMode,
        isAlternative: r.isAlternative,
        isOfflineFallback: r.isOfflineFallback,
      ));
    }
    return out;
  }

  String _buildInstructionVi({
    required String type,
    required String modifier,
    required String? roadName,
    required double? bearingBefore,
    required double? bearingAfter,
    required String destinationName,
  }) {
    if (type == 'arrive') return 'Đến $destinationName';
    final hasRoad = roadName != null && roadName.isNotEmpty;
    if (type == 'roundabout' || type == 'rotary') {
      return hasRoad
          ? 'Vào vòng xoay rồi rẽ vào $roadName'
          : 'Vào vòng xoay theo lộ trình';
    }
    final action = switch (modifier) {
      'uturn' => 'Quay đầu',
      'sharp right' => 'Ngoặt phải',
      'right' => 'Rẽ phải',
      'slight right' => 'Chếch phải',
      'slight left' => 'Chếch trái',
      'left' => 'Rẽ trái',
      'sharp left' => 'Ngoặt trái',
      'straight' => 'Đi thẳng',
      _ => TurnDirection.fromBearings(bearingBefore, bearingAfter).labelVi,
    };
    return hasRoad ? '$action vào $roadName' : action;
  }

  List<GeoPoint> _thinPoints(List<GeoPoint> input, {required int maxPoints}) {
    if (input.length <= maxPoints) return input;
    final stride = (input.length / (maxPoints - 1)).ceil();
    final out = <GeoPoint>[];
    for (var i = 0; i < input.length; i += stride) {
      out.add(input[i]);
    }
    if (out.last != input.last) out.add(input.last);
    return out;
  }

  String _inferRegionKey(double lat, double lng) {
    final distQ10 = math.pow(lat - 10.77, 2) + math.pow(lng - 106.66, 2);
    final distDhqg = math.pow(lat - 10.88, 2) + math.pow(lng - 106.80, 2);
    if (distQ10 < 0.0025) return 'q10';
    if (distDhqg < 0.0025) return 'dhqg';
    return 'custom';
  }

  @override
  void close() => _client.close();
}
