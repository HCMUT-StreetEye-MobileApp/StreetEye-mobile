import 'dart:ui' show Color;

/// The "StreetEye Color" variables from the Figma design system.
///
/// Names follow the Figma variable path, so `brand/primary` is
/// [brandPrimary] and `status/active-soft` is [statusActiveSoft].
abstract final class AppColors {
  // brand/*
  static const brandPrimary = Color(0xFF1D4ED8);
  static const brandPrimaryPressed = Color(0xFF1E40AF);
  static const brandPrimarySoft = Color(0xFFDBEAFE);
  static const brandRoute = Color(0xFF2563EB);

  // hazard/*: one color per hazard type, always shown with its icon.
  static const hazardPothole = Color(0xFFC2410C);
  static const hazardFlood = Color(0xFF0284C7);
  static const hazardConstruction = Color(0xFFA16207);
  static const hazardUnknown = Color(0xFF6B7280);

  // status/*
  static const statusActive = Color(0xFFB91C1C);
  static const statusActivePressed = Color(0xFF991B1B);
  static const statusActiveSoft = Color(0xFFFEE2E2);
  static const statusPending = Color(0xFFB45309);
  static const statusPendingSoft = Color(0xFFFEF3C7);
  static const statusResolved = Color(0xFF15803D);
  static const statusResolvedPressed = Color(0xFF166534);
  static const statusResolvedSoft = Color(0xFFDCFCE7);

  // text/*
  static const textPrimary = Color(0xFF111827);
  static const textSecondary = Color(0xFF4B5563);
  static const textMuted = Color(0xFF6B7280);
  static const textDisabled = Color(0xFF9CA3AF);
  static const textOnColor = Color(0xFFFFFFFF);

  // bg/* and border/*
  static const bgSurface = Color(0xFFFFFFFF);
  static const bgCanvas = Color(0xFFF3F4F6);
  static const bgScrim = Color(0xFF0B1220);
  static const bgPressed = Color(0xFFE5E7EB);
  static const bgDisabled = Color(0xFFE5E7EB);
  static const borderDefault = Color(0xFFE5E7EB);

  // map/*
  static const mapLand = Color(0xFFEEF0F3);
  static const mapRoad = Color(0xFFFFFFFF);
  static const mapPark = Color(0xFFD7EFD9);
  static const mapWater = Color(0xFFC9E4F6);
}
