import 'package:material_ui/material_ui.dart';

import '../theme/app_colors.dart';
import '../theme/app_text.dart';

enum HazardStatus {
  active('Đang cảnh báo', AppColors.statusActive, AppColors.statusActiveSoft, AppColors.statusActive),
  pending('Chờ xác thực', AppColors.statusPending, AppColors.statusPendingSoft, AppColors.statusPending),
  resolved('Đã hết', AppColors.statusResolved, AppColors.statusResolvedSoft, AppColors.statusResolved),
  expired('Dữ liệu cũ', AppColors.textSecondary, AppColors.bgCanvas, AppColors.textSecondary);

  const HazardStatus(this.label, this.dot, this.background, this.text);
  final String label;
  final Color dot;
  final Color background;
  final Color text;
}

/// A dot and a short label telling whether a hazard is still there.
class AppStatusBadge extends StatelessWidget {
  const AppStatusBadge(this.status, {super.key, this.label});

  final HazardStatus status;

  /// Replaces the default label of [status].
  final String? label;

  @override
  Widget build(BuildContext context) {
    return Container(
      height: 26,
      padding: const EdgeInsets.only(left: 8, right: 10),
      decoration: BoxDecoration(color: status.background, borderRadius: BorderRadius.circular(12)),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(width: 8, height: 8, decoration: BoxDecoration(color: status.dot, shape: BoxShape.circle)),
          const SizedBox(width: 6),
          Text(label ?? status.label, style: AppText.caption.copyWith(color: status.text)),
        ],
      ),
    );
  }
}
