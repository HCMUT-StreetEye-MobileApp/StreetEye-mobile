import 'package:material_ui/material_ui.dart';

import '../theme/app_colors.dart';
import '../theme/app_spacing.dart';
import '../theme/app_text.dart';
import 'app_icon.dart';

enum TripStatusType {
  warning(AppIcons.alert, AppColors.statusPendingSoft, AppColors.statusPending),
  info(AppIcons.clock, AppColors.brandPrimarySoft, AppColors.brandPrimary),
  success(AppIcons.check, AppColors.statusResolvedSoft, AppColors.statusResolved);

  const TripStatusType(this.icon, this.background, this.iconColor);
  final AppIcons icon;
  final Color background;
  final Color iconColor;
}

/// One notice for the trip, even when several things go wrong at once.
///
/// Put the most important problem in [title] and the next step in [detail].
/// Use [TripStatusType.success] only once the server has accepted the report.
class TripStatus extends StatelessWidget {
  const TripStatus({super.key, required this.type, required this.title, required this.detail});

  final TripStatusType type;
  final String title;
  final String detail;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      liveRegion: true,
      child: Container(
        padding: const EdgeInsets.all(AppSpace.s12),
        decoration: BoxDecoration(color: type.background, borderRadius: BorderRadius.circular(AppRadius.md)),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            AppIcon(type.icon, size: 22, color: type.iconColor),
            const SizedBox(width: AppSpace.s12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(title, style: AppText.bodyStrong.copyWith(color: AppColors.textPrimary)),
                  const SizedBox(height: AppSpace.s4),
                  Text(detail, style: AppText.body.copyWith(color: AppColors.textPrimary)),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
