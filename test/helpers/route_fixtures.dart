import 'package:streeteye_test/services/offline/route_snapshot.dart';

final serverStart = DateTime.utc(2026, 12, 21, 1);

RouteRequest routeRequest([String revision = 'route-a']) => RouteRequest(
      routeRevision: revision,
      coordinates: const [
        [106.798, 10.88],
        [106.8, 10.88],
      ],
      maneuvers: const [
        {
          'maneuver_id': 'turn-1',
          'location': {'longitude': 106.8, 'latitude': 10.88},
          'approach_bearing': 90,
          'exit_bearing': 0,
        },
      ],
    );

/// Same shape as the live `POST /api/v1/route-snapshots` response.
Map<String, dynamic> snapshotJson({
  String revision = 'route-a',
  DateTime? generatedAt,
  Map<String, Duration> hazards = const {'h1': Duration(hours: 24)},
  bool complete = true,
}) {
  final generated = generatedAt ?? serverStart;
  return {
    'snapshot_id': '185577d3-895a-4a7d-85ab-b4ed68d04d48',
    'data_mode': 'demo',
    'route_revision': revision,
    'policy_version': 'be04-draft-1',
    'generated_at': generated.toIso8601String(),
    'expires_at': generated.add(const Duration(minutes: 30)).toIso8601String(),
    'complete': complete,
    'hazards': [
      for (final h in hazards.entries)
        {
          'hazard_id': h.key,
          'hazard_type': 'pothole',
          'severity': 'low',
          'location': {'longitude': 106.799, 'latitude': 10.88},
          'direction_bearing': null,
          'expires_at': generated.add(h.value).toIso8601String(),
          'alert_eligible': true,
          'warning_label': 'unverified',
        },
    ],
    'turn_cues': [
      {
        'maneuver_id': 'turn-1',
        'cue': {
          'landmark_name_vi': 'Mốc minh họa dhqg',
          'turn_location': {'latitude': 10.88, 'longitude': 106.8},
          'approach_bearing': 90,
          'exit_bearing': 0,
          'bearing_tolerance_deg': 25,
          'instruction_vi': 'Rẽ trái tại mốc minh họa',
          'images': <Object>[],
        },
      },
    ],
    'cue_fallbacks': <Object>[],
    'warnings': ['NO_OFFLINE_IMAGE'],
  };
}
