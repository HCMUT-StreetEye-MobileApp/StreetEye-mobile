import 'package:material_ui/material_ui.dart';

/// Design tokens extracted from StreetEye Assignment 2 (Figma v0.3 & landing design system).
///
/// Centralized here so P1 screens and components never scatter hardcoded visual constants.
abstract final class StreetEyeColors {
  // Brand & Primary actions
  static const Color primaryBlue = Color(0xFF1D4ED8);
  static const Color primaryBluePressed = Color(0xFF163DB2);
  static const Color primaryBlueSoft = Color(0xFFE8EFFF);
  static const Color routePolyline = Color(0xFF2563EB);
  static const Color routeAlternativePolyline = Color(0xFF94A3B8);
  static const Color accentOrange = Color(0xFFEA590C);

  // Surfaces & Neutrals
  static const Color surfaceWhite = Color(0xFFFFFFFF);
  static const Color surfaceSubtle = Color(0xFFF3F6FB);
  static const Color surfaceMuted = Color(0xFFF1F5F9);
  static const Color navDarkSurface = Color(0xFF0D1526);
  static const Color navDarkCard = Color(0xFF152036);
  static const Color navDarkOverlay = Color(0xD90F172A);
  static const Color borderLight = Color(0xFFD6DFEA);
  static const Color borderSubtle = Color(0xFFE2E8F0);

  // Typography ink
  static const Color inkPrimary = Color(0xFF111827);
  static const Color inkSecondary = Color(0xFF46546A);
  static const Color inkTertiary = Color(0xFF64748B);
  static const Color inkOnDark = Color(0xFFFFFFFF);
  static const Color inkOnDarkMuted = Color(0xFFCBD5E1);

  // Semantic status
  static const Color etaGreen = Color(0xFF15803D);
  static const Color etaGreenSoft = Color(0xFFDCFCE7);
  static const Color quickFlagRed = Color(0xFFC81E1E);
  static const Color quickFlagRedPressed = Color(0xFF991B1B);
  static const Color quickFlagRedSoft = Color(0xFFFEE2E2);
  static const Color warningBg = Color(0xFFFEF3C7);
  static const Color warningBorder = Color(0xFFF59E0B);
  static const Color warningInk = Color(0xFF92400E);
  static const Color offlineBg = Color(0xFFFFF7ED);
  static const Color offlineInk = Color(0xFF9A3412);

  // Hazard category palette (always paired with distinct icons for accessibility)
  static const Color hazardPothole = Color(0xFFC2410C);
  static const Color hazardPotholeSoft = Color(0xFFFFEDD5);
  static const Color hazardFlood = Color(0xFF0284C7);
  static const Color hazardFloodSoft = Color(0xFFE0F2FE);
  static const Color hazardRoadwork = Color(0xFFA16207);
  static const Color hazardRoadworkSoft = Color(0xFFFEF3C7);
  static const Color hazardUnknown = Color(0xFF64748B);
  static const Color hazardUnknownSoft = Color(0xFFF1F5F9);
}

abstract final class StreetEyeSpacing {
  static const double xs = 4;
  static const double sm = 8;
  static const double md = 12;
  static const double lg = 16;
  static const double xl = 20;
  static const double xxl = 24;

  /// Android Material 3 minimum touch target (48dp x 48dp).
  static const double minTouchTarget = 48;

  /// Primary motorbike-friendly CTA height in the thumb zone.
  static const double primaryCtaHeight = 54;

  /// Large 1-tap Quick Flag FAB for gloved/one-handed use during rides.
  static const double quickFlagFabSize = 68;
}

abstract final class StreetEyeRadii {
  static const double sm = 8;
  static const double md = 12;
  static const double lg = 16;
  static const double xl = 20;
  static const double sheet = 24;
  static const double pill = 999;

  static const BorderRadius card = BorderRadius.all(Radius.circular(lg));
  static const BorderRadius control = BorderRadius.all(Radius.circular(md));
  static const BorderRadius bottomSheet = BorderRadius.vertical(
    top: Radius.circular(sheet),
  );
  static const BorderRadius topBanner = BorderRadius.vertical(
    bottom: Radius.circular(xl),
  );
  static const BorderRadius pillRadius = BorderRadius.all(Radius.circular(pill));
}

abstract final class StreetEyeShadows {
  static const List<BoxShadow> floatingCard = [
    BoxShadow(
      color: Color(0x1F0F172A),
      blurRadius: 16,
      offset: Offset(0, 6),
    ),
  ];

  static const List<BoxShadow> bottomSheet = [
    BoxShadow(
      color: Color(0x240F172A),
      blurRadius: 24,
      offset: Offset(0, -4),
    ),
  ];

  static const List<BoxShadow> mapPin = [
    BoxShadow(
      color: Color(0x330F172A),
      blurRadius: 8,
      offset: Offset(0, 3),
    ),
  ];
}

abstract final class StreetEyeTypography {
  static const String fontFamily = 'BeVietnamPro';

  static const TextStyle displayDistance = TextStyle(
    fontFamily: fontFamily,
    fontSize: 30,
    fontWeight: FontWeight.w700,
    height: 1.1,
    letterSpacing: -0.6,
  );

  static const TextStyle etaHeadline = TextStyle(
    fontFamily: fontFamily,
    fontSize: 24,
    fontWeight: FontWeight.w700,
    height: 1.2,
    letterSpacing: -0.4,
    color: StreetEyeColors.etaGreen,
  );

  static const TextStyle titleLarge = TextStyle(
    fontFamily: fontFamily,
    fontSize: 19,
    fontWeight: FontWeight.w700,
    height: 1.3,
    letterSpacing: -0.25,
    color: StreetEyeColors.inkPrimary,
  );

  static const TextStyle titleMedium = TextStyle(
    fontFamily: fontFamily,
    fontSize: 16,
    fontWeight: FontWeight.w700,
    height: 1.35,
    letterSpacing: -0.15,
    color: StreetEyeColors.inkPrimary,
  );

  static const TextStyle bodyLarge = TextStyle(
    fontFamily: fontFamily,
    fontSize: 15,
    fontWeight: FontWeight.w400,
    height: 1.45,
    color: StreetEyeColors.inkPrimary,
  );

  static const TextStyle bodyMedium = TextStyle(
    fontFamily: fontFamily,
    fontSize: 13.5,
    fontWeight: FontWeight.w400,
    height: 1.45,
    color: StreetEyeColors.inkSecondary,
  );

  static const TextStyle labelBold = TextStyle(
    fontFamily: fontFamily,
    fontSize: 13.5,
    fontWeight: FontWeight.w700,
    height: 1.3,
  );

  static const TextStyle caption = TextStyle(
    fontFamily: fontFamily,
    fontSize: 12,
    fontWeight: FontWeight.w400,
    height: 1.35,
    color: StreetEyeColors.inkSecondary,
  );
}
