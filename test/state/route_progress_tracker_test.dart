import 'package:flutter_test/flutter_test.dart';
import 'package:streeteye_test/models/p1_route_models.dart';
import 'package:streeteye_test/state/route_progress_tracker.dart';

PlannedRouteOption _makeRoute({
  required String id,
  required List<GeoPoint> geometry,
  required List<RouteManeuver> maneuvers,
}) {
  return PlannedRouteOption(
    id: id,
    routeRevision: '$id-rev-1',
    label: id,
    summaryNote: id,
    distanceMeters: 2000,
    durationSeconds: 300,
    originLabel: 'A',
    destination: DestinationPlace(
      id: 'dest-$id',
      name: 'Dest $id',
      address: 'HCMC',
      location: geometry.last,
      regionKey: 'q10',
    ),
    dataMode: 'demo',
    geometry: geometry,
    maneuvers: maneuvers,
  );
}

void main() {
  group('RouteProgressTracker', () {
    test('arrives within 30 m of the end, but not at the start of a loop', () {
      const start = GeoPoint(latitude: 10.7700, longitude: 106.6600);
      final tracker = RouteProgressTracker(_makeRoute(
        id: 'loop',
        geometry: const [
          start,
          GeoPoint(latitude: 10.7720, longitude: 106.6600),
          GeoPoint(latitude: 10.7720, longitude: 106.6620),
          GeoPoint(latitude: 10.7700, longitude: 106.6620),
          start,
        ],
        maneuvers: const [],
      ));
      bool arrivedAt(double lat, double lng, double heading) => tracker
          .updatePoint(latitude: lat, longitude: lng, heading: heading, speed: 8)
          .hasArrived;

      expect(arrivedAt(10.7700, 106.6600, 0), isFalse, reason: 'the trip only starts here');
      expect(arrivedAt(10.7710, 106.6600, 0), isFalse);
      expect(arrivedAt(10.7720, 106.6610, 90), isFalse);
      expect(arrivedAt(10.7710, 106.6620, 180), isFalse);
      expect(arrivedAt(10.7700, 106.6604, 270), isFalse, reason: '44 m to go');
      expect(arrivedAt(10.7700, 106.6602, 270), isTrue, reason: '22 m to go');
    });

    test('long straight segment (400m, only 2 endpoints) is on-route at midpoint and off-route past 90m', () {
      final route = _makeRoute(
        id: 'straight-400m',
        geometry: const [
          GeoPoint(latitude: 10.7700, longitude: 106.6600),
          GeoPoint(latitude: 10.7736, longitude: 106.6600),
        ],
        maneuvers: const [
          RouteManeuver(
            maneuverId: 'dest',
            location: GeoPoint(latitude: 10.7736, longitude: 106.6600),
            instructionVi: 'Đến điểm đến',
          ),
        ],
      );

      final tracker = RouteProgressTracker(route);
      final mid = tracker.updatePoint(
        latitude: 10.7718,
        longitude: 106.6600,
      );
      expect(mid.isOffRoute, isFalse);
      expect(mid.crossTrackMeters, lessThan(1.0));
      expect(mid.nextManeuverIndex, 0);
      expect(mid.distanceToNextManeuverMeters, closeTo(200.0, 5.0));

      expect(mid.hasArrived, isFalse);

      // ~110m east of the straight line (> 90m threshold)
      final off = tracker.updatePoint(
        latitude: 10.7718,
        longitude: 106.6610,
      );
      expect(off.isOffRoute, isTrue);
      expect(off.crossTrackMeters, greaterThan(90.0));
      expect(off.progressMeters, closeTo(mid.progressMeters, 0.5));
    });

    test('issue #16 skipped maneuvers advance directly to turn 3 with ~55m remaining', () {
      final geometry = <GeoPoint>[
        for (var i = 0; i <= 19; i++)
          GeoPoint(
            latitude: 10.7700 + i * 0.0005,
            longitude: 106.6600,
          ),
      ];
      final route = _makeRoute(
        id: 'issue-16-seq',
        geometry: geometry,
        maneuvers: const [
          RouteManeuver(
            maneuverId: 'turn-1',
            location: GeoPoint(latitude: 10.7730, longitude: 106.6600),
            instructionVi: 'Rẽ 1',
          ),
          RouteManeuver(
            maneuverId: 'turn-2',
            location: GeoPoint(latitude: 10.7760, longitude: 106.6600),
            instructionVi: 'Rẽ 2',
          ),
          RouteManeuver(
            maneuverId: 'turn-3',
            location: GeoPoint(latitude: 10.7790, longitude: 106.6600),
            instructionVi: 'Rẽ 3',
          ),
        ],
      );

      final tracker = RouteProgressTracker(route);
      RouteProgressSnapshot? last;
      for (final lat in const [10.7726, 10.7735, 10.7759, 10.7785]) {
        last = tracker.updatePoint(latitude: lat, longitude: 106.6600);
        expect(last.isOffRoute, isFalse);
      }

      expect(last!.nextManeuverIndex, 2);
      expect(last.distanceToNextManeuverMeters, closeTo(55.6, 5.0));
    });

    test('U-turn route stays on outbound leg (both static and moving) before turning around', () {
      // Outbound north from 10.7700 -> 10.7750, U-turn at 10.7750, return south to 10.7700
      final route = _makeRoute(
        id: 'u-turn-same-line',
        geometry: const [
          GeoPoint(latitude: 10.7700, longitude: 106.6600),
          GeoPoint(latitude: 10.7750, longitude: 106.6600),
          GeoPoint(latitude: 10.7700, longitude: 106.6600),
        ],
        maneuvers: const [
          RouteManeuver(
            maneuverId: 'uturn-top',
            location: GeoPoint(latitude: 10.7750, longitude: 106.6600),
            instructionVi: 'Quay đầu',
            approachBearing: 0,
            distanceFromStartMeters: 556,
          ),
          RouteManeuver(
            maneuverId: 'return-end',
            location: GeoPoint(latitude: 10.7700, longitude: 106.6600),
            instructionVi: 'Đến điểm đến',
            approachBearing: 180,
            distanceFromStartMeters: 1112,
          ),
        ],
      );

      // Static GPS (speed = 0, heading = 0)
      final staticTracker = RouteProgressTracker(route);
      var s = staticTracker.updatePoint(
        latitude: 10.7720,
        longitude: 106.6600,
        speed: 0,
        heading: 0,
      );
      expect(s.nextManeuverIndex, 0);
      expect(s.isOffRoute, isFalse);

      // Progress right before U-turn
      s = staticTracker.updatePoint(
        latitude: 10.7745,
        longitude: 106.6600,
        speed: 0,
        heading: 0,
      );
      expect(s.nextManeuverIndex, 0);

      // Moving heading north on outbound leg
      final movingTracker = RouteProgressTracker(route);
      var m = movingTracker.updatePoint(
        latitude: 10.7720,
        longitude: 106.6600,
        speed: 8.0,
        heading: 0,
      );
      expect(m.nextManeuverIndex, 0);

      // Past U-turn moving south -> advances to return leg maneuver
      m = movingTracker.updatePoint(
        latitude: 10.7750,
        longitude: 106.6600,
        speed: 4.0,
        heading: 90,
      );
      m = movingTracker.updatePoint(
        latitude: 10.7735,
        longitude: 106.6600,
        speed: 8.0,
        heading: 180,
      );
      expect(m.nextManeuverIndex, 1);
      expect(m.isOffRoute, isFalse);
      expect(m.distanceToNextManeuverMeters, closeTo(389, 15));
    });

    test('divided-road U-turn (~10m lane offset) does not jump to return leg prematurely', () {
      // Outbound on lng 106.66000, return on lng 106.66009 (~10m east)
      final route = _makeRoute(
        id: 'divided-uturn',
        geometry: const [
          GeoPoint(latitude: 10.7700, longitude: 106.66000),
          GeoPoint(latitude: 10.7750, longitude: 106.66000),
          GeoPoint(latitude: 10.7750, longitude: 106.66009),
          GeoPoint(latitude: 10.7700, longitude: 106.66009),
        ],
        maneuvers: const [
          RouteManeuver(
            maneuverId: 'uturn-top',
            location: GeoPoint(latitude: 10.7750, longitude: 106.66004),
            instructionVi: 'Quay đầu',
            approachBearing: 0,
            distanceFromStartMeters: 556,
          ),
          RouteManeuver(
            maneuverId: 'return-end',
            location: GeoPoint(latitude: 10.7700, longitude: 106.66009),
            instructionVi: 'Đến điểm đến',
            approachBearing: 180,
            distanceFromStartMeters: 1122,
          ),
        ],
      );

      final tracker = RouteProgressTracker(route);
      // Slight GPS drift toward the return lane while riding north
      final snap = tracker.updatePoint(
        latitude: 10.7720,
        longitude: 106.66008,
        speed: 8.0,
        heading: 0,
      );
      expect(snap.nextManeuverIndex, 0);
      expect(snap.isOffRoute, isFalse);
    });

    test('self-intersecting figure-8 loop keeps outbound maneuver order', () {
      // Crossing at (10.7720, 106.6620) visited twice:
      // Leg 1: (10.7700,106.6620) -> (10.7740,106.6620) [heading north]
      // Loop east: -> (10.7740,106.6640) -> (10.7720,106.6640) -> (10.7720,106.6600) [crossing west]
      final route = _makeRoute(
        id: 'figure-8',
        geometry: const [
          GeoPoint(latitude: 10.7700, longitude: 106.6620),
          GeoPoint(latitude: 10.7740, longitude: 106.6620),
          GeoPoint(latitude: 10.7740, longitude: 106.6640),
          GeoPoint(latitude: 10.7720, longitude: 106.6640),
          GeoPoint(latitude: 10.7720, longitude: 106.6600),
        ],
        maneuvers: const [
          RouteManeuver(
            maneuverId: 'loop-1',
            location: GeoPoint(latitude: 10.7740, longitude: 106.6620),
            instructionVi: 'Rẽ phải vào đường vòng',
            approachBearing: 0,
            distanceFromStartMeters: 445,
          ),
          RouteManeuver(
            maneuverId: 'loop-2',
            location: GeoPoint(latitude: 10.7740, longitude: 106.6640),
            instructionVi: 'Rẽ phải vòng xuống',
            approachBearing: 90,
            distanceFromStartMeters: 663,
          ),
          RouteManeuver(
            maneuverId: 'loop-3',
            location: GeoPoint(latitude: 10.7720, longitude: 106.6600),
            instructionVi: 'Đến điểm đến',
            approachBearing: 270,
            distanceFromStartMeters: 1324,
          ),
        ],
      );

      final tracker = RouteProgressTracker(route);
      // First pass through crossing heading north -> must still point to loop-1
      final firstPass = tracker.updatePoint(
        latitude: 10.7720,
        longitude: 106.6620,
        speed: 6.0,
        heading: 0,
      );
      expect(firstPass.nextManeuverIndex, 0);
      expect(firstPass.isOffRoute, isFalse);

      // Reach top of loop & head south -> now next maneuver is loop-2 or loop-3
      tracker.updatePoint(
        latitude: 10.7740,
        longitude: 106.6630,
        speed: 6.0,
        heading: 90,
      );
      final afterLoop = tracker.updatePoint(
        latitude: 10.7720,
        longitude: 106.6615,
        speed: 6.0,
        heading: 270,
      );
      expect(afterLoop.nextManeuverIndex, 2);
      expect(afterLoop.isOffRoute, isFalse);
    });

    test('reset restores progress and maneuver index to zero', () {
      final route = _makeRoute(
        id: 'reset-check',
        geometry: const [
          GeoPoint(latitude: 10.7700, longitude: 106.6600),
          GeoPoint(latitude: 10.7760, longitude: 106.6600),
        ],
        maneuvers: const [
          RouteManeuver(
            maneuverId: 'm1',
            location: GeoPoint(latitude: 10.7720, longitude: 106.6600),
            instructionVi: 'Rẽ 1',
          ),
          RouteManeuver(
            maneuverId: 'm2',
            location: GeoPoint(latitude: 10.7750, longitude: 106.6600),
            instructionVi: 'Rẽ 2',
          ),
        ],
      );

      final tracker = RouteProgressTracker(route);
      final progressed = tracker.updatePoint(
        latitude: 10.7735,
        longitude: 106.6600,
      );
      expect(progressed.nextManeuverIndex, 1);
      expect(progressed.progressMeters, greaterThan(300));

      tracker.reset();
      expect(tracker.currentManeuverIndex, 0);
      expect(tracker.progressMeters, 0.0);
    });
  });
}
