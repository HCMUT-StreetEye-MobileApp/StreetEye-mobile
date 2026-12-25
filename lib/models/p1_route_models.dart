import '../services/offline/route_snapshot.dart';

/// Simple geographic coordinate (WGS84).
class GeoPoint {
  const GeoPoint({required this.latitude, required this.longitude});

  final double latitude;
  final double longitude;

  /// Converts to GeoJSON `[longitude, latitude]` tuple expected by P5 backend.
  List<double> toGeoJson() => [longitude, latitude];

  @override
  bool operator ==(Object other) =>
      other is GeoPoint &&
      other.latitude == latitude &&
      other.longitude == longitude;

  @override
  int get hashCode => Object.hash(latitude, longitude);
}

/// Geographic bounding box for fitting map camera with padding.
class GeoBounds {
  const GeoBounds({
    required this.minLat,
    required this.minLng,
    required this.maxLat,
    required this.maxLng,
  });

  final double minLat;
  final double minLng;
  final double maxLat;
  final double maxLng;

  factory GeoBounds.fromPoints(List<GeoPoint> points) {
    assert(points.isNotEmpty, 'GeoBounds requires at least one point');
    var minLat = points.first.latitude;
    var maxLat = points.first.latitude;
    var minLng = points.first.longitude;
    var maxLng = points.first.longitude;
    for (final p in points.skip(1)) {
      if (p.latitude < minLat) minLat = p.latitude;
      if (p.latitude > maxLat) maxLat = p.latitude;
      if (p.longitude < minLng) minLng = p.longitude;
      if (p.longitude > maxLng) maxLng = p.longitude;
    }
    return GeoBounds(
      minLat: minLat,
      minLng: minLng,
      maxLat: maxLat,
      maxLng: maxLng,
    );
  }

  GeoPoint get center => GeoPoint(
        latitude: (minLat + maxLat) / 2,
        longitude: (minLng + maxLng) / 2,
      );
}

/// Searchable destination inside or near the pilot regions (Quận 10, ĐHQG TP.HCM).
class DestinationPlace {
  const DestinationPlace({
    required this.id,
    required this.name,
    required this.address,
    required this.location,
    required this.regionKey,
    this.isPilotPreset = false,
  });

  final String id;
  final String name;
  final String address;
  final GeoPoint location;

  /// Matches backend `demo.json` regions (`q10`, `dhqg`) or `custom`.
  final String regionKey;
  final bool isPilotPreset;
}

/// Turn direction icon classification for clear glanceable turn cues.
enum TurnDirection {
  straight,
  slightLeft,
  left,
  sharpLeft,
  slightRight,
  right,
  sharpRight,
  uTurn,
  arrive;

  /// Derives a turn direction from approach and exit bearings (0..360° clockwise from North).
  static TurnDirection fromBearings(double? approach, double? exit) {
    if (approach == null || exit == null) return TurnDirection.straight;
    final delta = ((exit - approach + 540) % 360) - 180; // [-180, 180)
    if (delta.abs() <= 20) return TurnDirection.straight;
    if (delta > 20 && delta < 60) return TurnDirection.slightRight;
    if (delta >= 60 && delta <= 135) return TurnDirection.right;
    if (delta > 135 && delta < 165) return TurnDirection.sharpRight;
    if (delta < -20 && delta > -60) return TurnDirection.slightLeft;
    if (delta <= -60 && delta >= -135) return TurnDirection.left;
    if (delta < -135 && delta > -165) return TurnDirection.sharpLeft;
    return TurnDirection.uTurn;
  }

  String get labelVi => switch (this) {
        TurnDirection.straight => 'Đi thẳng',
        TurnDirection.slightLeft => 'Chếch trái',
        TurnDirection.left => 'Rẽ trái',
        TurnDirection.sharpLeft => 'Ngoặt trái',
        TurnDirection.slightRight => 'Chếch phải',
        TurnDirection.right => 'Rẽ phải',
        TurnDirection.sharpRight => 'Ngoặt phải',
        TurnDirection.uTurn => 'Quay đầu',
        TurnDirection.arrive => 'Đến điểm đến',
      };
}

/// One maneuver along a planned route, sent to `POST /api/v1/route-snapshots`.
class RouteManeuver {
  const RouteManeuver({
    required this.maneuverId,
    required this.location,
    required this.instructionVi,
    this.roadName,
    this.approachBearing,
    this.exitBearing,
    this.distanceFromStartMeters = 0,
    this.segmentDistanceMeters = 0,
    this.afterTurnDistanceMeters = 0,
    this.isArrival = false,
  });

  final String maneuverId;
  final GeoPoint location;
  final String instructionVi;
  final String? roadName;
  final double? approachBearing;
  final double? exitBearing;
  final double distanceFromStartMeters;

  /// Distance traveled from the previous maneuver / trip start to reach this turn.
  final double segmentDistanceMeters;

  /// Distance traveled along the road immediately after completing this turn.
  final double afterTurnDistanceMeters;

  /// The end of the route. Its bearings say nothing about a turn: OSRM always
  /// sends 0 as the exit bearing here.
  final bool isArrival;

  TurnDirection get direction => isArrival
      ? TurnDirection.arrive
      : TurnDirection.fromBearings(approachBearing, exitBearing);

  Map<String, dynamic> toApiJson() => {
        'maneuver_id': maneuverId,
        'location': {
          'longitude': location.longitude,
          'latitude': location.latitude,
        },
        if (approachBearing != null) 'approach_bearing': approachBearing,
        if (exitBearing != null) 'exit_bearing': exitBearing,
      };
}

/// A candidate route shown in Route Preview (supports primary vs alternative route comparison).
class PlannedRouteOption {
  const PlannedRouteOption({
    required this.id,
    required this.routeRevision,
    required this.label,
    required this.summaryNote,
    required this.distanceMeters,
    required this.durationSeconds,
    required this.geometry,
    required this.maneuvers,
    required this.originLabel,
    required this.destination,
    this.dataMode = 'demo',
    this.isAlternative = false,
    this.isOfflineFallback = false,
  });

  final String id;
  final String routeRevision;
  final String label;
  final String summaryNote;
  final double distanceMeters;
  final int durationSeconds;
  final List<GeoPoint> geometry;
  final List<RouteManeuver> maneuvers;
  final String originLabel;
  final DestinationPlace destination;
  final String dataMode;
  final bool isAlternative;
  final bool isOfflineFallback;

  int get durationMinutes => (durationSeconds / 60).ceil().clamp(1, 999);
  double get distanceKm => distanceMeters / 1000.0;

  GeoBounds get bounds => GeoBounds.fromPoints(geometry);

  /// Converts into P4's [RouteRequest] contract for `RouteSyncService.startRoute`.
  RouteRequest toRouteRequest() => RouteRequest(
        routeRevision: routeRevision,
        dataMode: dataMode,
        coordinates: [for (final p in geometry) p.toGeoJson()],
        maneuvers: [for (final m in maneuvers) m.toApiJson()],
      );
}
