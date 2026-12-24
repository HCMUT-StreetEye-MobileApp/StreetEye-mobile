import 'package:material_ui/material_ui.dart';

import '../theme/app_colors.dart';
import '../theme/app_shadows.dart';
import '../theme/app_text.dart';

/// A filter pill: 36 px tall, centered in a 48 px touch area.
/// Selected chips are dark with white text.
class AppChip extends StatelessWidget {
  const AppChip({super.key, required this.label, required this.selected, this.onTap});

  final String label;
  final bool selected;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      selected: selected,
      child: GestureDetector(
        onTap: onTap,
        behavior: HitTestBehavior.opaque,
        child: SizedBox(
          height: 48,
          child: Center(
            widthFactor: 1,
            child: Container(
              height: 36,
              padding: const EdgeInsets.symmetric(horizontal: 14),
              decoration: BoxDecoration(
                color: selected ? AppColors.textPrimary : AppColors.bgSurface,
                borderRadius: BorderRadius.circular(18),
                border: selected ? null : Border.all(color: AppColors.borderDefault),
                boxShadow: AppShadows.low,
              ),
              child: Center(
                widthFactor: 1,
                child: Text(
                  label,
                  style: AppText.label.copyWith(color: selected ? AppColors.textOnColor : AppColors.textPrimary),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
