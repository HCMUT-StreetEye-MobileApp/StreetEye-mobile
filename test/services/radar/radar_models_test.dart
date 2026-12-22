import 'package:flutter_test/flutter_test.dart';
import 'package:streeteye_test/services/radar/radar_models.dart';

void main() {
  group('P5 Backend Snapshot Parsing', () {
    test('Parses HazardPoint from backend snapshot JSON', () {
      final json = {
        'hazard_id': '10000000-0000-4000-8000-000000000001',
        'hazard_type': 'pothole',
        'severity': 'medium',
        'location': {'longitude': 106.7, 'latitude': 10.8},
        'direction_bearing': null,
        'alert_eligible': true,
        'warning_label': 'unverified',
      };

      final hazard = HazardPoint.fromJson(json);

      expect(hazard.id, '10000000-0000-4000-8000-000000000001');
      expect(hazard.type, 'pothole');
      expect(hazard.lat, 10.8);
      expect(hazard.lng, 106.7);
      expect(hazard.directionBearing, isNull);
      expect(hazard.alertEligible, isTrue);
      expect(hazard.warningLabel, 'unverified');
    });

    test('Parses TurnCuePoint from backend snapshot JSON', () {
      final json = {
        'maneuver_id': 'turn-1',
        'cue': {
          'landmark_name_vi': 'Mốc DEMO A (giả lập)',
          'turn_location': {'longitude': 106.7, 'latitude': 10.8},
          'approach_bearing': 0,
          'bearing_tolerance_deg': 30,
          'instruction_vi': 'Ví dụ thử giao diện: rẽ phải tại mốc DEMO A.',
        },
      };

      final cue = TurnCuePoint.fromJson(json);

      expect(cue.maneuverId, 'turn-1');
      expect(cue.landmarkNameVi, 'Mốc DEMO A (giả lập)');
      expect(cue.lat, 10.8);
      expect(cue.lng, 106.7);
      expect(cue.approachBearing, 0.0);
      expect(cue.bearingToleranceDeg, 30.0);
    });
  });
}
