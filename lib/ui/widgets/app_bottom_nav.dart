import 'package:material_ui/material_ui.dart';

import '../theme/app_colors.dart';
import '../theme/app_text.dart';
import 'app_icon.dart';

/// The four main tabs, in the order the bottom bar shows them.
enum AppTab {
  map('Bản đồ', AppIcons.map),
  trips('Chuyến đi', AppIcons.route),
  contributions('Đóng góp', AppIcons.flag),
  me('Tôi', AppIcons.user);

  const AppTab(this.label, this.icon);
  final String label;
  final AppIcons icon;
}

/// The bottom tab bar. The selected tab gets a soft blue pill behind its icon.
class AppBottomNav extends StatelessWidget {
  const AppBottomNav({super.key, required this.current, required this.onSelect});

  final AppTab current;
  final ValueChanged<AppTab> onSelect;

  @override
  Widget build(BuildContext context) {
    return Container(
      decoration: const BoxDecoration(
        color: AppColors.bgSurface,
        border: Border(top: BorderSide(color: AppColors.borderDefault)),
      ),
      padding: const EdgeInsets.fromLTRB(12, 10, 12, 24),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [for (final tab in AppTab.values) _item(tab)],
      ),
    );
  }

  Widget _item(AppTab tab) {
    final selected = tab == current;
    final color = selected ? AppColors.brandPrimary : AppColors.textSecondary;
    return Semantics(
      button: true,
      selected: selected,
      child: GestureDetector(
        onTap: () => onSelect(tab),
        behavior: HitTestBehavior.opaque,
        child: SizedBox(
          width: 84,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                width: 64,
                height: 32,
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  color: selected ? AppColors.brandPrimarySoft : null,
                  borderRadius: BorderRadius.circular(16),
                ),
                child: AppIcon(tab.icon, color: color),
              ),
              const SizedBox(height: 4),
              Text(tab.label, style: AppText.caption.copyWith(color: color)),
            ],
          ),
        ),
      ),
    );
  }
}
