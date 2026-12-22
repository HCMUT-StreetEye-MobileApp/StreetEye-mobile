import 'package:material_ui/material_ui.dart';

import '../theme/app_colors.dart';
import '../theme/app_shadows.dart';
import '../theme/app_text.dart';
import 'app_icon.dart';

/// The 56 px title bar with an optional back button (48×48 touch area).
class AppTopBar extends StatelessWidget implements PreferredSizeWidget {
  const AppTopBar({super.key, required this.title, this.onBack, this.trailing});

  final String title;

  /// Shows the back button. Pass `() => Navigator.pop(context)` for the usual case.
  final VoidCallback? onBack;
  final Widget? trailing;

  @override
  Size get preferredSize => const Size.fromHeight(56);

  @override
  Widget build(BuildContext context) {
    return SafeArea(
      bottom: false,
      child: SizedBox(
        height: 56,
        child: Padding(
          padding: EdgeInsets.only(left: onBack == null ? 16 : 4, right: 16),
          child: Row(
            children: [
              if (onBack != null) ...[
                Semantics(
                  button: true,
                  label: 'Quay lại',
                  child: GestureDetector(
                    onTap: onBack,
                    behavior: HitTestBehavior.opaque,
                    child: const SizedBox.square(
                      dimension: 48,
                      child: Center(child: AppIcon(AppIcons.chevronLeft, size: 26, color: AppColors.textPrimary)),
                    ),
                  ),
                ),
                const SizedBox(width: 4),
              ],
              Expanded(
                child: Text(
                  title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: AppText.titleL.copyWith(color: AppColors.textPrimary),
                ),
              ),
              ?trailing,
            ],
          ),
        ),
      ),
    );
  }
}

/// A round 48 px white button floating over the map, such as Layers or Locate.
class MapIconButton extends StatelessWidget {
  const MapIconButton({super.key, required this.icon, required this.semanticLabel, this.onTap});

  final AppIcons icon;
  final String semanticLabel;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      label: semanticLabel,
      child: GestureDetector(
        onTap: onTap,
        child: Container(
          width: 48,
          height: 48,
          alignment: Alignment.center,
          decoration: const BoxDecoration(
            color: AppColors.bgSurface,
            shape: BoxShape.circle,
            boxShadow: AppShadows.floating,
          ),
          child: AppIcon(icon, size: 22, color: AppColors.textPrimary),
        ),
      ),
    );
  }
}
