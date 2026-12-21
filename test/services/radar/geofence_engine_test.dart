import 'package:flutter_test/flutter_test.dart';
import 'package:streeteye_test/services/radar/geofence_engine.dart';
import 'package:streeteye_test/services/radar/radar_models.dart';

void main() {
  late GeofenceEngine engine;

  // Coordinates from demo.json (dhqg route: heading East = 90°)
  final pothole = HazardPoint(
    id: 'h1',
    type: 'pothole',
    severity: 'low',
    lat: 10.880,
    lng: 106.799,
    alertEligible: true,
  );

  final ineligibleHazard = HazardPoint(
    id: 'h_expired',
    type: 'roadwork',
    severity: 'medium',
    lat: 10.880,
    lng: 106.799,
    alertEligible: false,
  );

  final turnCue = TurnCuePoint(
    maneuverId: 'turn-1',
    landmarkNameVi: 'Mốc minh họa dhqg',
    instructionVi: 'Rẽ trái tại mốc minh họa',
    lat: 10.880,
    lng: 106.800,
    approachBearing: 90,
    bearingToleranceDeg: 30,
  );

  setUp(() {
    engine = GeofenceEngine();
  });

  group('Hazard Geofencing', () {
    test('Does NOT trigger when hazard is beyond 100m (~131m away)', () {
      final alerts = engine.evaluate(
        userLat: 10.880,
        userLng: 106.7978, // ~131m west of h1
        userHeading: 90,
        hazards: [pothole],
        turnCues: [],
        onApproachingTurn: (_) {},
        onPassedTurn: (_) {},
      );

      expect(alerts, isEmpty);
    });

    test('Triggers alert when hazard is ~76m ahead in travel direction', () {
      final alerts = engine.evaluate(
        userLat: 10.880,
        userLng: 106.7983, // ~76m west of h1
        userHeading: 90,
        hazards: [pothole],
        turnCues: [],
        onApproachingTurn: (_) {},
        onPassedTurn: (_) {},
      );

      expect(alerts.length, 1);
      expect(alerts.first.id, 'h1');
    });

    test('Does NOT spam the same hazard twice in a row', () {
      engine.evaluate(
        userLat: 10.880,
        userLng: 106.7983,
        userHeading: 90,
        hazards: [pothole],
        turnCues: [],
        onApproachingTurn: (_) {},
        onPassedTurn: (_) {},
      );

      final secondAlerts = engine.evaluate(
        userLat: 10.880,
        userLng: 106.7984,
        userHeading: 90,
        hazards: [pothole],
        turnCues: [],
        onApproachingTurn: (_) {},
        onPassedTurn: (_) {},
      );

      expect(secondAlerts, isEmpty);
    });

    test('Resets cooldown after moving > 150m away so hazard can re-alert', () {
      // 1. Trigger once
      final first = engine.evaluate(
        userLat: 10.880,
        userLng: 106.7983,
        userHeading: 90,
        hazards: [pothole],
        turnCues: [],
        onApproachingTurn: (_) {},
        onPassedTurn: (_) {},
      );
      expect(first.length, 1);

      // 2. Move ~218m away (> 150m clears cooldown)
      engine.evaluate(
        userLat: 10.880,
        userLng: 106.8010,
        userHeading: 90,
        hazards: [pothole],
        turnCues: [],
        onApproachingTurn: (_) {},
        onPassedTurn: (_) {},
      );

      // 3. Approach again -> should alert again
      final second = engine.evaluate(
        userLat: 10.880,
        userLng: 106.7983,
        userHeading: 90,
        hazards: [pothole],
        turnCues: [],
        onApproachingTurn: (_) {},
        onPassedTurn: (_) {},
      );
      expect(second.length, 1);
    });

    test('Handles 355° / 5° compass wrap-around correctly', () {
      final northHazard = HazardPoint(
        id: 'h_north',
        type: 'pothole',
        severity: 'high',
        lat: 10.8806, // ~67m north
        lng: 106.79905, // ~5m east (bearing ~4.7°)
        alertEligible: true,
      );

      final alerts = engine.evaluate(
        userLat: 10.8800,
        userLng: 106.7990,
        userHeading: 355.0, // ~9.7° difference across 0°/360° boundary
        hazards: [northHazard],
        turnCues: [],
        onApproachingTurn: (_) {},
        onPassedTurn: (_) {},
      );

      expect(alerts.length, 1);
      expect(alerts.first.id, 'h_north');
    });

    test('Ignores hazard if bike is heading in the opposite direction', () {
      final alerts = engine.evaluate(
        userLat: 10.880,
        userLng: 106.7983,
        userHeading: 270,
        hazards: [pothole],
        turnCues: [],
        onApproachingTurn: (_) {},
        onPassedTurn: (_) {},
      );

      expect(alerts, isEmpty);
    });

    test('Ignores hazards with alertEligible == false', () {
      final alerts = engine.evaluate(
        userLat: 10.880,
        userLng: 106.7983,
        userHeading: 90,
        hazards: [ineligibleHazard],
        turnCues: [],
        onApproachingTurn: (_) {},
        onPassedTurn: (_) {},
      );

      expect(alerts, isEmpty);
    });
  });

  group('Turn Cue Triggers (P1 Handoff)', () {
    test('Emits onApproachingTurn then onPassedTurn', () {
      String? approachedId;
      String? passedId;

      // 1. Approaching (~76m before turn, heading 90°)
      engine.evaluate(
        userLat: 10.880,
        userLng: 106.7993,
        userHeading: 90,
        hazards: [],
        turnCues: [turnCue],
        onApproachingTurn: (c) => approachedId = c.maneuverId,
        onPassedTurn: (id) => passedId = id,
      );
      expect(approachedId, 'turn-1');
      expect(passedId, isNull);

      // 2. Passed turn (< 15m away)
      engine.evaluate(
        userLat: 10.880,
        userLng: 106.79995,
        userHeading: 90,
        hazards: [],
        turnCues: [turnCue],
        onApproachingTurn: (_) {},
        onPassedTurn: (id) => passedId = id,
      );
      expect(passedId, 'turn-1');
    });

    test('Ignores turn cue when approaching outside bearing tolerance', () {
      String? approachedId;

      // Approaching from South heading North (0°) when cue expects East (90° ± 30°)
      engine.evaluate(
        userLat: 10.8794,
        userLng: 106.800,
        userHeading: 0,
        hazards: [],
        turnCues: [turnCue],
        onApproachingTurn: (c) => approachedId = c.maneuverId,
        onPassedTurn: (_) {},
      );

      expect(approachedId, isNull);
    });
  });
}
