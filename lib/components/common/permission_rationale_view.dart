import 'package:material_ui/material_ui.dart';
import '../../state/location_permission_controller.dart';
import '../../theme/streeteye_tokens.dart';

/// Handles Android 13 location denial states cleanly (temporary, permanent, GPS off).
class PermissionRationaleBanner extends StatelessWidget {
  const PermissionRationaleBanner({
    super.key,
    required this.phase,
    required this.onRequestPermission,
    required this.onOpenSettings,
    this.onContinueDemo,
  });

  final LocationPermissionPhase phase;
  final VoidCallback onRequestPermission;
  final VoidCallback onOpenSettings;
  final VoidCallback? onContinueDemo;

  @override
  Widget build(BuildContext context) {
    if (phase == LocationPermissionPhase.granted ||
        phase == LocationPermissionPhase.unknown ||
        phase == LocationPermissionPhase.checking) {
      return const SizedBox.shrink();
    }

    final isPermanent = phase == LocationPermissionPhase.permanentlyDenied;
    final isServiceOff = phase == LocationPermissionPhase.serviceDisabled;

    final title = isServiceOff
        ? 'GPS trên máy đang tắt'
        : (isPermanent
            ? 'Quyền vị trí đã bị từ chối vĩnh viễn'
            : 'Cần quyền vị trí để dẫn đường & cảnh báo');

    final description = isServiceOff
        ? 'Bật dịch vụ Vị trí (GPS) trên Android để StreetEye xác định khoảng cách tới điểm nguy hiểm và ngã rẽ.'
        : (isPermanent
            ? 'Mở Cài đặt ứng dụng Android 13 → Quyền → Vị trí để cấp quyền cho StreetEye.'
            : 'StreetEye chỉ dùng vị trí khi dẫn đường để phát cảnh báo sớm 50–100 m và không lưu lịch sử hành trình.');

    final buttonLabel = isPermanent
        ? 'Mở Cài đặt Android'
        : (isServiceOff ? 'Kiểm tra lại GPS' : 'Cấp quyền vị trí');

    return Semantics(
      liveRegion: true,
      child: Container(
        padding: const EdgeInsets.all(StreetEyeSpacing.lg),
        decoration: BoxDecoration(
          color: StreetEyeColors.warningBg,
          borderRadius: StreetEyeRadii.card,
          border: Border.all(color: StreetEyeColors.warningBorder),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            Row(
              children: [
                const Icon(
                  Icons.location_off_rounded,
                  color: StreetEyeColors.warningInk,
                  size: 22,
                ),
                const SizedBox(width: StreetEyeSpacing.sm),
                Expanded(
                  child: Text(
                    title,
                    style: StreetEyeTypography.titleMedium.copyWith(
                      color: StreetEyeColors.warningInk,
                      fontSize: 15,
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: StreetEyeSpacing.xs),
            Text(
              description,
              style: StreetEyeTypography.bodyMedium.copyWith(
                color: StreetEyeColors.inkPrimary,
              ),
            ),
            const SizedBox(height: StreetEyeSpacing.md),
            Row(
              children: [
                Expanded(
                  child: ElevatedButton(
                    onPressed: isPermanent ? onOpenSettings : onRequestPermission,
                    style: ElevatedButton.styleFrom(
                      minimumSize: const Size(
                        StreetEyeSpacing.minTouchTarget,
                        StreetEyeSpacing.minTouchTarget,
                      ),
                    ),
                    child: Text(buttonLabel),
                  ),
                ),
                if (onContinueDemo != null) ...[
                  const SizedBox(width: StreetEyeSpacing.sm),
                  OutlinedButton(
                    onPressed: onContinueDemo,
                    child: const Text('Xem tuyến mẫu'),
                  ),
                ],
              ],
            ),
          ],
        ),
      ),
    );
  }
}
