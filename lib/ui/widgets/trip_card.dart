import 'package:material_ui/material_ui.dart';

import '../theme/app_colors.dart';
import '../theme/app_text.dart';
import 'app_icon.dart';
import 'app_pill.dart';

/// One trip in the Trips tab. [itemsToReview] above zero marks the trip as
/// needing review.
class TripCard extends StatelessWidget {
  const TripCard({
    super.key,
    required this.title,
    required this.subtitle,
    required this.itemsToReview,
    this.thumbnail,
    this.onTap,
  });

  /// For example "Hôm nay · 09:50 – 10:05".
  final String title;

  /// For example "5,1 km · 3 lần xóc".
  final String subtitle;

  /// Bumps and weak-GPS quick-report drafts that still wait for review.
  final int itemsToReview;

  /// A 64 px map of the route. Until the map SDK is in, a plain tile is drawn.
  final Widget? thumbnail;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final needsReview = itemsToReview > 0;
    return GestureDetector(
      onTap: onTap,
      behavior: HitTestBehavior.opaque,
      child: Container(
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(color: AppColors.bgSurface, borderRadius: BorderRadius.circular(16)),
        child: Row(
          children: [
            ClipRRect(
              borderRadius: BorderRadius.circular(12),
              child: SizedBox.square(
                dimension: 64,
                child: thumbnail ?? const ColoredBox(color: AppColors.mapLand),
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(title, style: AppText.bodyStrong.copyWith(color: AppColors.textPrimary)),
                  const SizedBox(height: 4),
                  Text(subtitle, style: AppText.caption.copyWith(color: AppColors.textSecondary)),
                  const SizedBox(height: 4),
                  needsReview
                      ? AppPill(
                          label: '$itemsToReview mục chờ xem lại',
                          icon: AppIcons.activity,
                          color: AppColors.statusPending,
                          background: AppColors.statusPendingSoft,
                        )
                      : const AppPill(
                          label: 'Đã xem lại',
                          icon: AppIcons.check,
                          color: AppColors.textSecondary,
                          background: AppColors.bgCanvas,
                        ),
                ],
              ),
            ),
            const SizedBox(width: 12),
            const AppIcon(AppIcons.chevronRight, size: 20, color: AppColors.textSecondary),
          ],
        ),
      ),
    );
  }
}
