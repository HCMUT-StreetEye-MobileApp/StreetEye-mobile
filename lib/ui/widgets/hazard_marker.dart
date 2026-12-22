import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../theme/app_colors.dart';
import '../theme/app_text.dart';
import 'app_icon.dart';

/// Hazard types, each with its own color and icon so a rider can tell them
/// apart without relying on color alone.
enum HazardType {
  pothole('Ổ gà', AppColors.hazardPothole, AppIcons.pothole),
  flood('Ngập', AppColors.hazardFlood, AppIcons.flood),
  construction('Công trình', AppColors.hazardConstruction, AppIcons.construction),
  unknown('Chưa rõ loại', AppColors.hazardUnknown, AppIcons.unknown);

  const HazardType(this.label, this.color, this.icon);
  final String label;
  final Color color;
  final AppIcons icon;
}

/// A hazard pin on the map: a 36 px pin inside a clear 48 px touch area.
///
/// A [verified] pin is filled with a white ring; one still waiting for
/// verification is white with a dashed ring. Pins whose centers are closer
/// than 48 px must be merged into a [HazardCluster].
class HazardMarker extends StatelessWidget {
  const HazardMarker({super.key, required this.type, required this.verified, this.onTap});

  final HazardType type;
  final bool verified;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      label: '${type.label}, ${verified ? 'đã xác thực' : 'chờ xác thực'}',
      excludeSemantics: true,
      child: GestureDetector(
        onTap: onTap,
        behavior: HitTestBehavior.opaque,
        child: SizedBox.square(
          dimension: 48,
          child: Center(
            child: Container(
              width: 36,
              height: 36,
              decoration: const BoxDecoration(
                shape: BoxShape.circle,
                boxShadow: [BoxShadow(color: Color(0x400A1221), offset: Offset(0, 3), blurRadius: 8)],
              ),
              child: CustomPaint(
                painter: _PinPainter(color: type.color, verified: verified),
                child: Center(
                  child: AppIcon(type.icon, size: 18, color: verified ? AppColors.textOnColor : type.color),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _PinPainter extends CustomPainter {
  _PinPainter({required this.color, required this.verified});

  final Color color;
  final bool verified;

  static const _ring = 2.5;

  @override
  void paint(Canvas canvas, Size size) {
    final center = size.center(Offset.zero);
    final radius = size.width / 2;
    final ringRadius = radius - _ring / 2;

    canvas.drawCircle(center, radius, Paint()..color = verified ? color : AppColors.bgSurface);

    final ring = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = _ring
      ..color = verified ? AppColors.mapRoad : color;
    if (verified) {
      canvas.drawCircle(center, ringRadius, ring);
      return;
    }

    // Dashed ring: 12 dashes with equal gaps.
    const dashes = 12;
    const sweep = 2 * math.pi / dashes;
    final rect = Rect.fromCircle(center: center, radius: ringRadius);
    for (var i = 0; i < dashes; i++) {
      canvas.drawArc(rect, i * sweep, sweep / 2, false, ring);
    }
  }

  @override
  bool shouldRepaint(_PinPainter old) => old.color != color || old.verified != verified;
}

/// Several hazards drawn as one 40 px bubble with their count, used when the
/// map is zoomed out. Tapping it should zoom in, or list the hazards when they
/// still overlap at full zoom.
class HazardCluster extends StatelessWidget {
  const HazardCluster({super.key, required this.count, this.onTap});

  final int count;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      label: '$count điểm nguy hiểm',
      excludeSemantics: true,
      child: GestureDetector(
        onTap: onTap,
        behavior: HitTestBehavior.opaque,
        child: SizedBox.square(
          dimension: 48,
          child: Center(
            child: Container(
              width: 40,
              height: 40,
              alignment: Alignment.center,
              decoration: BoxDecoration(
                color: AppColors.textPrimary,
                shape: BoxShape.circle,
                border: Border.all(color: AppColors.bgSurface, width: 3),
                boxShadow: const [BoxShadow(color: Color(0x400A1221), offset: Offset(0, 3), blurRadius: 8)],
              ),
              child: Text('$count', style: AppText.bodyStrong.copyWith(color: AppColors.textOnColor)),
            ),
          ),
        ),
      ),
    );
  }
}
