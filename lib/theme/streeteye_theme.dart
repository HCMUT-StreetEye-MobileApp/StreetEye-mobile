import 'package:material_ui/material_ui.dart';
import 'streeteye_tokens.dart';

/// Builds the Material 3 Android theme adhering to StreetEye Figma v0.3 tokens.
abstract final class StreetEyeTheme {
  static ThemeData light() {
    const colorScheme = ColorScheme(
      brightness: Brightness.light,
      primary: StreetEyeColors.primaryBlue,
      onPrimary: StreetEyeColors.surfaceWhite,
      primaryContainer: StreetEyeColors.primaryBlueSoft,
      onPrimaryContainer: StreetEyeColors.primaryBlue,
      secondary: StreetEyeColors.accentOrange,
      onSecondary: StreetEyeColors.surfaceWhite,
      secondaryContainer: StreetEyeColors.hazardPotholeSoft,
      onSecondaryContainer: StreetEyeColors.hazardPothole,
      error: StreetEyeColors.quickFlagRed,
      onError: StreetEyeColors.surfaceWhite,
      errorContainer: StreetEyeColors.quickFlagRedSoft,
      onErrorContainer: StreetEyeColors.quickFlagRedPressed,
      surface: StreetEyeColors.surfaceWhite,
      onSurface: StreetEyeColors.inkPrimary,
      surfaceContainerHighest: StreetEyeColors.surfaceSubtle,
      onSurfaceVariant: StreetEyeColors.inkSecondary,
      outline: StreetEyeColors.borderLight,
      outlineVariant: StreetEyeColors.borderSubtle,
    );

    return ThemeData(
      useMaterial3: true,
      colorScheme: colorScheme,
      fontFamily: StreetEyeTypography.fontFamily,
      scaffoldBackgroundColor: StreetEyeColors.surfaceWhite,
      dividerColor: StreetEyeColors.borderLight,
      materialTapTargetSize: MaterialTapTargetSize.padded,
      appBarTheme: const AppBarTheme(
        backgroundColor: StreetEyeColors.surfaceWhite,
        foregroundColor: StreetEyeColors.inkPrimary,
        elevation: 0,
        scrolledUnderElevation: 1,
        centerTitle: false,
        titleTextStyle: StreetEyeTypography.titleLarge,
      ),
      elevatedButtonTheme: ElevatedButtonThemeData(
        style: ElevatedButton.styleFrom(
          backgroundColor: StreetEyeColors.primaryBlue,
          foregroundColor: StreetEyeColors.surfaceWhite,
          minimumSize: const Size(
            StreetEyeSpacing.minTouchTarget,
            StreetEyeSpacing.primaryCtaHeight,
          ),
          shape: const RoundedRectangleBorder(
            borderRadius: StreetEyeRadii.control,
          ),
          elevation: 0,
          textStyle: StreetEyeTypography.titleMedium.copyWith(
            color: StreetEyeColors.surfaceWhite,
          ),
        ),
      ),
      outlinedButtonTheme: OutlinedButtonThemeData(
        style: OutlinedButton.styleFrom(
          foregroundColor: StreetEyeColors.inkPrimary,
          minimumSize: const Size(
            StreetEyeSpacing.minTouchTarget,
            StreetEyeSpacing.minTouchTarget,
          ),
          side: const BorderSide(color: StreetEyeColors.borderLight),
          shape: const RoundedRectangleBorder(
            borderRadius: StreetEyeRadii.control,
          ),
          textStyle: StreetEyeTypography.labelBold,
        ),
      ),
      textButtonTheme: TextButtonThemeData(
        style: TextButton.styleFrom(
          foregroundColor: StreetEyeColors.primaryBlue,
          minimumSize: const Size(
            StreetEyeSpacing.minTouchTarget,
            StreetEyeSpacing.minTouchTarget,
          ),
          textStyle: StreetEyeTypography.labelBold,
        ),
      ),
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: StreetEyeColors.surfaceSubtle,
        contentPadding: const EdgeInsets.symmetric(
          horizontal: StreetEyeSpacing.lg,
          vertical: 14,
        ),
        border: OutlineInputBorder(
          borderRadius: StreetEyeRadii.control,
          borderSide: const BorderSide(color: StreetEyeColors.borderLight),
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: StreetEyeRadii.control,
          borderSide: const BorderSide(color: StreetEyeColors.borderLight),
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: StreetEyeRadii.control,
          borderSide: const BorderSide(
            color: StreetEyeColors.primaryBlue,
            width: 2,
          ),
        ),
        hintStyle: StreetEyeTypography.bodyLarge.copyWith(
          color: StreetEyeColors.inkTertiary,
        ),
      ),
      switchTheme: SwitchThemeData(
        thumbColor: WidgetStateProperty.resolveWith((states) {
          return StreetEyeColors.surfaceWhite;
        }),
        trackColor: WidgetStateProperty.resolveWith((states) {
          if (states.contains(WidgetState.selected)) {
            return StreetEyeColors.primaryBlue;
          }
          return StreetEyeColors.borderLight;
        }),
      ),
      navigationBarTheme: NavigationBarThemeData(
        height: 72,
        backgroundColor: StreetEyeColors.surfaceWhite,
        indicatorColor: StreetEyeColors.primaryBlueSoft,
        labelBehavior: NavigationDestinationLabelBehavior.alwaysShow,
        labelTextStyle: WidgetStateProperty.resolveWith((states) {
          final selected = states.contains(WidgetState.selected);
          return StreetEyeTypography.caption.copyWith(
            fontWeight: selected ? FontWeight.w700 : FontWeight.w400,
            color: selected
                ? StreetEyeColors.primaryBlue
                : StreetEyeColors.inkSecondary,
          );
        }),
        iconTheme: WidgetStateProperty.resolveWith((states) {
          final selected = states.contains(WidgetState.selected);
          return IconThemeData(
            size: 24,
            color: selected
                ? StreetEyeColors.primaryBlue
                : StreetEyeColors.inkSecondary,
          );
        }),
      ),
    );
  }
}
