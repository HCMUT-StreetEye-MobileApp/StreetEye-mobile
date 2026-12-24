import 'dart:async';
import 'package:material_ui/material_ui.dart';
import 'package:permission_handler/permission_handler.dart';
import '../services/preferences/app_preferences.dart';
import '../ui/theme/app_colors.dart';
import '../ui/theme/app_spacing.dart';
import '../ui/theme/app_text.dart';
import '../ui/widgets/app_button.dart';
import '../ui/widgets/app_icon.dart';
import '../ui/widgets/app_list_row.dart';
import '../ui/widgets/app_top_bar.dart';
import 'radar_debug_screen.dart';

/// Abstraction over runtime permission checks for profile settings tests.
abstract interface class ProfilePermissionsGateway {
  Future<PermissionStatus> locationStatus();
  Future<PermissionStatus> locationAlwaysStatus();
  Future<PermissionStatus> cameraStatus();
  Future<PermissionStatus> notificationStatus();
  Future<bool> openSettings();
}

class SystemProfilePermissionsGateway implements ProfilePermissionsGateway {
  const SystemProfilePermissionsGateway();

  @override
  Future<PermissionStatus> locationStatus() => Permission.locationWhenInUse.status;

  @override
  Future<PermissionStatus> locationAlwaysStatus() => Permission.locationAlways.status;

  @override
  Future<PermissionStatus> cameraStatus() => Permission.camera.status;

  @override
  Future<PermissionStatus> notificationStatus() => Permission.notification.status;

  @override
  Future<bool> openSettings() => openAppSettings();
}

/// Account and driving-alert settings tab.
class ProfileScreen extends StatefulWidget {
  const ProfileScreen({
    super.key,
    required this.voiceAlertsEnabled,
    required this.hazardAlertsEnabled,
    required this.onVoiceAlertsChanged,
    required this.onHazardAlertsChanged,
    this.preferences,
    this.accountEmail,
    this.isAnonymous = true,
    this.onSignInTap,
    this.onSignOutTap,
    this.onOpenDiagnostics,
    this.permissionsGateway = const SystemProfilePermissionsGateway(),
    this.queuedCount = 0,
  });

  final bool voiceAlertsEnabled;
  final bool hazardAlertsEnabled;
  final ValueChanged<bool> onVoiceAlertsChanged;
  final ValueChanged<bool> onHazardAlertsChanged;
  final AppPreferences? preferences;
  final String? accountEmail;
  final bool isAnonymous;
  final VoidCallback? onSignInTap;
  final VoidCallback? onSignOutTap;
  final VoidCallback? onOpenDiagnostics;
  final ProfilePermissionsGateway permissionsGateway;
  final int queuedCount;

  @override
  State<ProfileScreen> createState() => _ProfileScreenState();
}

class _ProfileScreenState extends State<ProfileScreen> {
  String _locationLabel = 'Đang kiểm tra';
  Color _locationColor = AppColors.textSecondary;
  String _cameraLabel = 'Đang kiểm tra';
  Color _cameraColor = AppColors.textSecondary;
  String _notificationLabel = 'Đang kiểm tra';
  Color _notificationColor = AppColors.textSecondary;

  @override
  void initState() {
    super.initState();
    unawaited(_loadPermissions());
  }

  Future<void> _loadPermissions() async {
    try {
      final loc = await widget.permissionsGateway.locationStatus();
      final locAlways = await widget.permissionsGateway.locationAlwaysStatus();
      final cam = await widget.permissionsGateway.cameraStatus();
      final notif = await widget.permissionsGateway.notificationStatus();
      if (!mounted) return;
      setState(() {
        if (locAlways.isGranted) {
          _locationLabel = 'Luôn cho phép';
          _locationColor = AppColors.statusResolved;
        } else if (loc.isGranted) {
          _locationLabel = 'Khi dùng app';
          _locationColor = AppColors.statusResolved;
        } else {
          _locationLabel = 'Chưa cấp';
          _locationColor = AppColors.statusActive;
        }
        if (cam.isGranted) {
          _cameraLabel = 'Đã cho phép';
          _cameraColor = AppColors.statusResolved;
        } else {
          _cameraLabel = 'Chưa cấp';
          _cameraColor = AppColors.statusActive;
        }
        if (notif.isGranted) {
          _notificationLabel = 'Đã bật';
          _notificationColor = AppColors.statusResolved;
        } else {
          _notificationLabel = 'Đã tắt';
          _notificationColor = AppColors.textSecondary;
        }
      });
    } on Object {
      if (!mounted) return;
      setState(() {
        _locationLabel = 'Chưa rõ';
        _cameraLabel = 'Chưa rõ';
        _notificationLabel = 'Chưa rõ';
      });
    }
  }

  Future<void> _openSettings() async {
    await widget.permissionsGateway.openSettings();
    await _loadPermissions();
  }

  Future<void> _confirmSignOut() async {
    final handler = widget.onSignOutTap;
    if (handler == null) return;
    if (widget.queuedCount <= 0) {
      handler();
      return;
    }
    final ok = await showDialog<bool>(
      context: context,
      builder: (dialogCtx) => AlertDialog(
        title: const Text('Đăng xuất tài khoản?'),
        content: Text(
          'Còn ${widget.queuedCount} mục đang chờ gửi của tài khoản này. Chúng sẽ giữ trên máy và không gửi bằng tài khoản khác.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogCtx).pop(false),
            child: const Text('Huỷ'),
          ),
          TextButton(
            onPressed: () => Navigator.of(dialogCtx).pop(true),
            child: const Text('Đăng xuất'),
          ),
        ],
      ),
    );
    if (ok == true) handler();
  }

  void _openDiagnostics() {
    if (widget.onOpenDiagnostics != null) {
      widget.onOpenDiagnostics!();
      return;
    }
    Navigator.of(context).push<void>(
      MaterialPageRoute(builder: (_) => const RadarDebugScreen()),
    );
  }

  @override
  Widget build(BuildContext context) {
    final signedIn = !widget.isAnonymous && widget.accountEmail != null && widget.accountEmail!.isNotEmpty;
    return Scaffold(
      backgroundColor: AppColors.bgCanvas,
      appBar: const AppTopBar(title: 'Tôi'),
      body: ListView(
        padding: const EdgeInsets.all(AppSpace.s16),
        children: [
          _buildAccountCard(signedIn: signedIn),
          const SizedBox(height: AppSpace.s20),
          Text(
            'Cảnh báo khi lái xe',
            style: AppText.bodyStrong.copyWith(color: AppColors.textSecondary),
          ),
          const SizedBox(height: AppSpace.s8),
          ClipRRect(
            borderRadius: BorderRadius.circular(AppRadius.lg),
            child: Column(
              children: [
                AppListRow.toggle(
                  icon: AppIcons.volume,
                  title: 'Cảnh báo bằng giọng nói',
                  subtitle: 'Đọc to khi sắp tới điểm nguy hiểm',
                  toggled: widget.voiceAlertsEnabled,
                  onToggle: (value) {
                    unawaited(widget.preferences?.setVoiceAlertsEnabled(value));
                    widget.onVoiceAlertsChanged(value);
                  },
                ),
                const Divider(height: 1, color: AppColors.borderDefault),
                const AppListRow.value(
                  icon: AppIcons.alert,
                  title: 'Khoảng cách cảnh báo',
                  value: '80 m',
                ),
                const Divider(height: 1, color: AppColors.borderDefault),
                AppListRow.toggle(
                  icon: AppIcons.activity,
                  title: 'Cảnh báo điểm nguy hiểm',
                  subtitle: 'Bật hoặc tắt cảnh báo phía trước',
                  toggled: widget.hazardAlertsEnabled,
                  onToggle: (value) {
                    unawaited(widget.preferences?.setHazardAlertsEnabled(value));
                    widget.onHazardAlertsChanged(value);
                  },
                ),
              ],
            ),
          ),
          const SizedBox(height: AppSpace.s20),
          Text(
            'Quyền truy cập',
            style: AppText.bodyStrong.copyWith(color: AppColors.textSecondary),
          ),
          const SizedBox(height: AppSpace.s8),
          ClipRRect(
            borderRadius: BorderRadius.circular(AppRadius.lg),
            child: Column(
              children: [
                _PermissionRow(
                  icon: AppIcons.locate,
                  title: 'Vị trí',
                  status: _locationLabel,
                  statusColor: _locationColor,
                  onTap: _openSettings,
                ),
                const Divider(height: 1, color: AppColors.borderDefault),
                _PermissionRow(
                  icon: AppIcons.camera,
                  title: 'Camera',
                  status: _cameraLabel,
                  statusColor: _cameraColor,
                  onTap: _openSettings,
                ),
                const Divider(height: 1, color: AppColors.borderDefault),
                _PermissionRow(
                  icon: AppIcons.volume,
                  title: 'Thông báo',
                  status: _notificationLabel,
                  statusColor: _notificationColor,
                  onTap: _openSettings,
                ),
              ],
            ),
          ),
          const SizedBox(height: AppSpace.s20),
          Text(
            'Kiểm tra tích hợp',
            style: AppText.bodyStrong.copyWith(color: AppColors.textSecondary),
          ),
          const SizedBox(height: AppSpace.s8),
          ClipRRect(
            borderRadius: BorderRadius.circular(AppRadius.lg),
            child: AppListRow.chevron(
              icon: AppIcons.activity,
              title: 'Kiểm tra cảm biến và radar',
              subtitle: 'Mở màn chẩn đoán thiết bị',
              onTap: _openDiagnostics,
            ),
          ),
          if (signedIn && widget.onSignOutTap != null) ...[
            const SizedBox(height: AppSpace.s20),
            Align(
              alignment: Alignment.centerLeft,
              child: TextButton(
                onPressed: _confirmSignOut,
                child: Text(
                  'Đăng xuất',
                  style: AppText.bodyStrong.copyWith(color: AppColors.statusActive),
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildAccountCard({required bool signedIn}) {
    final email = widget.accountEmail;
    final initials = signedIn && email!.isNotEmpty
        ? email.substring(0, email.length >= 2 ? 2 : 1).toUpperCase()
        : null;

    return Container(
      padding: const EdgeInsets.all(AppSpace.s16),
      decoration: BoxDecoration(
        color: AppColors.bgSurface,
        borderRadius: BorderRadius.circular(AppRadius.lg),
      ),
      child: Row(
        children: [
          Container(
            width: 52,
            height: 52,
            alignment: Alignment.center,
            decoration: const BoxDecoration(
              color: AppColors.brandPrimary,
              shape: BoxShape.circle,
            ),
            child: initials != null
                ? Text(initials, style: AppText.titleM.copyWith(color: AppColors.textOnColor))
                : const AppIcon(AppIcons.user, size: 24, color: AppColors.textOnColor),
          ),
          const SizedBox(width: AppSpace.s12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  signedIn ? email! : 'Tài khoản khách',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: AppText.bodyStrong.copyWith(color: AppColors.textPrimary),
                ),
                const SizedBox(height: 2),
                Text(
                  signedIn ? 'Đã liên kết email' : 'Chưa liên kết email',
                  style: AppText.caption.copyWith(color: AppColors.textSecondary),
                ),
              ],
            ),
          ),
          if (!signedIn && widget.onSignInTap != null) ...[
            const SizedBox(width: AppSpace.s8),
            AppButton(
              label: 'Đăng nhập',
              height: 40,
              onPressed: widget.onSignInTap,
            ),
          ],
        ],
      ),
    );
  }
}

class _PermissionRow extends StatelessWidget {
  const _PermissionRow({
    required this.icon,
    required this.title,
    required this.status,
    required this.statusColor,
    required this.onTap,
  });

  final AppIcons icon;
  final String title;
  final String status;
  final Color statusColor;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      behavior: HitTestBehavior.opaque,
      child: Container(
        color: AppColors.bgSurface,
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
        child: Row(
          children: [
            Container(
              width: 36,
              height: 36,
              alignment: Alignment.center,
              decoration: BoxDecoration(
                color: AppColors.bgCanvas,
                borderRadius: BorderRadius.circular(10),
              ),
              child: AppIcon(icon, size: 20, color: AppColors.textPrimary),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Text(title, style: AppText.bodyStrong.copyWith(color: AppColors.textPrimary)),
            ),
            const SizedBox(width: 12),
            Text(status, style: AppText.bodyStrong.copyWith(color: statusColor)),
          ],
        ),
      ),
    );
  }
}
