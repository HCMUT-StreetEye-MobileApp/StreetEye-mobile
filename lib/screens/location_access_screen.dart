import 'package:material_ui/material_ui.dart';
import '../state/location_permission_controller.dart';
import '../ui/theme/app_colors.dart';
import '../ui/theme/app_spacing.dart';
import '../ui/theme/app_text.dart';
import '../ui/widgets/app_banner.dart';
import '../ui/widgets/app_button.dart';
import '../ui/widgets/app_icon.dart';

/// Shows [LocationAccessScreen] in front of [child] when the app
/// starts without location permission.
///
/// - Already granted at launch: [child] shows straight away.
/// - "Để sau · xem bản đồ": [child] shows in read-only mode; the explore
///   screen keeps offering the permission from its own banner.
/// - Granted here (or in system settings, checked again on resume):
///   [onGranted] runs once so the host can fetch a GPS fix.
class LocationGate extends StatefulWidget {
  const LocationGate({
    super.key,
    required this.permissions,
    required this.child,
    this.onGranted,
  });

  final LocationPermissionController permissions;
  final Widget child;
  final VoidCallback? onGranted;

  @override
  State<LocationGate> createState() => _LocationGateState();
}

class _LocationGateState extends State<LocationGate> {
  bool _resolved = false;
  bool _passed = false;
  AppLifecycleListener? _lifecycle;

  @override
  void initState() {
    super.initState();
    widget.permissions.addListener(_onPermissionChanged);
    _lifecycle = AppLifecycleListener(onResume: _recheckOnResume);
    _onPermissionChanged();
  }

  @override
  void dispose() {
    _lifecycle?.dispose();
    widget.permissions.removeListener(_onPermissionChanged);
    super.dispose();
  }

  void _recheckOnResume() {
    if (_passed) return;
    widget.permissions.checkStatus();
  }

  void _onPermissionChanged() {
    final phase = widget.permissions.phase;
    if (phase == LocationPermissionPhase.unknown || phase == LocationPermissionPhase.checking) {
      return;
    }
    if (!_resolved) {
      _resolved = true;
      _passed = phase == LocationPermissionPhase.granted;
      if (mounted) setState(() {});
      return;
    }
    if (phase == LocationPermissionPhase.granted && !_passed) {
      setState(() => _passed = true);
      widget.onGranted?.call();
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_passed) return widget.child;
    if (!_resolved) {
      return const Scaffold(
        backgroundColor: AppColors.bgSurface,
        body: Center(child: AppSpinner(size: 28, color: AppColors.brandPrimary)),
      );
    }
    return LocationAccessScreen(
      permissions: widget.permissions,
      onContinueWithoutLocation: () => setState(() => _passed = true),
    );
  }
}

/// Asks for foreground location before the map. Background location is not
/// asked here; navigation asks for it when a trip starts.
///
/// Denied, blocked in system settings or location turned off never traps the
/// rider:
/// "Để sau · xem bản đồ" always opens the map.
class LocationAccessScreen extends StatefulWidget {
  const LocationAccessScreen({
    super.key,
    required this.permissions,
    required this.onContinueWithoutLocation,
  });

  final LocationPermissionController permissions;
  final VoidCallback onContinueWithoutLocation;

  @override
  State<LocationAccessScreen> createState() => _LocationAccessScreenState();
}

class _LocationAccessScreenState extends State<LocationAccessScreen> {
  bool _asked = false;
  bool _busy = false;

  Future<void> _request() async {
    setState(() => _busy = true);
    await widget.permissions.requestForNavigation();
    if (!mounted) return;
    setState(() {
      _busy = false;
      _asked = true;
    });
  }

  Future<void> _recheck() async {
    setState(() => _busy = true);
    await widget.permissions.checkStatus();
    if (!mounted) return;
    setState(() => _busy = false);
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: widget.permissions,
      builder: (context, _) {
        final phase = widget.permissions.phase;
        final blocked = phase == LocationPermissionPhase.permanentlyDenied;
        final serviceOff = phase == LocationPermissionPhase.serviceDisabled;
        final denied = _asked && phase == LocationPermissionPhase.deniedTemporarily;

        return Scaffold(
          backgroundColor: AppColors.bgSurface,
          body: SafeArea(
            child: Padding(
              padding: const EdgeInsets.all(AppSpace.s24),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(
                    child: LayoutBuilder(
                      builder: (context, constraints) => SingleChildScrollView(
                        child: ConstrainedBox(
                          constraints: BoxConstraints(minHeight: constraints.maxHeight),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            mainAxisAlignment: MainAxisAlignment.center,
                            children: [
                              Container(
                                width: 64,
                                height: 64,
                                alignment: Alignment.center,
                                decoration: BoxDecoration(
                                  color: AppColors.brandPrimarySoft,
                                  borderRadius: BorderRadius.circular(AppRadius.lg),
                                ),
                                child: const AppIcon(AppIcons.locate, size: 32, color: AppColors.brandPrimary),
                              ),
                              const SizedBox(height: AppSpace.s24),
                              Text(
                                'Cho phép vị trí để cảnh báo khi đi đường',
                                style: AppText.titleL.copyWith(color: AppColors.textPrimary),
                              ),
                              const SizedBox(height: AppSpace.s12),
                              Text(
                                'StreetEye dùng vị trí khi bạn mở ứng dụng để hiển thị bản đồ, tính tuyến và nhắc điểm nguy hiểm phía trước.',
                                style: AppText.body.copyWith(color: AppColors.textSecondary),
                              ),
                              const SizedBox(height: AppSpace.s16),
                              const AppBanner(
                                type: AppBannerType.info,
                                message: 'Quyền chạy nền sẽ chỉ được hỏi khi bạn bắt đầu chuyến đi.',
                              ),
                              if (denied) ...[
                                const SizedBox(height: AppSpace.s12),
                                const AppBanner(
                                  type: AppBannerType.warning,
                                  message:
                                      'Chưa được cấp quyền vị trí. StreetEye không dùng tọa độ giả — hãy bấm thử lại và chọn "Khi dùng ứng dụng".',
                                ),
                              ],
                              if (blocked) ...[
                                const SizedBox(height: AppSpace.s12),
                                const AppBanner(
                                  type: AppBannerType.error,
                                  message:
                                      'Quyền vị trí đã bị chặn trong hệ thống. Mở Cài đặt ứng dụng → Quyền → Vị trí → "Khi dùng ứng dụng".',
                                ),
                              ],
                              if (serviceOff) ...[
                                const SizedBox(height: AppSpace.s12),
                                const AppBanner(
                                  type: AppBannerType.warning,
                                  message: 'Định vị trên máy đang tắt. Bật Vị trí trong cài đặt nhanh rồi bấm kiểm tra lại.',
                                ),
                              ],
                            ],
                          ),
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(height: AppSpace.s16),
                  SizedBox(
                    width: double.infinity,
                    child: AppButton(
                      label: blocked || serviceOff ? 'Kiểm tra lại quyền vị trí' : 'Cho phép vị trí khi dùng app',
                      icon: AppIcons.locate,
                      loading: _busy,
                      onPressed: blocked || serviceOff ? _recheck : _request,
                    ),
                  ),
                  if (blocked) ...[
                    const SizedBox(height: AppSpace.s12),
                    SizedBox(
                      width: double.infinity,
                      child: AppButton(
                        label: 'Mở cài đặt ứng dụng',
                        variant: AppButtonVariant.secondary,
                        onPressed: widget.permissions.openSettings,
                      ),
                    ),
                  ],
                  const SizedBox(height: AppSpace.s12),
                  SizedBox(
                    width: double.infinity,
                    child: AppButton(
                      label: 'Để sau · xem bản đồ',
                      variant: AppButtonVariant.secondary,
                      onPressed: widget.onContinueWithoutLocation,
                    ),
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
