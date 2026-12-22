import 'package:material_ui/material_ui.dart';

import '../theme/app_colors.dart';
import '../theme/app_shadows.dart';
import '../theme/app_spacing.dart';
import '../theme/app_text.dart';
import 'app_icon.dart';

enum AppBannerType {
  offline(AppIcons.wifiOff, AppColors.statusPendingSoft, AppColors.statusPending),
  warning(AppIcons.alert, AppColors.statusPendingSoft, AppColors.statusPending),
  error(AppIcons.alert, AppColors.statusActiveSoft, AppColors.statusActive),
  info(AppIcons.shieldCheck, AppColors.brandPrimarySoft, AppColors.brandPrimary);

  const AppBannerType(this.icon, this.background, this.accent);
  final AppIcons icon;
  final Color background;

  /// Color of the icon and the action.
  final Color accent;
}

/// A one-line notice that stays on screen while a condition lasts, such as
/// being offline. [action] is an optional text button on the right.
class AppBanner extends StatelessWidget {
  const AppBanner({super.key, required this.type, required this.message, this.action, this.onAction});

  final AppBannerType type;
  final String message;
  final String? action;
  final VoidCallback? onAction;

  @override
  Widget build(BuildContext context) {
    return Container(
      constraints: const BoxConstraints(minHeight: 40),
      padding: const EdgeInsets.only(left: 12, right: 14),
      decoration: BoxDecoration(
        color: type.background,
        borderRadius: BorderRadius.circular(AppRadius.md),
        boxShadow: AppShadows.banner,
      ),
      child: Row(
        children: [
          AppIcon(type.icon, size: 20, color: type.accent),
          const SizedBox(width: 10),
          Expanded(
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 10),
              child: Text(message, style: AppText.bodySmall.copyWith(color: AppColors.textPrimary)),
            ),
          ),
          if (action != null) ...[
            const SizedBox(width: 10),
            // Padded so the whole height of the banner takes the tap.
            GestureDetector(
              onTap: onAction,
              behavior: HitTestBehavior.opaque,
              child: Semantics(
                button: true,
                child: Padding(
                  padding: const EdgeInsets.symmetric(vertical: 11),
                  child: Text(action!, style: AppText.label.copyWith(color: type.accent)),
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }
}
