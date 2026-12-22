import 'package:material_ui/material_ui.dart';

import '../theme/app_colors.dart';
import '../theme/app_spacing.dart';
import '../theme/app_text.dart';
import 'app_icon.dart';

/// A labelled 52 px text field.
///
/// Pass [error] to show the Error state: a red border, an alert icon and the
/// error text in place of [helper]. Say how to fix the problem, not only what
/// went wrong. Set [enabled] to false while the form is being sent.
class AppTextField extends StatelessWidget {
  const AppTextField({
    super.key,
    required this.label,
    this.controller,
    this.helper,
    this.error,
    this.enabled = true,
    this.hint,
    this.keyboardType,
    this.onChanged,
    this.onSubmitted,
    this.autofocus = false,
  });

  final String label;
  final TextEditingController? controller;
  final String? helper;
  final String? error;
  final bool enabled;
  final String? hint;
  final TextInputType? keyboardType;
  final ValueChanged<String>? onChanged;
  final ValueChanged<String>? onSubmitted;
  final bool autofocus;

  static OutlineInputBorder _border(Color color, double width) => OutlineInputBorder(
        borderRadius: BorderRadius.circular(AppRadius.md),
        borderSide: BorderSide(color: color, width: width),
      );

  @override
  Widget build(BuildContext context) {
    final hasError = error != null && enabled;
    final note = hasError ? error : helper;
    final noteColor = !enabled
        ? AppColors.textDisabled
        : hasError
            ? AppColors.statusActive
            : AppColors.textSecondary;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(label, style: AppText.label.copyWith(color: enabled ? AppColors.textPrimary : AppColors.textDisabled)),
        const SizedBox(height: 6),
        SizedBox(
          height: 52,
          child: TextField(
            controller: controller,
            enabled: enabled,
            autofocus: autofocus,
            keyboardType: keyboardType,
            onChanged: onChanged,
            onSubmitted: onSubmitted,
            style: AppText.body.copyWith(color: enabled ? AppColors.textPrimary : AppColors.textDisabled),
            cursorColor: AppColors.brandPrimary,
            decoration: InputDecoration(
              hintText: hint,
              hintStyle: AppText.body.copyWith(color: AppColors.textMuted),
              filled: true,
              fillColor: enabled ? AppColors.bgSurface : AppColors.bgDisabled,
              contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 15),
              suffixIcon: hasError
                  ? const Padding(
                      padding: EdgeInsets.only(right: 16),
                      child: AppIcon(AppIcons.alert, size: 20, color: AppColors.statusActive),
                    )
                  : null,
              suffixIconConstraints: const BoxConstraints(minWidth: 20, minHeight: 20),
              border: _border(AppColors.textMuted, 1),
              enabledBorder: hasError ? _border(AppColors.statusActive, 2) : _border(AppColors.textMuted, 1),
              disabledBorder: _border(AppColors.textMuted, 1),
              focusedBorder: hasError ? _border(AppColors.statusActive, 2) : _border(AppColors.brandPrimary, 2),
            ),
          ),
        ),
        if (note != null) ...[
          const SizedBox(height: 6),
          Text(note, style: AppText.caption.copyWith(color: noteColor)),
        ],
      ],
    );
  }
}
