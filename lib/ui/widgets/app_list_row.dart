import 'package:material_ui/material_ui.dart';

import '../theme/app_colors.dart';
import '../theme/app_text.dart';
import 'app_icon.dart';
import 'app_toggle.dart';

/// A settings row: icon tile, title, optional subtitle, and one of three
/// trailing parts (use the matching constructor).
class AppListRow extends StatelessWidget {
  /// Opens another screen: shows a chevron.
  const AppListRow.chevron({super.key, required this.icon, required this.title, this.subtitle, this.onTap})
      : value = null,
        toggled = null,
        onToggle = null;

  /// Switches a setting on or off.
  const AppListRow.toggle({
    super.key,
    required this.icon,
    required this.title,
    this.subtitle,
    required bool this.toggled,
    required this.onToggle,
  })  : value = null,
        onTap = null;

  /// Shows the current value, such as "80 m", and opens a picker on tap.
  const AppListRow.value({
    super.key,
    required this.icon,
    required this.title,
    this.subtitle,
    required String this.value,
    this.onTap,
  })  : toggled = null,
        onToggle = null;

  final AppIcons icon;
  final String title;
  final String? subtitle;
  final VoidCallback? onTap;
  final String? value;
  final bool? toggled;
  final ValueChanged<bool>? onToggle;

  @override
  Widget build(BuildContext context) {
    final Widget trailing;
    if (toggled != null) {
      trailing = AppToggle(value: toggled!, onChanged: onToggle);
    } else if (value != null) {
      trailing = Text(value!, style: AppText.bodyStrong.copyWith(color: AppColors.brandPrimary));
    } else {
      trailing = const AppIcon(AppIcons.chevronRight, size: 20, color: AppColors.textSecondary);
    }

    return GestureDetector(
      onTap: toggled != null ? () => onToggle?.call(!toggled!) : onTap,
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
              decoration: BoxDecoration(color: AppColors.bgCanvas, borderRadius: BorderRadius.circular(10)),
              child: AppIcon(icon, size: 20, color: AppColors.textPrimary),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(title, style: AppText.bodyStrong.copyWith(color: AppColors.textPrimary)),
                  if (subtitle != null) ...[
                    const SizedBox(height: 2),
                    Text(subtitle!, style: AppText.caption.copyWith(color: AppColors.textSecondary)),
                  ],
                ],
              ),
            ),
            const SizedBox(width: 12),
            trailing,
          ],
        ),
      ),
    );
  }
}
