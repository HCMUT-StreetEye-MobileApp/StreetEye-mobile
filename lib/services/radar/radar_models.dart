class HazardPoint {
  final String id;
  final String type; // e.g., "pothole", "roadwork", "unknown"
  final String severity;
  final double lat;
  final double lng;
  final double? directionBearing;
  final bool alertEligible;
  final String? warningLabel;
  final DateTime? expiresAt;

  HazardPoint({
    required this.id,
    required this.type,
    required this.severity,
    required this.lat,
    required this.lng,
    this.directionBearing,
    required this.alertEligible,
    this.warningLabel,
    this.expiresAt,
  });

  factory HazardPoint.fromJson(Map<String, dynamic> json) {
    final loc = json['location'];
    return HazardPoint(
      id: json['hazard_id'],
      type: json['hazard_type'] ?? 'unknown',
      severity: json['severity'] ?? 'unknown',
      lat: (loc['latitude'] as num).toDouble(),
      lng: (loc['longitude'] as num).toDouble(),
      directionBearing: (json['direction_bearing'] as num?)?.toDouble(),
      alertEligible: json['alert_eligible'] == true,
      warningLabel: json['warning_label'],
      expiresAt: DateTime.tryParse(json['expires_at'] ?? ''),
    );
  }
}

class TurnCuePoint {
  final String maneuverId;
  final String landmarkNameVi;
  final String instructionVi;
  final double lat;
  final double lng;
  final double approachBearing;
  final double bearingToleranceDeg;

  TurnCuePoint({
    required this.maneuverId,
    required this.landmarkNameVi,
    required this.instructionVi,
    required this.lat,
    required this.lng,
    required this.approachBearing,
    required this.bearingToleranceDeg,
  });

  factory TurnCuePoint.fromJson(Map<String, dynamic> json) {
    final cue = json['cue'];
    final loc = cue['turn_location'];
    return TurnCuePoint(
      maneuverId: json['maneuver_id'],
      landmarkNameVi: cue['landmark_name_vi'] ?? '',
      instructionVi: cue['instruction_vi'] ?? '',
      lat: (loc['latitude'] as num).toDouble(),
      lng: (loc['longitude'] as num).toDouble(),
      approachBearing: (cue['approach_bearing'] as num).toDouble(),
      bearingToleranceDeg: (cue['bearing_tolerance_deg'] as num? ?? 30).toDouble(),
    );
  }
}
