import 'package:material_ui/material_ui.dart';

import 'app_colors.dart';
import 'app_text.dart';

/// The app-wide theme built from the Figma design system tokens.
ThemeData buildAppTheme() {
  const colors = ColorScheme.light(
    primary: AppColors.brandPrimary,
    onPrimary: AppColors.textOnColor,
    primaryContainer: AppColors.brandPrimarySoft,
    onPrimaryContainer: AppColors.brandPrimaryPressed,
    secondary: AppColors.brandRoute,
    onSecondary: AppColors.textOnColor,
    error: AppColors.statusActive,
    onError: AppColors.textOnColor,
    errorContainer: AppColors.statusActiveSoft,
    onErrorContainer: AppColors.statusActive,
    surface: AppColors.bgSurface,
    onSurface: AppColors.textPrimary,
    onSurfaceVariant: AppColors.textSecondary,
    surfaceContainerHighest: AppColors.bgCanvas,
    outline: AppColors.borderDefault,
    outlineVariant: AppColors.borderDefault,
    scrim: AppColors.bgScrim,
  );

  TextStyle ink(TextStyle style) => style.copyWith(color: AppColors.textPrimary);

  return ThemeData(
    useMaterial3: true,
    colorScheme: colors,
    fontFamily: AppText.fontFamily,
    scaffoldBackgroundColor: AppColors.bgSurface,
    dividerColor: AppColors.borderDefault,
    textTheme: TextTheme(
      displaySmall: ink(AppText.display),
      headlineSmall: ink(AppText.titleL),
      titleLarge: ink(AppText.titleL),
      titleMedium: ink(AppText.titleM),
      bodyLarge: ink(AppText.body),
      // Default text in a Scaffold: 16 px, as text read while riding must be.
      bodyMedium: ink(AppText.body),
      bodySmall: ink(AppText.bodySmall),
      labelLarge: ink(AppText.bodyStrong),
      labelMedium: ink(AppText.label),
      labelSmall: ink(AppText.caption),
    ),
    iconTheme: const IconThemeData(color: AppColors.textPrimary, size: 24),
  );
}
