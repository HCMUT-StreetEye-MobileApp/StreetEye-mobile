import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import '../models/p1_hazard_models.dart';
import '../models/p1_route_models.dart';
import '../services/demo/demo_trip.dart';
import '../services/radar/geofence_engine.dart';
import '../state/location_permission_controller.dart';
import '../state/navigation_controller.dart';
import '../theme/streeteye_tokens.dart';
import '../components/common/permission_rationale_view.dart';
import '../components/common/state_feedback_view.dart';
import '../components/demo/demo_trip_widgets.dart';
import '../components/map/streeteye_map_view.dart';
import 'route_preview_screen.dart';

/// Explore & Destination Search screen (entry of Tab "Tìm đường").
///
/// Supports:
/// - Real live GPS positioning on startup and via the My Location button.
/// - Tapping anywhere on the map to drop a pin, reverse-geocode street name,
///   and start directions with one tap ("Chỉ đường").
/// - Live search + pilot quick chips (Quận 10 & ĐHQG TP.HCM).
class FindRouteScreen extends StatefulWidget {
  const FindRouteScreen({
    super.key,
    required this.controller,
    this.onHazardTap,
    this.disableNetworkTiles = false,
  });

  final NavigationController controller;
  final void Function(BuildContext context, EnrichedHazard hazard)? onHazardTap;
  final bool disableNetworkTiles;

  @override
  State<FindRouteScreen> createState() => _FindRouteScreenState();
}

class _FindRouteScreenState extends State<FindRouteScreen> {
  final TextEditingController _searchTextController = TextEditingController();
  final FocusNode _searchFocusNode = FocusNode();
  bool _searchSheetOpen = false;
  int _localCameraReset = 0;

  @override
  void dispose() {
    _searchTextController.dispose();
    _searchFocusNode.dispose();
    super.dispose();
  }

  void _openSearchSheet() {
    widget.controller.clearTappedPlace();
    setState(() => _searchSheetOpen = true);
    _searchFocusNode.requestFocus();
  }

  void _closeSearchSheet() {
    _searchFocusNode.unfocus();
    setState(() => _searchSheetOpen = false);
  }

  void _selectPlace(DestinationPlace place) {
    _closeSearchSheet();
    widget.controller.selectDestination(place);
  }

  Future<void> _selectDemoTrip(DemoTrip trip) async {
    _closeSearchSheet();
    // The demo route is ready at once. Fitting it to the map while the keyboard
    // still covers half of the screen would zoom far out.
    final view = View.of(context);
    for (var frame = 0; frame < 60 && view.viewInsets.bottom > 0; frame++) {
      await WidgetsBinding.instance.endOfFrame;
    }
    if (!mounted) return;
    await widget.controller.selectDemoTrip(trip);
  }

  Future<void> _handleMyLocationTap() async {
    HapticFeedback.selectionClick();
    final ok = await widget.controller.locateCurrentPosition(
      requestPermissionIfNeeded: true,
    );
    if (!ok && mounted) {
      setState(() => _localCameraReset++);
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = widget.controller;
    return ListenableBuilder(
      listenable: Listenable.merge([c, c.permissionController]),
      builder: (context, _) {
        final tapped = c.tappedPlace;
        final hasDroppedCard = !_searchSheetOpen && tapped != null;

        return Stack(
          children: [
            // Full-bleed interactive 2D Map canvas
            Positioned.fill(
              child: StreetEyeMapView(
                tileUrlTemplate: c.env.tileUrlTemplate,
                initialCenter: c.userLocation,
                initialZoom: 15.2,
                userLocation: c.userLocation,
                selectedMapPin: tapped?.location,
                hazards: c.viewportHazards,
                cameraResetVersion: c.cameraMoveVersion + _localCameraReset,
                onHazardTap: widget.onHazardTap,
                onMapTap: _searchSheetOpen
                    ? null
                    : (point) {
                        HapticFeedback.selectionClick();
                        c.selectMapPoint(point);
                      },
                disableNetworkTiles: widget.disableNetworkTiles,
              ),
            ),

            // Top floating search bar + pilot shortcuts + notices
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
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      _SearchBarCard(
                        textController: _searchTextController,
                        focusNode: _searchFocusNode,
                        isExpanded: _searchSheetOpen,
                        onTap: _openSearchSheet,
                        onBack: _closeSearchSheet,
                        onChanged: c.searchDestination,
                        onSubmitted: (value) async {
                          await c.searchDestination(value, immediate: true);
                          if (!mounted) return;
                          if (c.searchResults.isNotEmpty) {
                            _selectPlace(c.searchResults.first);
                          }
                        },
                        onClear: () {
                          _searchTextController.clear();
                          c.searchDestination('');
                        },
                      ),
                      if (!_searchSheetOpen) ...[
                        const SizedBox(height: StreetEyeSpacing.sm),
                        SizedBox(
                          height: StreetEyeSpacing.minTouchTarget,
                          child: ListView.separated(
                            scrollDirection: Axis.horizontal,
                            itemCount: c.routePlanner.pilotPresets.length,
                            separatorBuilder: (_, _) =>
                                const SizedBox(width: StreetEyeSpacing.sm),
                            itemBuilder: (context, index) {
                              final place = c.routePlanner.pilotPresets[index];
                              return _QuickDestinationChip(
                                key: ValueKey(place.id),
                                place: place,
                                onTap: () => _selectPlace(place),
                              );
                            },
                          ),
                        ),
                        if (c.locationNotice != null) ...[
                          const SizedBox(height: StreetEyeSpacing.sm),
                          _LocationNoticeStrip(
                            message: c.locationNotice!,
                            onRetry: _handleMyLocationTap,
                            onDismiss: c.dismissLocationNotice,
                          ),
                        ],
                        if (c.permissionController.phase !=
                                LocationPermissionPhase.granted &&
                            c.permissionController.phase !=
                                LocationPermissionPhase.unknown &&
                            c.permissionController.phase !=
                                LocationPermissionPhase.checking) ...[
                          const SizedBox(height: StreetEyeSpacing.sm),
                          PermissionRationaleBanner(
                            phase: c.permissionController.phase,
                            onRequestPermission:
                                c.permissionController.requestForNavigation,
                            onOpenSettings: c.permissionController.openSettings,
                            onContinueDemo: () =>
                                _selectPlace(c.routePlanner.pilotPresets.first),
                          ),
                        ],
                        if (c.viewportError != null) ...[
                          const SizedBox(height: StreetEyeSpacing.sm),
                          _ViewportErrorStrip(
                            message: c.viewportError!,
                            onRetry: () => c.loadViewportHazards(GeoBounds(
                              minLat: c.userLocation.latitude - 0.03,
                              minLng: c.userLocation.longitude - 0.03,
                              maxLat: c.userLocation.latitude + 0.03,
                              maxLng: c.userLocation.longitude + 0.03,
                            )),
                          ),
                        ],
                      ],
                    ],
                  ),
                ),
              ),
            ),

            // Bottom-right My Location (live GPS) button — shifts above dropped pin card
            if (!_searchSheetOpen)
              Positioned(
                right: StreetEyeSpacing.lg,
                bottom: hasDroppedCard ? 210 : StreetEyeSpacing.lg,
                child: Semantics(
                  button: true,
                  label: 'Định vị GPS tại chỗ hiện tại',
                  child: Material(
                    color: StreetEyeColors.surfaceWhite,
                    shape: const CircleBorder(),
                    elevation: 4,
                    child: InkWell(
                      customBorder: const CircleBorder(),
                      onTap: c.isLocatingUser ? null : _handleMyLocationTap,
                      child: SizedBox(
                        width: 52,
                        height: 52,
                        child: Center(
                          child: c.isLocatingUser
                              ? const SizedBox(
                                  width: 22,
                                  height: 22,
                                  child: CircularProgressIndicator(
                                    strokeWidth: 2.5,
                                    color: StreetEyeColors.primaryBlue,
                                  ),
                                )
                              : Icon(
                                  c.hasRealGpsFix
                                      ? Icons.my_location_rounded
                                      : Icons.location_searching_rounded,
                                  color: c.hasRealGpsFix
                                      ? StreetEyeColors.primaryBlue
                                      : StreetEyeColors.inkSecondary,
                                ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),

            // Hint pill when nothing is tapped yet (clears "© OpenStreetMap" badge at bottom-left)
            if (!_searchSheetOpen && !hasDroppedCard)
              Positioned(
                left: StreetEyeSpacing.lg,
                bottom: 34,
                right: 84,
                child: Align(
                  alignment: Alignment.bottomLeft,
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 8,
                    ),
                    decoration: BoxDecoration(
                      color: StreetEyeColors.surfaceWhite.withValues(alpha: 0.94),
                      borderRadius: StreetEyeRadii.pillRadius,
                      boxShadow: StreetEyeShadows.floatingCard,
                    ),
                    child: Text(
                      c.hasRealGpsFix
                          ? 'Đã định vị GPS · Chạm điểm bất kỳ trên bản đồ để chỉ đường'
                          : 'Chạm nút GPS bên phải để định vị · Chạm bản đồ để chọn điểm đến',
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: StreetEyeTypography.caption.copyWith(
                        color: StreetEyeColors.inkPrimary,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                ),
              ),

            // Google-Maps-style Dropped Pin Card with 1-tap "Chỉ đường" CTA
            if (hasDroppedCard)
              Positioned(
                left: 0,
                right: 0,
                bottom: 0,
                child: _DroppedPlaceSheet(
                  place: tapped,
                  isResolving: c.isResolvingTappedPlace,
                  distanceMeters: GeofenceEngine.haversineMeters(
                    c.userLocation.latitude,
                    c.userLocation.longitude,
                    tapped.location.latitude,
                    tapped.location.longitude,
                  ),
                  onDirections: () {
                    HapticFeedback.mediumImpact();
                    c.routeToTappedPlace();
                  },
                  onClose: c.clearTappedPlace,
                ),
              ),

            // Expanded Search Results panel
            if (_searchSheetOpen)
              Positioned.fill(
                top: 96,
                child: Material(
                  color: StreetEyeColors.surfaceWhite,
                  borderRadius: StreetEyeRadii.bottomSheet,
                  elevation: 10,
                  child: _SearchResultsBody(
                    controller: c,
                    onSelectPlace: _selectPlace,
                    onSelectDemoTrip: _selectDemoTrip,
                  ),
                ),
              ),
          ],
        );
      },
    );
  }
}

class _DroppedPlaceSheet extends StatelessWidget {
  const _DroppedPlaceSheet({
    required this.place,
    required this.isResolving,
    required this.distanceMeters,
    required this.onDirections,
    required this.onClose,
  });

  final DestinationPlace place;
  final bool isResolving;
  final double distanceMeters;
  final VoidCallback onDirections;
  final VoidCallback onClose;

  @override
  Widget build(BuildContext context) {
    return Container(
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
            StreetEyeSpacing.xl,
            StreetEyeSpacing.lg,
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  const Icon(
                    Icons.location_on_rounded,
                    color: StreetEyeColors.quickFlagRed,
                    size: 26,
                  ),
                  const SizedBox(width: StreetEyeSpacing.sm),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          place.name,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: StreetEyeTypography.titleMedium,
                        ),
                        const SizedBox(height: 2),
                        Text(
                          isResolving
                              ? 'Đang lấy địa chỉ từ OpenStreetMap...'
                              : '${RoutePreviewScreen.formatDistanceKm(distanceMeters)} · ${place.address}',
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: StreetEyeTypography.caption,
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
                      color: StreetEyeColors.inkSecondary,
                    ),
                    tooltip: 'Bỏ chọn điểm',
                  ),
                ],
              ),
              const SizedBox(height: StreetEyeSpacing.md),
              SizedBox(
                width: double.infinity,
                child: ElevatedButton.icon(
                  onPressed: onDirections,
                  icon: const Icon(Icons.directions_rounded, size: 22),
                  label: const Text('Chỉ đường tới đây'),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _LocationNoticeStrip extends StatelessWidget {
  const _LocationNoticeStrip({
    required this.message,
    required this.onRetry,
    required this.onDismiss,
  });

  final String message;
  final VoidCallback onRetry;
  final VoidCallback onDismiss;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      decoration: BoxDecoration(
        color: StreetEyeColors.warningBg,
        borderRadius: StreetEyeRadii.control,
        border: Border.all(color: StreetEyeColors.warningBorder),
      ),
      child: Row(
        children: [
          const Icon(
            Icons.gps_not_fixed_rounded,
            size: 18,
            color: StreetEyeColors.warningInk,
          ),
          const SizedBox(width: StreetEyeSpacing.sm),
          Expanded(
            child: Text(
              message,
              style: StreetEyeTypography.caption.copyWith(
                color: StreetEyeColors.inkPrimary,
              ),
            ),
          ),
          TextButton(
            onPressed: onRetry,
            child: const Text('Thử lại'),
          ),
          IconButton(
            onPressed: onDismiss,
            constraints: const BoxConstraints(
              minWidth: StreetEyeSpacing.minTouchTarget,
              minHeight: StreetEyeSpacing.minTouchTarget,
            ),
            icon: const Icon(Icons.close_rounded, size: 18),
            tooltip: 'Đóng thông báo',
          ),
        ],
      ),
    );
  }
}

class _SearchBarCard extends StatelessWidget {
  const _SearchBarCard({
    required this.textController,
    required this.focusNode,
    required this.isExpanded,
    required this.onTap,
    required this.onBack,
    required this.onChanged,
    required this.onSubmitted,
    required this.onClear,
  });

  final TextEditingController textController;
  final FocusNode focusNode;
  final bool isExpanded;
  final VoidCallback onTap;
  final VoidCallback onBack;
  final ValueChanged<String> onChanged;
  final ValueChanged<String> onSubmitted;
  final VoidCallback onClear;

  @override
  Widget build(BuildContext context) {
    return Container(
      decoration: const BoxDecoration(
        color: StreetEyeColors.surfaceWhite,
        borderRadius: StreetEyeRadii.card,
        boxShadow: StreetEyeShadows.floatingCard,
      ),
      child: Row(
        children: [
          IconButton(
            onPressed: isExpanded ? onBack : onTap,
            constraints: const BoxConstraints(
              minWidth: StreetEyeSpacing.minTouchTarget,
              minHeight: StreetEyeSpacing.minTouchTarget,
            ),
            icon: Icon(
              isExpanded ? Icons.arrow_back_rounded : Icons.search_rounded,
              color: StreetEyeColors.inkPrimary,
            ),
            tooltip: isExpanded ? 'Đóng tìm kiếm' : 'Tìm điểm đến',
          ),
          Expanded(
            child: TextField(
              controller: textController,
              focusNode: focusNode,
              onTap: onTap,
              onChanged: onChanged,
              onSubmitted: onSubmitted,
              textInputAction: TextInputAction.search,
              decoration: const InputDecoration(
                hintText: 'Nhập điểm đến (VD: Chợ Bến Thành, ĐH Bách Khoa)...',
                border: InputBorder.none,
                enabledBorder: InputBorder.none,
                focusedBorder: InputBorder.none,
                filled: false,
                contentPadding: EdgeInsets.symmetric(vertical: 14),
              ),
            ),
          ),
          if (textController.text.isNotEmpty)
            IconButton(
              onPressed: onClear,
              constraints: const BoxConstraints(
                minWidth: StreetEyeSpacing.minTouchTarget,
                minHeight: StreetEyeSpacing.minTouchTarget,
              ),
              icon: const Icon(
                Icons.clear_rounded,
                color: StreetEyeColors.inkTertiary,
              ),
              tooltip: 'Xóa từ khóa',
            ),
        ],
      ),
    );
  }
}

class _QuickDestinationChip extends StatelessWidget {
  const _QuickDestinationChip({
    super.key,
    required this.place,
    required this.onTap,
  });

  final DestinationPlace place;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: StreetEyeColors.surfaceWhite,
      borderRadius: StreetEyeRadii.pillRadius,
      elevation: 2,
      child: InkWell(
        borderRadius: StreetEyeRadii.pillRadius,
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(
                Icons.place_rounded,
                size: 16,
                color: StreetEyeColors.primaryBlue,
              ),
              const SizedBox(width: 6),
              Text(
                place.name,
                style: StreetEyeTypography.labelBold.copyWith(
                  color: StreetEyeColors.inkPrimary,
                  fontSize: 13,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _ViewportErrorStrip extends StatelessWidget {
  const _ViewportErrorStrip({
    required this.message,
    required this.onRetry,
  });

  final String message;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      decoration: BoxDecoration(
        color: StreetEyeColors.surfaceWhite,
        borderRadius: StreetEyeRadii.control,
        border: Border.all(color: StreetEyeColors.borderLight),
        boxShadow: StreetEyeShadows.floatingCard,
      ),
      child: Row(
        children: [
          const Icon(
            Icons.cloud_off_rounded,
            size: 18,
            color: StreetEyeColors.offlineInk,
          ),
          const SizedBox(width: StreetEyeSpacing.sm),
          Expanded(
            child: Text(message, style: StreetEyeTypography.caption),
          ),
          TextButton(
            onPressed: onRetry,
            child: const Text('Thử lại'),
          ),
        ],
      ),
    );
  }
}

class _SearchResultsBody extends StatelessWidget {
  const _SearchResultsBody({
    required this.controller,
    required this.onSelectPlace,
    required this.onSelectDemoTrip,
  });

  final NavigationController controller;
  final ValueChanged<DestinationPlace> onSelectPlace;
  final ValueChanged<DemoTrip> onSelectDemoTrip;

  @override
  Widget build(BuildContext context) {
    if (controller.isSearching) {
      return const StateFeedbackView(
        icon: Icons.search_rounded,
        title: 'Đang tìm điểm đến...',
        message: 'Đang tra cứu địa chỉ thực tế trên OpenStreetMap.',
        isLoading: true,
      );
    }

    if (controller.searchError != null) {
      return StateFeedbackView(
        icon: Icons.info_outline_rounded,
        iconColor: StreetEyeColors.warningInk,
        iconBgColor: StreetEyeColors.warningBg,
        title: 'Chưa thể tìm kiếm',
        message: controller.searchError!,
        primaryActionLabel: 'Xem tuyến mẫu Quận 10',
        onPrimaryAction: () =>
            onSelectPlace(controller.routePlanner.pilotPresets.first),
      );
    }

    final results = controller.searchResults;
    if (results.isEmpty) {
      return StateFeedbackView(
        icon: Icons.location_searching_rounded,
        title: 'Không tìm thấy địa điểm phù hợp',
        message:
            'Hãy thử tên đường/địa danh rõ hơn hoặc quay lại bản đồ để chạm trực tiếp vào điểm bạn muốn đi.',
        primaryActionLabel: 'Đi tới ĐH Bách Khoa – CS1',
        onPrimaryAction: () =>
            onSelectPlace(controller.routePlanner.pilotPresets.first),
      );
    }

    // The demo trips scroll with the results: with the keyboard open, a small
    // screen has no room to keep them in place.
    return ListView.separated(
      padding: EdgeInsets.zero,
      itemCount: results.length + 1,
      separatorBuilder: (_, index) =>
          index == 0 ? const SizedBox.shrink() : const Divider(height: 1),
      itemBuilder: (context, index) {
        if (index == 0) return _buildHeader();
        final place = results[index - 1];
        return ListTile(
          key: ValueKey(place.id),
          minVerticalPadding: 12,
          leading: Container(
            width: 40,
            height: 40,
            decoration: BoxDecoration(
              color: place.isPilotPreset
                  ? StreetEyeColors.primaryBlueSoft
                  : StreetEyeColors.surfaceSubtle,
              borderRadius: StreetEyeRadii.control,
            ),
            child: Icon(
              place.isPilotPreset
                  ? Icons.star_rounded
                  : Icons.place_outlined,
              color: place.isPilotPreset
                  ? StreetEyeColors.primaryBlue
                  : StreetEyeColors.inkSecondary,
            ),
          ),
          title: Text(place.name, style: StreetEyeTypography.titleMedium),
          subtitle: Text(
            place.address,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: StreetEyeTypography.caption,
          ),
          trailing: const Icon(
            Icons.directions_rounded,
            color: StreetEyeColors.primaryBlue,
          ),
          onTap: () => onSelectPlace(place),
        );
      },
    );
  }

  Widget _buildHeader() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (controller.canRunDemoTrip && controller.searchQuery.trim().isEmpty) ...[
          const SizedBox(height: StreetEyeSpacing.sm),
          for (final trip in DemoTrip.all)
            DemoTripTile(trip: trip, onTap: () => onSelectDemoTrip(trip)),
          const Divider(height: 1),
        ],
        Padding(
          padding: const EdgeInsets.fromLTRB(
            StreetEyeSpacing.lg,
            StreetEyeSpacing.lg,
            StreetEyeSpacing.lg,
            StreetEyeSpacing.sm,
          ),
          child: Text(
            controller.searchQuery.trim().isEmpty
                ? 'Địa điểm thử nghiệm (Quận 10 & ĐHQG)'
                : 'Kết quả tìm kiếm (${controller.searchResults.length})',
            style: StreetEyeTypography.labelBold.copyWith(
              color: StreetEyeColors.inkSecondary,
            ),
          ),
        ),
      ],
    );
  }
}
