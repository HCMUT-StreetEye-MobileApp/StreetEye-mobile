import 'package:material_ui/material_ui.dart';

import '../theme/app_colors.dart';
import '../theme/app_text.dart';
import 'app_button.dart';
import 'app_icon.dart';
import 'app_top_bar.dart';

/// The panel at the bottom of the navigation screen: time left, distance and
/// arrival time, a voice button and the Exit button.
class TripPanel extends StatelessWidget {
  const TripPanel({
    super.key,
    required this.timeLeft,
    required this.details,
    required this.onExit,
    this.onVoice,
    this.exitLabel = 'Thoát',
  });

  /// For example "12 phút".
  final String timeLeft;

  /// For example "4,2 km · đến 10:05".
  final String details;
  final VoidCallback onExit;
  final VoidCallback? onVoice;
  final String exitLabel;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.fromLTRB(16, 16, 16, 30),
      decoration: const BoxDecoration(
        color: AppColors.bgSurface,
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
        boxShadow: [BoxShadow(color: Color(0x240A1221), offset: Offset(0, -4), blurRadius: 16)],
      ),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(timeLeft, style: AppText.titleL.copyWith(color: AppColors.statusResolved)),
                const SizedBox(height: 2),
                Text(details, style: AppText.bodySmall.copyWith(color: AppColors.textSecondary)),
              ],
            ),
          ),
          const SizedBox(width: 10),
          MapIconButton(icon: AppIcons.volume, semanticLabel: 'Giọng nói', onTap: onVoice),
          const SizedBox(width: 10),
          AppButton(label: exitLabel, variant: AppButtonVariant.secondary, onPressed: onExit),
        ],
      ),
    );
  }
}
