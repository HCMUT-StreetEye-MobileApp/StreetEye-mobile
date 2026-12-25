import 'package:material_ui/material_ui.dart';

import '../theme/app_colors.dart';
import '../theme/app_spacing.dart';
import '../theme/app_text.dart';
import 'app_icon.dart';

enum AppButtonVariant { primary, secondary, danger, success }

/// The 56 px button from the Figma design system.
///
/// Its states come from its arguments: Disabled when [onPressed] is null,
/// Loading when [loading] is true (it shows a spinner and ignores taps),
/// and Pressed while a finger is on it. It is as wide as its content: wrap
/// it in a `SizedBox(width: double.infinity)` for a full-width button.
class AppButton extends StatelessWidget {
  const AppButton({
    super.key,
    required this.label,
    required this.onPressed,
    this.variant = AppButtonVariant.primary,
    this.icon,
    this.leading,
    this.loading = false,
    this.height = AppSize.button,
  });

  final String label;
  final VoidCallback? onPressed;
  final AppButtonVariant variant;
  final AppIcons? icon;

  /// Shown instead of [icon], for a mark that keeps its own colors.
  final Widget? leading;
  final bool loading;

  /// 56 by default. Cards use 44 for their inline actions.
  final double height;

  static void _ignore() {}

  @override
  Widget build(BuildContext context) {
    final (fill, fillPressed, ink) = switch (variant) {
      AppButtonVariant.primary => (AppColors.brandPrimary, AppColors.brandPrimaryPressed, AppColors.textOnColor),
      AppButtonVariant.secondary => (AppColors.bgSurface, AppColors.bgPressed, AppColors.textPrimary),
      AppButtonVariant.danger => (AppColors.statusActive, AppColors.statusActivePressed, AppColors.textOnColor),
      AppButtonVariant.success => (AppColors.statusResolved, AppColors.statusResolvedPressed, AppColors.textOnColor),
    };
    final outlined = variant == AppButtonVariant.secondary;

    final style = ButtonStyle(
      backgroundColor: WidgetStateProperty.resolveWith((states) {
        if (states.contains(WidgetState.disabled)) return AppColors.bgDisabled;
        if (states.contains(WidgetState.pressed)) return fillPressed;
        return fill;
      }),
      foregroundColor: WidgetStateProperty.resolveWith(
        (states) => states.contains(WidgetState.disabled) ? AppColors.textDisabled : ink,
      ),
      iconColor: WidgetStateProperty.resolveWith(
        (states) => states.contains(WidgetState.disabled) ? AppColors.textDisabled : ink,
      ),
      side: WidgetStateProperty.resolveWith(
        (states) => outlined && !states.contains(WidgetState.disabled)
            ? const BorderSide(color: AppColors.borderDefault, width: 1.5)
            : BorderSide.none,
      ),
      // The design marks a press by darkening the fill, not with a ripple.
      overlayColor: const WidgetStatePropertyAll(Colors.transparent),
      splashFactory: NoSplash.splashFactory,
      elevation: const WidgetStatePropertyAll(0),
      shape: const WidgetStatePropertyAll(
        RoundedRectangleBorder(borderRadius: BorderRadius.all(Radius.circular(AppRadius.md))),
      ),
      padding: const WidgetStatePropertyAll(EdgeInsets.symmetric(horizontal: AppSpace.s20)),
      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
      minimumSize: WidgetStatePropertyAll(Size(AppSize.touchTarget, height)),
      fixedSize: WidgetStatePropertyAll(Size.fromHeight(height)),
      textStyle: const WidgetStatePropertyAll(AppText.bodyStrong),
      iconSize: const WidgetStatePropertyAll(22),
    );

    final leading = loading ? AppSpinner(size: 24, color: ink) : (this.leading ?? (icon == null ? null : AppIcon(icon!)));

    // While loading the button keeps its colors but takes no taps.
    return IgnorePointer(
      ignoring: loading,
      child: FilledButton(
        onPressed: loading ? _ignore : onPressed,
        style: style,
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (leading != null) ...[leading, const SizedBox(width: AppSpace.s8)],
            Flexible(child: Text(label, maxLines: 1, overflow: TextOverflow.ellipsis)),
          ],
        ),
      ),
    );
  }
}
