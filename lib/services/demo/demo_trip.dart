import 'dart:async';
import 'dart:math';
import 'package:geolocator/geolocator.dart';
import '../../models/p1_hazard_models.dart';
import '../../models/p1_route_models.dart';
import '../radar/geofence_engine.dart';

/// A trip with a fixed route and sample hazards, to try the app without riding.
class DemoTrip {
  const DemoTrip({
    required this.route,
    required this.hazards,
    required this.bumpAtMeters,
    this.stop,
    this.weakGps,
  });

  final PlannedRouteOption route;

  /// Shown wherever the server has no hazard of its own, see [fillGaps].
  final List<EnrichedHazard> hazards;

  /// Distance along the route where the bike records one sample bump.
  final double bumpAtMeters;

  /// Where the bike waits, like at a red light.
  final ({double atMeters, Duration duration})? stop;

  /// Stretch where the GPS fixes are too inaccurate for guidance.
  final ({double fromMeters, double toMeters})? weakGps;

  static const _sampleIdPrefix = 'demo-sample-';

  /// Starts the destination name, so a saved demo trip can be told apart later.
  static const namePrefix = 'Demo · ';

  /// Sample hazards exist only in the app, so votes on them must not be sent.
  static bool isSampleHazard(String hazardId) => hazardId.startsWith(_sampleIdPrefix);

  /// Adds the sample hazards that [serverHazards] does not already cover. The
  /// server's demo hazards expire after a day, and the network may be down.
  List<EnrichedHazard> fillGaps(List<EnrichedHazard> serverHazards) => [
        ...serverHazards,
        for (final sample in hazards)
          if (!serverHazards.any((h) =>
              h.category == sample.category &&
              GeofenceEngine.haversineMeters(
                    h.location.latitude,
                    h.location.longitude,
                    sample.location.latitude,
                    sample.location.longitude,
                  ) <
                  40))
            sample,
      ];

  /// Bách Khoa gate to 300 Tô Hiến Thành. Same route and hazards as the `bk`
  /// region in the server's `data/demo.json`.
  static const q10 = DemoTrip(
    bumpAtMeters: 120,
    route: PlannedRouteOption(
      id: 'demo-trip-q10',
      routeRevision: 'demo-trip-q10-1',
      label: 'Chuyến demo',
      summaryNote: 'Qua Lý Thường Kiệt · Tô Hiến Thành',
      distanceMeters: 1292,
      durationSeconds: 180,
      originLabel: 'Cổng ĐH Bách Khoa, Lý Thường Kiệt',
      destination: DestinationPlace(
        id: 'demo-trip-q10',
        name: '${namePrefix}300 Tô Hiến Thành',
        address: 'Quận 10, TP.HCM',
        location: GeoPoint(latitude: 10.777263, longitude: 106.664659),
        regionKey: 'q10',
      ),
      geometry: _q10Geometry,
      maneuvers: _q10Maneuvers,
    ),
    hazards: _q10Hazards,
  );

  /// The same ride with a red light after the roadwork, then 25 seconds of weak
  /// GPS that end before the flood alert, to try a report saved for later.
  static const q10WeakGps = DemoTrip(
    bumpAtMeters: 120,
    stop: (atMeters: 560, duration: Duration(seconds: 10)),
    weakGps: (fromMeters: 610, toMeters: 785),
    route: PlannedRouteOption(
      id: 'demo-trip-q10-weak-gps',
      routeRevision: 'demo-trip-q10-weak-gps-1',
      label: 'Chuyến demo',
      summaryNote: 'Qua Lý Thường Kiệt · Tô Hiến Thành',
      distanceMeters: 1292,
      durationSeconds: 190,
      originLabel: 'Cổng ĐH Bách Khoa, Lý Thường Kiệt',
      destination: DestinationPlace(
        id: 'demo-trip-q10-weak-gps',
        name: '${namePrefix}GPS yếu · Tô Hiến Thành',
        address: 'Quận 10, TP.HCM',
        location: GeoPoint(latitude: 10.777263, longitude: 106.664659),
        regionKey: 'q10',
      ),
      geometry: _q10Geometry,
      maneuvers: _q10Maneuvers,
    ),
    hazards: _q10Hazards,
  );

  /// Every demo trip, in the order the search panel lists them.
  static const all = [q10, q10WeakGps];

  static const _q10Geometry = [
    GeoPoint(latitude: 10.772503, longitude: 106.65752),
    GeoPoint(latitude: 10.772475, longitude: 106.657528),
    GeoPoint(latitude: 10.772149, longitude: 106.657615),
    GeoPoint(latitude: 10.771702, longitude: 106.657751),
    GeoPoint(latitude: 10.77068, longitude: 106.658037),
    GeoPoint(latitude: 10.770422, longitude: 106.658116),
    GeoPoint(latitude: 10.770437, longitude: 106.658174),
    GeoPoint(latitude: 10.770573, longitude: 106.65841),
    GeoPoint(latitude: 10.771047, longitude: 106.658926),
    GeoPoint(latitude: 10.771957, longitude: 106.659918),
    GeoPoint(latitude: 10.772137, longitude: 106.660119),
    GeoPoint(latitude: 10.772305, longitude: 106.660306),
    GeoPoint(latitude: 10.772546, longitude: 106.660565),
    GeoPoint(latitude: 10.77269, longitude: 106.660685),
    GeoPoint(latitude: 10.773615, longitude: 106.661423),
    GeoPoint(latitude: 10.773844, longitude: 106.661602),
    GeoPoint(latitude: 10.774025, longitude: 106.661744),
    GeoPoint(latitude: 10.774189, longitude: 106.661865),
    GeoPoint(latitude: 10.774491, longitude: 106.662089),
    GeoPoint(latitude: 10.774572, longitude: 106.662149),
    GeoPoint(latitude: 10.774826, longitude: 106.662337),
    GeoPoint(latitude: 10.775926, longitude: 106.663168),
    GeoPoint(latitude: 10.776236, longitude: 106.663402),
    GeoPoint(latitude: 10.776383, longitude: 106.663513),
    GeoPoint(latitude: 10.776465, longitude: 106.663587),
    GeoPoint(latitude: 10.776883, longitude: 106.664156),
    GeoPoint(latitude: 10.777155, longitude: 106.664518),
    GeoPoint(latitude: 10.777263, longitude: 106.664659),
  ];

  static const _q10Maneuvers = [
    RouteManeuver(
      maneuverId: 'demo-trip-q10-turn',
      location: GeoPoint(latitude: 10.770422, longitude: 106.658116),
      instructionVi: 'Rẽ trái vào Tô Hiến Thành',
      roadName: 'Tô Hiến Thành',
      approachBearing: 163.3,
      exitBearing: 75.3,
      distanceFromStartMeters: 240,
      segmentDistanceMeters: 240,
      afterTurnDistanceMeters: 1052,
    ),
    RouteManeuver(
      maneuverId: 'demo-trip-q10-arrive',
      location: GeoPoint(latitude: 10.777263, longitude: 106.664659),
      instructionVi: 'Đến 300 Tô Hiến Thành',
      roadName: 'Tô Hiến Thành',
      approachBearing: 52,
      exitBearing: 52,
      distanceFromStartMeters: 1292,
      segmentDistanceMeters: 1052,
      isArrival: true,
    ),
  ];

  static const _q10Hazards = [
    EnrichedHazard(
      id: '${_sampleIdPrefix}pothole',
      category: HazardCategory.pothole,
      severity: 'medium',
      location: GeoPoint(latitude: 10.771464, longitude: 106.657818),
      alertEligible: true,
      status: 'active',
      roadRef: 'Lý Thường Kiệt',
      photos: [
        HazardEvidencePhoto(
          reportId: '${_sampleIdPrefix}pothole',
          photoNo: 1,
          url: 'asset://assets/images/hazard_pothole_hcmc.png',
          caption: 'Ảnh minh họa',
        ),
      ],
    ),
    EnrichedHazard(
      id: '${_sampleIdPrefix}roadwork',
      category: HazardCategory.roadwork,
      severity: 'medium',
      location: GeoPoint(latitude: 10.772186, longitude: 106.660173),
      alertEligible: true,
      status: 'active',
      roadRef: 'Tô Hiến Thành',
      photos: [
        HazardEvidencePhoto(
          reportId: '${_sampleIdPrefix}roadwork',
          photoNo: 1,
          url: 'asset://assets/images/hazard_roadwork_hcmc.png',
          caption: 'Ảnh minh họa',
        ),
      ],
    ),
    EnrichedHazard(
      id: '${_sampleIdPrefix}flood',
      category: HazardCategory.flood,
      severity: 'high',
      location: GeoPoint(latitude: 10.774987, longitude: 106.662459),
      alertEligible: true,
      status: 'active',
      roadRef: 'Tô Hiến Thành',
      photos: [
        HazardEvidencePhoto(
          reportId: '${_sampleIdPrefix}flood',
          photoNo: 1,
          url: 'asset://assets/images/hazard_flood_hcmc.png',
          caption: 'Ảnh minh họa',
        ),
      ],
    ),
  ];
}

/// Rides [trip] at a steady speed and reports a position every second, in place
/// of the phone's GPS. The bike stands still at [DemoTrip.stop] and at the end.
class DemoRide {
  DemoRide(this.trip, {this.onBump, DateTime Function()? now}) : _now = now ?? DateTime.now {
    final points = trip.route.geometry;
    for (var i = 1; i < points.length; i++) {
      _cumulativeM.add(_cumulativeM.last + _distance(points[i - 1], points[i]));
    }
  }

  static const double speedMps = 25 / 3.6;
  static const double accuracyM = 5;

  /// Over the 25 m that guidance accepts, so the app reports weak GPS.
  static const double weakAccuracyM = 40;
  static const tick = Duration(seconds: 1);

  final DemoTrip trip;

  /// Called once, when the bike rides over the sample bump.
  final void Function(Position pos)? onBump;
  final DateTime Function() _now;

  /// Distance from the start to each point of the route.
  final List<double> _cumulativeM = [0];
  double _riddenM = 0;
  Duration _waited = Duration.zero;
  bool _bumped = false;

  bool get arrived => _riddenM >= _cumulativeM.last;

  bool get _isWaiting {
    final stop = trip.stop;
    return stop != null && _riddenM == stop.atMeters && _waited < stop.duration;
  }

  bool get _isGpsWeak {
    final weak = trip.weakGps;
    return weak != null && _riddenM >= weak.fromMeters && _riddenM < weak.toMeters;
  }

  /// [LocationService] opens a new stream each time it changes the GPS rate, so
  /// the ride continues from where it was instead of starting over.
  Stream<Position> positions(LocationSettings _) {
    Timer? timer;
    late final StreamController<Position> controller;
    controller = StreamController<Position>(
      onListen: () {
        controller.add(_position());
        timer = Timer.periodic(tick, (_) {
          _advance();
          final pos = _position();
          controller.add(pos);
          if (!_bumped && _riddenM >= trip.bumpAtMeters) {
            _bumped = true;
            onBump?.call(pos);
          }
        });
      },
      onCancel: () => timer?.cancel(),
    );
    return controller.stream;
  }

  void _advance() {
    if (_isWaiting) {
      _waited += tick;
      if (_isWaiting) return;
    }
    // The first step that would pass the stop ends exactly on it.
    final stopM = trip.stop?.atMeters ?? double.infinity;
    final limitM = _riddenM < stopM ? min(stopM, _cumulativeM.last) : _cumulativeM.last;
    _riddenM = min(_riddenM + speedMps * tick.inMilliseconds / 1000, limitM);
  }

  Position _position() {
    final points = trip.route.geometry;
    var i = 1;
    while (i < points.length - 1 && _cumulativeM[i] <= _riddenM) {
      i++;
    }
    final from = points[i - 1];
    final to = points[i];
    final t = (_riddenM - _cumulativeM[i - 1]) / (_cumulativeM[i] - _cumulativeM[i - 1]);
    return Position(
      latitude: from.latitude + (to.latitude - from.latitude) * t,
      longitude: from.longitude + (to.longitude - from.longitude) * t,
      timestamp: _now(),
      accuracy: _isGpsWeak ? weakAccuracyM : accuracyM,
      altitude: 0,
      altitudeAccuracy: 0,
      heading: GeofenceEngine.bearingDegrees(
          from.latitude, from.longitude, to.latitude, to.longitude),
      headingAccuracy: 5,
      speed: arrived || _isWaiting ? 0 : speedMps,
      speedAccuracy: 0.5,
      isMocked: true,
    );
  }

  static double _distance(GeoPoint a, GeoPoint b) =>
      GeofenceEngine.haversineMeters(a.latitude, a.longitude, b.latitude, b.longitude);
}
