import 'package:flutter_test/flutter_test.dart';
import 'package:streeteye_test/services/radar/gps_throttle_policy.dart';

void main() {
  late GpsThrottlePolicy policy;
  final t0 = DateTime.utc(2026, 12, 21, 1);
  const metersPerDegree = 111195.0;

  /// Position is given as metres travelled north from the start.
  bool fix(int second, {double kmh = 0, double meters = 0, double accuracy = 5}) =>
      policy.update(
        lat: 10.88 + meters / metersPerDegree,
        lng: 106.799,
        speedMps: kmh / 3.6,
        accuracyM: accuracy,
        at: t0.add(Duration(seconds: second)),
      );

  setUp(() => policy = GpsThrottlePolicy());

  test('Red light: stops only after 5 seconds standing still', () {
    for (var s = 0; s < 5; s++) {
      expect(fix(s), isFalse);
    }
    expect(policy.isStopped, isFalse);
    expect(fix(5), isTrue);
    expect(policy.isStopped, isTrue);
  });

  test('Resumes on the first fix above 5 km/h', () {
    for (var s = 0; s <= 5; s++) {
      fix(s);
    }
    expect(fix(10, kmh: 4), isFalse);
    expect(fix(15, kmh: 6), isTrue);
    expect(policy.isStopped, isFalse);
  });

  test('Resumes when the bike has moved even if the fix carries no speed', () {
    for (var s = 0; s <= 5; s++) {
      fix(s);
    }
    expect(fix(10, meters: 20), isTrue);
    expect(policy.isStopped, isFalse);
  });

  test('Riding at 10 km/h with missing speed is not mistaken for a stop', () {
    for (var s = 0; s <= 60; s++) {
      fix(s, meters: s * 10 / 3.6);
      expect(policy.isStopped, isFalse, reason: 'second $s');
    }
  });

  test('Traffic jam: short creeps restart the 5 second countdown', () {
    for (var s = 0; s <= 40; s++) {
      fix(s, kmh: s % 4 == 0 ? 4 : 0);
      expect(policy.isStopped, isFalse, reason: 'second $s');
    }
  });

  test('Inaccurate fixes cannot cause a stop, but can end one', () {
    for (var s = 0; s <= 20; s++) {
      fix(s, accuracy: 80);
    }
    expect(policy.isStopped, isFalse);

    for (var s = 21; s <= 26; s++) {
      fix(s);
    }
    expect(policy.isStopped, isTrue);
    expect(fix(30, meters: 40, accuracy: 80), isFalse, reason: 'within GPS error');
    expect(fix(31, kmh: 20, accuracy: 80), isTrue);
  });
}
