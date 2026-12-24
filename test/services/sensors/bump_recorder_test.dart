import 'dart:async';
import 'package:flutter_test/flutter_test.dart';
import 'package:geolocator/geolocator.dart';
import 'package:streeteye_test/services/contributions/contribution.dart';
import 'package:streeteye_test/services/sensors/bump_detector.dart';
import 'package:streeteye_test/services/sensors/bump_recorder.dart';

const g = standardGravity;
final start = DateTime.utc(2026, 12, 21, 1);

void main() {
  late DateTime now;
  late List<StreamController<AccelSample>> sensors;
  late List<BumpCandidate> saved;
  late int cancels;
  late BumpRecorder recorder;

  setUp(() {
    now = start;
    sensors = [];
    saved = [];
    cancels = 0;
    recorder = BumpRecorder(
      onBump: (bump) async => saved.add(bump),
      openSensor: () {
        final c = StreamController<AccelSample>(sync: true, onCancel: () => cancels++);
        sensors.add(c);
        return c.stream;
      },
      now: () => now,
    );
  });

  tearDown(() => recorder.dispose());

  Position fix({double kmh = 20, double heading = 90, double headingAccuracy = 5}) => Position(
        latitude: 10.88,
        longitude: 106.799,
        timestamp: now,
        accuracy: 6,
        altitude: 0,
        altitudeAccuracy: 0,
        heading: heading,
        headingAccuracy: headingAccuracy,
        speed: kmh / 3.6,
        speedAccuracy: 0,
      );

  /// Rides for [seconds] with the phone upright in its mount, one fix a second.
  void ride(double seconds, {Position Function()? gps}) {
    for (var i = 0; i < seconds * 50; i++) {
      now = now.add(const Duration(milliseconds: 20));
      if (i % 50 == 0) recorder.addFix((gps ?? fix)());
      sensors.last.add(const AccelSample(0, g, 0));
    }
  }

  void hit() {
    for (var i = 0; i < 3; i++) {
      now = now.add(const Duration(milliseconds: 20));
      sensors.last.add(const AccelSample(0, 3 * g, 0));
    }
  }

  test('A bump during the trip is saved with where and when it happened', () async {
    recorder.startTrip();
    ride(4);
    final hitAt = now.add(const Duration(milliseconds: 20));
    hit();
    ride(2);
    await Future<void>.delayed(Duration.zero);

    final bump = saved.single;
    expect(bump.observedAt, hitAt);
    expect(bump.latitude, 10.88);
    expect(bump.longitude, 106.799);
    expect(bump.accuracyM, 6);
    expect(bump.headingDeg, 90);
    expect(bump.speedKmh, closeTo(20, 0.01));
    expect(bump.peakG, closeTo(3, 0.01));
    expect(recorder.detected, 1);
    expect(recorder.mounted, isTrue);
  });

  test('Ending the trip saves a bump still in progress and stops the sensor', () async {
    recorder.startTrip();
    ride(4);
    hit();
    await recorder.endTrip();

    expect(saved, hasLength(1));
    expect(cancels, 1);
    expect(recorder.recording, isFalse);
  });

  test('A heading Android did not measure is saved as unknown', () async {
    recorder.startTrip();
    ride(4, gps: () => fix(heading: 0, headingAccuracy: 0));
    hit();
    await recorder.endTrip();

    expect(saved.single.headingDeg, isNull);
  });

  test('Each trip starts with fresh counters and a new sensor stream', () async {
    recorder.startTrip();
    recorder.startTrip();
    expect(sensors, hasLength(1));
    ride(4);
    hit();
    await recorder.endTrip();

    recorder.startTrip();
    expect(sensors, hasLength(2));
    expect(recorder.detected, 0);
    expect(recorder.tripMaxG, 0);
    await recorder.endTrip();
  });

  test('Sensor errors are shown instead of crashing', () async {
    recorder.startTrip();
    sensors.last.addError(StateError('No accelerometer'));
    expect(recorder.error, isA<StateError>());
    await recorder.endTrip();
  });
}
