import 'dart:async';
import 'dart:convert';
import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:material_ui/material_ui.dart';
import '../components/report/report_receipt.dart';
import '../config/streeteye_env.dart';
import '../services/adapters/supabase_anon_session_provider.dart';
import '../services/auth/api_session.dart';
import '../services/contributions/contribution.dart';
import '../services/contributions/contribution_repository.dart';
import '../services/monitoring/app_monitor.dart';
import '../services/offline/streeteye_api.dart';
import '../services/photos/photo_upload_service.dart';
import '../ui/theme/app_colors.dart';
import '../ui/theme/app_spacing.dart';
import '../ui/theme/app_text.dart';
import '../ui/widgets/app_banner.dart';
import '../ui/widgets/app_button.dart';
import '../ui/widgets/app_chip.dart';
import '../ui/widgets/app_icon.dart';
import '../ui/widgets/app_top_bar.dart';
import '../ui/widgets/bump_card.dart';
import '../ui/widgets/trip_status.dart';
import 'evidence_photo_screen.dart';
import 'saved_report_review_screen.dart';

/// Post-ride review screen to confirm/skip accelerometer bumps, classify and
/// send weak-GPS manual drafts, update `unknown` quick reports within the edit
/// window, and attach optional evidence photos.
class PostRideReviewScreen extends StatefulWidget {
  const PostRideReviewScreen({
    super.key,
    required this.contributions,
    this.tripId,
    this.api,
    this.sessions,
    this.emailAuth,
    this.photoService,
    this.connectivity,
    this.isOnlineOverride,
    this.onBack,
    this.onDone,
    this.onBackToMap,
    this.tileUrlTemplate = StreetEyeEnv.defaultTileUrlTemplate,
    this.disableNetworkTiles = false,
    this.now,
  });

  final ContributionRepository contributions;

  /// Optional trip filter when opened from a specific trip card.
  final String? tripId;
  final StreetEyeApi? api;
  final SessionProvider? sessions;
  final EmailOtpAuthClient? emailAuth;
  final PhotoUploadService? photoService;
  final Stream<List<ConnectivityResult>>? connectivity;
  final bool? isOnlineOverride;
  final VoidCallback? onBack;
  final VoidCallback? onDone;
  final VoidCallback? onBackToMap;
  final String tileUrlTemplate;
  final bool disableNetworkTiles;
  final DateTime Function()? now;

  @override
  State<PostRideReviewScreen> createState() => _PostRideReviewScreenState();
}

class _PostRideReviewScreenState extends State<PostRideReviewScreen> {
  final Map<String, (BumpCandidate, BumpCardState)> _handled = {};
  final Map<String, HazardType> _draftChoices = {};
  final Set<String> _busyIds = {};
  final Set<String> _tripBumpIds = {};
  final Map<String, RemoteReportStatus> _remoteStatuses = {};
  final Map<String, String> _editErrors = {};
  final Map<String, String> _editSuccess = {};
  final Set<String> _editingReportIds = {};

  StreamSubscription<List<ConnectivityResult>>? _connSub;
  bool _isOnline = true;
  int _editWindowSeconds = ApiClientConfig.defaultEditWindowSeconds;
  bool _loadedConfig = false;

  ContributionRepository get _repo => widget.contributions;
  DateTime _currentTime() => (widget.now ?? DateTime.now)().toUtc();

  bool get _effectiveOnline => widget.isOnlineOverride ?? _isOnline;

  @override
  void initState() {
    super.initState();
    _initConnectivity();
    _repo.addListener(_onRepoChanged);
    unawaited(_loadTripBumps());
    unawaited(_loadConfigAndStatuses());
  }

  void _initConnectivity() {
    if (widget.isOnlineOverride != null) {
      _isOnline = widget.isOnlineOverride!;
      return;
    }
    if (widget.connectivity == null && widget.api == null) return;
    final stream = widget.connectivity ?? Connectivity().onConnectivityChanged;
    _connSub = stream.listen(
      (results) {
        final online = !results.contains(ConnectivityResult.none);
        if (mounted && _isOnline != online) {
          setState(() => _isOnline = online);
        }
      },
      onError: (_) {},
    );
  }

  void _onRepoChanged() {
    if (widget.tripId != null) {
      unawaited(_loadTripBumps());
    }
    if (widget.api != null && widget.sessions != null) {
      unawaited(_refreshUnknownStatuses());
    }
  }

  Future<void> _loadTripBumps() async {
    final tripId = widget.tripId;
    if (tripId == null) return;
    final scoped = await _repo.bumpsForTrip(tripId);
    if (!mounted) return;
    setState(() {
      _tripBumpIds
        ..clear()
        ..addAll(scoped.map((b) => b.id));
    });
  }

  Future<void> _loadConfigAndStatuses() async {
    final api = widget.api;
    if (api == null || !_effectiveOnline) return;
    if (!_loadedConfig) {
      _loadedConfig = true;
      try {
        final cfg = await api.fetchConfig();
        if (mounted) {
          setState(() => _editWindowSeconds = cfg.reportTypeEditWindowSeconds);
        }
      } on Object {
        // Keep default 1800 s when config cannot be fetched.
      }
    }
    await _refreshUnknownStatuses();
  }

  Future<void> _refreshUnknownStatuses() async {
    final api = widget.api;
    final sessions = widget.sessions;
    if (api == null || sessions == null || !_effectiveOnline) return;
    final ApiSession? session;
    try {
      session = await sessions.current();
    } on SessionUnavailableException {
      return;
    }
    if (session == null) return;

    for (final item in _repo.items) {
      if (item.isVerification || item.status != OutboxStatus.sent) continue;
      final body = _decode(item.payload);
      if (body['hazard_type'] != 'unknown') continue;
      final receipt = ReportReceipt.tryParse(item.result, expectedClientEventId: item.id);
      if (receipt == null || _remoteStatuses.containsKey(receipt.reportId)) continue;
      try {
        final res = await api.getReportStatus(receipt.reportId, session.accessToken);
        if (!res.accepted) continue;
        final parsed = RemoteReportStatus.tryParse(res.body);
        if (parsed != null && mounted) {
          setState(() => _remoteStatuses[receipt.reportId] = parsed);
        }
      } on Object {
        // Ignore transient status fetch failures here; user can still attempt edit.
      }
    }
  }

  Future<void> _confirmBump(BumpCandidate bump) =>
      _handle(bump, BumpCardState.sent, () => _repo.confirmBump(bump.id));

  Future<void> _confirmDraft(BumpCandidate bump) {
    final chosen = _draftChoices[bump.id];
    if (chosen == null) return Future.value();
    return _handle(
      bump,
      BumpCardState.sent,
      () => _repo.confirmManualDraft(bump.id, hazardType: chosen),
    );
  }

  Future<void> _skip(BumpCandidate bump) =>
      _handle(bump, BumpCardState.skipped, () => _repo.dismissBump(bump.id));

  Future<void> _handle(
    BumpCandidate bump,
    BumpCardState outcome,
    Future<void> Function() action,
  ) async {
    if (_busyIds.contains(bump.id) || _handled.containsKey(bump.id)) return;
    setState(() => _busyIds.add(bump.id));
    try {
      await action();
      AppMonitor.tripReviewDecided(confirmed: outcome == BumpCardState.sent);
      if (!mounted) return;
      setState(() => _handled[bump.id] = (bump, outcome));
    } finally {
      if (mounted) setState(() => _busyIds.remove(bump.id));
    }
  }

  Future<void> _patchReportType({
    required String reportId,
    required HazardType hazardType,
  }) async {
    final api = widget.api;
    final sessions = widget.sessions;
    if (api == null || sessions == null) return;
    if (!_effectiveOnline) {
      setState(() => _editErrors[reportId] = 'Cần có mạng để sửa loại báo cáo.');
      return;
    }

    setState(() {
      _editingReportIds.add(reportId);
      _editErrors.remove(reportId);
      _editSuccess.remove(reportId);
    });

    try {
      var session = await sessions.current();
      if (session == null) {
        if (mounted) {
          setState(() => _editErrors[reportId] = 'Cần đăng nhập lại để sửa loại báo cáo.');
        }
        return;
      }

      var response = await api.patchReportType(reportId, hazardType, session.accessToken);
      if (response.statusCode == 401) {
        final fresh = await sessions.current(refresh: true);
        if (fresh != null && fresh.userId == session.userId) {
          session = fresh;
          response = await api.patchReportType(reportId, hazardType, session.accessToken);
        }
      }

      if (!mounted) return;
      if (response.accepted) {
        final parsed = ReportClassificationResponse.tryParse(response.body);
        final prev = _remoteStatuses[reportId];
        if (parsed != null) {
          setState(() {
            _remoteStatuses[reportId] = RemoteReportStatus(
              reportId: parsed.reportId,
              clientEventId: prev?.clientEventId ?? '',
              hazardType: parsed.hazardType,
              originalHazardType: parsed.originalHazardType,
              eligibility: parsed.eligibility,
              eligibleForAlert: prev?.eligibleForAlert ?? false,
              hazardId: parsed.hazardId,
              editableUntil: parsed.editableUntil,
              correctedAt: parsed.correctedAt,
              photos: prev?.photos ?? const [],
            );
            _editSuccess[reportId] = 'Đã cập nhật loại: ${_typeLabel(parsed.hazardType)}.';
          });
        } else {
          setState(() => _editSuccess[reportId] = 'Đã cập nhật loại: ${_typeLabel(hazardType)}.');
        }
      } else if (response.errorCode == 'EDIT_WINDOW_CLOSED') {
        final minutes = (_editWindowSeconds / 60).round();
        setState(() => _editErrors[reportId] = 'Đã hết thời gian sửa loại ($minutes phút sau khi gửi).');
      } else if (response.errorCode == 'REPORT_ALREADY_CLASSIFIED') {
        setState(() => _editErrors[reportId] = 'Báo cáo này đã được phân loại trước đó.');
        unawaited(_refreshOneStatus(reportId, session.accessToken));
      } else if (response.canRetry) {
        setState(() => _editErrors[reportId] = 'Máy chủ đang bận. Vui lòng thử lại sau.');
      } else {
        setState(() => _editErrors[reportId] =
            'Không cập nhật được loại (${response.errorCode ?? "HTTP ${response.statusCode}"}).');
      }
    } on Object {
      if (mounted) {
        setState(() => _editErrors[reportId] = 'Mất kết nối khi cập nhật loại. Thử lại khi có mạng.');
      }
    } finally {
      if (mounted) setState(() => _editingReportIds.remove(reportId));
    }
  }

  Future<void> _refreshOneStatus(String reportId, String accessToken) async {
    final api = widget.api;
    if (api == null) return;
    try {
      final res = await api.getReportStatus(reportId, accessToken);
      if (!res.accepted) return;
      final parsed = RemoteReportStatus.tryParse(res.body);
      if (parsed != null && mounted) {
        setState(() => _remoteStatuses[reportId] = parsed);
      }
    } on Object {
      // Ignore refresh failure.
    }
  }

  void _openPhotos(OutboxItem item, ReportReceipt receipt, HazardType hazardType) {
    final photoService = widget.photoService;
    if (photoService == null) return;
    unawaited(
      EvidencePhotoScreen.push(
        context,
        reportEventId: item.id,
        reportId: receipt.reportId,
        hazardType: hazardType,
        submittedAt: item.createdAt,
        photoService: photoService,
      ),
    );
  }

  @override
  void dispose() {
    _repo.removeListener(_onRepoChanged);
    unawaited(_connSub?.cancel());
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final showTripTitle = widget.tripId != null || widget.onBack != null;
    final listenables = <Listenable>[_repo, ?widget.photoService];
    return Scaffold(
      backgroundColor: AppColors.bgCanvas,
      appBar: AppTopBar(
        title: showTripTitle ? 'Báo cáo nhanh' : 'Xem lại chuyến đi',
        onBack: widget.onBack,
      ),
      body: ListenableBuilder(
        listenable: Listenable.merge(listenables),
        builder: (context, _) {
          final bumps = _bumpRows();
          final reports = _reportItems();
          final queued = _repo.count(OutboxStatus.queued);

          return Column(
            children: [
              Expanded(
                child: ListView(
                  padding: const EdgeInsets.all(AppSpace.s16),
                  children: [
                    if (showTripTitle) ...[
                      Text(
                        'Kiểm tra lại báo cáo khi đã dừng xe.',
                        style: AppText.bodySmall.copyWith(color: AppColors.textSecondary),
                      ),
                      const SizedBox(height: AppSpace.s16),
                    ],
                    if (queued > 0) ...[
                      _buildQueueBanner(queued),
                      const SizedBox(height: AppSpace.s16),
                    ],
                    Text(
                      'Lần xóc cần xem lại',
                      style: AppText.titleM.copyWith(color: AppColors.textPrimary),
                    ),
                    const SizedBox(height: AppSpace.s12),
                    if (bumps.isEmpty)
                      const _EmptyCard(
                        title: 'Không có lần xóc nào cần xem lại.',
                        detail:
                            'Khi cảm biến ghi nhận xe xóc mạnh trong chuyến đi, bạn xác nhận hoặc bỏ qua ở đây.',
                      )
                    else ...[
                      const AppBanner(
                        type: AppBannerType.info,
                        message:
                            'Dữ liệu xóc và bản nháp GPS yếu chỉ rời khỏi máy sau khi bạn xác nhận.',
                      ),
                      const SizedBox(height: AppSpace.s12),
                      for (final (bump, state) in bumps) ...[
                        _isManualDraft(bump)
                            ? _buildManualDraftCard(bump, state)
                            : BumpCard(
                                state: state,
                                title: _bumpTitle(bump),
                                subtitle: _bumpSubtitle(bump),
                                note: state == BumpCardState.sent ? _sentNote(bump.id) : null,
                                onConfirm: _busyIds.contains(bump.id) ? null : () => _confirmBump(bump),
                                onSkip: _busyIds.contains(bump.id) ? null : () => _skip(bump),
                              ),
                        const SizedBox(height: AppSpace.s12),
                      ],
                    ],
                    const SizedBox(height: AppSpace.s8),
                    Text(
                      'Báo cáo và xác thực',
                      style: AppText.titleM.copyWith(color: AppColors.textPrimary),
                    ),
                    const SizedBox(height: AppSpace.s12),
                    if (reports.isEmpty)
                      const _EmptyCard(
                        title: 'Chưa có báo cáo nào.',
                        detail:
                            'Báo nhanh và phiếu "Vẫn còn / Đã hết" trong chuyến đi sẽ hiện trạng thái gửi ở đây.',
                      )
                    else
                      for (final item in reports) ...[
                        _buildReportEntry(item),
                        const SizedBox(height: AppSpace.s8),
                      ],
                  ],
                ),
              ),
              if (widget.onDone != null || widget.onBack != null)
                Container(
                  padding: EdgeInsets.fromLTRB(
                    AppSpace.s16,
                    AppSpace.s12,
                    AppSpace.s16,
                    MediaQuery.paddingOf(context).bottom > 0
                        ? MediaQuery.paddingOf(context).bottom + AppSpace.s8
                        : AppSpace.s16,
                  ),
                  decoration: const BoxDecoration(
                    color: AppColors.bgSurface,
                    border: Border(top: BorderSide(color: AppColors.borderDefault)),
                  ),
                  child: SizedBox(
                    width: double.infinity,
                    child: AppButton(
                      label: 'Xong',
                      onPressed: widget.onDone ?? widget.onBack,
                    ),
                  ),
                ),
            ],
          );
        },
      ),
    );
  }

  bool _isManualDraft(BumpCandidate bump) => bump.isManualDraft || bump.peakG <= 0;

  Widget _buildManualDraftCard(BumpCandidate bump, BumpCardState state) {
    final time = _clock(bump.observedAt);
    final accM = bump.accuracyM?.round();
    final gpsLine = accM != null
        ? 'Chưa gửi vì GPS yếu. Vị trí có thể lệch $accM m.'
        : 'Chưa gửi vì GPS yếu. Vị trí có thể chưa chính xác.';
    final selected = _draftChoices[bump.id];
    final busy = _busyIds.contains(bump.id);

    if (state != BumpCardState.pending) {
      return BumpCard(
        state: state,
        title: '$time · Báo nhanh lưu tạm',
        subtitle: state == BumpCardState.sent
            ? 'Đã chọn: ${_typeLabel(selected ?? HazardType.unknown)}'
            : 'Đã xoá bản nháp trên máy',
        note: state == BumpCardState.sent ? _sentNote(bump.id) : null,
      );
    }

    return Container(
      padding: const EdgeInsets.all(AppSpace.s16),
      decoration: BoxDecoration(
        color: AppColors.bgSurface,
        borderRadius: BorderRadius.circular(AppRadius.lg),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Container(
                width: 40,
                height: 40,
                alignment: Alignment.center,
                decoration: const BoxDecoration(
                  color: AppColors.bgCanvas,
                  shape: BoxShape.circle,
                ),
                child: const AppIcon(AppIcons.locate, size: 20, color: AppColors.textSecondary),
              ),
              const SizedBox(width: AppSpace.s12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      '$time · Báo nhanh lưu tạm',
                      style: AppText.bodyStrong.copyWith(color: AppColors.textPrimary),
                    ),
                    const SizedBox(height: 2),
                    Text(gpsLine, style: AppText.caption.copyWith(color: AppColors.textSecondary)),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: AppSpace.s12),
          Wrap(
            spacing: AppSpace.s8,
            runSpacing: 0,
            children: [
              for (final (type, label) in const [
                (HazardType.pothole, 'Ổ gà'),
                (HazardType.flood, 'Ngập nước'),
                (HazardType.roadwork, 'Công trình'),
                (HazardType.unknown, 'Khác'),
              ])
                AppChip(
                  label: label,
                  selected: selected == type,
                  onTap: busy ? null : () => setState(() => _draftChoices[bump.id] = type),
                ),
            ],
          ),
          if (selected == null) ...[
            const SizedBox(height: AppSpace.s4),
            Text(
              'Chọn một loại trước khi gửi báo cáo.',
              style: AppText.caption.copyWith(color: AppColors.textSecondary),
            ),
          ],
          const SizedBox(height: AppSpace.s4),
          Align(
            alignment: Alignment.centerLeft,
            child: TextButton.icon(
              onPressed: busy
                  ? null
                  : () => SavedReportReviewScreen.push(
                        context,
                        draft: bump,
                        contributions: _repo,
                        emailAuth: widget.emailAuth,
                        initialHazardType: selected,
                        isOnlineOverride: widget.isOnlineOverride,
                        onBackToMap: widget.onBackToMap,
                        tileUrlTemplate: widget.tileUrlTemplate,
                        disableNetworkTiles: widget.disableNetworkTiles,
                      ),
              icon: const AppIcon(AppIcons.locate, size: 16, color: AppColors.brandPrimary),
              label: Text(
                'Kiểm tra vị trí đã lưu',
                style: AppText.caption.copyWith(
                  color: AppColors.brandPrimary,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
          ),
          const SizedBox(height: AppSpace.s8),
          Row(
            children: [
              Expanded(
                child: AppButton(
                  label: 'Xoá',
                  variant: AppButtonVariant.secondary,
                  height: 44,
                  onPressed: busy ? null : () => _skip(bump),
                ),
              ),
              const SizedBox(width: AppSpace.s8),
              Expanded(
                child: AppButton(
                  label: 'Gửi báo cáo',
                  height: 44,
                  onPressed: busy || selected == null ? null : () => _confirmDraft(bump),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  /// Pending bumps plus the ones handled in this session, oldest first.
  List<(BumpCandidate, BumpCardState)> _bumpRows() {
    final filterByTrip = widget.tripId != null;
    final rows = <(BumpCandidate, BumpCardState)>[
      ..._handled.values,
      for (final b in _repo.pendingBumps)
        if (!_handled.containsKey(b.id) &&
            (!filterByTrip || _tripBumpIds.contains(b.id)))
          (b, BumpCardState.pending),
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

  Widget _buildReportEntry(OutboxItem item) {
    final body = _decode(item.payload);
    final receipt = item.status == OutboxStatus.sent && !item.isVerification
        ? ReportReceipt.tryParse(item.result, expectedClientEventId: item.id)
        : null;
    final remote = receipt != null ? _remoteStatuses[receipt.reportId] : null;
    final effectiveType = remote?.hazardType ?? _parseHazardType(body['hazard_type']);
    final isUnknownQuickReport = !item.isVerification &&
        receipt != null &&
        effectiveType == HazardType.unknown &&
        remote?.correctedAt == null;

    if (isUnknownQuickReport && widget.api != null && widget.sessions != null) {
      return _buildUnknownQuickReportCard(item, receipt, remote);
    }

    final statusCard = _buildReportStatus(item, effectiveType: effectiveType);
    final photoService = widget.photoService;
    if (receipt == null || photoService == null) {
      return statusCard;
    }

    final photoCount = photoService.photosForReport(item.id).length;
    final editSuccess = _editSuccess[receipt.reportId];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        statusCard,
        if (editSuccess != null) ...[
          const SizedBox(height: AppSpace.s4),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: AppSpace.s4),
            child: Text(
              editSuccess,
              style: AppText.caption.copyWith(color: AppColors.statusResolved),
            ),
          ),
        ],
        const SizedBox(height: AppSpace.s4),
        Align(
          alignment: Alignment.centerRight,
          child: TextButton.icon(
            onPressed: () => _openPhotos(item, receipt, effectiveType),
            icon: const AppIcon(AppIcons.camera, size: 16, color: AppColors.brandPrimary),
            label: Text(
              photoCount > 0 ? 'Ảnh chứng cứ ($photoCount/5)' : 'Thêm ảnh chứng cứ',
              style: AppText.caption.copyWith(
                color: AppColors.brandPrimary,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildUnknownQuickReportCard(
    OutboxItem item,
    ReportReceipt receipt,
    RemoteReportStatus? remote,
  ) {
    final reportId = receipt.reportId;
    final deadline = remote?.editableUntil ??
        item.createdAt.add(Duration(seconds: _editWindowSeconds));
    final expired = !_currentTime().isBefore(deadline);
    final online = _effectiveOnline;
    final busy = _editingReportIds.contains(reportId);
    final canEdit = online && !expired && !busy;
    final minutes = (_editWindowSeconds / 60).round();
    final photoCount = widget.photoService?.photosForReport(item.id).length ?? 0;

    return Container(
      padding: const EdgeInsets.all(AppSpace.s16),
      decoration: BoxDecoration(
        color: AppColors.bgSurface,
        borderRadius: BorderRadius.circular(AppRadius.lg),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                width: 40,
                height: 40,
                alignment: Alignment.center,
                decoration: const BoxDecoration(
                  color: AppColors.bgCanvas,
                  shape: BoxShape.circle,
                ),
                child: const AppIcon(AppIcons.flag, size: 20, color: AppColors.textSecondary),
              ),
              const SizedBox(width: AppSpace.s12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      '${_clock(item.createdAt)} · Báo nhanh',
                      style: AppText.bodyStrong.copyWith(color: AppColors.textPrimary),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      'Đã gửi · Chưa rõ loại',
                      style: AppText.caption.copyWith(color: AppColors.textSecondary),
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: AppSpace.s12),
          Text(
            'Bạn đã thấy gì?',
            style: AppText.bodyStrong.copyWith(color: AppColors.textPrimary),
          ),
          const SizedBox(height: AppSpace.s4),
          Wrap(
            spacing: AppSpace.s8,
            runSpacing: 0,
            children: [
              for (final (type, label) in const [
                (HazardType.pothole, 'Ổ gà'),
                (HazardType.flood, 'Ngập'),
                (HazardType.roadwork, 'Công trình'),
              ])
                AppChip(
                  label: label,
                  selected: false,
                  onTap: canEdit
                      ? () => _patchReportType(reportId: reportId, hazardType: type)
                      : null,
                ),
            ],
          ),
          const SizedBox(height: AppSpace.s4),
          if (!online)
            Text(
              'Cần có mạng để sửa loại báo cáo (trong $minutes phút sau khi gửi).',
              style: AppText.caption.copyWith(color: AppColors.statusPending),
            )
          else if (expired)
            Text(
              'Đã hết hạn $minutes phút để sửa loại báo cáo này.',
              style: AppText.caption.copyWith(color: AppColors.textSecondary),
            )
          else
            Text(
              busy ? 'Đang cập nhật loại báo cáo...' : 'Chọn một loại để cập nhật báo cáo này.',
              style: AppText.caption.copyWith(color: AppColors.textSecondary),
            ),
          if (_editErrors[reportId] != null) ...[
            const SizedBox(height: AppSpace.s8),
            AppBanner(type: AppBannerType.error, message: _editErrors[reportId]!),
          ],
          if (widget.photoService != null) ...[
            const SizedBox(height: AppSpace.s4),
            Align(
              alignment: Alignment.centerRight,
              child: TextButton.icon(
                onPressed: () => _openPhotos(item, receipt, HazardType.unknown),
                icon: const AppIcon(AppIcons.camera, size: 16, color: AppColors.brandPrimary),
                label: Text(
                  photoCount > 0 ? 'Ảnh chứng cứ ($photoCount/5)' : 'Thêm ảnh chứng cứ',
                  style: AppText.caption.copyWith(
                    color: AppColors.brandPrimary,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildReportStatus(OutboxItem item, {HazardType? effectiveType}) {
    final kind = _kindLabel(item, effectiveType: effectiveType);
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
      time,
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
            ? 'Server đã nhận (chờ duyệt)'
            : 'Server đã nhận';
      case OutboxStatus.rejected:
        return 'Server từ chối (${item.result ?? "REJECTED"}) — không tự gửi lại.';
    }
  }

  static String _kindLabel(OutboxItem item, {HazardType? effectiveType}) {
    final body = _decode(item.payload);
    if (item.isVerification) {
      return body['result'] == VerificationResult.cleared.apiValue
          ? 'Xác thực · Đã hết'
          : 'Xác thực · Vẫn còn';
    }
    if (body['source'] == 'sensor_confirmed') return 'Lần xóc đã xác nhận';
    final type = effectiveType ?? _parseHazardType(body['hazard_type']);
    return 'Báo nhanh · ${_typeLabel(type)}';
  }

  static HazardType _parseHazardType(Object? raw) => switch (raw) {
        'pothole' => HazardType.pothole,
        'flood' => HazardType.flood,
        'roadwork' => HazardType.roadwork,
        _ => HazardType.unknown,
      };

  static String _typeLabel(HazardType type) => switch (type) {
        HazardType.pothole => 'Ổ gà',
        HazardType.flood => 'Ngập nước',
        HazardType.roadwork => 'Công trình',
        HazardType.unknown => 'Chưa rõ loại',
      };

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
