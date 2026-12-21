import '../radar/radar_models.dart';

/// Body of `POST /api/v1/route-snapshots`. The route itself comes from the map (P1).
class RouteRequest {
  const RouteRequest({
    required this.routeRevision,
    required this.coordinates,
    this.maneuvers = const [],
    this.dataMode = 'demo',
  });

  /// Must change whenever the geometry changes.
  final String routeRevision;

  /// `[longitude, latitude]` pairs, in travel order.
  final List<List<double>> coordinates;

  /// `maneuver_id`, `location`, `approach_bearing`, `exit_bearing` as in the API.
  final List<Map<String, dynamic>> maneuvers;
  final String dataMode;

  bool isSameRoute(RouteRequest other) =>
      routeRevision == other.routeRevision && dataMode == other.dataMode;

  Map<String, dynamic> toJson() => {
        'data_mode': dataMode,
        'route_revision': routeRevision,
        'offline': true,
        'geometry': {'type': 'LineString', 'coordinates': coordinates},
        'maneuvers': maneuvers,
      };

  factory RouteRequest.fromJson(Map<String, dynamic> json) => RouteRequest(
        routeRevision: json['route_revision'] as String,
        dataMode: json['data_mode'] as String,
        coordinates: [
          for (final point in json['geometry']['coordinates'] as List)
            [for (final value in point as List) (value as num).toDouble()],
        ],
        maneuvers: [
          for (final m in json['maneuvers'] as List) Map<String, dynamic>.from(m as Map),
        ],
      );
}

/// Every hazard and turn cue along one route, as returned by the server.
class RouteSnapshot {
  RouteSnapshot._({
    required this.json,
    required this.routeRevision,
    required this.dataMode,
    required this.generatedAt,
    required this.expiresAt,
    required this.hazards,
    required this.turnCues,
  });

  /// Original payload, stored as is so the cache never loses a field.
  final Map<String, dynamic> json;
  final String routeRevision;
  final String dataMode;
  final DateTime generatedAt;
  final DateTime expiresAt;
  final List<HazardPoint> hazards;
  final List<TurnCuePoint> turnCues;

  bool isFor(RouteRequest request) =>
      routeRevision == request.routeRevision && dataMode == request.dataMode;

  /// Throws [FormatException] unless the payload is a complete, readable snapshot.
  factory RouteSnapshot.fromJson(Object? payload) {
    try {
      final json = payload as Map<String, dynamic>;
      if (json['complete'] != true) throw const FormatException('Incomplete snapshot');
      return RouteSnapshot._(
        json: json,
        routeRevision: json['route_revision'] as String,
        dataMode: json['data_mode'] as String,
        generatedAt: DateTime.parse(json['generated_at'] as String),
        expiresAt: DateTime.parse(json['expires_at'] as String),
        hazards: [
          for (final h in json['hazards'] as List)
            HazardPoint.fromJson(h as Map<String, dynamic>),
        ],
        turnCues: [
          for (final c in json['turn_cues'] as List)
            TurnCuePoint.fromJson(c as Map<String, dynamic>),
        ],
      );
    } on TypeError catch (e) {
      throw FormatException('Unexpected snapshot format: $e');
    } on NoSuchMethodError catch (e) {
      throw FormatException('Unexpected snapshot format: $e');
    }
  }
}

/// A snapshot together with the request that produced it and when it arrived.
class CachedRoute {
  CachedRoute({required this.request, required this.snapshot, required this.receivedAt});

  final RouteRequest request;
  final RouteSnapshot snapshot;

  /// Phone clock at the moment the snapshot arrived.
  final DateTime receivedAt;

  /// Expiry times use the server clock. Counting from [receivedAt] keeps them right
  /// on phones whose own clock is wrong.
  DateTime serverTime(DateTime phoneNow) =>
      snapshot.generatedAt.add(phoneNow.difference(receivedAt));

  Duration remaining(DateTime phoneNow) =>
      snapshot.expiresAt.difference(serverTime(phoneNow));

  bool isExpired(DateTime phoneNow) => remaining(phoneNow) <= Duration.zero;

  /// A hazard is usable until it or the snapshot expires, whichever comes first.
  List<HazardPoint> liveHazards(DateTime phoneNow) {
    if (isExpired(phoneNow)) return const [];
    final now = serverTime(phoneNow);
    return [
      for (final h in snapshot.hazards)
        if (h.expiresAt == null || now.isBefore(h.expiresAt!)) h,
    ];
  }

  List<TurnCuePoint> liveTurnCues(DateTime phoneNow) =>
      isExpired(phoneNow) ? const [] : snapshot.turnCues;
}
