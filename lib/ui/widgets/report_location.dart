import 'package:material_ui/material_ui.dart';

import '../theme/app_colors.dart';
import '../theme/app_spacing.dart';
import '../theme/app_text.dart';
import 'app_icon.dart';

/// Where and when a quick report was made.
///
/// Always show the place, time and GPS accuracy recorded at the moment of the
/// report, never the rider's current position, even after GPS recovers.
class ReportLocation extends StatelessWidget {
  const ReportLocation({
    super.key,
    required this.street,
    required this.when,
    required this.accuracy,
    this.map,
  });

  /// For example "Tô Hiến Thành".
  final String street;

  /// For example "Hôm nay · 09:54".
  final String when;

  /// For example "GPS yếu lúc báo. Vị trí có thể lệch 48 m."
  final String accuracy;

  /// The map centered on the recorded position. Until the map SDK is in, a
  /// plain tile is drawn.
  final Widget? map;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(AppSpace.s16),
      decoration: BoxDecoration(color: AppColors.bgSurface, borderRadius: BorderRadius.circular(AppRadius.lg)),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                width: 40,
                height: 40,
                alignment: Alignment.center,
                decoration: const BoxDecoration(color: AppColors.brandPrimarySoft, shape: BoxShape.circle),
                child: const AppIcon(AppIcons.locate, size: 22, color: AppColors.brandPrimary),
              ),
              const SizedBox(width: AppSpace.s12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(street, style: AppText.titleM.copyWith(color: AppColors.textPrimary)),
                    const SizedBox(height: AppSpace.s4),
                    Text(when, style: AppText.bodySmall.copyWith(color: AppColors.textSecondary)),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: AppSpace.s12),
          ClipRRect(
            borderRadius: BorderRadius.circular(AppRadius.md),
            child: SizedBox(
              height: 148,
              width: double.infinity,
              child: Stack(
                fit: StackFit.expand,
                children: [
                  map ?? const ColoredBox(color: AppColors.mapLand),
                  const Center(child: UserLocationDot()),
                ],
              ),
            ),
          ),
          const SizedBox(height: AppSpace.s12),
          Text(accuracy, style: AppText.bodySmall.copyWith(color: AppColors.textSecondary)),
        ],
      ),
    );
  }
}

/// The blue position dot with its halo, 56 px.
class UserLocationDot extends StatelessWidget {
  const UserLocationDot({super.key});

  @override
  Widget build(BuildContext context) {
    return Container(
      width: 56,
      height: 56,
      alignment: Alignment.center,
      decoration: BoxDecoration(color: AppColors.brandRoute.withValues(alpha: 0.18), shape: BoxShape.circle),
      child: Container(
        width: 30,
        height: 30,
        decoration: BoxDecoration(
          color: AppColors.brandRoute,
          shape: BoxShape.circle,
          border: Border.all(color: AppColors.bgSurface, width: 4),
          boxShadow: const [BoxShadow(color: Color(0x40000000), offset: Offset(0, 2), blurRadius: 6)],
        ),
      ),
    );
  }
}
