import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import '../../models/p1_hazard_models.dart';
import '../../models/p1_landmark_models.dart';
import '../../models/p1_route_models.dart';
import '../../state/location_permission_controller.dart';
import '../../state/navigation_controller.dart';
import '../../theme/streeteye_tokens.dart';
import '../components/common/permission_rationale_view.dart';
import '../components/common/state_feedback_view.dart';
import '../components/map/hazard_detail_sheet.dart';
import '../components/map/streeteye_map_view.dart';
import '../components/navigation/street_view_360_viewer.dart';
import '../components/navigation/turn_landmark_card.dart';

/// Route Preview screen faithful to Figma v0.3 (`route.png`), upgraded with
/// Google-Maps-style step-by-step landmark preview & hazard photo inspection.
class RoutePreviewScreen extends StatefulWidget {
  const RoutePreviewScreen({
    super.key,
    required this.controller,
    this.onHazardTap,
    this.disableNetworkTiles = false,
  });

  final NavigationController controller;
  final void Function(BuildContext context, EnrichedHazard hazard)? onHazardTap;
  final bool disableNetworkTiles;

  static String formatArrivalClock(int durationSeconds) {
    return formatClock(DateTime.now().add(Duration(seconds: durationSeconds)));
  }

  static String formatClock(DateTime time) {
    final h = time.hour.toString().padLeft(2, '0');
    final m = time.minute.toString().padLeft(2, '0');
    return '$h:$m';
  }

  static String formatDistanceKm(double meters) {
    if (meters < 1000) return '${meters.round()} m';
    return '${(meters / 1000).toStringAsFixed(1).replaceAll('.', ',')} km';
  }

  @override
  State<RoutePreviewScreen> createState() => _RoutePreviewScreenState();
}

class _RoutePreviewScreenState extends State<RoutePreviewScreen> {
  String? _lastRouteId;
  int? _focusedStepIndex;
  GeoPoint? _focusedMapPoint;
  String? _focusedMapLabel;
  int _focusVersion = 0;
  int _resetCameraVersion = 0;
  bool _hazardsExpanded = false;
  bool _stepsExpanded = false;

  void _syncRouteIdentity(PlannedRouteOption? selected) {
    if (selected?.id != _lastRouteId) {
      _lastRouteId = selected?.id;
      _focusedStepIndex = null;
      _focusedMapPoint = null;
      _focusedMapLabel = null;
      _hazardsExpanded = false;
      _stepsExpanded = false;
    }
  }

  void _focusStep(int index, List<RouteManeuver> maneuvers) {
    if (index < 0 || index >= maneuvers.length) return;
    final m = maneuvers[index];
    HapticFeedback.selectionClick();
    setState(() {
      _focusedStepIndex = index;
      _focusedMapPoint = m.location;
      _focusedMapLabel = 'Bước ${index + 1}';
      _focusVersion++;
    });
  }

  void _clearFocusAndFitRoute() {
    HapticFeedback.selectionClick();
    setState(() {
      _focusedStepIndex = null;
      _focusedMapPoint = null;
      _focusedMapLabel = null;
      _resetCameraVersion++;
    });
  }

  void _focusHazard(EnrichedHazard hazard) {
    HapticFeedback.selectionClick();
    setState(() {
      _focusedStepIndex = null;
      _focusedMapPoint = hazard.location;
      _focusedMapLabel = hazard.category.labelVi;
      _focusVersion++;
    });
    final onHazardTap = widget.onHazardTap;
    if (onHazardTap != null) {
      onHazardTap(context, hazard);
      return;
    }
    HazardDetailSheet.show(
      context,
      cluster: HazardCluster(
        id: hazard.id,
        center: hazard.location,
        hazards: [hazard],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final c = widget.controller;
    final screenHeight = MediaQuery.sizeOf(context).height;
    final sheetMaxHeight = (screenHeight * 0.48).clamp(240.0, 440.0);
    final topPad = (screenHeight * 0.16).clamp(92.0, 140.0);
    final bottomPad = (sheetMaxHeight + 24).clamp(220.0, screenHeight * 0.56);

    return ListenableBuilder(
      listenable: Listenable.merge([c, c.permissionController]),
      builder: (context, _) {
        final selected = c.selectedRoute;
        final alternative = c.alternativeRoute;
        final destination = c.selectedDestination;
        _syncRouteIdentity(selected);

        final maneuvers = selected?.maneuvers ?? const <RouteManeuver>[];
        final activeStepIdx = (_focusedStepIndex != null &&
                _focusedStepIndex! >= 0 &&
                _focusedStepIndex! < maneuvers.length)
            ? _focusedStepIndex
            : null;
        final stepTopPad = activeStepIdx != null ? 350.0 : topPad;

        return Stack(
          children: [
            Positioned.fill(
              child: StreetEyeMapView(
                tileUrlTemplate: c.env.tileUrlTemplate,
                initialCenter: selected?.bounds.center ?? c.userLocation,
                initialZoom: 15.2,
                userLocation: c.userLocation,
                primaryRoute: selected,
                alternativeRoute: alternative,
                destination: destination,
                focusedPoint: _focusedMapPoint,
                focusVersion: _focusVersion,
                focusedLabel: _focusedMapLabel,
                hazards: c.activeHazards,
                fitBoundsPadding:
                    EdgeInsets.fromLTRB(36, stepTopPad, 36, bottomPad),
                cameraResetVersion: _resetCameraVersion,
                onHazardTap: widget.onHazardTap,
                disableNetworkTiles: widget.disableNetworkTiles,
              ),
            ),

            // Top Floating Header: Origin/Destination OR Google-Maps-style Step Preview Card
            Positioned(
              top: 0,
              left: 0,
              right: 0,
              child: SafeArea(
                bottom: false,
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(
                    StreetEyeSpacing.lg,
                    StreetEyeSpacing.md,
                    StreetEyeSpacing.lg,
                    0,
                  ),
                  child: activeStepIdx != null
                      ? _StepPreviewCard(
                          stepIndex: activeStepIdx,
                          totalSteps: maneuvers.length,
                          maneuver: maneuvers[activeStepIdx],
                          cue: c.cueForManeuver(
                            maneuvers[activeStepIdx].maneuverId,
                          ),
                          isEnriching: c.isEnrichingLandmarkPhotos,
                          onPrevious: activeStepIdx > 0
                              ? () => _focusStep(activeStepIdx - 1, maneuvers)
                              : null,
                          onNext: activeStepIdx < maneuvers.length - 1
                              ? () => _focusStep(activeStepIdx + 1, maneuvers)
                              : null,
                          onClose: _clearFocusAndFitRoute,
                        )
                      : _OriginDestinationCard(
                          originLabel:
                              selected?.originLabel ?? 'Vị trí của bạn',
                          destinationLabel:
                              destination?.name ?? 'Đang tải điểm đến...',
                          onBack: c.backToExplore,
                        ),
                ),
              ),
            ),

            // Bottom Sheet with route summary, hazards, alternative, steps & pinned actions
            Positioned(
              left: 0,
              right: 0,
              bottom: 0,
              child: Container(
                constraints: BoxConstraints(maxHeight: sheetMaxHeight),
                decoration: const BoxDecoration(
                  color: StreetEyeColors.surfaceWhite,
                  borderRadius: StreetEyeRadii.bottomSheet,
                  boxShadow: StreetEyeShadows.bottomSheet,
                ),
                child: SafeArea(
                  top: false,
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Flexible(
                        child: SingleChildScrollView(
                          padding: const EdgeInsets.fromLTRB(
                            StreetEyeSpacing.xl,
                            StreetEyeSpacing.md,
                            StreetEyeSpacing.xl,
                            StreetEyeSpacing.md,
                          ),
                          child: _buildSheetBody(
                            context,
                            selected,
                            alternative,
                            maneuvers,
                          ),
                        ),
                      ),
                      if (selected != null && !c.isLoadingRoutes)
                        Container(
                          width: double.infinity,
                          padding: const EdgeInsets.fromLTRB(
                            StreetEyeSpacing.xl,
                            StreetEyeSpacing.md,
                            StreetEyeSpacing.xl,
                            StreetEyeSpacing.md,
                          ),
                          decoration: const BoxDecoration(
                            color: StreetEyeColors.surfaceWhite,
                            border: Border(
                              top: BorderSide(color: StreetEyeColors.borderLight),
                            ),
                          ),
                          child: Row(
                            children: [
                              if (maneuvers.isNotEmpty) ...[
                                OutlinedButton.icon(
                                  onPressed: () => _focusStep(
                                    activeStepIdx ?? 0,
                                    maneuvers,
                                  ),
                                  style: OutlinedButton.styleFrom(
                                    minimumSize: const Size(0, 48),
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 14,
                                    ),
                                  ),
                                  icon: const Icon(
                                    Icons.view_carousel_outlined,
                                    size: 18,
                                  ),
                                  label: const Text('Xem từng bước'),
                                ),
                                const SizedBox(width: StreetEyeSpacing.md),
                              ],
                              Expanded(
                                child: ElevatedButton.icon(
                                  onPressed: () {
                                    HapticFeedback.mediumImpact();
                                    c.startNavigation();
                                  },
                                  icon: const Icon(
                                    Icons.near_me_rounded,
                                    size: 20,
                                  ),
                                  label: const Text('Bắt đầu'),
                                ),
                              ),
                            ],
                          ),
                        ),
                    ],
                  ),
                ),
              ),
            ),
          ],
        );
      },
    );
  }

  Widget _buildSheetBody(
    BuildContext context,
    PlannedRouteOption? selected,
    PlannedRouteOption? alternative,
    List<RouteManeuver> maneuvers,
  ) {
    final c = widget.controller;
    if (c.isLoadingRoutes) {
      return ConstrainedBox(
        constraints: const BoxConstraints(minHeight: 220),
        child: const StateFeedbackView(
          icon: Icons.route_rounded,
          title: 'Đang tính lộ trình tối ưu...',
          message:
              'Đang lấy tuyến đường và kiểm tra các điểm nguy hiểm phía trước.',
          isLoading: true,
        ),
      );
    }

    if (selected == null) {
      return ConstrainedBox(
        constraints: const BoxConstraints(minHeight: 240),
        child: StateFeedbackView(
          icon: Icons.error_outline_rounded,
          iconColor: StreetEyeColors.quickFlagRed,
          iconBgColor: StreetEyeColors.quickFlagRedSoft,
          title: 'Không tạo được lộ trình',
          message: c.routeError ??
              'Kiểm tra kết nối mạng và thử tải lại tuyến đường.',
          primaryActionLabel: 'Thử lại',
          onPrimaryAction: c.retryRoutePreview,
          secondaryActionLabel: 'Chọn điểm đến khác',
          onSecondaryAction: c.backToExplore,
        ),
      );
    }

    final hazards = c.activeHazards;
    final permPhase = c.permissionController.phase;
    final needsPermissionPrompt =
        permPhase == LocationPermissionPhase.deniedTemporarily ||
            permPhase == LocationPermissionPhase.permanentlyDenied ||
            permPhase == LocationPermissionPhase.serviceDisabled;

    final now = DateTime.now().toUtc();
    var photoCount = 0;
    for (final m in maneuvers) {
      final cue = c.cueForManeuver(m.maneuverId);
      if (cue != null &&
          cue.selectUsableImage(isOffline: false, now: now) != null) {
        photoCount++;
      }
    }

    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Center(
          child: Container(
            width: 40,
            height: 4,
            margin: const EdgeInsets.only(bottom: StreetEyeSpacing.md),
            decoration: const BoxDecoration(
              color: StreetEyeColors.borderLight,
              borderRadius: StreetEyeRadii.pillRadius,
            ),
          ),
        ),
        Row(
          crossAxisAlignment: CrossAxisAlignment.baseline,
          textBaseline: TextBaseline.alphabetic,
          children: [
            Text(
              '${selected.durationMinutes} phút',
              style: StreetEyeTypography.etaHeadline,
            ),
            if (selected.isOfflineFallback) ...[
              const SizedBox(width: StreetEyeSpacing.sm),
              Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                decoration: const BoxDecoration(
                  color: StreetEyeColors.offlineBg,
                  borderRadius: StreetEyeRadii.pillRadius,
                ),
                child: Text(
                  'Tuyến dự phòng',
                  style: StreetEyeTypography.caption.copyWith(
                    color: StreetEyeColors.offlineInk,
                    fontWeight: FontWeight.w700,
                    fontSize: 12,
                  ),
                ),
              ),
            ],
          ],
        ),
        const SizedBox(height: 2),
        Text(
          '${RoutePreviewScreen.formatDistanceKm(selected.distanceMeters)} · đến ${RoutePreviewScreen.formatArrivalClock(selected.durationSeconds)}',
          style: StreetEyeTypography.bodyMedium,
        ),
        const SizedBox(height: StreetEyeSpacing.md),

        // Hazard summary card (with expandable photo list & sample preview button)
        _HazardSummaryCard(
          hazards: hazards,
          isLoading: c.isLoadingPreviewSnapshot,
          errorMessage: c.routeError,
          expanded: _hazardsExpanded,
          showSampleButton: c.env.devSimulationEnabled,
          onToggleExpanded: () =>
              setState(() => _hazardsExpanded = !_hazardsExpanded),
          onHazardTap: _focusHazard,
          onInjectSampleHazards: () {
            c.devInjectSampleHazardsOnRoute();
            setState(() => _hazardsExpanded = true);
          },
          onRetry: c.retryRoutePreview,
        ),

        if (alternative != null) ...[
          const SizedBox(height: StreetEyeSpacing.md),
          _AlternativeRouteRow(
            alternative: alternative,
            primaryDurationMin: selected.durationMinutes,
            onTap: () {
              HapticFeedback.selectionClick();
              c.swapToAlternativeRoute();
            },
          ),
        ],

        const SizedBox(height: StreetEyeSpacing.md),
        _VoiceAlertToggleRow(
          enabled: c.audioEnabled,
          onChanged: c.setAudioEnabled,
        ),

        if (maneuvers.isNotEmpty) ...[
          const SizedBox(height: StreetEyeSpacing.sm),
          _TurnStepsExpander(
            maneuvers: maneuvers,
            photoCount: photoCount,
            isEnrichingPhotos: c.isEnrichingLandmarkPhotos,
            expanded: _stepsExpanded,
            focusedIndex: _focusedStepIndex,
            cueLookup: c.cueForManeuver,
            onToggleExpanded: () =>
                setState(() => _stepsExpanded = !_stepsExpanded),
            onStepTap: (idx) => _focusStep(idx, maneuvers),
          ),
        ],

        if (needsPermissionPrompt) ...[
          const SizedBox(height: StreetEyeSpacing.md),
          PermissionRationaleBanner(
            phase: permPhase,
            onRequestPermission: c.permissionController.requestForNavigation,
            onOpenSettings: c.permissionController.openSettings,
            onContinueDemo: () => c.startNavigation(allowWithoutGps: true),
          ),
        ],
      ],
    );
  }
}

class _StepPreviewCard extends StatelessWidget {
  const _StepPreviewCard({
    required this.stepIndex,
    required this.totalSteps,
    required this.maneuver,
    required this.cue,
    required this.isEnriching,
    required this.onPrevious,
    required this.onNext,
    required this.onClose,
  });

  final int stepIndex;
  final int totalSteps;
  final RouteManeuver maneuver;
  final EnrichedTurnCue? cue;
  final bool isEnriching;
  final VoidCallback? onPrevious;
  final VoidCallback? onNext;
  final VoidCallback onClose;

  @override
  Widget build(BuildContext context) {
    final now = DateTime.now().toUtc();
    final image = cue?.selectUsableImage(isOffline: false, now: now);
    final segText = maneuver.segmentDistanceMeters > 0
        ? 'Đi ${RoutePreviewScreen.formatDistanceKm(maneuver.segmentDistanceMeters)} → '
        : '';

    return Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 520),
        child: Container(
          padding: const EdgeInsets.all(StreetEyeSpacing.md),
          decoration: const BoxDecoration(
            color: StreetEyeColors.navDarkSurface,
            borderRadius: StreetEyeRadii.card,
            boxShadow: StreetEyeShadows.floatingCard,
          ),
          child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Container(
                width: 40,
                height: 40,
                decoration: BoxDecoration(
                  color: StreetEyeColors.navDarkCard,
                  borderRadius: StreetEyeRadii.control,
                ),
                child: Icon(
                  TurnLandmarkBanner.iconForDirection(maneuver.direction),
                  color: StreetEyeColors.inkOnDark,
                  size: 24,
                ),
              ),
              const SizedBox(width: StreetEyeSpacing.md),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Bước ${stepIndex + 1}/$totalSteps · Cách xuất phát ${RoutePreviewScreen.formatDistanceKm(maneuver.distanceFromStartMeters)}',
                      style: StreetEyeTypography.caption.copyWith(
                        color: StreetEyeColors.inkOnDarkMuted,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      '$segText${maneuver.instructionVi}',
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: StreetEyeTypography.titleMedium.copyWith(
                        color: StreetEyeColors.inkOnDark,
                        fontSize: 15,
                      ),
                    ),
                  ],
                ),
              ),
              IconButton(
                onPressed: onClose,
                constraints: const BoxConstraints(
                  minWidth: StreetEyeSpacing.minTouchTarget,
                  minHeight: StreetEyeSpacing.minTouchTarget,
                ),
                icon: const Icon(
                  Icons.close_rounded,
                  color: StreetEyeColors.inkOnDarkMuted,
                ),
                tooltip: 'Về toàn tuyến',
              ),
            ],
          ),
          const SizedBox(height: StreetEyeSpacing.sm),
          if (image != null)
            StreetView360Viewer(
              image: image,
              targetHeadingDeg: maneuver.approachBearing,
              height: 172,
              interactive: true,
              fallbackWidget: _noPhotoStrip(isEnriching: false),
              onExpandFullScreen: () => StreetView360Modal.show(
                context,
                image: image,
                title: 'Bước ${stepIndex + 1}/$totalSteps · ${maneuver.roadName ?? maneuver.direction.labelVi}',
                subtitle: '$segText${maneuver.instructionVi}',
                targetHeadingDeg: maneuver.approachBearing,
              ),
            )
          else
            _noPhotoStrip(isEnriching: isEnriching),
          const SizedBox(height: StreetEyeSpacing.sm),
          Row(
            children: [
              Expanded(
                child: OutlinedButton.icon(
                  onPressed: onPrevious,
                  style: OutlinedButton.styleFrom(
                    foregroundColor: StreetEyeColors.inkOnDark,
                    disabledForegroundColor:
                        StreetEyeColors.inkOnDarkMuted.withValues(alpha: 0.45),
                    side: const BorderSide(color: Color(0xFF475569)),
                    minimumSize: const Size(0, 48),
                  ),
                  icon: const Icon(Icons.chevron_left_rounded, size: 20),
                  label: const Text('Trước'),
                ),
              ),
              const SizedBox(width: StreetEyeSpacing.sm),
              TextButton(
                onPressed: onClose,
                style: TextButton.styleFrom(
                  foregroundColor: StreetEyeColors.inkOnDark,
                  minimumSize: const Size(0, 48),
                ),
                child: const Text('Toàn tuyến'),
              ),
              const SizedBox(width: StreetEyeSpacing.sm),
              Expanded(
                child: ElevatedButton.icon(
                  onPressed: onNext,
                  style: ElevatedButton.styleFrom(
                    backgroundColor: StreetEyeColors.primaryBlue,
                    foregroundColor: StreetEyeColors.surfaceWhite,
                    disabledBackgroundColor: const Color(0xFF1E293B),
                    disabledForegroundColor:
                        StreetEyeColors.inkOnDarkMuted.withValues(alpha: 0.45),
                    minimumSize: const Size(0, 48),
                  ),
                  icon: const Icon(Icons.chevron_right_rounded, size: 20),
                  label: const Text('Tiếp'),
                ),
              ),
            ],
          ),
        ],
      ),
        ),
      ),
    );
  }

  Widget _noPhotoStrip({required bool isEnriching}) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: BoxDecoration(
        color: StreetEyeColors.navDarkCard,
        borderRadius: StreetEyeRadii.control,
      ),
      child: Row(
        children: [
          Icon(
            isEnriching
                ? Icons.photo_library_outlined
                : Icons.signpost_outlined,
            size: 18,
            color: StreetEyeColors.inkOnDarkMuted,
          ),
          const SizedBox(width: StreetEyeSpacing.sm),
          Expanded(
            child: Text(
              isEnriching
                  ? 'Đang tìm ảnh mặt đường / 360° gần ngã rẽ này...'
                  : 'Chưa có ảnh mặt đường tại ngã rẽ này · chỉ dẫn theo tên đường',
              style: StreetEyeTypography.caption.copyWith(
                color: StreetEyeColors.inkOnDarkMuted,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _LandmarkThumbImage extends StatelessWidget {
  const _LandmarkThumbImage({
    required this.image,
    required this.fallbackWidget,
  });

  final LandmarkImageInfo image;
  final Widget fallbackWidget;

  @override
  Widget build(BuildContext context) {
    if (image.isBundledAsset) {
      final path = image.url.trim().substring('asset://'.length);
      return Image.asset(
        path,
        fit: BoxFit.cover,
        errorBuilder: (_, _, _) => fallbackWidget,
      );
    }
    return Image.network(
      image.url,
      fit: BoxFit.cover,
      errorBuilder: (_, _, _) => fallbackWidget,
    );
  }
}

class _OriginDestinationCard extends StatelessWidget {
  const _OriginDestinationCard({
    required this.originLabel,
    required this.destinationLabel,
    required this.onBack,
  });

  final String originLabel;
  final String destinationLabel;
  final VoidCallback onBack;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(
        horizontal: StreetEyeSpacing.sm,
        vertical: StreetEyeSpacing.md,
      ),
      decoration: const BoxDecoration(
        color: StreetEyeColors.surfaceWhite,
        borderRadius: StreetEyeRadii.card,
        boxShadow: StreetEyeShadows.floatingCard,
      ),
      child: Row(
        children: [
          IconButton(
            onPressed: onBack,
            constraints: const BoxConstraints(
              minWidth: StreetEyeSpacing.minTouchTarget,
              minHeight: StreetEyeSpacing.minTouchTarget,
            ),
            icon: const Icon(
              Icons.chevron_left_rounded,
              size: 28,
              color: StreetEyeColors.inkPrimary,
            ),
            tooltip: 'Quay lại tìm điểm đến',
          ),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Container(
                      width: 10,
                      height: 10,
                      decoration: const BoxDecoration(
                        color: StreetEyeColors.primaryBlue,
                        shape: BoxShape.circle,
                      ),
                    ),
                    const SizedBox(width: StreetEyeSpacing.sm),
                    Expanded(
                      child: Text(
                        originLabel,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: StreetEyeTypography.bodyMedium.copyWith(
                          color: StreetEyeColors.inkPrimary,
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                Row(
                  children: [
                    Container(
                      width: 10,
                      height: 10,
                      decoration: const BoxDecoration(
                        color: StreetEyeColors.inkPrimary,
                        shape: BoxShape.circle,
                      ),
                    ),
                    const SizedBox(width: StreetEyeSpacing.sm),
                    Expanded(
                      child: Text(
                        destinationLabel,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: StreetEyeTypography.titleMedium.copyWith(
                          fontSize: 15,
                        ),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
          const SizedBox(width: StreetEyeSpacing.sm),
        ],
      ),
    );
  }
}

class _HazardSummaryCard extends StatelessWidget {
  const _HazardSummaryCard({
    required this.hazards,
    required this.isLoading,
    required this.errorMessage,
    required this.expanded,
    required this.showSampleButton,
    required this.onToggleExpanded,
    required this.onHazardTap,
    required this.onInjectSampleHazards,
    required this.onRetry,
  });

  final List<EnrichedHazard> hazards;
  final bool isLoading;
  final String? errorMessage;
  final bool expanded;
  final bool showSampleButton;
  final VoidCallback onToggleExpanded;
  final ValueChanged<EnrichedHazard> onHazardTap;
  final VoidCallback onInjectSampleHazards;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(StreetEyeSpacing.md),
      decoration: const BoxDecoration(
        color: StreetEyeColors.surfaceSubtle,
        borderRadius: StreetEyeRadii.card,
      ),
      child: isLoading
          ? const Row(
              children: [
                SizedBox(
                  width: 18,
                  height: 18,
                  child: CircularProgressIndicator(strokeWidth: 2),
                ),
                SizedBox(width: StreetEyeSpacing.md),
                Expanded(
                  child: Text(
                    'Đang kiểm tra điểm nguy hiểm & mốc rẽ trên tuyến...',
                    style: StreetEyeTypography.bodyMedium,
                  ),
                ),
              ],
            )
          : errorMessage != null && hazards.isEmpty
              ? Row(
                  children: [
                    const Icon(
                      Icons.warning_amber_rounded,
                      color: StreetEyeColors.warningInk,
                      size: 20,
                    ),
                    const SizedBox(width: StreetEyeSpacing.sm),
                    Expanded(
                      child: Text(
                        errorMessage!,
                        style: StreetEyeTypography.caption,
                      ),
                    ),
                    TextButton(
                      onPressed: onRetry,
                      child: const Text('Thử lại'),
                    ),
                  ],
                )
              : Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Icon(
                          hazards.isEmpty
                              ? Icons.verified_rounded
                              : Icons.warning_amber_rounded,
                          color: hazards.isEmpty
                              ? StreetEyeColors.etaGreen
                              : StreetEyeColors.quickFlagRed,
                          size: 20,
                        ),
                        const SizedBox(width: StreetEyeSpacing.sm),
                        Expanded(
                          child: Text(
                            hazards.isEmpty
                                ? 'Chưa ghi nhận điểm nguy hiểm trên tuyến'
                                : '${hazards.length} điểm nguy hiểm trên tuyến',
                            style: StreetEyeTypography.titleMedium.copyWith(
                              fontSize: 15,
                            ),
                          ),
                        ),
                        if (hazards.isNotEmpty)
                          TextButton(
                            onPressed: onToggleExpanded,
                            child: Text(expanded ? 'Thu gọn' : 'Xem danh sách'),
                          ),
                      ],
                    ),
                    if (hazards.isEmpty && showSampleButton) ...[
                      const SizedBox(height: StreetEyeSpacing.xs),
                      Align(
                        alignment: Alignment.centerLeft,
                        child: OutlinedButton.icon(
                          onPressed: onInjectSampleHazards,
                          style: OutlinedButton.styleFrom(
                            minimumSize: const Size(0, 44),
                            padding: const EdgeInsets.symmetric(
                              horizontal: 12,
                              vertical: 6,
                            ),
                          ),
                          icon: const Icon(
                            Icons.photo_camera_outlined,
                            size: 16,
                          ),
                          label: const Text('Xem thử cảnh báo mẫu (có ảnh)'),
                        ),
                      ),
                    ],
                    if (hazards.isNotEmpty) ...[
                      const SizedBox(height: StreetEyeSpacing.sm),
                      Wrap(
                        spacing: StreetEyeSpacing.sm,
                        runSpacing: StreetEyeSpacing.sm,
                        children: _buildCategoryChips(hazards),
                      ),
                    ],
                    if (hazards.isNotEmpty && expanded) ...[
                      const SizedBox(height: StreetEyeSpacing.sm),
                      for (final h in hazards)
                        _HazardPreviewRow(
                          hazard: h,
                          onTap: () => onHazardTap(h),
                        ),
                    ],
                  ],
                ),
    );
  }

  List<Widget> _buildCategoryChips(List<EnrichedHazard> hazards) {
    final counts = <(HazardCategory, bool), int>{};
    for (final h in hazards) {
      final key = (h.category, h.isUnverified);
      counts[key] = (counts[key] ?? 0) + 1;
    }

    return [
      for (final entry in counts.entries)
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
          decoration: const BoxDecoration(
            color: StreetEyeColors.surfaceWhite,
            borderRadius: StreetEyeRadii.pillRadius,
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                entry.key.$1.icon,
                size: 15,
                color: entry.key.$1.color,
              ),
              const SizedBox(width: 5),
              Flexible(
                child: Text(
                  entry.key.$2
                      ? '${entry.value} ${entry.key.$1.shortChipLabelVi} · chờ xác thực'
                      : '${entry.value} ${entry.key.$1.shortChipLabelVi}',
                  overflow: TextOverflow.ellipsis,
                  style: StreetEyeTypography.caption.copyWith(
                    color: entry.key.$2
                        ? StreetEyeColors.inkSecondary
                        : entry.key.$1.color,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
            ],
          ),
        ),
    ];
  }
}

class _HazardPreviewRow extends StatelessWidget {
  const _HazardPreviewRow({
    required this.hazard,
    required this.onTap,
  });

  final EnrichedHazard hazard;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final now = DateTime.now().toUtc();
    final photo = hazard.photos.where((p) => !p.isExpired(now)).firstOrNull;

    return Padding(
      padding: const EdgeInsets.only(top: StreetEyeSpacing.sm),
      child: Material(
        color: StreetEyeColors.surfaceWhite,
        borderRadius: StreetEyeRadii.control,
        child: InkWell(
          borderRadius: StreetEyeRadii.control,
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.all(8),
            child: Row(
              children: [
                ClipRRect(
                  borderRadius: const BorderRadius.all(Radius.circular(8)),
                  child: SizedBox(
                    width: 56,
                    height: 56,
                    child: photo != null
                        ? (photo.isBundledAsset
                            ? Image.asset(
                                photo.assetPath,
                                fit: BoxFit.cover,
                                errorBuilder: (_, _, _) => _iconBox(),
                              )
                            : Image.network(
                                photo.url,
                                fit: BoxFit.cover,
                                errorBuilder: (_, _, _) => _iconBox(),
                              ))
                        : _iconBox(),
                  ),
                ),
                const SizedBox(width: StreetEyeSpacing.md),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        '${hazard.category.labelVi} · ${hazard.roadRef ?? 'Trên tuyến'}',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: StreetEyeTypography.bodyMedium.copyWith(
                          color: StreetEyeColors.inkPrimary,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        '${hazard.verificationStatusLabelVi} · ${hazard.severityLabelVi}',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: StreetEyeTypography.caption,
                      ),
                    ],
                  ),
                ),
                const Icon(
                  Icons.chevron_right_rounded,
                  color: StreetEyeColors.inkSecondary,
                  size: 20,
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _iconBox() => Container(
        color: hazard.category.softColor,
        alignment: Alignment.center,
        child: Icon(
          hazard.category.icon,
          color: hazard.category.color,
          size: 24,
        ),
      );
}

class _AlternativeRouteRow extends StatelessWidget {
  const _AlternativeRouteRow({
    required this.alternative,
    required this.primaryDurationMin,
    required this.onTap,
  });

  final PlannedRouteOption alternative;
  final int primaryDurationMin;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final diffMin = alternative.durationMinutes - primaryDurationMin;
    final subtitle = alternative.summaryNote.isNotEmpty
        ? alternative.summaryNote
        : (diffMin > 0 ? 'Thêm $diffMin phút' : 'Lộ trình thay thế');

    return InkWell(
      onTap: onTap,
      borderRadius: StreetEyeRadii.control,
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 6),
        child: Row(
          children: [
            Container(
              width: 40,
              height: 40,
              decoration: const BoxDecoration(
                color: StreetEyeColors.surfaceSubtle,
                borderRadius: StreetEyeRadii.control,
              ),
              child: const Icon(
                Icons.alt_route_rounded,
                color: StreetEyeColors.inkPrimary,
                size: 22,
              ),
            ),
            const SizedBox(width: StreetEyeSpacing.md),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'Tuyến khác · ${alternative.durationMinutes} phút',
                    style: StreetEyeTypography.titleMedium.copyWith(fontSize: 15),
                  ),
                  Text(subtitle, style: StreetEyeTypography.caption),
                ],
              ),
            ),
            const Icon(
              Icons.chevron_right_rounded,
              color: StreetEyeColors.inkSecondary,
            ),
          ],
        ),
      ),
    );
  }
}

class _VoiceAlertToggleRow extends StatelessWidget {
  const _VoiceAlertToggleRow({
    required this.enabled,
    required this.onChanged,
  });

  final bool enabled;
  final ValueChanged<bool> onChanged;

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        Container(
          width: 40,
          height: 40,
          decoration: const BoxDecoration(
            color: StreetEyeColors.surfaceSubtle,
            borderRadius: StreetEyeRadii.control,
          ),
          child: Icon(
            enabled ? Icons.volume_up_rounded : Icons.volume_off_rounded,
            color: StreetEyeColors.inkPrimary,
            size: 22,
          ),
        ),
        const SizedBox(width: StreetEyeSpacing.md),
        const Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'Cảnh báo bằng giọng nói',
                style: TextStyle(
                  fontSize: 15,
                  fontWeight: FontWeight.w700,
                  color: StreetEyeColors.inkPrimary,
                ),
              ),
              Text(
                'Báo trước điểm nguy hiểm 50–100 m',
                style: StreetEyeTypography.caption,
              ),
            ],
          ),
        ),
        Switch(
          value: enabled,
          onChanged: onChanged,
        ),
      ],
    );
  }
}

class _TurnStepsExpander extends StatelessWidget {
  const _TurnStepsExpander({
    required this.maneuvers,
    required this.photoCount,
    required this.isEnrichingPhotos,
    required this.expanded,
    required this.focusedIndex,
    required this.cueLookup,
    required this.onToggleExpanded,
    required this.onStepTap,
  });

  final List<RouteManeuver> maneuvers;
  final int photoCount;
  final bool isEnrichingPhotos;
  final bool expanded;
  final int? focusedIndex;
  final EnrichedTurnCue? Function(String maneuverId) cueLookup;
  final VoidCallback onToggleExpanded;
  final ValueChanged<int> onStepTap;

  @override
  Widget build(BuildContext context) {
    final now = DateTime.now().toUtc();
    final photoBadgeText = isEnrichingPhotos
        ? 'Đang tìm ảnh đường phố...'
        : (photoCount > 0 ? '$photoCount ảnh đường phố' : null);

    return Material(
      type: MaterialType.transparency,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          InkWell(
            onTap: onToggleExpanded,
            borderRadius: StreetEyeRadii.control,
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 8),
              child: Row(
                children: [
                  Container(
                    width: 40,
                    height: 40,
                    decoration: const BoxDecoration(
                      color: StreetEyeColors.surfaceSubtle,
                      borderRadius: StreetEyeRadii.control,
                    ),
                    child: const Icon(
                      Icons.format_list_numbered_rounded,
                      color: StreetEyeColors.inkPrimary,
                      size: 20,
                    ),
                  ),
                  const SizedBox(width: StreetEyeSpacing.md),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'Chi tiết chặng rẽ (${maneuvers.length} bước)',
                          style: StreetEyeTypography.titleMedium.copyWith(
                            fontSize: 15,
                          ),
                        ),
                        if (photoBadgeText != null)
                          Text(
                            photoBadgeText,
                            style: StreetEyeTypography.caption.copyWith(
                              color: StreetEyeColors.primaryBlue,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                      ],
                    ),
                  ),
                  Icon(
                    expanded
                        ? Icons.expand_less_rounded
                        : Icons.expand_more_rounded,
                    color: StreetEyeColors.inkSecondary,
                  ),
                ],
              ),
            ),
          ),
          if (expanded)
            for (var i = 0; i < maneuvers.length; i++)
              _buildStepRow(i, maneuvers[i], now),
        ],
      ),
    );
  }

  Widget _buildStepRow(int i, RouteManeuver m, DateTime now) {
    final cue = cueLookup(m.maneuverId);
    final image = cue?.selectUsableImage(isOffline: false, now: now);
    final isFocused = focusedIndex == i;
    final segText = m.segmentDistanceMeters > 0
        ? 'Đi ${RoutePreviewScreen.formatDistanceKm(m.segmentDistanceMeters)}'
        : 'Xuất phát';

    return Padding(
      padding: const EdgeInsets.only(bottom: 6),
      child: Material(
        color: isFocused
            ? StreetEyeColors.primaryBlueSoft
            : StreetEyeColors.surfaceSubtle,
        borderRadius: StreetEyeRadii.control,
        child: InkWell(
          borderRadius: StreetEyeRadii.control,
          onTap: () => onStepTap(i),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
            child: Row(
              children: [
                Container(
                  width: 32,
                  height: 32,
                  decoration: BoxDecoration(
                    color: isFocused
                        ? StreetEyeColors.primaryBlue
                        : StreetEyeColors.surfaceWhite,
                    shape: BoxShape.circle,
                  ),
                  child: Icon(
                    TurnLandmarkBanner.iconForDirection(m.direction),
                    size: 18,
                    color: isFocused
                        ? StreetEyeColors.surfaceWhite
                        : StreetEyeColors.inkPrimary,
                  ),
                ),
                const SizedBox(width: StreetEyeSpacing.sm),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        '${i + 1}. ${m.instructionVi}',
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: StreetEyeTypography.bodyMedium.copyWith(
                          color: StreetEyeColors.inkPrimary,
                          fontWeight: FontWeight.w700,
                          fontSize: 13.5,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        '$segText · Mốc ${RoutePreviewScreen.formatDistanceKm(m.distanceFromStartMeters)}',
                        style: StreetEyeTypography.caption,
                      ),
                    ],
                  ),
                ),
                if (image != null) ...[
                  const SizedBox(width: StreetEyeSpacing.sm),
                  ClipRRect(
                    borderRadius: const BorderRadius.all(Radius.circular(6)),
                    child: SizedBox(
                      width: 64,
                      height: 44,
                      child: Stack(
                        fit: StackFit.expand,
                        children: [
                          _LandmarkThumbImage(
                            image: image,
                            fallbackWidget: const ColoredBox(
                              color: StreetEyeColors.borderLight,
                              child: Icon(
                                Icons.image_not_supported_outlined,
                                size: 16,
                                color: StreetEyeColors.inkSecondary,
                              ),
                            ),
                          ),
                          if (image.isPanorama360)
                            Positioned(
                              right: 3,
                              bottom: 3,
                              child: Container(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 4,
                                  vertical: 1,
                                ),
                                decoration: BoxDecoration(
                                  color: StreetEyeColors.primaryBlue,
                                  borderRadius: const BorderRadius.all(
                                    Radius.circular(4),
                                  ),
                                ),
                                child: const Text(
                                  '360°',
                                  style: TextStyle(
                                    color: StreetEyeColors.inkOnDark,
                                    fontSize: 9,
                                    fontWeight: FontWeight.w700,
                                  ),
                                ),
                              ),
                            ),
                        ],
                      ),
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}
