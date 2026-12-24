/// The "StreetEye Spacing & Size" variables from the Figma design system.
/// Everything sits on a 4 px grid.
abstract final class AppSpace {
  static const s4 = 4.0;
  static const s8 = 8.0;
  static const s12 = 12.0;
  static const s16 = 16.0;
  static const s20 = 20.0;
  static const s24 = 24.0;
  static const s32 = 32.0;

  /// Left and right margin of every screen.
  static const screenMargin = s16;
}

abstract final class AppRadius {
  static const sm = 8.0;
  static const md = 12.0;
  static const lg = 16.0;
  static const xl = 24.0;
  static const pill = 999.0;
}

abstract final class AppSize {
  /// Smallest touch target, so buttons work with gloves on.
  static const touchTarget = 48.0;

  /// Height of a primary button.
  static const button = 56.0;

  /// The Report button shown while riding.
  static const reportFab = 76.0;

  static const icon = 24.0;
}
