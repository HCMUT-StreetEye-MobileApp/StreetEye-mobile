import 'package:material_ui/material_ui.dart';

/// Text styles from the Figma design system, all in Be Vietnam Pro.
///
/// The styles carry no color: text takes the theme's color
/// ([AppColors.textPrimary]) unless a screen sets one. Text read while
/// riding must be at least 16 px, so use [bodyStrong] or larger there.
abstract final class AppText {
  static const fontFamily = 'BeVietnamPro';

  /// Bold 28/36, for distances and the quick-report question.
  static const display = TextStyle(
    fontFamily: fontFamily,
    fontSize: 28,
    height: 36 / 28,
    fontWeight: FontWeight.w700,
    leadingDistribution: TextLeadingDistribution.even,
  );

  /// Bold 22/28, for screen titles.
  static const titleL = TextStyle(
    fontFamily: fontFamily,
    fontSize: 22,
    height: 28 / 22,
    fontWeight: FontWeight.w700,
    leadingDistribution: TextLeadingDistribution.even,
  );

  /// SemiBold 18/24, for sheet and card titles.
  static const titleM = TextStyle(
    fontFamily: fontFamily,
    fontSize: 18,
    height: 24 / 18,
    fontWeight: FontWeight.w600,
    leadingDistribution: TextLeadingDistribution.even,
  );

  /// SemiBold 16/22, for button labels and turn instructions.
  static const bodyStrong = TextStyle(
    fontFamily: fontFamily,
    fontSize: 16,
    height: 22 / 16,
    fontWeight: FontWeight.w600,
    leadingDistribution: TextLeadingDistribution.even,
  );

  /// Regular 16/22, the default body text.
  static const body = TextStyle(
    fontFamily: fontFamily,
    fontSize: 16,
    height: 22 / 16,
    fontWeight: FontWeight.w400,
    leadingDistribution: TextLeadingDistribution.even,
  );

  /// Regular 14/20, for addresses and secondary lines.
  static const bodySmall = TextStyle(
    fontFamily: fontFamily,
    fontSize: 14,
    height: 20 / 14,
    fontWeight: FontWeight.w400,
    leadingDistribution: TextLeadingDistribution.even,
  );

  /// SemiBold 14/18, for field and section labels.
  static const label = TextStyle(
    fontFamily: fontFamily,
    fontSize: 14,
    height: 18 / 14,
    fontWeight: FontWeight.w600,
    leadingDistribution: TextLeadingDistribution.even,
  );

  /// Medium 12/16, the smallest size allowed.
  static const caption = TextStyle(
    fontFamily: fontFamily,
    fontSize: 12,
    height: 16 / 12,
    fontWeight: FontWeight.w500,
    leadingDistribution: TextLeadingDistribution.even,
  );
}
