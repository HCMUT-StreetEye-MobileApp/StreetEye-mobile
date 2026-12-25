import 'package:material_ui/material_ui.dart';
import '../../models/p1_landmark_models.dart';
import '../../models/p1_route_models.dart';
import '../../state/landmark_card_controller.dart';
import '../../theme/streeteye_tokens.dart';

/// Top navigation header + Glanceable Turn Landmark Card (TASK-06).
///
/// Visual design matches Figma v0.3 (`navigation.png`):
/// - High-contrast dark banner (`#0D1526`) for sunlit motorbike readability.
/// - Displays landmark street photo with attribution + instruction pill when approaching.
/// - Smoothly falls back to text + directional icon when photo is missing, expired,
///   offline, timed out, or fails to load — NEVER blank or stuck loading.
/// - Auto-collapses cleanly once P3 emits `onPassedTurn(maneuverId)` or user dismisses.
class TurnLandmarkBanner extends StatelessWidget {
  const TurnLandmarkBanner({
    super.key,
    required this.controller,
    this.fallbackManeuver,
    this.fallbackDistanceMeters,
    this.destinationName,
    this.imageBuilder,
    this.isGpsWeak = false,
    this.isDataExpiredOffline = false,
    this.hasArrived = false,
  });

  final LandmarkCardController controller;
  final RouteManeuver? fallbackManeuver;
  final double? fallbackDistanceMeters;
  final String? destinationName;

  /// When true, replaces turn guidance with a clear GPS-weak pause header.
  final bool isGpsWeak;

  /// When true (and GPS is healthy), indicates GPS recovered while route data is expired.
  final bool isDataExpiredOffline;

  /// C20: replaces all guidance, even weak GPS, with "Đã đến" and the destination.
  final bool hasArrived;

  /// Optional override for deterministic widget testing without live HTTP image calls.
  final Widget Function(
    BuildContext context,
    LandmarkImageInfo image,
    VoidCallback onLoaded,
    VoidCallback onFailed,
  )? imageBuilder;

  static IconData iconForDirection(TurnDirection direction) => switch (direction) {
        TurnDirection.straight => Icons.straight_rounded,
        TurnDirection.slightLeft => Icons.turn_slight_left_rounded,
        TurnDirection.left => Icons.turn_left_rounded,
        TurnDirection.sharpLeft => Icons.turn_sharp_left_rounded,
        TurnDirection.slightRight => Icons.turn_slight_right_rounded,
        TurnDirection.right => Icons.turn_right_rounded,
        TurnDirection.sharpRight => Icons.turn_sharp_right_rounded,
        TurnDirection.uTurn => Icons.u_turn_left_rounded,
        TurnDirection.arrive => Icons.flag_rounded,
      };

  static String formatDistance(double? meters) {
    if (meters == null || !meters.isFinite) return 'Phía trước';
    if (meters >= 1000) {
      return '${(meters / 1000).toStringAsFixed(1).replaceAll('.', ',')} km';
    }
    final rounded = (meters / 10).round() * 10;
    return '${rounded.clamp(10, 990)} m';
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: controller,
      builder: (context, _) {
        final state = controller.state;
        final activeCue = state.activeCue;
        final showCombinedGpsWeak = isGpsWeak && !hasArrived;
        final showExpiredNote = !isGpsWeak && isDataExpiredOffline && !hasArrived;
        final isLandmarkVisible = !hasArrived &&
            !showCombinedGpsWeak &&
            !showExpiredNote &&
            state.isVisible &&
            activeCue != null;

        final direction = isLandmarkVisible
            ? activeCue.direction
            : (fallbackManeuver?.direction ?? TurnDirection.straight);

        final headerIcon = hasArrived
            ? Icons.check_rounded
            : (showCombinedGpsWeak ? Icons.gps_off_rounded : iconForDirection(direction));

        final headlineDistance = hasArrived
            ? 'Đã đến'
            : showCombinedGpsWeak
            ? 'GPS yếu'
            : (isLandmarkVisible
                ? formatDistance(state.distanceMeters)
                : (fallbackDistanceMeters != null
                    ? formatDistance(fallbackDistanceMeters)
                    : (fallbackManeuver != null
                        ? formatDistance(fallbackManeuver!.distanceFromStartMeters > 0
                            ? fallbackManeuver!.distanceFromStartMeters
                            : null)
                        : 'Đang dẫn đường')));

        final primaryInstruction = hasArrived
            ? (destinationName ?? 'Điểm đến của bạn')
            : showCombinedGpsWeak
            ? 'Dừng nhắc rẽ và cảnh báo'
            : (isLandmarkVisible
                ? (activeCue.roadName != null && !activeCue.isArrival
                    ? '${direction.labelVi} vào ${activeCue.roadName}'
                    : activeCue.instructionVi)
                : (fallbackManeuver?.instructionVi ??
                    (destinationName != null
                        ? 'Tiếp tục hướng tới $destinationName'
                        : 'Đi thẳng theo tuyến đã chọn')));

        return Container(
          width: double.infinity,
          decoration: const BoxDecoration(
            color: StreetEyeColors.navDarkSurface,
            borderRadius: StreetEyeRadii.topBanner,
            boxShadow: StreetEyeShadows.floatingCard,
          ),
          child: SafeArea(
            bottom: false,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(
                StreetEyeSpacing.lg,
                StreetEyeSpacing.md,
                StreetEyeSpacing.lg,
                StreetEyeSpacing.lg,
              ),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.center,
                    children: [
                      Icon(
                        headerIcon,
                        color: StreetEyeColors.inkOnDark,
                        size: 38,
                      ),
                      const SizedBox(width: StreetEyeSpacing.md),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              headlineDistance,
                              style: StreetEyeTypography.displayDistance.copyWith(
                                color: StreetEyeColors.inkOnDark,
                              ),
                            ),
                            const SizedBox(height: 2),
                            Text(
                              primaryInstruction,
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                              style: StreetEyeTypography.titleMedium.copyWith(
                                color: StreetEyeColors.inkOnDark,
                                fontWeight: FontWeight.w400,
                              ),
                            ),
                            if (showExpiredNote) ...[
                              const SizedBox(height: 4),
                              Text(
                                'Mất mạng · Dữ liệu hết hạn',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: StreetEyeTypography.caption.copyWith(
                                  color: StreetEyeColors.warningBg,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                            ],
                          ],
                        ),
                      ),
                      if (isLandmarkVisible)
                        Semantics(
                          button: true,
                          label: 'Thu gọn thẻ mốc ngã rẽ',
                          child: IconButton(
                            onPressed: controller.dismissManually,
                            constraints: const BoxConstraints(
                              minWidth: StreetEyeSpacing.minTouchTarget,
                              minHeight: StreetEyeSpacing.minTouchTarget,
                            ),
                            icon: const Icon(
                              Icons.close_rounded,
                              color: StreetEyeColors.inkOnDarkMuted,
                            ),
                            tooltip: 'Thu gọn thẻ mốc',
                          ),
                        ),
                    ],
                  ),
                  AnimatedSize(
                    duration: const Duration(milliseconds: 220),
                    curve: Curves.easeOutCubic,
                    child: isLandmarkVisible
                        ? Padding(
                            padding: const EdgeInsets.only(
                              top: StreetEyeSpacing.md,
                            ),
                            child: _LandmarkCardBody(
                              state: state,
                              cue: activeCue,
                              onLoaded: () =>
                                  controller.onImageLoaded(activeCue.maneuverId),
                              onFailed: () => controller
                                  .onImageLoadFailed(activeCue.maneuverId),
                              imageBuilder: imageBuilder,
                            ),
                          )
                        : const SizedBox.shrink(),
                  ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }
}

class _LandmarkCardBody extends StatelessWidget {
  const _LandmarkCardBody({
    required this.state,
    required this.cue,
    required this.onLoaded,
    required this.onFailed,
    this.imageBuilder,
  });

  final LandmarkCardState state;
  final EnrichedTurnCue cue;
  final VoidCallback onLoaded;
  final VoidCallback onFailed;
  final Widget Function(
    BuildContext context,
    LandmarkImageInfo image,
    VoidCallback onLoaded,
    VoidCallback onFailed,
  )? imageBuilder;

  @override
  Widget build(BuildContext context) {
    final activeImage = state.activeImage;
    final showPhoto = !state.isTextFallback && activeImage != null;

    return AnimatedSwitcher(
      duration: const Duration(milliseconds: 200),
      child: showPhoto
          ? _LandmarkPhotoCard(
              key: ValueKey('photo-${cue.maneuverId}-${activeImage.imageId}'),
              cue: cue,
              image: activeImage,
              isLoading: state.imagePhase == LandmarkImagePhase.loading,
              onLoaded: onLoaded,
              onFailed: onFailed,
              imageBuilder: imageBuilder,
            )
          : _LandmarkTextFallbackCard(
              key: ValueKey('fallback-${cue.maneuverId}'),
              cue: cue,
              reason: state.fallbackReason ?? LandmarkFallbackReason.missingImage,
            ),
    );
  }
}

class _LandmarkPhotoCard extends StatelessWidget {
  const _LandmarkPhotoCard({
    super.key,
    required this.cue,
    required this.image,
    required this.isLoading,
    required this.onLoaded,
    required this.onFailed,
    this.imageBuilder,
  });

  final EnrichedTurnCue cue;
  final LandmarkImageInfo image;
  final bool isLoading;
  final VoidCallback onLoaded;
  final VoidCallback onFailed;
  final Widget Function(
    BuildContext context,
    LandmarkImageInfo image,
    VoidCallback onLoaded,
    VoidCallback onFailed,
  )? imageBuilder;

  @override
  Widget build(BuildContext context) {
    return ClipRRect(
      borderRadius: StreetEyeRadii.card,
      child: SizedBox(
        height: 148,
        width: double.infinity,
        child: Stack(
          fit: StackFit.expand,
          children: [
            Container(color: StreetEyeColors.navDarkCard),
            if (imageBuilder != null)
              imageBuilder!(context, image, onLoaded, onFailed)
            else
              _NetworkLandmarkImage(
                url: image.url,
                onLoaded: onLoaded,
                onFailed: onFailed,
              ),
            if (isLoading)
              Container(
                color: StreetEyeColors.navDarkCard.withValues(alpha: 0.6),
                alignment: Alignment.center,
                child: const Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    SizedBox(
                      width: 18,
                      height: 18,
                      child: CircularProgressIndicator(
                        strokeWidth: 2,
                        color: StreetEyeColors.inkOnDark,
                      ),
                    ),
                    SizedBox(width: StreetEyeSpacing.sm),
                    Text(
                      'Đang tải ảnh mốc...',
                      style: TextStyle(
                        color: StreetEyeColors.inkOnDark,
                        fontSize: 12.5,
                      ),
                    ),
                  ],
                ),
              ),
            // Attribution badge (+ 360° indicator if panorama)
            Positioned(
              top: StreetEyeSpacing.sm,
              right: StreetEyeSpacing.sm,
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (image.isPanorama360) ...[
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 7,
                        vertical: 3,
                      ),
                      decoration: const BoxDecoration(
                        color: StreetEyeColors.primaryBlue,
                        borderRadius: StreetEyeRadii.pillRadius,
                      ),
                      child: const Text(
                        '360°',
                        style: TextStyle(
                          color: StreetEyeColors.inkOnDark,
                          fontSize: 11,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                    const SizedBox(width: 4),
                  ],
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 8,
                      vertical: 3,
                    ),
                    decoration: BoxDecoration(
                      color: StreetEyeColors.navDarkOverlay,
                      borderRadius: StreetEyeRadii.pillRadius,
                    ),
                    child: Text(
                      image.attribution,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: StreetEyeTypography.caption.copyWith(
                        color: StreetEyeColors.inkOnDark,
                        fontSize: 12,
                      ),
                    ),
                  ),
                ],
              ),
            ),
            // Landmark instruction pill (bottom-left, matching Figma v0.3)
            Positioned(
              left: StreetEyeSpacing.sm,
              right: StreetEyeSpacing.sm,
              bottom: StreetEyeSpacing.sm,
              child: Align(
                alignment: Alignment.centerLeft,
                child: Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 7,
                  ),
                  decoration: const BoxDecoration(
                    color: StreetEyeColors.navDarkOverlay,
                    borderRadius: StreetEyeRadii.control,
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(
                        TurnLandmarkBanner.iconForDirection(cue.direction),
                        color: StreetEyeColors.inkOnDark,
                        size: 18,
                      ),
                      const SizedBox(width: 6),
                      Flexible(
                        child: Text(
                          cue.instructionVi,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: StreetEyeTypography.labelBold.copyWith(
                            color: StreetEyeColors.inkOnDark,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _NetworkLandmarkImage extends StatefulWidget {
  const _NetworkLandmarkImage({
    required this.url,
    required this.onLoaded,
    required this.onFailed,
  });

  final String url;
  final VoidCallback onLoaded;
  final VoidCallback onFailed;

  @override
  State<_NetworkLandmarkImage> createState() => _NetworkLandmarkImageState();
}

class _NetworkLandmarkImageState extends State<_NetworkLandmarkImage> {
  bool _reportedLoaded = false;
  bool _reportedFailed = false;

  @override
  void didUpdateWidget(covariant _NetworkLandmarkImage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.url != widget.url) {
      _reportedLoaded = false;
      _reportedFailed = false;
    }
  }

  @override
  Widget build(BuildContext context) {
    final isAsset = widget.url.startsWith('asset://');

    Widget frameHandler(
      BuildContext context,
      Widget child,
      int? frame,
      bool wasSynchronouslyLoaded,
    ) {
      if ((wasSynchronouslyLoaded || frame != null) && !_reportedLoaded) {
        _reportedLoaded = true;
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) widget.onLoaded();
        });
      }
      return child;
    }

    Widget errorHandler(BuildContext context, Object error, StackTrace? st) {
      if (!_reportedFailed) {
        _reportedFailed = true;
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) widget.onFailed();
        });
      }
      return const SizedBox.shrink();
    }

    if (isAsset) {
      return Image.asset(
        widget.url.substring('asset://'.length),
        fit: BoxFit.cover,
        gaplessPlayback: true,
        frameBuilder: frameHandler,
        errorBuilder: errorHandler,
      );
    }

    return Image.network(
      widget.url,
      fit: BoxFit.cover,
      gaplessPlayback: true,
      frameBuilder: frameHandler,
      errorBuilder: errorHandler,
    );
  }
}

/// Text + directional icon fallback card when landmark photo cannot be displayed.
class _LandmarkTextFallbackCard extends StatelessWidget {
  const _LandmarkTextFallbackCard({
    super.key,
    required this.cue,
    required this.reason,
  });

  final EnrichedTurnCue cue;
  final LandmarkFallbackReason reason;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(StreetEyeSpacing.md),
      decoration: BoxDecoration(
        color: StreetEyeColors.navDarkCard,
        borderRadius: StreetEyeRadii.card,
        border: Border.all(color: const Color(0xFF334155)),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            width: 44,
            height: 44,
            decoration: BoxDecoration(
              color: StreetEyeColors.primaryBlue.withValues(alpha: 0.28),
              borderRadius: StreetEyeRadii.control,
            ),
            child: Icon(
              TurnLandmarkBanner.iconForDirection(cue.direction),
              color: StreetEyeColors.inkOnDark,
              size: 26,
            ),
          ),
          const SizedBox(width: StreetEyeSpacing.md),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  cue.instructionVi,
                  style: StreetEyeTypography.titleMedium.copyWith(
                    color: StreetEyeColors.inkOnDark,
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  'Mốc: ${cue.landmarkNameVi}',
                  style: StreetEyeTypography.caption.copyWith(
                    color: StreetEyeColors.inkOnDarkMuted,
                  ),
                ),
                const SizedBox(height: 6),
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 8,
                    vertical: 3,
                  ),
                  decoration: BoxDecoration(
                    color: const Color(0xFF1E293B),
                    borderRadius: StreetEyeRadii.pillRadius,
                  ),
                  child: Text(
                    reason.badgeLabelVi,
                    style: StreetEyeTypography.caption.copyWith(
                      color: StreetEyeColors.inkOnDarkMuted,
                      fontSize: 12,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
