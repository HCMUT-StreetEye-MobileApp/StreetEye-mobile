import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import '../../models/p1_hazard_models.dart';
import '../../models/p1_route_models.dart';
import '../../state/location_permission_controller.dart';
import '../../state/navigation_controller.dart';
import '../../theme/streeteye_tokens.dart';
import '../components/common/permission_rationale_view.dart';
import '../components/common/state_feedback_view.dart';
import '../components/map/streeteye_map_view.dart';

/// Route Preview screen faithful to Figma v0.3 (`route.png`).
///
/// Displays:
/// - Floating top origin/destination card with back button.
/// - Map fitted cleanly above bottom sheet with route polyline, alternative polyline,
///   verified/unverified hazard markers, and destination pin.
/// - Anchored bottom sheet with ETA, distance, hazard breakdown chips, alternative
///   route comparison, voice alert toggle, and full-width "Bắt đầu" CTA.
class RoutePreviewScreen extends StatelessWidget {
  const RoutePreviewScreen({
    super.key,
    required this.controller,
    this.disableNetworkTiles = false,
  });

  final NavigationController controller;
  final bool disableNetworkTiles;

  static String formatArrivalClock(int durationSeconds) {
    final arrival = DateTime.now().add(Duration(seconds: durationSeconds));
    final h = arrival.hour.toString().padLeft(2, '0');
    final m = arrival.minute.toString().padLeft(2, '0');
    return '$h:$m';
  }

  static String formatDistanceKm(double meters) {
    if (meters < 1000) return '${meters.round()} m';
    return '${(meters / 1000).toStringAsFixed(1).replaceAll('.', ',')} km';
  }

  @override
  Widget build(BuildContext context) {
    final screenHeight = MediaQuery.sizeOf(context).height;
    final sheetMaxHeight = (screenHeight * 0.48).clamp(240.0, 420.0);
    final topPad = (screenHeight * 0.16).clamp(92.0, 140.0);
    final bottomPad = (sheetMaxHeight + 24).clamp(220.0, screenHeight * 0.56);

    return ListenableBuilder(
      listenable: Listenable.merge([controller, controller.permissionController]),
      builder: (context, _) {
        final selected = controller.selectedRoute;
        final alternative = controller.alternativeRoute;
        final destination = controller.selectedDestination;

        return Stack(
          children: [
            Positioned.fill(
              child: StreetEyeMapView(
                tileUrlTemplate: controller.env.tileUrlTemplate,
                initialCenter:
                    selected?.bounds.center ?? controller.userLocation,
                initialZoom: 15.2,
                userLocation: controller.userLocation,
                primaryRoute: selected,
                alternativeRoute: alternative,
                destination: destination,
                hazards: controller.activeHazards,
                fitBoundsPadding: EdgeInsets.fromLTRB(36, topPad, 36, bottomPad),
                disableNetworkTiles: disableNetworkTiles,
              ),
            ),

            // Top Origin -> Destination Floating Card (matching route.png)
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
                  child: _OriginDestinationCard(
                    originLabel: selected?.originLabel ?? 'Vị trí của bạn',
                    destinationLabel:
                        destination?.name ?? 'Đang tải điểm đến...',
                    onBack: controller.backToExplore,
                  ),
                ),
              ),
            ),

            // Bottom Sheet with route summary, hazards, alternative & "Bắt đầu" CTA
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
                  child: SingleChildScrollView(
                    padding: const EdgeInsets.fromLTRB(
                      StreetEyeSpacing.xl,
                      StreetEyeSpacing.md,
                      StreetEyeSpacing.xl,
                      StreetEyeSpacing.lg,
                    ),
                    child: _buildSheetBody(context, selected, alternative),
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
  ) {
    if (controller.isLoadingRoutes) {
      return const SizedBox(
        height: 220,
        child: StateFeedbackView(
          icon: Icons.route_rounded,
          title: 'Đang tính lộ trình tối ưu...',
          message: 'Đang lấy tuyến đường và kiểm tra các điểm nguy hiểm phía trước.',
          isLoading: true,
        ),
      );
    }

    if (selected == null) {
      return SizedBox(
        height: 240,
        child: StateFeedbackView(
          icon: Icons.error_outline_rounded,
          iconColor: StreetEyeColors.quickFlagRed,
          iconBgColor: StreetEyeColors.quickFlagRedSoft,
          title: 'Không tạo được lộ trình',
          message: controller.routeError ??
              'Kiểm tra kết nối mạng và thử tải lại tuyến đường.',
          primaryActionLabel: 'Thử lại',
          onPrimaryAction: controller.retryRoutePreview,
          secondaryActionLabel: 'Chọn điểm đến khác',
          onSecondaryAction: controller.backToExplore,
        ),
      );
    }

    final hazards = controller.activeHazards;
    final permPhase = controller.permissionController.phase;
    final needsPermissionPrompt = permPhase == LocationPermissionPhase.deniedTemporarily ||
        permPhase == LocationPermissionPhase.permanentlyDenied ||
        permPhase == LocationPermissionPhase.serviceDisabled;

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
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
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
          '${formatDistanceKm(selected.distanceMeters)} · đến ${formatArrivalClock(selected.durationSeconds)}',
          style: StreetEyeTypography.bodyMedium,
        ),
        const SizedBox(height: StreetEyeSpacing.md),

        // Hazard summary card (matching Figma v0.3 route.png)
        _HazardSummaryCard(
          hazards: hazards,
          isLoading: controller.isLoadingPreviewSnapshot,
          errorMessage: controller.routeError,
          onRetry: controller.retryRoutePreview,
        ),

        if (alternative != null) ...[
          const SizedBox(height: StreetEyeSpacing.md),
          _AlternativeRouteRow(
            alternative: alternative,
            primaryDurationMin: selected.durationMinutes,
            onTap: () {
              HapticFeedback.selectionClick();
              controller.swapToAlternativeRoute();
            },
          ),
        ],

        const SizedBox(height: StreetEyeSpacing.md),
        _VoiceAlertToggleRow(
          enabled: controller.audioEnabled,
          onChanged: controller.setAudioEnabled,
        ),

        if (selected.maneuvers.isNotEmpty) ...[
          const SizedBox(height: StreetEyeSpacing.sm),
          _TurnStepsExpander(maneuvers: selected.maneuvers),
        ],

        if (needsPermissionPrompt) ...[
          const SizedBox(height: StreetEyeSpacing.md),
          PermissionRationaleBanner(
            phase: permPhase,
            onRequestPermission:
                controller.permissionController.requestForNavigation,
            onOpenSettings: controller.permissionController.openSettings,
            onContinueDemo: () => controller.startNavigation(allowWithoutGps: true),
          ),
        ],

        const SizedBox(height: StreetEyeSpacing.lg),
        SizedBox(
          width: double.infinity,
          child: ElevatedButton.icon(
            onPressed: () {
              HapticFeedback.mediumImpact();
              controller.startNavigation();
            },
            icon: const Icon(Icons.near_me_rounded, size: 20),
            label: const Text('Bắt đầu'),
          ),
        ),
      ],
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
    required this.onRetry,
  });

  final List<EnrichedHazard> hazards;
  final bool isLoading;
  final String? errorMessage;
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
                      ],
                    ),
                    if (hazards.isNotEmpty) ...[
                      const SizedBox(height: StreetEyeSpacing.sm),
                      Wrap(
                        spacing: StreetEyeSpacing.sm,
                        runSpacing: StreetEyeSpacing.sm,
                        children: _buildCategoryChips(hazards),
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
              Text(
                entry.key.$2
                    ? '${entry.value} ${entry.key.$1.shortChipLabelVi} · chờ xác thực'
                    : '${entry.value} ${entry.key.$1.shortChipLabelVi}',
                style: StreetEyeTypography.caption.copyWith(
                  color: entry.key.$2
                      ? StreetEyeColors.inkSecondary
                      : entry.key.$1.color,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ],
          ),
        ),
    ];
  }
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
  const _TurnStepsExpander({required this.maneuvers});

  final List<RouteManeuver> maneuvers;

  @override
  Widget build(BuildContext context) {
    return Material(
      type: MaterialType.transparency,
      child: Theme(
        data: Theme.of(context).copyWith(dividerColor: Colors.transparent),
        child: ExpansionTile(
        tilePadding: EdgeInsets.zero,
        childrenPadding: const EdgeInsets.only(bottom: StreetEyeSpacing.sm),
        leading: Container(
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
        title: Text(
          'Chi tiết chặng rẽ (${maneuvers.length} bước)',
          style: StreetEyeTypography.titleMedium.copyWith(fontSize: 15),
        ),
        children: [
          for (var i = 0; i < maneuvers.length; i++)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 6),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  SizedBox(
                    width: 24,
                    child: Text(
                      '${i + 1}.',
                      style: StreetEyeTypography.caption.copyWith(
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                  Expanded(
                    child: Text(
                      maneuvers[i].instructionVi,
                      style: StreetEyeTypography.bodyMedium.copyWith(
                        color: StreetEyeColors.inkPrimary,
                      ),
                    ),
                  ),
                ],
              ),
            ),
        ],
      ),
      ),
    );
  }
}
