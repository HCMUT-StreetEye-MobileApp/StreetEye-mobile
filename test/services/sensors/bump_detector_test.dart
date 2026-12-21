import 'dart:math' as math;
import 'package:flutter_test/flutter_test.dart';
import 'package:streeteye_test/services/sensors/bump_detector.dart';

const g = standardGravity;
const step = Duration(milliseconds: 20); // 50 Hz
final start = DateTime.utc(2026, 12, 21, 1);

/// A simulated ride: 50 Hz accelerometer samples and one GPS fix per second.
class Ride {
  final detector = BumpDetector();
  final events = <BumpEvent>[];
  DateTime now = start;
  double kmh = 20;
  bool gps = true;
  DateTime? _lastFix;

  void sample(double x, double y, double z) {
    now = now.add(step);
    if (gps && (_lastFix == null || now.difference(_lastFix!) >= const Duration(seconds: 1))) {
      detector.addFix(GpsFix(
        latitude: 10.88,
        longitude: 106.799,
        accuracyM: 5,
        speedMps: kmh / 3.6,
        headingDeg: 90,
        at: now,
      ));
      _lastFix = now;
    }
    final event = detector.addSample(x, y, z, now);
    if (event != null) events.add(event);
  }

  /// Smooth riding. By default the phone stands upright on the handlebar,
  /// so gravity lies along its Y axis.
  void cruise(Duration duration, {double x = 0, double y = g, double z = 0}) {
    for (var i = 0; i < duration.inMilliseconds ~/ step.inMilliseconds; i++) {
      sample(x, y, z);
    }
  }

  /// A wheel hitting a pothole: a short vertical spike of [peakG].
  void hit(double peakG, {int samples = 3}) {
    for (var i = 0; i < samples; i++) {
      sample(0, peakG * g, 0);
    }
  }
}

void main() {
  test('Records a hard hit while riding with the phone mounted', () {
    final ride = Ride()..cruise(const Duration(seconds: 4));
    final hitAt = ride.now.add(step);
    ride
      ..hit(3)
      ..cruise(const Duration(seconds: 2));

    final event = ride.events.single;
    expect(event.at, hitAt);
    expect(event.peakG, closeTo(3, 0.01));
    expect(event.fix.speedKmh, closeTo(20, 0.01));
    expect(event.fix.latitude, 10.88);
    expect(ride.detector.detected, 1);
  });

  test('Front and rear wheel hitting the same pothole count once', () {
    final ride = Ride()
      ..cruise(const Duration(seconds: 4))
      ..hit(3)
      ..cruise(const Duration(milliseconds: 300))
      ..hit(3.5)
      ..cruise(const Duration(seconds: 2));

    expect(ride.events.single.peakG, closeTo(3.5, 0.01));
  });

  test('A long rough stretch gives a few bumps, not one per spike', () {
    final ride = Ride()..cruise(const Duration(seconds: 4));
    for (var i = 0; i < 6; i++) {
      ride
        ..hit(3)
        ..cruise(const Duration(milliseconds: 1440));
    }
    ride.cruise(const Duration(seconds: 2));

    expect(ride.events.length, inInclusiveRange(2, 3));
  });

  test('Ignores hits below 15 km/h', () {
    final ride = Ride()
      ..kmh = 12
      ..cruise(const Duration(seconds: 4))
      ..hit(3)
      ..cruise(const Duration(seconds: 2));

    expect(ride.events, isEmpty);
    expect(ride.detector.ignored[BumpIgnoreReason.slow], 1);
  });

  test('Ignores hits when the last GPS fix is too old', () {
    final ride = Ride()..cruise(const Duration(seconds: 1));
    ride
      ..gps = false
      ..cruise(const Duration(seconds: 4))
      ..hit(3)
      ..cruise(const Duration(seconds: 2));

    expect(ride.events, isEmpty);
    expect(ride.detector.ignored[BumpIgnoreReason.noGps], 1);
  });

  test('Ignores hits while the phone is swinging in a hand', () {
    final ride = Ride();
    void swing(Duration duration) {
      for (var i = 0; i < duration.inMilliseconds ~/ step.inMilliseconds; i++) {
        final seconds = ride.now.difference(start).inMilliseconds / 1000;
        final tilt = 40 * math.pi / 180 * math.sin(2 * math.pi * seconds / 2);
        ride.sample(g * math.sin(tilt), g * math.cos(tilt), 0);
      }
    }

    swing(const Duration(seconds: 4));
    ride.hit(4);
    swing(const Duration(seconds: 2));

    expect(ride.events, isEmpty);
    expect(ride.detector.ignored[BumpIgnoreReason.notMounted], 1);
  });

  test('Ignores hits in the first seconds, while the mount angle is learned', () {
    final ride = Ride()
      ..cruise(const Duration(seconds: 1))
      ..hit(3)
      ..cruise(const Duration(seconds: 2));

    expect(ride.events, isEmpty);
    expect(ride.detector.ignored[BumpIgnoreReason.notMounted], 1);
  });

  test('Hard braking and sideways knocks are not bumps', () {
    // Upright mount: braking pushes along the phone's Z axis, which a
    // detector reading the raw Z axis would take for a bump.
    final ride = Ride()
      ..cruise(const Duration(seconds: 4))
      ..cruise(const Duration(seconds: 2), z: g)
      ..cruise(const Duration(seconds: 4));
    ride.sample(3 * g, g, 0);
    ride.cruise(const Duration(seconds: 2));

    expect(ride.events, isEmpty);
    expect(ride.detector.ignored.values, everyElement(0));
    expect(ride.detector.tripMaxG, lessThan(BumpDetector.thresholdG));
  });

  test('Works whatever way the phone is mounted', () {
    // Lying flat: gravity along Z.
    final ride = Ride()..cruise(const Duration(seconds: 4), y: 0, z: g);
    for (var i = 0; i < 3; i++) {
      ride.sample(0, 0, 3 * g);
    }
    ride.cruise(const Duration(seconds: 2), y: 0, z: g);

    expect(ride.events.single.peakG, closeTo(3, 0.01));
  });

  test('Smooth riding with engine vibration records nothing', () {
    final ride = Ride();
    final noise = math.Random(1);
    for (var i = 0; i < 1000; i++) {
      ride.sample(
        (noise.nextDouble() - 0.5) * 0.6 * g,
        g + (noise.nextDouble() - 0.5) * 0.6 * g,
        (noise.nextDouble() - 0.5) * 0.6 * g,
      );
    }

    expect(ride.events, isEmpty);
    expect(ride.detector.ignored.values, everyElement(0));
  });

  test('flush returns a bump that is still in progress', () {
    final ride = Ride()
      ..cruise(const Duration(seconds: 4))
      ..hit(3);

    expect(ride.events, isEmpty);
    expect(ride.detector.flush(ride.now)?.peakG, closeTo(3, 0.01));
    expect(ride.detector.flush(ride.now), isNull);
  });

  test('After a pause in the sensor stream the mount angle is learned again', () {
    final ride = Ride()..cruise(const Duration(seconds: 4));
    ride.now = ride.now.add(const Duration(seconds: 5));
    ride
      ..cruise(const Duration(milliseconds: 100))
      ..hit(3)
      ..cruise(const Duration(seconds: 2));

    expect(ride.events, isEmpty);
    expect(ride.detector.ignored[BumpIgnoreReason.notMounted], 1);
  });

  test('reset starts a new trip from scratch', () {
    final ride = Ride()
      ..cruise(const Duration(seconds: 4))
      ..hit(3)
      ..cruise(const Duration(seconds: 2));
    ride.detector.reset();

    expect(ride.detector.detected, 0);
    expect(ride.detector.tripMaxG, 0);
    expect(ride.detector.mounted, isFalse);
  });
}
