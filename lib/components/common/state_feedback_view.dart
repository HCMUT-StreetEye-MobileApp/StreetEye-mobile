import 'package:material_ui/material_ui.dart';
import '../../theme/streeteye_tokens.dart';

/// Unified feedback states (`loading`, `empty`, `error`, `offline`) for P1 views.
class StateFeedbackView extends StatelessWidget {
  const StateFeedbackView({
    super.key,
    required this.icon,
    required this.title,
    required this.message,
    this.iconColor = StreetEyeColors.primaryBlue,
    this.iconBgColor = StreetEyeColors.primaryBlueSoft,
    this.primaryActionLabel,
    this.onPrimaryAction,
    this.secondaryActionLabel,
    this.onSecondaryAction,
    this.isLoading = false,
  });

  final IconData icon;
  final String title;
  final String message;
  final Color iconColor;
  final Color iconBgColor;
  final String? primaryActionLabel;
  final VoidCallback? onPrimaryAction;
  final String? secondaryActionLabel;
  final VoidCallback? onSecondaryAction;
  final bool isLoading;

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(StreetEyeSpacing.xxl),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 56,
              height: 56,
              decoration: BoxDecoration(
                color: iconBgColor,
                borderRadius: StreetEyeRadii.card,
              ),
              child: isLoading
                  ? const Center(
                      child: SizedBox(
                        width: 24,
                        height: 24,
                        child: CircularProgressIndicator(strokeWidth: 2.5),
                      ),
                    )
                  : Icon(icon, color: iconColor, size: 28),
            ),
            const SizedBox(height: StreetEyeSpacing.md),
            Text(
              title,
              style: StreetEyeTypography.titleMedium,
              textAlign: TextAlign.center,
            ),
            const SizedBox(height: StreetEyeSpacing.xs),
            Text(
              message,
              style: StreetEyeTypography.bodyMedium,
              textAlign: TextAlign.center,
            ),
            if (primaryActionLabel != null && onPrimaryAction != null) ...[
              const SizedBox(height: StreetEyeSpacing.lg),
              SizedBox(
                width: double.infinity,
                child: ElevatedButton(
                  onPressed: onPrimaryAction,
                  child: Text(primaryActionLabel!),
                ),
              ),
            ],
            if (secondaryActionLabel != null && onSecondaryAction != null) ...[
              const SizedBox(height: StreetEyeSpacing.sm),
              SizedBox(
                width: double.infinity,
                child: OutlinedButton(
                  onPressed: onSecondaryAction,
                  child: Text(secondaryActionLabel!),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}
