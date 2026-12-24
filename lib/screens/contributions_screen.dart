import 'dart:async';
import 'dart:convert';
import 'package:material_ui/material_ui.dart';
import '../components/report/report_receipt.dart';
import '../services/adapters/supabase_anon_session_provider.dart';
import '../services/auth/api_session.dart';
import '../services/contributions/contribution.dart';
import '../services/contributions/contribution_repository.dart';
import '../services/offline/streeteye_api.dart';
import '../services/photos/photo_upload_service.dart';
import '../ui/theme/app_colors.dart';
import '../ui/theme/app_spacing.dart';
import '../ui/theme/app_text.dart';
import '../ui/widgets/app_button.dart';
import '../ui/widgets/app_icon.dart';
import '../ui/widgets/app_pill.dart';
import '../ui/widgets/app_status_badge.dart';
import '../ui/widgets/app_top_bar.dart';
import 'evidence_photo_screen.dart';

enum _ContributionFilter { all, queued, failed }

/// Contributions tab showing guest sign-in prompt or the rider's real reports,
/// verifications, and evidence photo upload statuses.
class ContributionsScreen extends StatefulWidget {
  const ContributionsScreen({
    super.key,
    required this.contributions,
    this.api,
    this.sessions,
    this.emailAuth,
    this.photoService,
    this.onSignInTap,
    this.isGuestOverride,
    this.now,
  });

  final ContributionRepository contributions;
  final StreetEyeApi? api;
  final SessionProvider? sessions;
  final EmailOtpAuthClient? emailAuth;
  final PhotoUploadService? photoService;
  final Future<void> Function()? onSignInTap;
  final bool? isGuestOverride;
  final DateTime Function()? now;

  @override
  State<ContributionsScreen> createState() => _ContributionsScreenState();
}

class _ContributionsScreenState extends State<ContributionsScreen> {
  final Map<String, RemoteReportStatus> _remoteStatuses = {};
  _ContributionFilter _filter = _ContributionFilter.all;
  bool _refreshing = false;

  bool get _isGuest {
    if (widget.isGuestOverride != null) return widget.isGuestOverride!;
    final auth = widget.emailAuth;
    if (auth == null) return false;
    return auth.isAnonymous;
  }

  DateTime _now() => (widget.now ?? DateTime.now)();

  @override
  void initState() {
    super.initState();
    if (!_isGuest) {
      unawaited(_refreshStatuses());
    }
  }

  Future<void> _refreshStatuses() async {
    if (_refreshing) return;
    final api = widget.api;
    final sessions = widget.sessions;
    if (api == null || sessions == null) return;

    setState(() => _refreshing = true);
    try {
      final session = await sessions.current();
      if (session == null) return;
      for (final item in widget.contributions.items) {
        if (item.isVerification || item.status != OutboxStatus.sent) continue;
        final receipt = ReportReceipt.tryParse(item.result, expectedClientEventId: item.id);
        if (receipt == null) continue;
        try {
          final res = await api.getReportStatus(receipt.reportId, session.accessToken);
          if (!res.accepted) continue;
          final parsed = RemoteReportStatus.tryParse(res.body);
          if (parsed != null && mounted) {
            setState(() => _remoteStatuses[receipt.reportId] = parsed);
          }
        } on Object {
          // Keep last known status when offline.
        }
      }
      await widget.photoService?.refresh();
    } finally {
      if (mounted) setState(() => _refreshing = false);
    }
  }

  Future<void> _handleSignIn() async {
    if (widget.onSignInTap != null) {
      await widget.onSignInTap!();
      if (mounted) {
        setState(() {});
        if (!_isGuest) unawaited(_refreshStatuses());
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final listenables = <Listenable>[widget.contributions, ?widget.photoService];
    return Scaffold(
      backgroundColor: AppColors.bgCanvas,
      appBar: AppTopBar(
        title: 'Đóng góp của tôi',
        trailing: !_isGuest && widget.api != null && widget.sessions != null
            ? Semantics(
                button: true,
                label: 'Cập nhật trạng thái',
                child: GestureDetector(
                  onTap: _refreshing ? null : _refreshStatuses,
                  child: const SizedBox.square(
                    dimension: 40,
                    child: Center(
                      child: AppIcon(AppIcons.refresh, size: 20, color: AppColors.textSecondary),
                    ),
                  ),
                ),
              )
            : null,
      ),
      body: ListenableBuilder(
        listenable: Listenable.merge(listenables),
        builder: (context, _) {
          if (_isGuest) {
            return _buildGuestView();
          }
          return _buildSignedInView();
        },
      ),
    );
  }

  Widget _buildGuestView() {
    final queuedLocal = widget.contributions.count(OutboxStatus.queued);
    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(AppSpace.s24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 72,
              height: 72,
              alignment: Alignment.center,
              decoration: const BoxDecoration(
                color: AppColors.brandPrimarySoft,
                shape: BoxShape.circle,
              ),
              child: const AppIcon(AppIcons.users, size: 32, color: AppColors.brandPrimary),
            ),
            const SizedBox(height: AppSpace.s20),
            Text(
              'Đăng nhập để xem đóng góp',
              textAlign: TextAlign.center,
              style: AppText.titleL.copyWith(color: AppColors.textPrimary),
            ),
            const SizedBox(height: AppSpace.s8),
            Text(
              'Bạn vẫn xem bản đồ và nhận cảnh báo không cần tài khoản. Đăng nhập để báo cáo, xác thực và theo dõi đóng góp của mình.',
              textAlign: TextAlign.center,
              style: AppText.bodySmall.copyWith(color: AppColors.textSecondary),
            ),
            if (queuedLocal > 0) ...[
              const SizedBox(height: AppSpace.s12),
              Text(
                'Có $queuedLocal mục đang lưu tạm trên máy.',
                style: AppText.caption.copyWith(color: AppColors.textSecondary),
              ),
            ],
            const SizedBox(height: AppSpace.s24),
            AppButton(
              label: 'Đăng nhập',
              onPressed: _handleSignIn,
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildSignedInView() {
    final outboxItems = widget.contributions.items.reversed.toList();
    final photos = widget.photoService?.allPhotos.reversed.toList() ?? const <EvidencePhotoRecord>[];

    final sentReports = outboxItems.where((i) => !i.isVerification && i.status == OutboxStatus.sent);
    final sentReportCount = sentReports.length;
    final alertEligibleCount = sentReports.where((i) {
      final receipt = ReportReceipt.tryParse(i.result, expectedClientEventId: i.id);
      if (receipt == null) return false;
      final remote = _remoteStatuses[receipt.reportId];
      return remote?.eligibleForAlert ?? receipt.eligibleForAlert;
    }).length;
    final verificationCount =
        outboxItems.where((i) => i.isVerification && i.status == OutboxStatus.sent).length;

    final queuedCount = outboxItems.where((i) => i.status == OutboxStatus.queued).length +
        photos.where((p) => p.status == EvidencePhotoStatus.queued || p.status == EvidencePhotoStatus.uploading).length;
    final failedCount = outboxItems.where((i) => i.status == OutboxStatus.rejected).length +
        photos.where((p) => p.status == EvidencePhotoStatus.failed).length;

    final filteredEntries = _buildEntries(outboxItems, photos);

    return RefreshIndicator(
      onRefresh: _refreshStatuses,
      child: ListView(
        padding: const EdgeInsets.all(AppSpace.s16),
        children: [
          IntrinsicHeight(
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Expanded(child: _StatCard(value: '$sentReportCount', label: 'báo cáo đã gửi')),
                const SizedBox(width: AppSpace.s8),
                Expanded(child: _StatCard(value: '$alertEligibleCount', label: 'đang/đã cảnh báo')),
                const SizedBox(width: AppSpace.s8),
                Expanded(child: _StatCard(value: '$verificationCount', label: 'lượt xác thực')),
              ],
            ),
          ),
          const SizedBox(height: AppSpace.s16),
          _buildSegmentedFilter(queuedCount: queuedCount, failedCount: failedCount),
          const SizedBox(height: AppSpace.s16),
          if (filteredEntries.isEmpty)
            Container(
              padding: const EdgeInsets.all(AppSpace.s24),
              decoration: BoxDecoration(
                color: AppColors.bgSurface,
                borderRadius: BorderRadius.circular(AppRadius.lg),
              ),
              child: Text(
                switch (_filter) {
                  _ContributionFilter.all => 'Chưa có đóng góp nào trong 24 giờ gần đây.',
                  _ContributionFilter.queued => 'Không có mục nào đang chờ gửi.',
                  _ContributionFilter.failed => 'Không có mục nào bị lỗi.',
                },
                textAlign: TextAlign.center,
                style: AppText.bodySmall.copyWith(color: AppColors.textSecondary),
              ),
            )
          else
            for (final entry in filteredEntries) ...[
              entry,
              const SizedBox(height: AppSpace.s8),
            ],
        ],
      ),
    );
  }

  Widget _buildSegmentedFilter({required int queuedCount, required int failedCount}) {
    Widget segment(_ContributionFilter filter, String label) {
      final selected = _filter == filter;
      return Expanded(
        child: GestureDetector(
          onTap: () => setState(() => _filter = filter),
          behavior: HitTestBehavior.opaque,
          child: Container(
            height: 36,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: selected ? AppColors.bgSurface : Colors.transparent,
              borderRadius: BorderRadius.circular(10),
            ),
            child: FittedBox(
              fit: BoxFit.scaleDown,
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 6),
                child: Text(
                  label,
                  style: AppText.label.copyWith(
                    color: selected ? AppColors.textPrimary : AppColors.textSecondary,
                  ),
                ),
              ),
            ),
          ),
        ),
      );
    }

    return Container(
      padding: const EdgeInsets.all(4),
      decoration: BoxDecoration(
        color: AppColors.borderDefault.withValues(alpha: 0.45),
        borderRadius: BorderRadius.circular(12),
      ),
      child: Row(
        children: [
          segment(_ContributionFilter.all, 'Tất cả'),
          segment(_ContributionFilter.queued, 'Chờ gửi ($queuedCount)'),
          segment(_ContributionFilter.failed, 'Lỗi ($failedCount)'),
        ],
      ),
    );
  }

  List<Widget> _buildEntries(List<OutboxItem> outboxItems, List<EvidencePhotoRecord> photos) {
    final rows = <(DateTime, Widget)>[];
    for (final item in outboxItems) {
      final matchesFilter = switch (_filter) {
        _ContributionFilter.all => true,
        _ContributionFilter.queued => item.status == OutboxStatus.queued,
        _ContributionFilter.failed => item.status == OutboxStatus.rejected,
      };
      if (!matchesFilter) continue;
      rows.add((item.createdAt, _buildOutboxRow(item)));
    }
    for (final photo in photos) {
      final matchesFilter = switch (_filter) {
        _ContributionFilter.all => true,
        _ContributionFilter.queued =>
          photo.status == EvidencePhotoStatus.queued || photo.status == EvidencePhotoStatus.uploading,
        _ContributionFilter.failed => photo.status == EvidencePhotoStatus.failed,
      };
      if (!matchesFilter) continue;
      rows.add((photo.createdAt, _buildPhotoRow(photo)));
    }
    rows.sort((a, b) => b.$1.compareTo(a.$1));
    return [for (final r in rows) r.$2];
  }

  Widget _buildOutboxRow(OutboxItem item) {
    final body = _decode(item.payload);
    final receipt = !item.isVerification && item.status == OutboxStatus.sent
        ? ReportReceipt.tryParse(item.result, expectedClientEventId: item.id)
        : null;
    final remote = receipt != null ? _remoteStatuses[receipt.reportId] : null;
    final hazardType = remote?.hazardType ?? _parseHazardType(body['hazard_type']);
    final timeLabel = _formatDateTime(item.createdAt);

    final (icon, iconBg, title) = item.isVerification
        ? (
            body['result'] == VerificationResult.cleared.apiValue ? AppIcons.check : AppIcons.flag,
            AppColors.brandPrimary,
            body['result'] == VerificationResult.cleared.apiValue
                ? 'Xác thực · Đã hết'
                : 'Xác thực · Vẫn còn',
          )
        : switch (hazardType) {
            HazardType.pothole => (AppIcons.pothole, AppColors.hazardPothole, 'Ổ gà'),
            HazardType.flood => (AppIcons.flood, AppColors.hazardFlood, 'Ngập nước'),
            HazardType.roadwork =>
              (AppIcons.construction, AppColors.hazardConstruction, 'Công trình'),
            HazardType.unknown => (AppIcons.unknown, AppColors.hazardUnknown, 'Chưa rõ loại'),
          };

    final Widget pill = switch (item.status) {
      OutboxStatus.queued when widget.contributions.waitingForLogin => const AppPill(
          label: 'Chờ đăng nhập',
          icon: AppIcons.clock,
          color: AppColors.statusPending,
          background: AppColors.statusPendingSoft,
        ),
      OutboxStatus.queued when isServerBusy(widget.contributions) => const AppPill(
          label: 'Máy chủ đang bận',
          icon: AppIcons.clock,
          color: AppColors.statusPending,
          background: AppColors.statusPendingSoft,
        ),
      OutboxStatus.queued => const AppPill(
          label: 'Chờ gửi · offline',
          icon: AppIcons.wifiOff,
          color: AppColors.textSecondary,
          background: AppColors.bgCanvas,
        ),
      OutboxStatus.rejected => const AppPill(
          label: 'Bị từ chối',
          icon: AppIcons.alert,
          color: AppColors.statusActive,
          background: AppColors.statusActiveSoft,
        ),
      OutboxStatus.sent when item.isVerification => const AppPill(
          label: 'Đã ghi nhận',
          icon: AppIcons.check,
          color: AppColors.statusResolved,
          background: AppColors.statusResolvedSoft,
        ),
      OutboxStatus.sent => _sentReportBadge(receipt, remote),
    };

    final content = Container(
      padding: const EdgeInsets.all(AppSpace.s12),
      decoration: BoxDecoration(
        color: AppColors.bgSurface,
        borderRadius: BorderRadius.circular(AppRadius.lg),
      ),
      child: Row(
        children: [
          Container(
            width: 40,
            height: 40,
            alignment: Alignment.center,
            decoration: BoxDecoration(color: iconBg, shape: BoxShape.circle),
            child: AppIcon(icon, size: 20, color: AppColors.textOnColor),
          ),
          const SizedBox(width: AppSpace.s12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: AppText.bodyStrong.copyWith(color: AppColors.textPrimary),
                ),
                const SizedBox(height: 4),
                Wrap(
                  spacing: AppSpace.s8,
                  runSpacing: AppSpace.s4,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    Text(timeLabel, style: AppText.caption.copyWith(color: AppColors.textSecondary)),
                    FittedBox(fit: BoxFit.scaleDown, child: pill),
                  ],
                ),
              ],
            ),
          ),
        ],
      ),
    );

    if (receipt == null || widget.photoService == null) return content;
    return GestureDetector(
      onTap: () => EvidencePhotoScreen.push(
        context,
        reportEventId: item.id,
        reportId: receipt.reportId,
        hazardType: hazardType,
        submittedAt: item.createdAt,
        photoService: widget.photoService!,
      ),
      child: content,
    );
  }

  Widget _sentReportBadge(ReportReceipt? receipt, RemoteReportStatus? remote) {
    final eligible = remote?.eligibleForAlert ?? receipt?.eligibleForAlert ?? false;
    final eligibility = remote?.eligibility ?? receipt?.eligibility;
    if (eligible) {
      return const AppStatusBadge(HazardStatus.active, label: 'Đang cảnh báo');
    }
    if (eligibility == 'ineligible') {
      return const AppPill(
        label: 'Không đủ điều kiện',
        color: AppColors.textSecondary,
        background: AppColors.bgCanvas,
      );
    }
    return const AppPill(
      label: 'Chờ người khác xác nhận',
      icon: AppIcons.clock,
      color: AppColors.statusPending,
      background: AppColors.statusPendingSoft,
    );
  }

  Widget _buildPhotoRow(EvidencePhotoRecord photo) {
    final shortRef = photo.reportId != null
        ? _short(photo.reportId!)
        : _short(photo.reportEventId);
    final timeLabel = _formatDateTime(photo.createdAt);

    final Widget pill = switch (photo.status) {
      EvidencePhotoStatus.pendingReview => const AppPill(
          label: 'Chờ duyệt',
          icon: AppIcons.clock,
          color: AppColors.statusPending,
          background: AppColors.statusPendingSoft,
        ),
      EvidencePhotoStatus.queued => const AppPill(
          label: 'Chờ gửi',
          icon: AppIcons.clock,
          color: AppColors.textSecondary,
          background: AppColors.bgCanvas,
        ),
      EvidencePhotoStatus.uploading => const AppPill(
          label: 'Đang tải...',
          icon: AppIcons.upload,
          color: AppColors.brandPrimary,
          background: AppColors.brandPrimarySoft,
        ),
      EvidencePhotoStatus.failed => const AppPill(
          label: 'Tải ảnh lỗi · Thử lại',
          icon: AppIcons.refresh,
          color: AppColors.statusActive,
          background: AppColors.statusActiveSoft,
        ),
    };

    final row = Container(
      padding: const EdgeInsets.all(AppSpace.s12),
      decoration: BoxDecoration(
        color: AppColors.bgSurface,
        borderRadius: BorderRadius.circular(AppRadius.lg),
      ),
      child: Row(
        children: [
          Container(
            width: 40,
            height: 40,
            alignment: Alignment.center,
            decoration: const BoxDecoration(
              color: AppColors.brandPrimary,
              shape: BoxShape.circle,
            ),
            child: const AppIcon(AppIcons.image, size: 20, color: AppColors.textOnColor),
          ),
          const SizedBox(width: AppSpace.s12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Ảnh cho $shortRef',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: AppText.bodyStrong.copyWith(color: AppColors.textPrimary),
                ),
                const SizedBox(height: 4),
                Wrap(
                  spacing: AppSpace.s8,
                  runSpacing: AppSpace.s4,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    Text(timeLabel, style: AppText.caption.copyWith(color: AppColors.textSecondary)),
                    FittedBox(fit: BoxFit.scaleDown, child: pill),
                  ],
                ),
              ],
            ),
          ),
        ],
      ),
    );

    if (photo.status != EvidencePhotoStatus.failed || widget.photoService == null) {
      return row;
    }
    return GestureDetector(
      onTap: () => widget.photoService!.retryPhoto(photo.id),
      child: row,
    );
  }

  String _formatDateTime(DateTime utc) {
    final local = utc.toLocal();
    final today = _now().toLocal();
    final yesterday = today.subtract(const Duration(days: 1));
    final clock =
        '${local.hour.toString().padLeft(2, '0')}:${local.minute.toString().padLeft(2, '0')}';
    if (local.year == today.year && local.month == today.month && local.day == today.day) {
      return 'Hôm nay $clock';
    }
    if (local.year == yesterday.year &&
        local.month == yesterday.month &&
        local.day == yesterday.day) {
      return 'Hôm qua $clock';
    }
    return '${local.day.toString().padLeft(2, '0')}/${local.month.toString().padLeft(2, '0')}';
  }

  static HazardType _parseHazardType(Object? raw) => switch (raw) {
        'pothole' => HazardType.pothole,
        'flood' => HazardType.flood,
        'roadwork' => HazardType.roadwork,
        _ => HazardType.unknown,
      };

  static Map<String, Object?> _decode(String payload) {
    try {
      final decoded = jsonDecode(payload);
      return decoded is Map<String, Object?> ? decoded : const {};
    } on FormatException {
      return const {};
    }
  }

  static String _short(String id) => id.length > 8 ? id.substring(0, 8) : id;
}

class _StatCard extends StatelessWidget {
  const _StatCard({required this.value, required this.label});

  final String value;
  final String label;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: AppSpace.s12, vertical: AppSpace.s12),
      decoration: BoxDecoration(
        color: AppColors.bgSurface,
        borderRadius: BorderRadius.circular(AppRadius.lg),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(value, style: AppText.titleL.copyWith(color: AppColors.brandPrimary)),
          const SizedBox(height: 2),
          Text(
            label,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: AppText.caption.copyWith(color: AppColors.textSecondary),
          ),
        ],
      ),
    );
  }
}
