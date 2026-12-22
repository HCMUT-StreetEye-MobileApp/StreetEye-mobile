import 'package:material_ui/material_ui.dart';

import '../theme/app_colors.dart';
import '../theme/app_text.dart';
import 'app_button.dart';
import 'app_icon.dart';
import 'app_pill.dart';

enum BumpCardState { pending, sent, skipped }

/// One strong bump on the end-of-trip review screen (E1).
///
/// Pending shows "Bỏ qua" and "Là ổ gà"; Sent shows a green tag and an
/// optional [note]; Skipped is greyed out.
class BumpCard extends StatelessWidget {
  const BumpCard({
    super.key,
    required this.state,
    required this.title,
    required this.subtitle,
    this.note,
    this.onSkip,
    this.onConfirm,
    this.confirmLabel = 'Là ổ gà',
  });

  final BumpCardState state;

  /// For example "09:57 · Lý Thường Kiệt".
  final String title;

  /// For example "Xóc mạnh · GPS ±6 m".
  final String subtitle;

  /// Shown under a sent bump, such as "Cần thêm 1 người xác nhận để bật cảnh báo."
  final String? note;
  final VoidCallback? onSkip;
  final VoidCallback? onConfirm;
  final String confirmLabel;

  @override
  Widget build(BuildContext context) {
    final skipped = state == BumpCardState.skipped;
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(color: AppColors.bgSurface, borderRadius: BorderRadius.circular(16)),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                width: 40,
                height: 40,
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  color: skipped ? AppColors.bgCanvas : AppColors.statusPendingSoft,
                  shape: BoxShape.circle,
                ),
                child: AppIcon(
                  AppIcons.activity,
                  size: 20,
                  color: skipped ? AppColors.textMuted : AppColors.statusPending,
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      title,
                      style: AppText.bodyStrong.copyWith(color: skipped ? AppColors.textMuted : AppColors.textPrimary),
                    ),
                    const SizedBox(height: 2),
                    Text(subtitle, style: AppText.caption.copyWith(color: AppColors.textSecondary)),
                  ],
                ),
              ),
              if (state == BumpCardState.sent) ...[
                const SizedBox(width: 12),
                const AppPill(
                  label: 'Đã gửi',
                  icon: AppIcons.check,
                  color: AppColors.statusResolved,
                  background: AppColors.statusResolvedSoft,
                ),
              ],
              if (skipped) ...[
                const SizedBox(width: 12),
                const AppPill(label: 'Đã bỏ qua', color: AppColors.textSecondary, background: AppColors.bgCanvas),
              ],
            ],
          ),
          if (state == BumpCardState.pending) ...[
            const SizedBox(height: 12),
            Row(
              children: [
                Expanded(
                  child: AppButton(
                    label: 'Bỏ qua',
                    variant: AppButtonVariant.secondary,
                    height: 44,
                    onPressed: onSkip,
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: AppButton(label: confirmLabel, icon: AppIcons.check, height: 44, onPressed: onConfirm),
                ),
              ],
            ),
          ],
          if (state == BumpCardState.sent && note != null) ...[
            const SizedBox(height: 12),
            Text(note!, style: AppText.caption.copyWith(color: AppColors.statusPending)),
          ],
        ],
      ),
    );
  }
}
