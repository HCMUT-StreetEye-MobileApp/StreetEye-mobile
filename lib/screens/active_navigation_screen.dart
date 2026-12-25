import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import '../../services/adapters/p2_hooks.dart';
import '../../services/contributions/contribution.dart';
import '../../services/offline/route_sync_service.dart';
import '../../state/navigation_controller.dart';
import '../../theme/streeteye_tokens.dart';
import '../components/demo/demo_trip_widgets.dart';
import '../components/map/streeteye_map_view.dart';
import '../components/navigation/dev_simulation_panel.dart';
import '../components/navigation/hazard_proximity_pill.dart';
import '../components/navigation/route_status_banner.dart';
import '../components/navigation/turn_landmark_card.dart';
import '../components/p2/hazard_verification_bar.dart';
import '../components/p2/quick_flag_sheet.dart';
import 'route_preview_screen.dart';

/// Active Navigation mode faithful to Figma v0.3 (`navigation.png`).
///
/// Uses a **full-bleed `Stack`** so the map keeps a constant viewport size:
/// expanding/collapsing the Turn Landmark Card, showing alert pills, or tapping
/// controls NEVER resizes or jumps the map camera behind them.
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
  static const double _bottomBarClearance = 104.0;
  int _recenterVersion = 0;

  void _handleRecenter() {
    HapticFeedback.selectionClick();
    widget.controller.recenterCamera();
    setState(() => _recenterVersion++);
  }

  void _showFloatingSnackBar(BuildContext context, String message) {
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          behavior: SnackBarBehavior.floating,
          margin: const EdgeInsets.fromLTRB(
            StreetEyeSpacing.lg,
            0,
            StreetEyeSpacing.lg,
            _bottomBarClearance,
          ),
          content: Text(message),
          duration: const Duration(seconds: 2),
        ),
      );
  }

  Future<void> _handleQuickFlag() async {
    HapticFeedback.mediumImpact();
    final c = widget.controller;
    final hook = widget.p2Hooks.onQuickFlagPressed;
    if (hook != null) {
      hook(context, c.latestFix, c.env.dataMode);
      return;
    }

    final pos = c.currentPosition;
    final result = await QuickFlagSheet.show(
      context,
      accuracyM: pos?.accuracy,
    );
    if (!mounted || result == null) return;

    final item = Contribution.quickFlag(
      dataMode: c.env.dataMode,
      latitude: pos?.latitude ?? c.userLocation.latitude,
      longitude: pos?.longitude ?? c.userLocation.longitude,
      accuracyM: pos?.accuracy,
      headingDeg: pos?.heading,
      observedAt: DateTime.now().toUtc(),
      hazardType: result.hazardType,
    );
    await c.contributions.enqueue(item);
    if (!mounted) return;

    final suffix = c.contributions.waitingForLogin
        ? ' (lưu chờ đăng nhập)'
        : (c.contributions.count(OutboxStatus.queued) > 0
            ? ' (đã lưu hàng đợi)'
            : '');
    final prefix = result.timedOut ? 'Tự lưu báo nhanh' : 'Đã báo nhanh';
    _showFloatingSnackBar(context, '$prefix: ${result.labelVi}$suffix');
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
      listenable: Listenable.merge([c, c.offlineRoutes, c.contributions]),
      builder: (context, _) {
        final route = c.selectedRoute;
        final routeStatus = c.effectiveRouteDataStatus;
        final isExpired = routeStatus == RouteDataStatus.expired;
        final arrivedAt = c.arrivedAt;
        final activeTripId = c.activeTripId;
        final hasSavedDraft = activeTripId != null &&
            c.contributions.pendingBumps.any(
              (b) => b.isManualDraft && b.tripId == activeTripId,
            );
        final etaMinutes =
            (c.remainingDurationSeconds / 60).ceil().clamp(1, 999);
        final mediaBottom = MediaQuery.paddingOf(context).bottom;
        final controlsBottom = _bottomBarClearance + mediaBottom;
        final attributionBottom = c.env.devSimulationEnabled
            ? controlsBottom + 52
            : controlsBottom;

        return Stack(
          children: [
            // Layer 1: Full-bleed Map (constant size; never auto-fits on interaction)
            Positioned.fill(
              child: StreetEyeMapView(
                key: const ValueKey('active-nav-map'),
                tileUrlTemplate: c.env.tileUrlTemplate,
                initialCenter: c.userLocation,
                initialZoom: 17.0,
                userLocation: c.userLocation,
                primaryRoute: route,
                destination: c.selectedDestination,
                hazards: c.activeHazards,
                followUser: c.isFollowingUser,
                autoFitRouteBounds: false,
                attributionBottomPadding: attributionBottom,
                cameraResetVersion: _recenterVersion,
                onUserPan: c.onUserPannedMap,
                onHazardTap: widget.p2Hooks.onHazardTap,
                disableNetworkTiles: widget.disableNetworkTiles,
              ),
            ),

            // Layer 2: Floating Top Dark Banner + Landmark Card + Alert Pills
            Positioned(
              top: 0,
              left: 0,
              right: 0,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  TurnLandmarkBanner(
                    controller: c.landmarkCardController,
                    fallbackManeuver: c.nextManeuver,
                    fallbackDistanceMeters: c.distanceToNextManeuverMeters,
                    destinationName: c.selectedDestination?.name,
                    isGpsWeak: c.isGpsWeak,
                    isDataExpiredOffline: isExpired,
                    hasArrived: arrivedAt != null,
                  ),
                  Padding(
                    padding: const EdgeInsets.fromLTRB(
                      StreetEyeSpacing.lg,
                      StreetEyeSpacing.sm,
                      StreetEyeSpacing.lg,
                      0,
                    ),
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
                                  onPressed: c.isRerouting
                                      ? null
                                      : c.rerouteFromCurrentPosition,
                                  style: TextButton.styleFrom(
                                    foregroundColor:
                                        StreetEyeColors.surfaceWhite,
                                  ),
                                  child: Text(
                                    c.isRerouting ? 'Đang tính...' : 'Tính lại',
                                  ),
                                ),
                              ],
                            ),
                          ),
                          const SizedBox(height: StreetEyeSpacing.sm),
                        ],
                        if (c.rerouteError != null) ...[
                          Container(
                            padding: const EdgeInsets.fromLTRB(12, 6, 4, 6),
                            decoration: BoxDecoration(
                              color: StreetEyeColors.quickFlagRedSoft,
                              borderRadius: StreetEyeRadii.control,
                              boxShadow: StreetEyeShadows.floatingCard,
                            ),
                            child: Row(
                              children: [
                                const Icon(
                                  Icons.error_outline_rounded,
                                  color: StreetEyeColors.quickFlagRedPressed,
                                  size: 20,
                                ),
                                const SizedBox(width: StreetEyeSpacing.sm),
                                Expanded(
                                  child: Text(
                                    c.rerouteError!,
                                    style: const TextStyle(
                                      color:
                                          StreetEyeColors.quickFlagRedPressed,
                                      fontSize: 13,
                                      fontWeight: FontWeight.w700,
                                    ),
                                  ),
                                ),
                                TextButton(
                                  onPressed: c.isRerouting
                                      ? null
                                      : c.rerouteFromCurrentPosition,
                                  style: TextButton.styleFrom(
                                    foregroundColor:
                                        StreetEyeColors.quickFlagRedPressed,
                                    minimumSize: const Size(
                                      StreetEyeSpacing.minTouchTarget,
                                      StreetEyeSpacing.minTouchTarget,
                                    ),
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 8,
                                    ),
                                  ),
                                  child: const Text('Thử lại'),
                                ),
                                IconButton(
                                  onPressed: c.dismissRerouteError,
                                  tooltip: 'Đóng thông báo lỗi',
                                  constraints: const BoxConstraints(
                                    minWidth: StreetEyeSpacing.minTouchTarget,
                                    minHeight: StreetEyeSpacing.minTouchTarget,
                                  ),
                                  icon: const Icon(
                                    Icons.close_rounded,
                                    size: 18,
                                    color: StreetEyeColors.quickFlagRedPressed,
                                  ),
                                ),
                              ],
                            ),
                          ),
                          const SizedBox(height: StreetEyeSpacing.sm),
                        ],
                        if (c.isDemoTrip) ...[
                          const DemoTripLabel(),
                          const SizedBox(height: StreetEyeSpacing.sm),
                        ],
                        RouteStatusBanner(
                          routeDataStatus: routeStatus,
                          isGpsWeak: c.isGpsWeak,
                          isRefreshing: c.offlineRoutes.isRefreshing,
                          hasSavedDraft: hasSavedDraft,
                          remainingCacheMinutes:
                              c.offlineRoutes.remaining?.inMinutes,
                          onRetryRefresh: c.offlineRoutes.route != null
                              ? c.offlineRoutes.refresh
                              : null,
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),

            // Layer 3: P2 5-second verification bar (above bottom bar & dev panel)
            if (c.recentlyPassedHazard != null)
              Positioned(
                left: StreetEyeSpacing.lg,
                right: 96,
                bottom: c.env.devSimulationEnabled
                    ? controlsBottom + 56
                    : controlsBottom,
                child: widget.p2Hooks.verificationBarBuilder?.call(
                      context,
                      c.recentlyPassedHazard,
                    ) ??
                    HazardVerificationBar(
                      hazard: c.recentlyPassedHazard!,
                      onDismiss: c.clearRecentlyPassedHazard,
                      onRespond: (result) async {
                        final passed = c.recentlyPassedHazard;
                        if (passed == null) return;
                        final pos = c.currentPosition;
                        final item = Contribution.verification(
                          hazardId: passed.id,
                          result: result,
                          dataMode: c.env.dataMode,
                          latitude: pos?.latitude ?? c.userLocation.latitude,
                          longitude: pos?.longitude ?? c.userLocation.longitude,
                          accuracyM: pos?.accuracy,
                          observedAt: DateTime.now().toUtc(),
                        );
                        c.clearRecentlyPassedHazard();
                        await c.contributions.enqueue(item);
                        if (!context.mounted) return;
                        final label = result == VerificationResult.stillPresent
                            ? 'Vẫn còn'
                            : 'Đã hết';
                        _showFloatingSnackBar(
                          context,
                          'Đã ghi nhận xác thực: $label',
                        );
                      },
                    ),
              ),

            // Layer 4: Dev simulation drawer (ONLY in debug / flag)
            if (c.env.devSimulationEnabled)
              Positioned(
                left: StreetEyeSpacing.lg,
                bottom: controlsBottom,
                child: DevSimulationPanel(controller: c),
              ),

            // Layer 5: Right thumb-zone controls: Recenter + Quick Flag FAB "Báo"
            Positioned(
              right: StreetEyeSpacing.lg,
              bottom: controlsBottom,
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
                                  style: StreetEyeTypography.labelBold.copyWith(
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

            // Layer 6: Bottom Active Navigation Bar
            Positioned(
              left: 0,
              right: 0,
              bottom: 0,
              child: Container(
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
                                arrivedAt != null
                                    ? 'Đã đến nơi'
                                    : c.isGpsWeak
                                    ? 'Đang tìm vị trí'
                                    : (isExpired ? 'Chờ dữ liệu mới' : '$etaMinutes phút'),
                                style: StreetEyeTypography.etaHeadline,
                              ),
                              const SizedBox(height: 2),
                              Text(
                                arrivedAt != null
                                    ? '${RoutePreviewScreen.formatDistanceKm(c.tripDistanceMeters)} · đến ${RoutePreviewScreen.formatClock(arrivedAt)}'
                                    : c.isGpsWeak
                                    ? 'Chưa rõ giờ đến'
                                    : (isExpired
                                        ? 'Chưa thể nhắc rẽ'
                                        : '${RoutePreviewScreen.formatDistanceKm(c.remainingDistanceMeters)} · đến ${RoutePreviewScreen.formatArrivalClock(c.remainingDurationSeconds)}'),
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
