import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:geolocator/geolocator.dart';
import 'package:streeteye_test/models/p1_hazard_models.dart';
import 'package:streeteye_test/models/p1_route_models.dart';
import 'package:streeteye_test/services/demo/demo_trip.dart';
import 'package:streeteye_test/services/radar/geofence_engine.dart';

double _meters(Position pos, GeoPoint point) => GeofenceEngine.haversineMeters(
    pos.latitude, pos.longitude, point.latitude, point.longitude);

void main() {
  const trip = DemoTrip.q10;
  const settings = LocationSettings();

  test('rides the whole route in about three minutes, then stands still', () {
    fakeAsync((async) {
      final fixes = <Position>[];
      final bumps = <Position>[];
      final sub = DemoRide(trip, onBump: bumps.add).positions(settings).listen(fixes.add);

      async.elapse(const Duration(seconds: 200));
      sub.cancel();

      expect(_meters(fixes.first, trip.route.geometry.first), lessThan(1));
      expect(_meters(fixes.last, trip.route.destination.location), lessThan(1));
      expect(fixes.last.speed, 0);
      expect(fixes.where((p) => p.speed > 0), hasLength(closeTo(trip.route.durationSeconds, 10)));
      for (final hazard in trip.hazards) {
        expect(fixes.where((p) => _meters(p, hazard.location) < 5), isNotEmpty,
            reason: '${hazard.id} is on the route');
      }
      expect(bumps, hasLength(1));
      expect(_meters(bumps.single, trip.hazards.first.location), lessThan(10));
    });
  });

  test('weak GPS trip waits at the light, then loses GPS until before the flood', () {
    fakeAsync((async) {
      const trip = DemoTrip.q10WeakGps;
      final fixes = <Position>[];
      final sub = DemoRide(trip).positions(settings).listen(fixes.add);

      async.elapse(const Duration(seconds: 210));
      sub.cancel();

      final roadwork = trip.hazards[1].location;
      final flood = trip.hazards[2].location;
      final arrivedAt = fixes.indexWhere((p) => _meters(p, trip.route.destination.location) < 1);
      expect(arrivedAt, closeTo(trip.route.durationSeconds, 10));

      final waiting = fixes.take(arrivedAt).where((p) => p.speed == 0).toList();
      expect(waiting, hasLength(10));
      expect({for (final p in waiting) (p.latitude, p.longitude)}, hasLength(1));
      expect(_meters(waiting.first, roadwork), closeTo(20, 2), reason: 'just past the roadwork');

      final weak = fixes.where((p) => p.accuracy > 25).toList();
      expect(weak, hasLength(closeTo(25, 1)));
      expect(fixes.indexOf(weak.first), greaterThan(fixes.indexOf(waiting.last)));
      expect(_meters(weak.last, flood), greaterThan(110), reason: 'the flood alert still plays');
    });
  });

  test('keeps its place when the GPS rate changes', () {
    fakeAsync((async) {
      final ride = DemoRide(trip);
      final first = <Position>[];
      final sub = ride.positions(settings).listen(first.add);
      async.elapse(const Duration(seconds: 60));
      sub.cancel();
      async.flushMicrotasks();

      final second = <Position>[];
      final again = ride.positions(settings).listen(second.add);
      async.flushMicrotasks();
      again.cancel();

      expect(second.single.latitude, first.last.latitude);
      expect(second.single.longitude, first.last.longitude);
    });
  });

  test('sample hazards only fill in what the server does not have', () {
    final sample = trip.hazards.first;
    final onServer = EnrichedHazard(
      id: 'from-server',
      category: sample.category,
      severity: 'high',
      location: sample.location,
      alertEligible: true,
    );

    expect(trip.fillGaps(const []), trip.hazards);
    expect([for (final h in trip.fillGaps([onServer])) h.id],
        ['from-server', trip.hazards[1].id, trip.hazards[2].id]);
    expect(DemoTrip.isSampleHazard(sample.id), isTrue);
    expect(DemoTrip.isSampleHazard(onServer.id), isFalse);
  });
}
