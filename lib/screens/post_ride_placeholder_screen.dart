import 'dart:convert';
import 'package:material_ui/material_ui.dart';
import '../services/contributions/contribution.dart';
import '../services/contributions/contribution_repository.dart';
import '../theme/streeteye_tokens.dart';
import '../components/common/state_feedback_view.dart';

/// Default "Sau chuyến" tab screen backed by P4's `ContributionRepository`.
///
/// Designed as a clean integration bridge matching Figma v0.3 (`review.png`):
/// P2 can replace this completely via `P2IntegrationHooks.postRideTabBuilder`
/// without modifying P1's navigation shell.
class PostRideBridgeScreen extends StatelessWidget {
  const PostRideBridgeScreen({
    super.key,
    required this.contributions,
  });

  final ContributionRepository contributions;

  String _formatTime(DateTime utc) {
    final local = utc.toLocal();
    final h = local.hour.toString().padLeft(2, '0');
    final m = local.minute.toString().padLeft(2, '0');
    return '$h:$m';
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: contributions,
      builder: (context, _) {
        final bumps = contributions.pendingBumps;
        final items = contributions.items;
        final queuedCount = contributions.count(OutboxStatus.queued);

        return Scaffold(
          appBar: AppBar(
            title: const Text('Xem lại chuyến đi'),
            actions: [
              if (queuedCount > 0)
                TextButton.icon(
                  onPressed: contributions.isSending ? null : contributions.flush,
                  icon: const Icon(Icons.cloud_upload_outlined, size: 18),
                  label: Text('Gửi ($queuedCount)'),
                ),
            ],
          ),
          body: bumps.isEmpty && items.isEmpty
              ? const StateFeedbackView(
                  icon: Icons.check_circle_outline_rounded,
                  iconColor: StreetEyeColors.etaGreen,
                  iconBgColor: StreetEyeColors.etaGreenSoft,
                  title: 'Chưa có sự kiện nào cần xem lại',
                  message:
                      'Sau khi kết thúc chuyến đi, các lần xe xóc mạnh từ cảm biến gia tốc (P4) và báo cáo chờ gửi sẽ hiển thị tại đây để bạn xác nhận hoặc bỏ qua.',
                )
              : ListView(
                  padding: const EdgeInsets.all(StreetEyeSpacing.lg),
                  children: [
                    if (contributions.waitingForLogin && queuedCount > 0)
                      Container(
                        margin: const EdgeInsets.only(bottom: StreetEyeSpacing.md),
                        padding: const EdgeInsets.all(StreetEyeSpacing.md),
                        decoration: BoxDecoration(
                          color: StreetEyeColors.warningBg,
                          borderRadius: StreetEyeRadii.card,
                        ),
                        child: Text(
                          'Có $queuedCount đóng góp đang chờ phiên đăng nhập Supabase (P2/P5) để đồng bộ lên máy chủ.',
                          style: StreetEyeTypography.caption.copyWith(
                            color: StreetEyeColors.warningInk,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ),
                    if (bumps.isNotEmpty) ...[
                      Text(
                        'Phát hiện ${bumps.length} lần xóc mạnh',
                        style: StreetEyeTypography.titleLarge,
                      ),
                      const SizedBox(height: 4),
                      const Text(
                        'Xác nhận để cảnh báo người đi sau. Bỏ qua thì điểm sẽ bị xóa khỏi máy.',
                        style: StreetEyeTypography.bodyMedium,
                      ),
                      const SizedBox(height: StreetEyeSpacing.md),
                      for (final bump in bumps)
                        _BumpReviewCard(
                          key: ValueKey(bump.id),
                          bump: bump,
                          timeLabel: _formatTime(bump.observedAt),
                          onConfirm: (type) => contributions.confirmBump(
                            bump.id,
                            hazardType: type,
                          ),
                          onDismiss: () => contributions.dismissBump(bump.id),
                        ),
                    ],
                    if (items.isNotEmpty) ...[
                      const SizedBox(height: StreetEyeSpacing.lg),
                      const Text(
                        'Trạng thái hàng đợi đóng góp',
                        style: StreetEyeTypography.titleMedium,
                      ),
                      const SizedBox(height: StreetEyeSpacing.sm),
                      for (final item in items.reversed.take(15))
                        _OutboxStatusTile(
                          key: ValueKey(item.id),
                          item: item,
                          timeLabel: _formatTime(item.createdAt),
                        ),
                    ],
                  ],
                ),
        );
      },
    );
  }
}

class _BumpReviewCard extends StatefulWidget {
  const _BumpReviewCard({
    super.key,
    required this.bump,
    required this.timeLabel,
    required this.onConfirm,
    required this.onDismiss,
  });

  final BumpCandidate bump;
  final String timeLabel;
  final ValueChanged<HazardType> onConfirm;
  final VoidCallback onDismiss;

  @override
  State<_BumpReviewCard> createState() => _BumpReviewCardState();
}

class _BumpReviewCardState extends State<_BumpReviewCard> {
  HazardType _selectedType = HazardType.pothole;

  String _confirmButtonLabel() => switch (_selectedType) {
        HazardType.pothole => 'Là ổ gà',
        HazardType.flood => 'Ngập nước',
        HazardType.roadwork => 'Công trình',
        HazardType.unknown => 'Xác nhận',
      };

  @override
  Widget build(BuildContext context) {
    final bump = widget.bump;
    final acc = bump.accuracyM != null
        ? 'GPS ±${bump.accuracyM!.round()} m'
        : 'GPS chưa rõ';
    return Container(
      margin: const EdgeInsets.only(bottom: StreetEyeSpacing.md),
      padding: const EdgeInsets.all(StreetEyeSpacing.lg),
      decoration: BoxDecoration(
        color: StreetEyeColors.surfaceWhite,
        borderRadius: StreetEyeRadii.card,
        border: Border.all(color: StreetEyeColors.borderLight),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                width: 40,
                height: 40,
                decoration: const BoxDecoration(
                  color: StreetEyeColors.warningBg,
                  shape: BoxShape.circle,
                ),
                child: const Icon(
                  Icons.show_chart_rounded,
                  color: StreetEyeColors.hazardPothole,
                  size: 20,
                ),
              ),
              const SizedBox(width: StreetEyeSpacing.md),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      '${widget.timeLabel} · ${bump.latitude.toStringAsFixed(4)}, ${bump.longitude.toStringAsFixed(4)}',
                      style: StreetEyeTypography.titleMedium,
                    ),
                    Text(
                      'Xóc mạnh ${bump.peakG.toStringAsFixed(1)} g · $acc',
                      style: StreetEyeTypography.caption,
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: StreetEyeSpacing.sm),
          Wrap(
            spacing: StreetEyeSpacing.sm,
            runSpacing: 4,
            children: [
              ChoiceChip(
                label: const Text('Ổ gà'),
                selected: _selectedType == HazardType.pothole,
                onSelected: (_) =>
                    setState(() => _selectedType = HazardType.pothole),
              ),
              ChoiceChip(
                label: const Text('Ngập nước'),
                selected: _selectedType == HazardType.flood,
                onSelected: (_) =>
                    setState(() => _selectedType = HazardType.flood),
              ),
              ChoiceChip(
                label: const Text('Công trình'),
                selected: _selectedType == HazardType.roadwork,
                onSelected: (_) =>
                    setState(() => _selectedType = HazardType.roadwork),
              ),
            ],
          ),
          const SizedBox(height: StreetEyeSpacing.md),
          Row(
            children: [
              Expanded(
                child: OutlinedButton(
                  onPressed: widget.onDismiss,
                  child: const Text('Bỏ qua'),
                ),
              ),
              const SizedBox(width: StreetEyeSpacing.md),
              Expanded(
                child: ElevatedButton.icon(
                  onPressed: () => widget.onConfirm(_selectedType),
                  style: ElevatedButton.styleFrom(
                    minimumSize: const Size(
                      StreetEyeSpacing.minTouchTarget,
                      StreetEyeSpacing.minTouchTarget,
                    ),
                  ),
                  icon: const Icon(Icons.check_rounded, size: 18),
                  label: Text(_confirmButtonLabel()),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _OutboxStatusTile extends StatelessWidget {
  const _OutboxStatusTile({
    super.key,
    required this.item,
    required this.timeLabel,
  });

  final OutboxItem item;
  final String timeLabel;

  String _hazardLabel(String? type) => switch (type) {
        'pothole' => 'Ổ gà',
        'flood' => 'Ngập nước',
        'roadwork' => 'Công trình',
        'unknown' => 'Khác',
        _ => 'Không rõ',
      };

  String _describePayload() {
    final fallbackId = item.id.length >= 8 ? item.id.substring(0, 8) : item.id;
    try {
      final decoded = jsonDecode(item.payload);
      if (decoded is! Map) {
        return '${item.isVerification ? 'Xác thực' : 'Báo cáo'} #$fallbackId';
      }
      if (item.isVerification) {
        final result = decoded['result']?.toString();
        final label = switch (result) {
          'still_present' => 'Vẫn còn',
          'cleared' => 'Đã hết',
          _ => 'Đã phản hồi',
        };
        return 'Xác thực · $label';
      }
      final source = decoded['source']?.toString();
      final method = decoded['classification_method']?.toString();
      final hazard = _hazardLabel(decoded['hazard_type']?.toString());
      if (source == 'sensor_confirmed') {
        return 'Cảm biến xóc · $hazard';
      }
      if (method == 'timeout') {
        return 'Báo nhanh · Chưa phân loại (4s)';
      }
      return 'Báo nhanh · $hazard';
    } on FormatException {
      return '${item.isVerification ? 'Xác thực' : 'Báo cáo'} #$fallbackId';
    }
  }

  @override
  Widget build(BuildContext context) {
    final (label, bg, ink) = switch (item.status) {
      OutboxStatus.sent => (
          'Đã gửi',
          StreetEyeColors.etaGreenSoft,
          StreetEyeColors.etaGreen,
        ),
      OutboxStatus.queued => (
          item.attempts > 0 ? 'Chờ gửi (${item.attempts})' : 'Chờ gửi',
          StreetEyeColors.primaryBlueSoft,
          StreetEyeColors.primaryBlue,
        ),
      OutboxStatus.rejected => (
          'Bị từ chối',
          StreetEyeColors.quickFlagRedSoft,
          StreetEyeColors.quickFlagRed,
        ),
    };

    return Container(
      margin: const EdgeInsets.only(bottom: StreetEyeSpacing.sm),
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      decoration: BoxDecoration(
        color: StreetEyeColors.surfaceSubtle,
        borderRadius: StreetEyeRadii.control,
      ),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  _describePayload(),
                  style: StreetEyeTypography.bodyMedium.copyWith(
                    color: StreetEyeColors.inkPrimary,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                Text(
                  '$timeLabel · #${item.id.length >= 8 ? item.id.substring(0, 8) : item.id}',
                  style: StreetEyeTypography.caption,
                ),
              ],
            ),
          ),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
            decoration: BoxDecoration(
              color: bg,
              borderRadius: StreetEyeRadii.pillRadius,
            ),
            child: Text(
              label,
              style: StreetEyeTypography.caption.copyWith(
                color: ink,
                fontWeight: FontWeight.w700,
              ),
            ),
          ),
        ],
      ),
    );
  }
}
