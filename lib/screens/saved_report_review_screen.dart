import 'dart:async';
import 'dart:convert';
import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:latlong2/latlong.dart';
import 'package:material_ui/material_ui.dart';
import '../components/report/report_receipt.dart';
import '../config/streeteye_env.dart';
import '../services/adapters/supabase_anon_session_provider.dart';
import '../services/contributions/contribution.dart';
import '../services/contributions/contribution_repository.dart';
import '../ui/theme/app_colors.dart';
import '../ui/theme/app_spacing.dart';
import '../ui/theme/app_text.dart';
import '../ui/widgets/app_banner.dart';
import '../ui/widgets/app_button.dart';
import '../ui/widgets/app_chip.dart';
import '../ui/widgets/app_icon.dart';
import '../ui/widgets/app_top_bar.dart';
import '../ui/widgets/report_location.dart';
import '../ui/widgets/trip_status.dart';
import 'email_sign_in_screen.dart';

/// Stages of reviewing and sending a locally saved weak-GPS report draft.
enum SavedReportStage {
  offline,
  needsLogin,
  confirmLocation,
  sending,
  sent,
  deferred,
}

/// Guided flow for reviewing a weak-GPS report draft after riding when
/// offline mode, expired login, and GPS inaccuracy overlap.
///
/// Always displays the original coordinates, timestamp, and accuracy recorded
/// when the rider tapped "Báo", never the device's current GPS position.
class SavedReportReviewScreen extends StatefulWidget {
  const SavedReportReviewScreen({
    super.key,
    required this.draft,
    required this.contributions,
    this.emailAuth,
    this.streetLabel,
    this.initialHazardType,
    this.initialStage,
    this.isOnlineOverride,
    this.isSessionExpiredOverride,
    this.onCheckConnectivity,
    this.onRelogin,
    this.onBackToMap,
    this.tileUrlTemplate = StreetEyeEnv.defaultTileUrlTemplate,
    this.disableNetworkTiles = false,
    this.now,
  });

  static Future<void> push(
    BuildContext context, {
    required BumpCandidate draft,
    required ContributionRepository contributions,
    EmailOtpAuthClient? emailAuth,
    HazardType? initialHazardType,
    bool? isOnlineOverride,
    bool? isSessionExpiredOverride,
    VoidCallback? onBackToMap,
    String tileUrlTemplate = StreetEyeEnv.defaultTileUrlTemplate,
    bool disableNetworkTiles = false,
  }) {
    return Navigator.of(context).push<void>(
      MaterialPageRoute(
        builder: (routeCtx) => SavedReportReviewScreen(
          draft: draft,
          contributions: contributions,
          emailAuth: emailAuth,
          initialHazardType: initialHazardType,
          isOnlineOverride: isOnlineOverride,
          isSessionExpiredOverride: isSessionExpiredOverride,
          onBackToMap: onBackToMap,
          tileUrlTemplate: tileUrlTemplate,
          disableNetworkTiles: disableNetworkTiles,
        ),
      ),
    );
  }

  final BumpCandidate draft;
  final ContributionRepository contributions;
  final EmailOtpAuthClient? emailAuth;
  final String? streetLabel;
  final HazardType? initialHazardType;
  final SavedReportStage? initialStage;
  final bool? isOnlineOverride;
  final bool? isSessionExpiredOverride;
  final Future<bool> Function()? onCheckConnectivity;
  final Future<bool> Function(BuildContext context)? onRelogin;
  final VoidCallback? onBackToMap;
  final String tileUrlTemplate;
  final bool disableNetworkTiles;
  final DateTime Function()? now;

  @override
  State<SavedReportReviewScreen> createState() => _SavedReportReviewScreenState();
}

class _SavedReportReviewScreenState extends State<SavedReportReviewScreen> {
  late SavedReportStage _stage;
  late bool _isOnline;
  late bool _sessionExpired;
  HazardType? _chosenType;
  bool _checkingConnection = false;
  bool _reloginedThisFlow = false;
  ReportReceipt? _receipt;
  String? _inlineError;
  String? _statusDetailOverride;

  DateTime _now() => (widget.now ?? DateTime.now)();

  @override
  void initState() {
    super.initState();
    _isOnline = widget.isOnlineOverride ?? true;
    _sessionExpired =
        widget.isSessionExpiredOverride ?? widget.contributions.waitingForLogin;
    _chosenType = widget.initialHazardType;
    _stage = widget.initialStage ?? _resolveEntryStage();
    if (widget.initialStage == null && widget.isOnlineOverride == null) {
      unawaited(_syncConnectivitySilently());
    }
  }

  SavedReportStage _resolveEntryStage() {
    if (!_isOnline) return SavedReportStage.offline;
    if (_sessionExpired) return SavedReportStage.needsLogin;
    return SavedReportStage.confirmLocation;
  }

  Future<bool> _probeOnline() async {
    if (widget.isOnlineOverride != null) return widget.isOnlineOverride!;
    if (widget.onCheckConnectivity != null) {
      return widget.onCheckConnectivity!();
    }
    try {
      final results = await Connectivity().checkConnectivity();
      return !results.contains(ConnectivityResult.none);
    } on Object {
      return _isOnline;
    }
  }

  Future<void> _syncConnectivitySilently() async {
    final online = await _probeOnline();
    if (!mounted || online == _isOnline) return;
    setState(() {
      _isOnline = online;
      if (_stage == SavedReportStage.offline ||
          _stage == SavedReportStage.needsLogin ||
          _stage == SavedReportStage.confirmLocation) {
        _stage = _resolveEntryStage();
      }
    });
  }

  Future<void> _checkConnection() async {
    if (_checkingConnection) return;
    setState(() {
      _checkingConnection = true;
      _inlineError = null;
      _statusDetailOverride = null;
    });
    final online = await _probeOnline();
    if (!mounted) return;
    setState(() {
      _checkingConnection = false;
      _isOnline = online;
      if (online) {
        _stage = _sessionExpired
            ? SavedReportStage.needsLogin
            : SavedReportStage.confirmLocation;
      } else {
        _inlineError = 'Thiết bị vẫn chưa có mạng. Bản lưu vẫn được giữ an toàn.';
      }
    });
  }

  Future<void> _handleRelogin() async {
    setState(() {
      _inlineError = null;
      _statusDetailOverride = null;
    });
    if (widget.onRelogin != null) {
      final ok = await widget.onRelogin!(context);
      if (!mounted) return;
      if (ok) {
        setState(() {
          _sessionExpired = false;
          _reloginedThisFlow = true;
          _stage = SavedReportStage.confirmLocation;
        });
      }
      return;
    }

    final auth = widget.emailAuth;
    if (auth == null) {
      setState(() => _inlineError = 'Chưa cấu hình đăng nhập email trên bản build này.');
      return;
    }
    final expectedUserId = auth.currentUserId;
    final verified = await EmailSignInFlow.show(
      context,
      auth: auth,
      queuedCount: widget.contributions.count(OutboxStatus.queued).clamp(1, 999),
      initialEmail: auth.currentEmail,
      expectedUserId: expectedUserId,
      preferredMode: !auth.isAnonymous ? OtpFlowMode.existingAccount : null,
      title: 'Đăng nhập lại để gửi báo cáo',
    );
    if (!mounted || verified == null) return;
    final switched = verified.accountSwitched ||
        (expectedUserId != null && verified.session.userId != expectedUserId);
    if (switched) {
      setState(() {
        _inlineError =
            'Đã chuyển sang tài khoản khác. Bản lưu của tài khoản cũ vẫn giữ trên máy và không gửi bằng tài khoản mới.';
      });
      return;
    }
    setState(() {
      _sessionExpired = false;
      _reloginedThisFlow = true;
      _stage = SavedReportStage.confirmLocation;
    });
  }

  HazardType? _lockedHazardType(OutboxItem? item) {
    if (item == null) return null;
    try {
      final decoded = jsonDecode(item.payload);
      if (decoded is! Map) return null;
      return switch (decoded['hazard_type']) {
        'pothole' => HazardType.pothole,
        'flood' => HazardType.flood,
        'roadwork' => HazardType.roadwork,
        'unknown' => HazardType.unknown,
        _ => null,
      };
    } on FormatException {
      return null;
    }
  }

  static String _typeLabel(HazardType type) => switch (type) {
        HazardType.pothole => 'Ổ gà',
        HazardType.flood => 'Ngập nước',
        HazardType.roadwork => 'Công trình',
        HazardType.unknown => 'Khác',
      };

  Future<void> _confirmAndSend() async {
    final existing = findOutboxItem(widget.contributions, widget.draft.id);
    final chosen = _lockedHazardType(existing) ?? _chosenType;
    if (chosen == null) return;

    setState(() {
      _chosenType = chosen;
      _stage = SavedReportStage.sending;
      _inlineError = null;
      _statusDetailOverride = null;
    });

    if (existing != null) {
      await widget.contributions.flush();
    } else {
      await widget.contributions.confirmManualDraft(
        widget.draft.id,
        hazardType: chosen,
      );
    }

    if (!mounted) return;
    final item = findOutboxItem(widget.contributions, widget.draft.id);
    if (item == null) {
      setState(() {
        _stage = SavedReportStage.confirmLocation;
        _inlineError = 'Không tìm thấy bản lưu để gửi.';
      });
      return;
    }

    switch (item.status) {
      case OutboxStatus.sent:
        setState(() {
          _receipt = ReportReceipt.tryParse(
            item.result,
            expectedClientEventId: widget.draft.id,
          );
          _stage = SavedReportStage.sent;
        });
      case OutboxStatus.queued:
        if (widget.contributions.waitingForLogin) {
          setState(() {
            _sessionExpired = true;
            _stage = SavedReportStage.needsLogin;
          });
        } else if (isServerBusy(widget.contributions)) {
          setState(() {
            _stage = SavedReportStage.confirmLocation;
            _inlineError =
                'Máy chủ đang bận. Bản lưu vẫn trên máy để thử gửi lại.';
          });
        } else {
          setState(() {
            _isOnline = false;
            _statusDetailOverride =
                'Bản lưu vẫn ở trên máy. Khi có mạng, bạn có thể thử gửi lại.';
            _stage = SavedReportStage.offline;
          });
        }
      case OutboxStatus.rejected:
        setState(() {
          _stage = SavedReportStage.confirmLocation;
          _inlineError =
              'Máy chủ từ chối báo cáo (${item.result ?? "REJECTED"}).';
        });
    }
  }

  void _defer() {
    setState(() {
      _inlineError = null;
      _stage = SavedReportStage.deferred;
    });
  }

  void _reopen() {
    setState(() {
      _inlineError = null;
      _stage = _resolveEntryStage();
    });
  }

  void _finish() {
    if (widget.onBackToMap != null) {
      widget.onBackToMap!();
      return;
    }
    Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context) {
    final existingItem = findOutboxItem(widget.contributions, widget.draft.id);
    final lockedType = _lockedHazardType(existingItem);
    final selectedType = lockedType ?? _chosenType;
    final (title, statusWidget, showChips, footer) = _buildStageContent(
      existingItem: existingItem,
      lockedType: lockedType,
      selectedType: selectedType,
    );
    return Scaffold(
      backgroundColor: AppColors.bgCanvas,
      appBar: AppTopBar(
        title: title,
        onBack: _stage == SavedReportStage.sending ? null : _finish,
      ),
      body: Column(
        children: [
          Expanded(
            child: ListView(
              padding: const EdgeInsets.all(AppSpace.s16),
              children: [
                statusWidget,
                const SizedBox(height: AppSpace.s16),
                ReportLocation(
                  street: widget.streetLabel ?? _coordLabel(widget.draft),
                  when: _whenLabel(widget.draft.observedAt),
                  accuracy: _accuracyLabel(widget.draft.accuracyM),
                  map: _SavedLocationMap(
                    latitude: widget.draft.latitude,
                    longitude: widget.draft.longitude,
                    accuracyM: widget.draft.accuracyM,
                    tileUrlTemplate: widget.tileUrlTemplate,
                    disableNetworkTiles: widget.disableNetworkTiles,
                  ),
                ),
                if (showChips) ...[
                  const SizedBox(height: AppSpace.s16),
                  Text(
                    lockedType != null
                        ? 'Loại đã chốt: ${_typeLabel(lockedType)}'
                        : 'Loại điểm nguy hiểm',
                    style: AppText.bodyStrong.copyWith(color: AppColors.textPrimary),
                  ),
                  const SizedBox(height: AppSpace.s4),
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
                          selected: selectedType == type,
                          onTap: lockedType != null
                              ? null
                              : () => setState(() => _chosenType = type),
                        ),
                    ],
                  ),
                  if (lockedType != null) ...[
                    const SizedBox(height: AppSpace.s4),
                    Text(
                      'Báo cáo đã vào hàng đợi nên không đổi loại được nữa.',
                      style: AppText.caption.copyWith(color: AppColors.textSecondary),
                    ),
                  ],
                ],
                if (_inlineError != null) ...[
                  const SizedBox(height: AppSpace.s12),
                  AppBanner(type: AppBannerType.error, message: _inlineError!),
                ],
              ],
            ),
          ),
          _buildFooter(footer),
        ],
      ),
    );
  }

  (String, Widget, bool, Widget) _buildStageContent({
    required OutboxItem? existingItem,
    required HazardType? lockedType,
    required HazardType? selectedType,
  }) {
    final isQueued = existingItem?.status == OutboxStatus.queued;
    switch (_stage) {
      case SavedReportStage.offline:
        final detail = _statusDetailOverride ??
            (_sessionExpired
                ? 'Bản lưu vẫn ở trên máy. Khi có mạng, bạn cần đăng nhập lại.'
                : (isQueued
                    ? 'Báo cáo đã vào hàng đợi và sẽ tự gửi khi có mạng lại.'
                    : 'Bản lưu vẫn ở trên máy. Khi có mạng, bạn có thể gửi báo cáo.'));
        return (
          isQueued ? 'Đang chờ gửi' : 'Báo cáo chưa gửi',
          TripStatus(
            type: TripStatusType.warning,
            title: isQueued ? 'Đang chờ mạng để gửi' : 'Vẫn mất mạng',
            detail: detail,
          ),
          false,
          Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              SizedBox(
                width: double.infinity,
                child: AppButton(
                  label: 'Kiểm tra kết nối',
                  icon: AppIcons.refresh,
                  loading: _checkingConnection,
                  onPressed: _checkConnection,
                ),
              ),
              const SizedBox(height: AppSpace.s12),
              SizedBox(
                width: double.infinity,
                child: AppButton(
                  label: 'Để sau',
                  variant: AppButtonVariant.secondary,
                  onPressed: _defer,
                ),
              ),
            ],
          ),
        );

      case SavedReportStage.needsLogin:
        return (
          isQueued ? 'Đang chờ gửi' : 'Báo cáo chưa gửi',
          const TripStatus(
            type: TripStatusType.info,
            title: 'Đã có mạng · Hết phiên',
            detail:
                'Đăng nhập lại bằng tài khoản đã lưu báo cáo. Báo cáo chưa được gửi.',
          ),
          false,
          Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              SizedBox(
                width: double.infinity,
                child: AppButton(
                  label: 'Đăng nhập lại',
                  icon: AppIcons.user,
                  onPressed: _handleRelogin,
                ),
              ),
              const SizedBox(height: AppSpace.s12),
              SizedBox(
                width: double.infinity,
                child: AppButton(
                  label: 'Để sau',
                  variant: AppButtonVariant.secondary,
                  onPressed: _defer,
                ),
              ),
            ],
          ),
        );

      case SavedReportStage.confirmLocation:
        final waitingRetry = lockedType != null;
        return (
          waitingRetry ? 'Đang chờ gửi' : 'Kiểm tra vị trí',
          TripStatus(
            type: TripStatusType.info,
            title: waitingRetry
                ? 'Đã chốt loại · đang chờ gửi'
                : (_reloginedThisFlow ? 'Đã đăng nhập lại' : 'Đã sẵn sàng gửi'),
            detail: waitingRetry
                ? 'Loại báo cáo (${_typeLabel(lockedType)}) đã được khoá khi bấm gửi trước đó.'
                : 'Vị trí trên bản đồ được ghi lúc bạn báo. Chỉ gửi nếu đúng địa điểm.',
          ),
          true,
          Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                waitingRetry
                    ? 'Bấm thử gửi lại hoặc chọn “Để sau”.'
                    : (selectedType == null
                        ? 'Chọn một loại trước khi gửi báo cáo.'
                        : 'Sai vị trí? Chọn “Để sau” để giữ bản lưu.'),
                style: AppText.caption.copyWith(color: AppColors.textSecondary),
                textAlign: TextAlign.center,
              ),
              const SizedBox(height: AppSpace.s12),
              SizedBox(
                width: double.infinity,
                child: AppButton(
                  label: waitingRetry ? 'Thử gửi lại' : 'Xác nhận và gửi',
                  icon: waitingRetry ? AppIcons.refresh : AppIcons.upload,
                  onPressed: selectedType == null ? null : _confirmAndSend,
                ),
              ),
              const SizedBox(height: AppSpace.s12),
              SizedBox(
                width: double.infinity,
                child: AppButton(
                  label: 'Để sau',
                  variant: AppButtonVariant.secondary,
                  onPressed: _defer,
                ),
              ),
            ],
          ),
        );

      case SavedReportStage.sending:
        return (
          'Đang gửi báo cáo',
          const TripStatus(
            type: TripStatusType.info,
            title: 'Đang chờ phản hồi',
            detail: 'Bản lưu vẫn còn trên máy cho đến khi máy chủ xác nhận.',
          ),
          false,
          SizedBox(
            width: double.infinity,
            child: AppButton(
              label: 'Đang gửi...',
              loading: true,
              onPressed: () {},
            ),
          ),
        );

      case SavedReportStage.sent:
        final receipt = _receipt;
        final lowAccuracy =
            (receipt?.reasonCodes.contains('LOW_LOCATION_ACCURACY') ?? false) ||
                ((widget.draft.accuracyM ?? 0) > 30);
        final detail = lowAccuracy
            ? 'Sai số GPS vượt 30 m nên báo cáo này không dùng để phát cảnh báo.'
            : ((receipt?.needsReview ?? false)
                ? 'Báo cáo đã được ghi nhận và đang chờ cộng đồng xác nhận.'
                : 'Biên nhận hợp lệ từ máy chủ.');
        return (
          'Báo cáo đã gửi',
          TripStatus(
            type: TripStatusType.success,
            title: 'Đã nhận báo cáo',
            detail: detail,
          ),
          false,
          SizedBox(
            width: double.infinity,
            child: AppButton(
              label: widget.onBackToMap != null ? 'Về bản đồ' : 'Quay lại',
              onPressed: _finish,
            ),
          ),
        );

      case SavedReportStage.deferred:
        final String deferredAppTitle;
        final String deferredHeading;
        final String deferredDetail;
        if (isQueued) {
          deferredAppTitle = 'Đang chờ gửi';
          if (widget.contributions.waitingForLogin) {
            deferredHeading = 'Đã xếp hàng · chờ đăng nhập';
            deferredDetail =
                'Báo cáo sẽ tự gửi sau khi bạn đăng nhập lại đúng tài khoản.';
          } else if (isServerBusy(widget.contributions)) {
            deferredHeading = 'Đã xếp hàng · chờ máy chủ';
            deferredDetail =
                'Báo cáo đã vào hàng đợi và sẽ tự gửi lại khi máy chủ hoạt động.';
          } else {
            deferredHeading = 'Sẽ tự gửi khi có mạng';
            deferredDetail =
                'Báo cáo đã vào hàng đợi và sẽ tự gửi khi thiết bị có mạng lại.';
          }
        } else {
          deferredAppTitle = 'Bản lưu trên máy';
          deferredHeading = 'Chưa gửi báo cáo';
          deferredDetail =
              'Bản lưu được giữ trên thiết bị này. Bạn có thể mở lại để xem và gửi sau.';
        }
        return (
          deferredAppTitle,
          TripStatus(
            type: TripStatusType.info,
            title: deferredHeading,
            detail: deferredDetail,
          ),
          false,
          SizedBox(
            width: double.infinity,
            child: AppButton(
              label: 'Mở lại báo cáo',
              onPressed: _reopen,
            ),
          ),
        );
    }
  }

  Widget _buildFooter(Widget child) {
    final bottomPad = MediaQuery.paddingOf(context).bottom;
    return Container(
      padding: EdgeInsets.fromLTRB(
        AppSpace.s16,
        AppSpace.s12,
        AppSpace.s16,
        bottomPad > 0 ? bottomPad + AppSpace.s8 : AppSpace.s16,
      ),
      decoration: const BoxDecoration(
        color: AppColors.bgSurface,
        border: Border(top: BorderSide(color: AppColors.borderDefault)),
      ),
      child: child,
    );
  }

  String _whenLabel(DateTime utc) {
    final local = utc.toLocal();
    final today = _now().toLocal();
    final yesterday = today.subtract(const Duration(days: 1));
    final clock =
        '${local.hour.toString().padLeft(2, '0')}:${local.minute.toString().padLeft(2, '0')}';
    if (local.year == today.year &&
        local.month == today.month &&
        local.day == today.day) {
      return 'Hôm nay · $clock';
    }
    if (local.year == yesterday.year &&
        local.month == yesterday.month &&
        local.day == yesterday.day) {
      return 'Hôm qua · $clock';
    }
    return '${local.day.toString().padLeft(2, '0')}/${local.month.toString().padLeft(2, '0')} · $clock';
  }

  static String _coordLabel(BumpCandidate draft) =>
      '${draft.latitude.toStringAsFixed(5)}, ${draft.longitude.toStringAsFixed(5)}';

  static String _accuracyLabel(double? accuracyM) => accuracyM != null
      ? 'GPS yếu lúc báo. Vị trí có thể lệch ${accuracyM.round()} m.'
      : 'GPS yếu lúc báo. Vị trí có thể chưa chính xác.';
}

/// Read-only real map centered on the exact position recorded when the rider
/// tapped "Báo", with an optional accuracy circle in meters.
class _SavedLocationMap extends StatelessWidget {
  const _SavedLocationMap({
    required this.latitude,
    required this.longitude,
    required this.accuracyM,
    required this.tileUrlTemplate,
    required this.disableNetworkTiles,
  });

  final double latitude;
  final double longitude;
  final double? accuracyM;
  final String tileUrlTemplate;
  final bool disableNetworkTiles;

  @override
  Widget build(BuildContext context) {
    final center = LatLng(latitude, longitude);
    return FlutterMap(
      options: MapOptions(
        initialCenter: center,
        initialZoom: 16.5,
        interactionOptions: const InteractionOptions(
          flags: InteractiveFlag.none,
        ),
      ),
      children: [
        if (!disableNetworkTiles)
          TileLayer(
            urlTemplate: tileUrlTemplate,
            userAgentPackageName: 'vn.hcmut.streeteye',
            maxNativeZoom: 19,
            retinaMode: false,
            errorTileCallback: (_, _, _) {},
          )
        else
          const ColoredBox(
            color: AppColors.mapLand,
            child: SizedBox.expand(),
          ),
        if (accuracyM != null && accuracyM! > 0)
          CircleLayer(
            circles: [
              CircleMarker(
                point: center,
                radius: accuracyM!,
                useRadiusInMeter: true,
                color: AppColors.brandRoute.withValues(alpha: 0.14),
                borderColor: AppColors.brandRoute.withValues(alpha: 0.45),
                borderStrokeWidth: 1.5,
              ),
            ],
          ),
      ],
    );
  }
}
