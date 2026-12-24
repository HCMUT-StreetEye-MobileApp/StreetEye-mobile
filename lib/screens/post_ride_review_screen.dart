import 'dart:convert';
import 'package:material_ui/material_ui.dart';
import '../components/report/report_receipt.dart';
import '../services/contributions/contribution.dart';
import '../services/contributions/contribution_repository.dart';
import '../ui/theme/app_colors.dart';
import '../ui/theme/app_spacing.dart';
import '../ui/theme/app_text.dart';
import '../ui/widgets/app_banner.dart';
import '../ui/widgets/app_icon.dart';
import '../ui/widgets/app_top_bar.dart';
import '../ui/widgets/bump_card.dart';
import '../ui/widgets/trip_status.dart';

/// "Sau chuyến" tab (TASK-09 UI), plugged into the app shell through
/// `P2IntegrationHooks.postRideTabBuilder`.
///
/// - Bumps from the trip sensor stay on the device until the rider taps "Là ổ gà";
///   "Bỏ qua" deletes them.
/// - Every report and verification shows its send status (sent, waiting for
///   network, waiting for sign-in, rejected) so offline use is visible.
class PostRideReviewScreen extends StatefulWidget {
  const PostRideReviewScreen({super.key, required this.contributions});

  final ContributionRepository contributions;

  @override
  State<PostRideReviewScreen> createState() => _PostRideReviewScreenState();
}

class _PostRideReviewScreenState extends State<PostRideReviewScreen> {
  /// Bumps the rider handled while this tab was alive, so their card keeps
  /// showing the outcome after the repository drops them from `pendingBumps`.
  final Map<String, (BumpCandidate, BumpCardState)> _handled = {};
  final Set<String> _busyIds = {};

  ContributionRepository get _repo => widget.contributions;

  Future<void> _confirm(BumpCandidate bump) => _handle(bump, BumpCardState.sent, () => _repo.confirmBump(bump.id));

  Future<void> _skip(BumpCandidate bump) => _handle(bump, BumpCardState.skipped, () => _repo.dismissBump(bump.id));

  Future<void> _handle(BumpCandidate bump, BumpCardState outcome, Future<void> Function() action) async {
    if (_busyIds.contains(bump.id) || _handled.containsKey(bump.id)) return;
    setState(() => _busyIds.add(bump.id));
    try {
      await action();
      if (!mounted) return;
      setState(() => _handled[bump.id] = (bump, outcome));
    } finally {
      if (mounted) setState(() => _busyIds.remove(bump.id));
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppColors.bgCanvas,
      appBar: const AppTopBar(title: 'Xem lại chuyến đi'),
      body: ListenableBuilder(
        listenable: _repo,
        builder: (context, _) {
          final bumps = _bumpRows();
          final reports = _reportItems();
          final queued = _repo.count(OutboxStatus.queued);

          return ListView(
            padding: const EdgeInsets.all(AppSpace.s16),
            children: [
              if (queued > 0) ...[
                _buildQueueBanner(queued),
                const SizedBox(height: AppSpace.s16),
              ],
              Text('Lần xóc cần xem lại', style: AppText.titleM.copyWith(color: AppColors.textPrimary)),
              const SizedBox(height: AppSpace.s12),
              if (bumps.isEmpty)
                const _EmptyCard(
                  title: 'Không có lần xóc nào cần xem lại.',
                  detail: 'Khi cảm biến ghi nhận xe xóc mạnh trong chuyến đi, bạn xác nhận hoặc bỏ qua ở đây.',
                )
              else ...[
                const AppBanner(
                  type: AppBannerType.info,
                  message: 'Dữ liệu xóc chỉ rời khỏi máy sau khi bạn bấm "Là ổ gà".',
                ),
                const SizedBox(height: AppSpace.s12),
                for (final (bump, state) in bumps) ...[
                  BumpCard(
                    state: state,
                    title: _bumpTitle(bump),
                    subtitle: _bumpSubtitle(bump),
                    note: state == BumpCardState.sent ? _sentNote(bump.id) : null,
                    onConfirm: _busyIds.contains(bump.id) ? null : () => _confirm(bump),
                    onSkip: _busyIds.contains(bump.id) ? null : () => _skip(bump),
                  ),
                  const SizedBox(height: AppSpace.s12),
                ],
              ],
              const SizedBox(height: AppSpace.s8),
              Text('Báo cáo và xác thực', style: AppText.titleM.copyWith(color: AppColors.textPrimary)),
              const SizedBox(height: AppSpace.s12),
              if (reports.isEmpty)
                const _EmptyCard(
                  title: 'Chưa có báo cáo nào.',
                  detail: 'Báo nhanh và phiếu "Vẫn còn / Đã hết" trong chuyến đi sẽ hiện trạng thái gửi ở đây.',
                )
              else
                for (final item in reports) ...[
                  _buildReportStatus(item),
                  const SizedBox(height: AppSpace.s8),
                ],
            ],
          );
        },
      ),
    );
  }

  /// Pending bumps plus the ones handled in this session, oldest first.
  List<(BumpCandidate, BumpCardState)> _bumpRows() {
    final rows = <(BumpCandidate, BumpCardState)>[
      ..._handled.values,
      for (final b in _repo.pendingBumps)
        if (!_handled.containsKey(b.id)) (b, BumpCardState.pending),
    ];
    rows.sort((a, b) => a.$1.observedAt.compareTo(b.$1.observedAt));
    return rows;
  }

  /// Quick flags and verifications (confirmed bumps show on their own card), newest first.
  List<OutboxItem> _reportItems() {
    final bumpIds = {..._handled.keys, for (final b in _repo.pendingBumps) b.id};
    return [
      for (final item in _repo.items.reversed)
        if (!bumpIds.contains(item.id)) item,
    ];
  }

  Widget _buildQueueBanner(int queued) {
    if (_repo.waitingForLogin) {
      return AppBanner(
        type: AppBannerType.warning,
        message: '$queued báo cáo đang chờ phiên đăng nhập để gửi.',
        action: 'Thử lại',
        onAction: _repo.isSending ? null : _repo.flush,
      );
    }
    if (isServerBusy(_repo)) {
      return AppBanner(
        type: AppBannerType.warning,
        message: '$queued báo cáo đã lưu trên máy · máy chủ đang bận, sẽ tự gửi lại sau.',
        action: _repo.isSending ? 'Đang gửi...' : 'Thử gửi',
        onAction: _repo.isSending ? null : _repo.flush,
      );
    }
    return AppBanner(
      type: AppBannerType.offline,
      message: '$queued báo cáo đã lưu trên máy · sẽ tự gửi khi có mạng.',
      action: _repo.isSending ? 'Đang gửi...' : 'Thử gửi',
      onAction: _repo.isSending ? null : _repo.flush,
    );
  }

  Widget _buildReportStatus(OutboxItem item) {
    final kind = _kindLabel(item);
    final time = _clock(item.createdAt);
    final (type, status, detail) = switch (item.status) {
      OutboxStatus.queued when _repo.waitingForLogin => (
          TripStatusType.warning,
          'Chờ đăng nhập',
          '$time · lưu trên máy, gửi sau khi đăng nhập lại',
        ),
      OutboxStatus.queued when isServerBusy(_repo) => (
          TripStatusType.info,
          _repo.isSending ? 'Đang gửi' : 'Chờ máy chủ',
          '$time · lưu trên máy, tự gửi lại khi máy chủ hoạt động',
        ),
      OutboxStatus.queued => (
          TripStatusType.info,
          _repo.isSending ? 'Đang gửi' : 'Chờ mạng',
          '$time · lưu trên máy, tự gửi lại khi có mạng',
        ),
      OutboxStatus.sent => _sentStatus(item, time),
      OutboxStatus.rejected => (
          TripStatusType.warning,
          'Bị từ chối',
          '$time · ${item.result ?? "REJECTED"} · không tự gửi lại',
        ),
    };
    return TripStatus(type: type, title: '$kind · $status', detail: detail);
  }

  (TripStatusType, String, String) _sentStatus(OutboxItem item, String time) {
    if (item.isVerification) {
      return (TripStatusType.success, 'Đã ghi nhận', '$time · cảm ơn bạn đã xác thực');
    }
    final receipt = ReportReceipt.tryParse(item.result, expectedClientEventId: item.id);
    if (receipt == null) {
      return (TripStatusType.success, 'Đã gửi', '$time · đang chờ đối chiếu biên nhận');
    }
    return (
      TripStatusType.success,
      receipt.needsReview ? 'Đã nhận · chờ duyệt' : 'Đã nhận',
      '$time · mã ${_short(receipt.reportId)}',
    );
  }

  String? _sentNote(String bumpId) {
    final item = findOutboxItem(_repo, bumpId);
    if (item == null) return 'Đang đưa vào hàng đợi...';
    switch (item.status) {
      case OutboxStatus.queued:
        if (_repo.waitingForLogin) return 'Đã xếp hàng — chờ phiên đăng nhập để gửi.';
        return isServerBusy(_repo)
            ? 'Đã xếp hàng — máy chủ đang bận, sẽ tự gửi lại sau.'
            : 'Đã xếp hàng offline — sẽ tự gửi lại khi có mạng.';
      case OutboxStatus.sent:
        final receipt = ReportReceipt.tryParse(item.result, expectedClientEventId: bumpId);
        if (receipt == null) return 'Đã gửi, đang chờ đối chiếu biên nhận.';
        return receipt.needsReview
            ? 'Server đã nhận (chờ duyệt) · mã ${_short(receipt.reportId)}'
            : 'Server đã nhận · mã ${_short(receipt.reportId)}';
      case OutboxStatus.rejected:
        return 'Server từ chối (${item.result ?? "REJECTED"}) — không tự gửi lại.';
    }
  }

  static String _kindLabel(OutboxItem item) {
    final body = _decode(item.payload);
    if (item.isVerification) {
      return body['result'] == VerificationResult.cleared.apiValue ? 'Xác thực · Đã hết' : 'Xác thực · Vẫn còn';
    }
    if (body['source'] == 'sensor_confirmed') return 'Lần xóc đã xác nhận';
    final type = switch (body['hazard_type']) {
      'pothole' => 'Ổ gà',
      'flood' => 'Ngập nước',
      'roadwork' => 'Công trình',
      _ => 'Chưa rõ loại',
    };
    return 'Báo nhanh · $type';
  }

  static Map<String, Object?> _decode(String payload) {
    try {
      final decoded = jsonDecode(payload);
      return decoded is Map<String, Object?> ? decoded : const {};
    } on FormatException {
      return const {};
    }
  }

  static String _bumpTitle(BumpCandidate bump) {
    final t = _clock(bump.observedAt, seconds: true);
    if (bump.peakG <= 0) return '$t · Báo nhanh lưu tạm';
    return '$t · ${bump.peakG.toStringAsFixed(1)} g';
  }

  static String _bumpSubtitle(BumpCandidate bump) {
    final speed = bump.speedKmh != null ? '${bump.speedKmh!.round()} km/h' : 'không rõ tốc độ';
    final acc = bump.accuracyM != null ? 'GPS ±${bump.accuracyM!.round()} m' : 'chưa rõ GPS';
    return '$speed · $acc';
  }

  static String _clock(DateTime utc, {bool seconds = false}) {
    final iso = utc.toLocal().toIso8601String();
    return iso.substring(11, seconds ? 19 : 16);
  }

  static String _short(String id) => id.length > 8 ? '${id.substring(0, 8)}…' : id;
}

class _EmptyCard extends StatelessWidget {
  const _EmptyCard({required this.title, required this.detail});

  final String title;
  final String detail;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(AppSpace.s20),
      decoration: BoxDecoration(
        color: AppColors.bgSurface,
        borderRadius: BorderRadius.circular(AppRadius.lg),
      ),
      child: Column(
        children: [
          const AppIcon(AppIcons.check, size: 28, color: AppColors.statusResolved),
          const SizedBox(height: AppSpace.s12),
          Text(
            title,
            style: AppText.bodyStrong.copyWith(color: AppColors.textPrimary),
            textAlign: TextAlign.center,
          ),
          const SizedBox(height: AppSpace.s4),
          Text(
            detail,
            style: AppText.bodySmall.copyWith(color: AppColors.textSecondary),
            textAlign: TextAlign.center,
          ),
        ],
      ),
    );
  }
}
