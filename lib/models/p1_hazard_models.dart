import 'package:material_ui/material_ui.dart';
import '../services/radar/radar_models.dart';
import '../theme/streeteye_tokens.dart';
import 'p1_route_models.dart';

/// Normalized hazard categories matching backend `schemas.ts` enum.
enum HazardCategory {
  pothole,
  flood,
  roadwork,
  unknown;

  static HazardCategory parse(String? raw) => switch (raw?.toLowerCase()) {
        'pothole' => HazardCategory.pothole,
        'flood' => HazardCategory.flood,
        'roadwork' => HazardCategory.roadwork,
        _ => HazardCategory.unknown,
      };

  String get labelVi => switch (this) {
        HazardCategory.pothole => 'Ổ gà',
        HazardCategory.flood => 'Ngập nước',
        HazardCategory.roadwork => 'Công trình',
        HazardCategory.unknown => 'Chưa rõ loại',
      };

  String get shortChipLabelVi => switch (this) {
        HazardCategory.pothole => 'ổ gà',
        HazardCategory.flood => 'ngập',
        HazardCategory.roadwork => 'công trình',
        HazardCategory.unknown => 'khác',
      };

  Color get color => switch (this) {
        HazardCategory.pothole => StreetEyeColors.hazardPothole,
        HazardCategory.flood => StreetEyeColors.hazardFlood,
        HazardCategory.roadwork => StreetEyeColors.hazardRoadwork,
        HazardCategory.unknown => StreetEyeColors.hazardUnknown,
      };

  Color get softColor => switch (this) {
        HazardCategory.pothole => StreetEyeColors.hazardPotholeSoft,
        HazardCategory.flood => StreetEyeColors.hazardFloodSoft,
        HazardCategory.roadwork => StreetEyeColors.hazardRoadworkSoft,
        HazardCategory.unknown => StreetEyeColors.hazardUnknownSoft,
      };

  IconData get icon => switch (this) {
        HazardCategory.pothole => Icons.warning_amber_rounded,
        HazardCategory.flood => Icons.water_drop_rounded,
        HazardCategory.roadwork => Icons.construction_rounded,
        HazardCategory.unknown => Icons.help_outline_rounded,
      };
}

/// Public approved photo attached to a hazard (shown only in pre-ride detail sheet).
class HazardEvidencePhoto {
  const HazardEvidencePhoto({
    required this.reportId,
    required this.photoNo,
    required this.url,
    this.caption,
    this.urlExpiresAt,
  });

  final String reportId;
  final int photoNo;
  final String url;
  final String? caption;
  final DateTime? urlExpiresAt;

  bool get isBundledAsset => url.trim().startsWith('asset://');

  String get assetPath {
    final trimmed = url.trim();
    return trimmed.startsWith('asset://')
        ? trimmed.substring('asset://'.length)
        : trimmed;
  }

  bool isExpired(DateTime now) =>
      urlExpiresAt != null && !now.isBefore(urlExpiresAt!);
}

/// Rich view-model parsed defensively from P5 `Hazard` JSON or P3/P4 `HazardPoint`.
class EnrichedHazard {
  const EnrichedHazard({
    required this.id,
    required this.category,
    required this.severity,
    required this.location,
    required this.alertEligible,
    this.status = 'pending',
    this.warningLabel,
    this.roadRef,
    this.directionBearing,
    this.confidenceScore,
    this.isDisputed = false,
    this.lastObservedAt,
    this.expiresAt,
    this.photos = const [],
  });

  final String id;
  final HazardCategory category;
  final String severity;
  final GeoPoint location;
  final bool alertEligible;
  final String status;
  final String? warningLabel;
  final String? roadRef;
  final double? directionBearing;
  final double? confidenceScore;
  final bool isDisputed;
  final DateTime? lastObservedAt;
  final DateTime? expiresAt;
  final List<HazardEvidencePhoto> photos;

  /// Matches Figma v0.3 visual rule: pending/unverified pins render with a dashed ring.
  bool get isUnverified =>
      warningLabel == 'unverified' || status == 'pending';

  String get severityLabelVi => switch (severity.toLowerCase()) {
        'high' => 'Mức độ cao',
        'medium' => 'Mức độ trung bình',
        'low' => 'Mức độ nhẹ',
        _ => 'Chưa rõ mức độ',
      };

  String get verificationStatusLabelVi {
    if (isDisputed) return 'Đang tranh chấp · cần xác thực';
    if (isUnverified) return 'Chờ xác thực';
    return 'Đã xác thực cộng đồng';
  }

  factory EnrichedHazard.fromHazardPoint(HazardPoint point) => EnrichedHazard(
        id: point.id,
        category: HazardCategory.parse(point.type),
        severity: point.severity,
        location: GeoPoint(latitude: point.lat, longitude: point.lng),
        alertEligible: point.alertEligible,
        warningLabel: point.warningLabel,
        status: point.warningLabel == 'unverified' ? 'pending' : 'active',
        directionBearing: point.directionBearing,
        expiresAt: point.expiresAt,
      );
}

/// Cluster of nearby hazards when map is zoomed out (from Assignment 2 v0.3 usability test).
class HazardCluster {
  const HazardCluster({
    required this.id,
    required this.center,
    required this.hazards,
  });

  final String id;
  final GeoPoint center;
  final List<EnrichedHazard> hazards;

  bool get isCluster => hazards.length > 1;
  EnrichedHazard get primaryHazard => hazards.first;
}
