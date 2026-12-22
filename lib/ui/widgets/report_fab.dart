import 'package:material_ui/material_ui.dart';

import '../theme/app_colors.dart';
import '../theme/app_spacing.dart';
import '../theme/app_text.dart';
import 'app_icon.dart';

/// The 76 px red "Báo" button at the bottom right of the navigation screen.
/// One tap opens the quick report (D1).
class ReportFab extends StatefulWidget {
  const ReportFab({super.key, required this.onPressed, this.label = 'Báo'});

  final VoidCallback onPressed;
  final String label;

  @override
  State<ReportFab> createState() => _ReportFabState();
}

class _ReportFabState extends State<ReportFab> {
  bool _pressed = false;

  void _setPressed(bool value) => setState(() => _pressed = value);

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      label: 'Báo nhanh',
      excludeSemantics: true,
      child: GestureDetector(
        onTap: widget.onPressed,
        onTapDown: (_) => _setPressed(true),
        onTapUp: (_) => _setPressed(false),
        onTapCancel: () => _setPressed(false),
        child: Container(
          width: AppSize.reportFab,
          height: AppSize.reportFab,
          decoration: BoxDecoration(
            color: _pressed ? AppColors.statusActivePressed : AppColors.statusActive,
            shape: BoxShape.circle,
            border: Border.all(color: AppColors.bgSurface, width: 3),
            boxShadow: const [BoxShadow(color: Color(0x4D0A1221), offset: Offset(0, 4), blurRadius: 12)],
          ),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              const AppIcon(AppIcons.alert, size: 28, color: AppColors.textOnColor),
              const SizedBox(height: 2),
              Text(widget.label, style: AppText.bodyStrong.copyWith(color: AppColors.textOnColor)),
            ],
          ),
        ),
      ),
    );
  }
}
