import 'dart:math' as math;
import 'package:material_ui/material_ui.dart';
import '../../models/p1_hazard_models.dart';
import '../../theme/streeteye_tokens.dart';

/// Renders a single hazard pin or cluster pin with >= 48dp touch target.
///
/// Faithfully implements Figma v0.3:
/// - Verified/active hazard: solid colored circle + crisp white border + white icon.
/// - Pending/unverified hazard (`chờ xác thực`): white circle + dashed colored border + colored icon.
/// - Cluster (U02 usability fix): count badge that expands/zooms on tap.
class HazardMapPin extends StatelessWidget {
  const HazardMapPin({
    super.key,
    required this.cluster,
    required this.onTap,
  });

  final HazardCluster cluster;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final semanticLabel = cluster.isCluster
        ? '${cluster.hazards.length} điểm nguy hiểm gần nhau'
        : '${cluster.primaryHazard.category.labelVi}, ${cluster.primaryHazard.verificationStatusLabelVi}';

    return Semantics(
      button: true,
      label: semanticLabel,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        child: SizedBox(
          width: StreetEyeSpacing.minTouchTarget,
          height: StreetEyeSpacing.minTouchTarget,
          child: Center(
            child: cluster.isCluster
                ? _ClusterBadge(count: cluster.hazards.length)
                : _SingleHazardBadge(hazard: cluster.primaryHazard),
          ),
        ),
      ),
    );
  }
}

class _SingleHazardBadge extends StatelessWidget {
  const _SingleHazardBadge({required this.hazard});

  final EnrichedHazard hazard;

  @override
  Widget build(BuildContext context) {
    final color = hazard.category.color;

    if (hazard.isUnverified) {
      return CustomPaint(
        painter: _DashedCirclePainter(color: color, strokeWidth: 2.5),
        child: Container(
          width: 36,
          height: 36,
          decoration: const BoxDecoration(
            color: StreetEyeColors.surfaceWhite,
            shape: BoxShape.circle,
            boxShadow: StreetEyeShadows.mapPin,
          ),
          child: Icon(hazard.category.icon, color: color, size: 19),
        ),
      );
    }

    return Container(
      width: 36,
      height: 36,
      decoration: BoxDecoration(
        color: color,
        shape: BoxShape.circle,
        border: Border.all(color: StreetEyeColors.surfaceWhite, width: 2.5),
        boxShadow: StreetEyeShadows.mapPin,
      ),
      child: Icon(
        hazard.category.icon,
        color: StreetEyeColors.surfaceWhite,
        size: 19,
      ),
    );
  }
}

class _ClusterBadge extends StatelessWidget {
  const _ClusterBadge({required this.count});

  final int count;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: 40,
      height: 40,
      decoration: BoxDecoration(
        color: StreetEyeColors.navDarkSurface,
        shape: BoxShape.circle,
        border: Border.all(color: StreetEyeColors.surfaceWhite, width: 2.5),
        boxShadow: StreetEyeShadows.mapPin,
      ),
      alignment: Alignment.center,
      child: Text(
        '$count',
        style: StreetEyeTypography.labelBold.copyWith(
          color: StreetEyeColors.surfaceWhite,
          fontSize: 14,
        ),
      ),
    );
  }
}

class _DashedCirclePainter extends CustomPainter {
  const _DashedCirclePainter({
    required this.color,
    required this.strokeWidth,
  });

  final Color color;
  final double strokeWidth;

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = strokeWidth
      ..strokeCap = StrokeCap.round;

    final radius = (math.min(size.width, size.height) / 2) - strokeWidth / 2;
    final rect = Rect.fromCircle(
      center: Offset(size.width / 2, size.height / 2),
      radius: radius,
    );
    const dashCount = 12;
    const sweepPerDash = (2 * math.pi) / dashCount;
    for (var i = 0; i < dashCount; i++) {
      canvas.drawArc(
        rect,
        i * sweepPerDash,
        sweepPerDash * 0.55,
        false,
        paint,
      );
    }
  }

  @override
  bool shouldRepaint(covariant _DashedCirclePainter oldDelegate) =>
      oldDelegate.color != color || oldDelegate.strokeWidth != strokeWidth;
}
