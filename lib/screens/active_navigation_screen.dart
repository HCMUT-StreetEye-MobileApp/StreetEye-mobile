import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import '../../services/adapters/p2_hooks.dart';
import '../../state/navigation_controller.dart';
import '../../theme/streeteye_tokens.dart';
import '../components/map/streeteye_map_view.dart';
import '../components/navigation/dev_simulation_panel.dart';
import '../components/navigation/hazard_proximity_pill.dart';
import '../components/navigation/route_status_banner.dart';
import '../components/navigation/turn_landmark_card.dart';
import 'route_preview_screen.dart';

/// Active Navigation mode faithful to Figma v0.3 (`navigation.png`).
///
/// Designed for urban motorbike riding:
/// - Minimal clutter, glanceable dark Turn Landmark Banner at top.
/// - Distance-staged hazard alert pill right below top banner (80m / 20m).
/// - Thumb-zone Quick Flag FAB ("Báo", 68dp), Recenter button, Mute, and "Thoát".
class ActiveNavigationScreen extends StatefulWidget {
  const ActiveNavigationScreen({
    super.key,
    required this.controller,
    this.p2Hooks = const P2IntegrationHooks(),
    this.onNavigateToPostRide,
    this.disableNetworkTiles = false,
  });

  final NavigationController controller;
  final P2IntegrationHooks p2Hooks;
  final VoidCallback? onNavigateToPostRide;
  final bool disableNetworkTiles;

  @override
  State<ActiveNavigationScreen> createState() => _ActiveNavigationScreenState();
}

class _ActiveNavigationScreenState extends State<ActiveNavigationScreen> {
  int _recenterVersion = 0;

  void _handleRecenter() {
    HapticFeedback.selectionClick();
    widget.controller.recenterCamera();
    setState(() => _recenterVersion++);
  }

  void _handleQuickFlag() {
    HapticFeedback.mediumImpact();
    final hook = widget.p2Hooks.onQuickFlagPressed;
    if (hook != null) {
      hook(
        context,
        widget.controller.currentPosition,
        widget.controller.env.dataMode,
      );
      return;
    }
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(
        content: Text(
          'Điểm neo "Báo nhanh 1 chạm" sẵn sàng kết nối module P2 (TASK-07).',
        ),
        duration: Duration(seconds: 2),
      ),
    );
  }

  Future<void> _handleExitNavigation() async {
    HapticFeedback.lightImpact();
    final pendingBumps = widget.controller.contributions.pendingBumps.length;
    await widget.controller.exitNavigation();
    if (!mounted) return;
    if (pendingBumps > 0 && widget.onNavigateToPostRide != null) {
      widget.onNavigateToPostRide!();
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = widget.controller;
    return ListenableBuilder(
      listenable: Listenable.merge([c, c.offlineRoutes]),
      builder: (context, _) {
        final route = c.selectedRoute;
        final etaMinutes =
            (c.remainingDurationSeconds / 60).ceil().clamp(1, 999);

        return Column(
          children: [
            // Top Dark Banner + Glanceable Turn Landmark Card (TASK-06)
            TurnLandmarkBanner(
              controller: c.landmarkCardController,
              fallbackManeuver: c.nextManeuver,
              fallbackDistanceMeters: c.distanceToNextManeuverMeters,
              destinationName: c.selectedDestination?.name,
            ),

            // Map & Live Overlays
            Expanded(
              child: Stack(
                children: [
                  Positioned.fill(
                    child: StreetEyeMapView(
                      tileUrlTemplate: c.env.tileUrlTemplate,
                      initialCenter: c.userLocation,
                      initialZoom: 17.0,
                      userLocation: c.userLocation,
                      primaryRoute: route,
                      destination: c.selectedDestination,
                      hazards: c.activeHazards,
                      followUser: c.isFollowingUser,
                      cameraResetVersion: _recenterVersion,
                      onUserPan: c.onUserPannedMap,
                      disableNetworkTiles: widget.disableNetworkTiles,
                    ),
                  ),

                  // Top-left approaching hazard pill + status banners
                  Positioned(
                    top: StreetEyeSpacing.md,
                    left: StreetEyeSpacing.lg,
                    right: StreetEyeSpacing.lg,
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        if (c.approachingHazard != null) ...[
                          HazardProximityPill(notice: c.approachingHazard!),
                          const SizedBox(height: StreetEyeSpacing.sm),
                        ],
                        if (c.isOffRoute) ...[
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 12,
                              vertical: 8,
                            ),
                            decoration: BoxDecoration(
                              color: StreetEyeColors.primaryBlue,
                              borderRadius: StreetEyeRadii.control,
                              boxShadow: StreetEyeShadows.floatingCard,
                            ),
                            child: Row(
                              children: [
                                const Icon(
                                  Icons.alt_route_rounded,
                                  color: StreetEyeColors.surfaceWhite,
                                  size: 20,
                                ),
                                const SizedBox(width: StreetEyeSpacing.sm),
                                const Expanded(
                                  child: Text(
                                    'Bạn đang lệch khỏi tuyến đường',
                                    style: TextStyle(
                                      color: StreetEyeColors.surfaceWhite,
                                      fontSize: 13,
                                      fontWeight: FontWeight.w700,
                                    ),
                                  ),
                                ),
                                TextButton(
                                  onPressed: c.rerouteFromCurrentPosition,
                                  style: TextButton.styleFrom(
                                    foregroundColor: StreetEyeColors.surfaceWhite,
                                  ),
                                  child: const Text('Tính lại'),
                                ),
                              ],
                            ),
                          ),
                          const SizedBox(height: StreetEyeSpacing.sm),
                        ],
                        RouteStatusBanner(
                          routeDataStatus: c.effectiveRouteDataStatus,
                          isGpsWeak: c.isGpsWeak,
                          isRefreshing: c.offlineRoutes.isRefreshing,
                          remainingCacheMinutes:
                              c.offlineRoutes.remaining?.inMinutes,
                          onRetryRefresh: c.offlineRoutes.route != null
                              ? c.offlineRoutes.refresh
                              : null,
                        ),
                      ],
                    ),
                  ),

                  // P2 optional 5-second verification bar hook
                  if (widget.p2Hooks.verificationBarBuilder != null &&
                      c.recentlyPassedHazard != null)
                    Positioned(
                      left: StreetEyeSpacing.lg,
                      right: 96,
                      bottom: StreetEyeSpacing.lg,
                      child: widget.p2Hooks.verificationBarBuilder!(
                        context,
                        c.recentlyPassedHazard,
                      ),
                    ),

                  // Dev simulation drawer (ONLY in debug / flag)
                  if (c.env.devSimulationEnabled)
                    Positioned(
                      left: StreetEyeSpacing.lg,
                      bottom: StreetEyeSpacing.lg,
                      child: DevSimulationPanel(controller: c),
                    ),

                  // Right thumb-zone controls: Recenter (when panned) + Quick Flag FAB "Báo"
                  Positioned(
                    right: StreetEyeSpacing.lg,
                    bottom: StreetEyeSpacing.lg,
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.end,
                      children: [
                        if (!c.isFollowingUser) ...[
                          Semantics(
                            button: true,
                            label: 'Quay về vị trí xe',
                            child: Material(
                              color: StreetEyeColors.surfaceWhite,
                              borderRadius: StreetEyeRadii.pillRadius,
                              elevation: 4,
                              child: InkWell(
                                borderRadius: StreetEyeRadii.pillRadius,
                                onTap: _handleRecenter,
                                child: Padding(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 14,
                                    vertical: 12,
                                  ),
                                  child: Row(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      const Icon(
                                        Icons.my_location_rounded,
                                        color: StreetEyeColors.primaryBlue,
                                        size: 20,
                                      ),
                                      const SizedBox(width: 6),
                                      Text(
                                        'Về giữa',
                                        style: StreetEyeTypography.labelBold
                                            .copyWith(
                                          color: StreetEyeColors.primaryBlue,
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                              ),
                            ),
                          ),
                          const SizedBox(height: StreetEyeSpacing.md),
                        ],
                        _QuickFlagFab(onTap: _handleQuickFlag),
                      ],
                    ),
                  ),
                ],
              ),
            ),

            // Bottom Active Navigation Bar (matching Figma v0.3 navigation.png)
            Container(
              decoration: const BoxDecoration(
                color: StreetEyeColors.surfaceWhite,
                borderRadius: StreetEyeRadii.bottomSheet,
                boxShadow: StreetEyeShadows.bottomSheet,
              ),
              child: SafeArea(
                top: false,
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(
                    StreetEyeSpacing.xl,
                    StreetEyeSpacing.md,
                    StreetEyeSpacing.lg,
                    StreetEyeSpacing.md,
                  ),
                  child: Row(
                    children: [
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Text(
                              '$etaMinutes phút',
                              style: StreetEyeTypography.etaHeadline,
                            ),
                            const SizedBox(height: 2),
                            Text(
                              '${RoutePreviewScreen.formatDistanceKm(c.remainingDistanceMeters)} · đến ${RoutePreviewScreen.formatArrivalClock(c.remainingDurationSeconds)}',
                              style: StreetEyeTypography.bodyMedium,
                            ),
                          ],
                        ),
                      ),
                      Semantics(
                        button: true,
                        label: c.audioEnabled
                            ? 'Tắt cảnh báo giọng nói'
                            : 'Bật cảnh báo giọng nói',
                        child: Material(
                          color: StreetEyeColors.surfaceSubtle,
                          shape: const CircleBorder(),
                          child: InkWell(
                            customBorder: const CircleBorder(),
                            onTap: c.toggleAudio,
                            child: SizedBox(
                              width: StreetEyeSpacing.minTouchTarget,
                              height: StreetEyeSpacing.minTouchTarget,
                              child: Icon(
                                c.audioEnabled
                                    ? Icons.volume_up_rounded
                                    : Icons.volume_off_rounded,
                                color: c.audioEnabled
                                    ? StreetEyeColors.inkPrimary
                                    : StreetEyeColors.inkTertiary,
                              ),
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(width: StreetEyeSpacing.md),
                      OutlinedButton(
                        onPressed: _handleExitNavigation,
                        style: OutlinedButton.styleFrom(
                          padding: const EdgeInsets.symmetric(horizontal: 20),
                        ),
                        child: const Text('Thoát'),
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
}

class _QuickFlagFab extends StatelessWidget {
  const _QuickFlagFab({required this.onTap});

  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      label: 'Báo nhanh điểm nguy hiểm',
      child: Material(
        color: StreetEyeColors.quickFlagRed,
        shape: const CircleBorder(),
        elevation: 6,
        shadowColor: StreetEyeColors.quickFlagRed.withValues(alpha: 0.45),
        child: InkWell(
          customBorder: const CircleBorder(),
          onTap: onTap,
          child: Container(
            width: StreetEyeSpacing.quickFlagFabSize,
            height: StreetEyeSpacing.quickFlagFabSize,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              border: Border.all(
                color: StreetEyeColors.surfaceWhite,
                width: 2.5,
              ),
            ),
            child: const Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Icon(
                  Icons.warning_amber_rounded,
                  color: StreetEyeColors.surfaceWhite,
                  size: 24,
                ),
                Text(
                  'Báo',
                  style: TextStyle(
                    color: StreetEyeColors.surfaceWhite,
                    fontSize: 13,
                    fontWeight: FontWeight.w700,
                    height: 1.1,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
