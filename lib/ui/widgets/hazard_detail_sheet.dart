import 'package:material_ui/material_ui.dart';

import '../theme/app_colors.dart';
import '../theme/app_text.dart';
import 'app_banner.dart';
import 'app_button.dart';
import 'app_icon.dart';
import 'app_status_badge.dart';
import 'hazard_marker.dart';

/// The bottom sheet with a hazard's details and the "Vẫn còn / Đã hết" vote.
///
/// Set [showMarker] when the sheet opens from a pin on the map or the route
/// preview: the header then shows the map pin. Otherwise it shows the type
/// icon (B4).
class HazardDetailSheet extends StatelessWidget {
  const HazardDetailSheet({
    super.key,
    required this.type,
    required this.title,
    required this.subtitle,
    required this.status,
    this.statusLabel,
    this.showStats = true,
    required this.confidenceLabel,
    required this.confidence,
    required this.confirmations,
    required this.confirmationsWindow,
    required this.updated,
    required this.updatedSuffix,
    required this.question,
    required this.footnote,
    this.verified = true,
    this.showMarker = false,
    this.photos = const [],
    this.voteSummary,
    this.voteError,
    this.onStillThere,
    this.onGone,
    this.voting = false,
    this.onBackToMap,
  });

  final HazardType type;

  /// For example "Ổ gà lớn giữa làn".
  final String title;

  /// For example "Lý Thường Kiệt, Q.10 · cách 120 m".
  final String subtitle;
  final HazardStatus status;

  /// Optional override for the status badge label (e.g. "Đang tranh chấp").
  final String? statusLabel;

  /// Whether to show the 3-tile stats row. False for compact type variants.
  final bool showStats;
  final bool verified;
  final bool showMarker;

  /// For example "Cao".
  final String confidenceLabel;

  /// Fill of the confidence bar, from 0 to 1.
  final double confidence;

  /// For example "2 người" and "trong 24 giờ".
  final String confirmations;
  final String confirmationsWindow;

  /// For example "12 phút" and "trước".
  final String updated;
  final String updatedSuffix;

  /// Approved evidence photos.
  final List<ImageProvider> photos;

  /// For example "Bạn vừa đi qua? Điểm này còn không?"
  final String question;

  /// When set, replaces [question] and the vote buttons with this summary line
  /// (for example after the rider already voted or queued a vote offline).
  final String? voteSummary;

  /// Optional inline error shown above the vote buttons so the rider can retry.
  final String? voteError;

  /// For example "Tự hết hạn sau 7 ngày nếu không ai xác nhận lại."
  final String footnote;
  final VoidCallback? onStillThere;
  final VoidCallback? onGone;

  /// True while the vote is being sent.
  final bool voting;

  /// Shows a "Quay lại bản đồ" button at the bottom.
  final VoidCallback? onBackToMap;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.fromLTRB(20, 10, 20, 34),
      decoration: const BoxDecoration(
        color: AppColors.bgSurface,
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
        boxShadow: [BoxShadow(color: Color(0x290A1221), offset: Offset(0, -4), blurRadius: 20)],
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Center(
            child: Container(
              width: 40,
              height: 4,
              decoration: BoxDecoration(color: AppColors.borderDefault, borderRadius: BorderRadius.circular(2)),
            ),
          ),
          const SizedBox(height: 16),
          _header(),
          const SizedBox(height: 16),
          if (showStats) ...[
            IntrinsicHeight(
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Expanded(child: _confidenceTile()),
                  const SizedBox(width: 8),
                  Expanded(child: _statTile('Xác nhận', confirmations, confirmationsWindow)),
                  const SizedBox(width: 8),
                  Expanded(child: _statTile('Cập nhật', updated, updatedSuffix)),
                ],
              ),
            ),
            const SizedBox(height: 16),
          ],
          Text(
            photos.isEmpty ? 'Chưa có ảnh đã duyệt' : 'Ảnh chứng cứ đã duyệt (${photos.length})',
            style: AppText.label.copyWith(color: AppColors.textPrimary),
          ),
          if (photos.isNotEmpty) ...[
            const SizedBox(height: 8),
            SizedBox(
              height: 80,
              child: ListView.separated(
                scrollDirection: Axis.horizontal,
                itemCount: photos.length,
                separatorBuilder: (_, _) => const SizedBox(width: 8),
                itemBuilder: (_, i) => ClipRRect(
                  borderRadius: BorderRadius.circular(10),
                  child: Image(
                    image: photos[i],
                    width: 112,
                    height: 80,
                    fit: BoxFit.cover,
                    errorBuilder: (_, _, _) => Container(
                      width: 112,
                      height: 80,
                      color: AppColors.bgCanvas,
                      alignment: Alignment.center,
                      child: const AppIcon(AppIcons.image, size: 22, color: AppColors.textMuted),
                    ),
                  ),
                ),
              ),
            ),
          ],
          const SizedBox(height: 16),
          if (voteSummary != null)
            Text(voteSummary!, style: AppText.bodyStrong.copyWith(color: AppColors.textPrimary))
          else ...[
            Text(question, style: AppText.bodyStrong.copyWith(color: AppColors.textPrimary)),
            if (voteError != null) ...[
              const SizedBox(height: 12),
              AppBanner(type: AppBannerType.error, message: voteError!),
            ],
            const SizedBox(height: 16),
            Row(
              children: [
                Expanded(
                  child: AppButton(
                    label: 'Vẫn còn',
                    icon: AppIcons.alert,
                    variant: AppButtonVariant.danger,
                    onPressed: voting ? null : onStillThere,
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: AppButton(
                    label: 'Đã hết',
                    icon: AppIcons.check,
                    variant: AppButtonVariant.success,
                    onPressed: voting ? null : onGone,
                  ),
                ),
              ],
            ),
          ],
          const SizedBox(height: 16),
          Text(footnote, style: AppText.caption.copyWith(color: AppColors.textMuted)),
          if (onBackToMap != null) ...[
            const SizedBox(height: 16),
            SizedBox(width: double.infinity, child: AppButton(label: 'Quay lại bản đồ', onPressed: onBackToMap)),
          ],
        ],
      ),
    );
  }

  Widget _header() {
    return Row(
      children: [
        if (showMarker)
          HazardMarker(type: type, verified: verified)
        else
          Container(
            width: 48,
            height: 48,
            alignment: Alignment.center,
            decoration: BoxDecoration(color: type.color, shape: BoxShape.circle),
            child: AppIcon(type.icon, size: 26, color: AppColors.textOnColor),
          ),
        const SizedBox(width: 12),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(title, style: AppText.titleM.copyWith(color: AppColors.textPrimary)),
              const SizedBox(height: 2),
              Text(subtitle, style: AppText.bodySmall.copyWith(color: AppColors.textSecondary)),
            ],
          ),
        ),
        const SizedBox(width: 12),
        AppStatusBadge(status, label: statusLabel),
      ],
    );
  }

  static BoxDecoration get _tile =>
      BoxDecoration(color: AppColors.bgCanvas, borderRadius: BorderRadius.circular(12));

  Widget _confidenceTile() {
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: _tile,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('Độ tin cậy', style: AppText.caption.copyWith(color: AppColors.textSecondary)),
          const SizedBox(height: 4),
          Text(confidenceLabel, style: AppText.titleM.copyWith(color: AppColors.textPrimary)),
          const SizedBox(height: 4),
          ClipRRect(
            borderRadius: BorderRadius.circular(3),
            child: LinearProgressIndicator(
              value: confidence.clamp(0, 1),
              minHeight: 6,
              color: AppColors.statusActive,
              backgroundColor: AppColors.borderDefault,
            ),
          ),
        ],
      ),
    );
  }

  Widget _statTile(String label, String value, String suffix) {
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: _tile,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(label, style: AppText.caption.copyWith(color: AppColors.textSecondary)),
          const SizedBox(height: 4),
          Text(value, style: AppText.titleM.copyWith(color: AppColors.textPrimary)),
          const SizedBox(height: 4),
          Text(suffix, style: AppText.caption.copyWith(color: AppColors.textMuted)),
        ],
      ),
    );
  }
}
