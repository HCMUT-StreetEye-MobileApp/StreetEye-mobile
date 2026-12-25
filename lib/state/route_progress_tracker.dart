import 'dart:math' as math;
import 'package:geolocator/geolocator.dart';
import '../models/p1_route_models.dart';
import '../services/radar/geofence_engine.dart';

/// Result of projecting a live GPS fix onto the active route polyline.
class RouteProgressSnapshot {
  const RouteProgressSnapshot({
    required this.nextManeuverIndex,
    required this.distanceToNextManeuverMeters,
    required this.crossTrackMeters,
    required this.progressMeters,
    required this.isOffRoute,
    required this.hasArrived,
  });

  final int nextManeuverIndex;
  final double? distanceToNextManeuverMeters;
  final double crossTrackMeters;
  final double progressMeters;
  final bool isOffRoute;

  /// The rider is at the end of the route, not just near it on another leg.
  final bool hasArrived;
}

class _SegmentProjection {
  const _SegmentProjection({
    required this.segIndex,
    required this.along,
    required this.crossTrack,
    required this.segBearing,
  });

  final int segIndex;
  final double along;
  final double crossTrack;
  final double segBearing;
}

/// Pure route-progress & off-route tracker based on segment projection.
///
/// Replaces vertex-only off-route detection and 22 m turn-hit gating so:
/// - Long straight segments never trigger false off-route warnings.
/// - Skipped maneuvers caused by filtered/weak GPS fixes advance cleanly to
///   the first upcoming maneuver ahead of the rider's projected distance.
/// - Loops and U-turns stay locked to the current leg via continuity & heading.
class RouteProgressTracker {
  RouteProgressTracker(PlannedRouteOption route)
      : routeId = route.id,
        routeRevision = route.routeRevision,
        _geometry = route.geometry,
        _maneuvers = route.maneuvers {
    _precomputePolyline();
    _precomputeManeuverPositions();
  }

  static const double offRouteThresholdMeters = 90.0;
  static const double arrivalRadiusMeters = 30.0;
  static const double _metersPerDegLat = math.pi / 180.0 * 6371000.0;
  static const double _candidateCrossTrackSlopMeters = 25.0;
  // Must stay strictly > 1.0 by triangle inequality so advancing onto the next
  // collinear segment beats clamping to the previous segment's endpoint.
  static const double _crossTrackWeight = 2.5;
  static const double _backwardJitterAllowanceMeters = 15.0;
  static const double _backwardBasePenalty = 250.0;
  static const double _minSpeedForHeadingMps = 1.5;

  final String routeId;
  final String routeRevision;
  final List<GeoPoint> _geometry;
  final List<RouteManeuver> _maneuvers;

  final List<double> _segLen = [];
  final List<double> _cumDist = [];
  final List<double> _segBearing = [];
  final List<double> _maneuverAlong = [];
  final List<double> _maneuverOffPolylineDist = [];

  double _totalLength = 0.0;
  double _progressMeters = 0.0;
  int _currentManeuverIndex = 0;

  double get progressMeters => _progressMeters;
  int get currentManeuverIndex => _currentManeuverIndex;

  void reset() {
    _progressMeters = 0.0;
    _currentManeuverIndex = 0;
  }

  void _precomputePolyline() {
    if (_geometry.isEmpty) return;
    _cumDist.add(0.0);
    for (var i = 0; i < _geometry.length - 1; i++) {
      final a = _geometry[i];
      final b = _geometry[i + 1];
      final len = GeofenceEngine.haversineMeters(
        a.latitude,
        a.longitude,
        b.latitude,
        b.longitude,
      );
      _segLen.add(len);
      _totalLength += len;
      _cumDist.add(_totalLength);
      _segBearing.add(
        len > 0.01
            ? GeofenceEngine.bearingDegrees(
                a.latitude,
                a.longitude,
                b.latitude,
                b.longitude,
              )
            : 0.0,
      );
    }
  }

  void _precomputeManeuverPositions() {
    if (_maneuvers.isEmpty) return;
    if (_geometry.length < 2) {
      for (final _ in _maneuvers) {
        _maneuverAlong.add(0.0);
        _maneuverOffPolylineDist.add(0.0);
      }
      return;
    }

    var prevAlong = 0.0;
    for (var k = 0; k < _maneuvers.length; k++) {
      final maneuver = _maneuvers[k];
      final loc = maneuver.location;

      // Special case: single-maneuver closed loop ending where it began.
      if (_maneuvers.length == 1 &&
          _totalLength > 50.0 &&
          GeofenceEngine.haversineMeters(
                loc.latitude,
                loc.longitude,
                _geometry.last.latitude,
                _geometry.last.longitude,
              ) <=
              25.0 &&
          GeofenceEngine.haversineMeters(
                _geometry.first.latitude,
                _geometry.first.longitude,
                _geometry.last.latitude,
                _geometry.last.longitude,
              ) <=
              25.0) {
        final distToEnd = GeofenceEngine.haversineMeters(
          loc.latitude,
          loc.longitude,
          _geometry.last.latitude,
          _geometry.last.longitude,
        );
        _maneuverAlong.add(_totalLength);
        _maneuverOffPolylineDist.add(distToEnd);
        prevAlong = _totalLength;
        continue;
      }

      final candidates = <_SegmentProjection>[];
      var minDist = double.infinity;
      for (var i = 0; i < _segLen.length; i++) {
        if (_cumDist[i + 1] < prevAlong - 1e-6) continue;
        final segLen = _segLen[i];
        final minT = segLen > 0
            ? ((prevAlong - _cumDist[i]) / segLen).clamp(0.0, 1.0)
            : 0.0;
        final proj = _projectOntoSegment(
          lat: loc.latitude,
          lng: loc.longitude,
          segIndex: i,
          minT: minT,
        );
        candidates.add(proj);
        if (proj.crossTrack < minDist) {
          minDist = proj.crossTrack;
        }
      }

      if (candidates.isEmpty) {
        final endDist = GeofenceEngine.haversineMeters(
          loc.latitude,
          loc.longitude,
          _geometry.last.latitude,
          _geometry.last.longitude,
        );
        _maneuverAlong.add(_totalLength);
        _maneuverOffPolylineDist.add(endDist);
        prevAlong = _totalLength;
        continue;
      }

      final nearOptimal = [
        for (final c in candidates)
          if (c.crossTrack <= minDist + 15.0) c,
      ];

      _SegmentProjection chosen;
      if (nearOptimal.length == 1) {
        chosen = nearOptimal.first;
      } else if (maneuver.distanceFromStartMeters > 0) {
        chosen = nearOptimal.first;
        var bestScore = double.infinity;
        for (final c in nearOptimal) {
          var score = (c.along - maneuver.distanceFromStartMeters).abs() +
              c.crossTrack * 1.5;
          if (maneuver.approachBearing != null && _segLen[c.segIndex] > 1.0) {
            final diff = GeofenceEngine.angularDifference(
              maneuver.approachBearing!,
              c.segBearing,
            );
            if (diff <= 60.0) score -= 5.0;
          }
          if (score < bestScore - 1e-9 ||
              ((score - bestScore).abs() <= 1e-9 && c.along < chosen.along)) {
            bestScore = score;
            chosen = c;
          }
        }
      } else {
        var pool = nearOptimal;
        if (maneuver.approachBearing != null) {
          final aligned = [
            for (final c in nearOptimal)
              if (_segLen[c.segIndex] > 1.0 &&
                  GeofenceEngine.angularDifference(
                        maneuver.approachBearing!,
                        c.segBearing,
                      ) <=
                      60.0)
                c,
          ];
          if (aligned.isNotEmpty) pool = aligned;
        }
        pool.sort((a, b) => a.along.compareTo(b.along));
        chosen = pool.first;
      }

      _maneuverAlong.add(chosen.along);
      _maneuverOffPolylineDist.add(chosen.crossTrack);
      prevAlong = chosen.along;
    }
  }

  _SegmentProjection _projectOntoSegment({
    required double lat,
    required double lng,
    required int segIndex,
    double minT = 0.0,
  }) {
    final a = _geometry[segIndex];
    final b = _geometry[segIndex + 1];
    final segLen = _segLen[segIndex];
    if (segLen <= 0.001) {
      return _SegmentProjection(
        segIndex: segIndex,
        along: _cumDist[segIndex],
        crossTrack: GeofenceEngine.haversineMeters(
          lat,
          lng,
          a.latitude,
          a.longitude,
        ),
        segBearing: _segBearing[segIndex],
      );
    }

    final midLatRad = (a.latitude + b.latitude) * 0.5 * math.pi / 180.0;
    final mLng = _metersPerDegLat * math.cos(midLatRad);

    final abx = (b.longitude - a.longitude) * mLng;
    final aby = (b.latitude - a.latitude) * _metersPerDegLat;
    final apx = (lng - a.longitude) * mLng;
    final apy = (lat - a.latitude) * _metersPerDegLat;

    final denom = abx * abx + aby * aby;
    final rawT = denom > 0 ? (apx * abx + apy * aby) / denom : 0.0;
    final t = rawT.clamp(minT, 1.0);

    final projLat = a.latitude + (b.latitude - a.latitude) * t;
    final projLng = a.longitude + (b.longitude - a.longitude) * t;
    final crossTrack = GeofenceEngine.haversineMeters(
      lat,
      lng,
      projLat,
      projLng,
    );

    return _SegmentProjection(
      segIndex: segIndex,
      along: _cumDist[segIndex] + segLen * t,
      crossTrack: crossTrack,
      segBearing: _segBearing[segIndex],
    );
  }

  /// Advances route progress using a live [Position] fix.
  RouteProgressSnapshot update(Position pos) => updatePoint(
        latitude: pos.latitude,
        longitude: pos.longitude,
        heading: pos.heading,
        speed: pos.speed,
      );

  /// Pure coordinate entry point for deterministic unit testing.
  RouteProgressSnapshot updatePoint({
    required double latitude,
    required double longitude,
    double heading = 0,
    double speed = 0,
  }) {
    if (_geometry.length < 2) {
      final crossTrack = _geometry.isEmpty
          ? 0.0
          : GeofenceEngine.haversineMeters(
              latitude,
              longitude,
              _geometry.first.latitude,
              _geometry.first.longitude,
            );
      final isOffRoute = crossTrack > offRouteThresholdMeters;
      final distToNext = _maneuvers.isEmpty
          ? null
          : GeofenceEngine.haversineMeters(
              latitude,
              longitude,
              _maneuvers[_currentManeuverIndex].location.latitude,
              _maneuvers[_currentManeuverIndex].location.longitude,
            );
      return RouteProgressSnapshot(
        nextManeuverIndex: _currentManeuverIndex,
        distanceToNextManeuverMeters: distToNext,
        crossTrackMeters: crossTrack,
        progressMeters: _progressMeters,
        isOffRoute: isOffRoute,
        hasArrived: false,
      );
    }

    final candidates = <_SegmentProjection>[];
    var globalMinCrossTrack = double.infinity;
    for (var i = 0; i < _segLen.length; i++) {
      final proj = _projectOntoSegment(
        lat: latitude,
        lng: longitude,
        segIndex: i,
      );
      candidates.add(proj);
      if (proj.crossTrack < globalMinCrossTrack) {
        globalMinCrossTrack = proj.crossTrack;
      }
    }

    final isOffRoute = globalMinCrossTrack > offRouteThresholdMeters;
    if (isOffRoute) {
      final distToNext = _maneuvers.isEmpty
          ? null
          : GeofenceEngine.haversineMeters(
              latitude,
              longitude,
              _maneuvers[_currentManeuverIndex].location.latitude,
              _maneuvers[_currentManeuverIndex].location.longitude,
            );
      return RouteProgressSnapshot(
        nextManeuverIndex: _currentManeuverIndex,
        distanceToNextManeuverMeters: distToNext,
        crossTrackMeters: globalMinCrossTrack,
        progressMeters: _progressMeters,
        isOffRoute: true,
        hasArrived: false,
      );
    }

    final maxAllowedCrossTrack = math.min(
      offRouteThresholdMeters,
      globalMinCrossTrack + _candidateCrossTrackSlopMeters,
    );
    final prev = _progressMeters;
    final hasReliableHeading =
        speed >= _minSpeedForHeadingMps && heading.isFinite && heading >= 0;

    _SegmentProjection? best;
    var bestScore = double.infinity;
    for (final c in candidates) {
      if (c.crossTrack > maxAllowedCrossTrack) continue;
      final delta = c.along - prev;
      final continuityPenalty = delta >= -_backwardJitterAllowanceMeters
          ? delta.abs()
          : _backwardBasePenalty + (-delta) * 2.0;

      var headingPenalty = 0.0;
      if (hasReliableHeading && _segLen[c.segIndex] > 1.0) {
        final diff = GeofenceEngine.angularDifference(heading, c.segBearing);
        if (diff > 120.0) {
          headingPenalty = 350.0;
        } else if (diff > 60.0) {
          headingPenalty = 40.0;
        }
      }

      final score =
          c.crossTrack * _crossTrackWeight + continuityPenalty + headingPenalty;
      final isBetter = best == null ||
          score < bestScore - 1e-9 ||
          ((score - bestScore).abs() <= 1e-9 &&
              (c.crossTrack < best.crossTrack - 1e-9 ||
                  ((c.crossTrack - best.crossTrack).abs() <= 1e-9 &&
                      c.along < best.along)));
      if (isBetter) {
        best = c;
        bestScore = score;
      }
    }

    final chosen = best!;
    _progressMeters = chosen.along;
    final hasArrived = _totalLength - _progressMeters <= arrivalRadiusMeters &&
        chosen.crossTrack <= arrivalRadiusMeters;

    if (_maneuvers.isEmpty) {
      return RouteProgressSnapshot(
        nextManeuverIndex: 0,
        distanceToNextManeuverMeters: null,
        crossTrackMeters: chosen.crossTrack,
        progressMeters: _progressMeters,
        isOffRoute: false,
        hasArrived: hasArrived,
      );
    }

    var idx = _currentManeuverIndex;
    while (idx < _maneuvers.length - 1 &&
        _maneuverAlong[idx] <= _progressMeters) {
      idx++;
    }
    _currentManeuverIndex = idx;

    final distanceToNext = (_maneuverOffPolylineDist[idx] <= 50.0 &&
            _progressMeters <= _maneuverAlong[idx])
        ? _maneuverAlong[idx] - _progressMeters
        : GeofenceEngine.haversineMeters(
            latitude,
            longitude,
            _maneuvers[idx].location.latitude,
            _maneuvers[idx].location.longitude,
          );

    return RouteProgressSnapshot(
      nextManeuverIndex: idx,
      distanceToNextManeuverMeters: distanceToNext,
      crossTrackMeters: chosen.crossTrack,
      progressMeters: _progressMeters,
      isOffRoute: false,
      hasArrived: hasArrived,
    );
  }
}
