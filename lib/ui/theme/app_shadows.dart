import 'package:material_ui/material_ui.dart';

/// Drop shadows used by the Figma components. All are tinted with the
/// scrim color (#0A1221) at different strengths.
abstract final class AppShadows {
  static const _ink = 0x0A1221;

  /// Chips and banners resting on the map.
  static const low = [BoxShadow(color: Color(0x1A000000 | _ink), offset: Offset(0, 1), blurRadius: 4)];

  /// Banners.
  static const banner = [BoxShadow(color: Color(0x1A000000 | _ink), offset: Offset(0, 1), blurRadius: 2)];

  /// Round buttons floating over the map.
  static const floating = [BoxShadow(color: Color(0x2E000000 | _ink), offset: Offset(0, 2), blurRadius: 4)];

  /// Toasts.
  static const toast = [BoxShadow(color: Color(0x40000000 | _ink), offset: Offset(0, 4), blurRadius: 6)];
}
