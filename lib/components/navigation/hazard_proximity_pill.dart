import 'package:material_ui/material_ui.dart';
import '../../state/navigation_controller.dart';
import '../../theme/streeteye_tokens.dart';

/// Floating distance-staged hazard alert pill below the top navigation banner.
/// Matches Figma v0.3 (`navigation.png`: "Ổ gà phía trước · 80 m").
class HazardProximityPill extends StatelessWidget {
  const HazardProximityPill({super.key, required this.notice});

  final ApproachingHazardNotice notice;

  @override
  Widget build(BuildContext context) {
    final bgColor = notice.hazard.category.color;
    return Semantics(
      liveRegion: true,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
        decoration: BoxDecoration(
          color: bgColor,
          borderRadius: StreetEyeRadii.pillRadius,
          boxShadow: StreetEyeShadows.floatingCard,
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              notice.hazard.category.icon,
              color: StreetEyeColors.surfaceWhite,
              size: 20,
            ),
            const SizedBox(width: StreetEyeSpacing.sm),
            Flexible(
              child: Text(
                notice.bannerText,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: StreetEyeTypography.labelBold.copyWith(
                  color: StreetEyeColors.surfaceWhite,
                  fontSize: 14.5,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
