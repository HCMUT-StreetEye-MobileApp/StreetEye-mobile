import '../services/radar/radar_models.dart';
import 'p1_route_models.dart';

/// Image source matching backend `schemas.ts` `LandmarkImage.image_source`.
enum LandmarkImageSource {
  mapillary,
  kartaview,
  teamSeed,
  localDemo,
  unknown;

  static LandmarkImageSource parse(String? raw) => switch (raw) {
        'mapillary' => LandmarkImageSource.mapillary,
        'kartaview' => LandmarkImageSource.kartaview,
        'team_seed' => LandmarkImageSource.teamSeed,
        'local_demo' => LandmarkImageSource.localDemo,
        _ => LandmarkImageSource.unknown,
      };
}

/// Delivery metadata for a turn landmark image.
///
/// Backend policy (P5): Mapillary images ALWAYS have `offlineAllowed == false`
/// and must never be persisted to disk for offline use.
class LandmarkImageInfo {
  const LandmarkImageInfo({
    required this.imageId,
    required this.source,
    required this.url,
    required this.attribution,
    this.displayOrder = 1,
    this.urlExpiresAt,
    this.offlineAllowed = false,
    this.offlineExpiresAt,
    this.compassAngle,
    this.isPanorama360 = false,
    this.fullResUrl,
  });

  final String imageId;
  final LandmarkImageSource source;
  final String url;
  final String attribution;
  final int displayOrder;
  final DateTime? urlExpiresAt;
  final bool offlineAllowed;
  final DateTime? offlineExpiresAt;
  final double? compassAngle;

  /// True when [url] (or [fullResUrl]) is an equirectangular 360° street panorama.
  final bool isPanorama360;

  /// Optional higher-resolution image URL loaded inside the full-screen viewer.
  final String? fullResUrl;

  bool get isBundledAsset => url.trim().startsWith('asset://');

  bool get hasValidUrl {
    final trimmed = url.trim();
    if (trimmed.isEmpty) return false;
    if (trimmed.startsWith('asset://')) {
      return trimmed.length > 'asset://'.length;
    }
    final uri = Uri.tryParse(trimmed);
    if (uri == null) return false;
    return uri.scheme == 'https' || uri.scheme == 'http';
  }

  bool isUrlExpired(DateTime now) =>
      urlExpiresAt != null && !now.isBefore(urlExpiresAt!);

  bool isOfflineUsable(DateTime now) {
    if (!offlineAllowed ||
        source == LandmarkImageSource.mapillary ||
        source == LandmarkImageSource.kartaview) {
      return false;
    }
    if (offlineExpiresAt != null && !now.isBefore(offlineExpiresAt!)) {
      return false;
    }
    return hasValidUrl && !isUrlExpired(now);
  }

  bool isUsable({required bool isOffline, required DateTime now}) {
    if (!hasValidUrl) return false;
    if (isOffline) return isOfflineUsable(now);
    return !isUrlExpired(now);
  }
}

/// Reason why the Turn Landmark Card fell back to text-only guidance.
enum LandmarkFallbackReason {
  missingImage,
  urlExpired,
  offlineNoImage,
  imageLoadError,
  imageTimeout,
  noEligibleCue,
  missingBearing;

  String get badgeLabelVi => switch (this) {
        LandmarkFallbackReason.offlineNoImage => 'Ngoại tuyến · chỉ dẫn chữ',
        LandmarkFallbackReason.imageTimeout => 'Mạng chậm · chỉ dẫn chữ',
        LandmarkFallbackReason.imageLoadError => 'Không tải được ảnh · chỉ dẫn chữ',
        LandmarkFallbackReason.urlExpired => 'Ảnh hết hạn · chỉ dẫn chữ',
        LandmarkFallbackReason.missingImage => 'Chỉ dẫn bằng chữ',
        LandmarkFallbackReason.noEligibleCue => 'Chưa có ảnh mốc · chỉ dẫn chữ',
        LandmarkFallbackReason.missingBearing => 'Chỉ dẫn bằng chữ',
      };
}

/// Full turn cue enriched with images, exit bearing, and fallback metadata.
class EnrichedTurnCue {
  const EnrichedTurnCue({
    required this.maneuverId,
    required this.landmarkNameVi,
    required this.instructionVi,
    required this.location,
    required this.approachBearing,
    this.exitBearing,
    this.bearingToleranceDeg = 30,
    this.cueId,
    this.landmarkId,
    this.roadName,
    this.images = const [],
    this.serverFallbackReason,
    this.isArrival = false,
  });

  final String maneuverId;
  final String landmarkNameVi;
  final String instructionVi;
  final GeoPoint location;
  final double approachBearing;
  final double? exitBearing;
  final double bearingToleranceDeg;
  final String? cueId;
  final String? landmarkId;
  final String? roadName;
  final List<LandmarkImageInfo> images;
  final LandmarkFallbackReason? serverFallbackReason;

  /// See [RouteManeuver.isArrival].
  final bool isArrival;

  TurnDirection get direction => isArrival
      ? TurnDirection.arrive
      : TurnDirection.fromBearings(approachBearing, exitBearing);

  /// Picks the highest-priority usable image under current network/expiry state.
  LandmarkImageInfo? selectUsableImage({
    required bool isOffline,
    required DateTime now,
  }) {
    for (final img in images) {
      if (img.isUsable(isOffline: isOffline, now: now)) return img;
    }
    return null;
  }

  /// Explains why no image can be rendered right now.
  LandmarkFallbackReason resolveFallbackReason({
    required bool isOffline,
    required DateTime now,
  }) {
    if (serverFallbackReason != null && images.isEmpty) {
      return serverFallbackReason!;
    }
    if (images.isEmpty) {
      return isOffline
          ? LandmarkFallbackReason.offlineNoImage
          : LandmarkFallbackReason.missingImage;
    }
    if (isOffline) {
      return LandmarkFallbackReason.offlineNoImage;
    }
    final hasAnyValidUrl = images.any((i) => i.hasValidUrl);
    if (!hasAnyValidUrl) return LandmarkFallbackReason.missingImage;
    final allExpired = images.every((i) => i.isUrlExpired(now));
    if (allExpired) return LandmarkFallbackReason.urlExpired;
    return LandmarkFallbackReason.missingImage;
  }

  EnrichedTurnCue copyWith({
    List<LandmarkImageInfo>? images,
    String? roadName,
    double? exitBearing,
    LandmarkFallbackReason? serverFallbackReason,
    bool? isArrival,
  }) =>
      EnrichedTurnCue(
        maneuverId: maneuverId,
        landmarkNameVi: landmarkNameVi,
        instructionVi: instructionVi,
        location: location,
        approachBearing: approachBearing,
        exitBearing: exitBearing ?? this.exitBearing,
        bearingToleranceDeg: bearingToleranceDeg,
        cueId: cueId,
        landmarkId: landmarkId,
        roadName: roadName ?? this.roadName,
        images: images ?? this.images,
        serverFallbackReason: serverFallbackReason ?? this.serverFallbackReason,
        isArrival: isArrival ?? this.isArrival,
      );

  factory EnrichedTurnCue.fromTurnCuePoint(TurnCuePoint cue) => EnrichedTurnCue(
        maneuverId: cue.maneuverId,
        landmarkNameVi: cue.landmarkNameVi,
        instructionVi: cue.instructionVi,
        location: GeoPoint(latitude: cue.lat, longitude: cue.lng),
        approachBearing: cue.approachBearing,
        bearingToleranceDeg: cue.bearingToleranceDeg,
      );
}
