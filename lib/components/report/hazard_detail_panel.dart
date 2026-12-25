import 'package:geolocator/geolocator.dart';
import 'package:material_ui/material_ui.dart';

import '../../models/p1_hazard_models.dart';
import '../../models/p1_route_models.dart';
import '../../services/contributions/contribution.dart';
import '../../services/contributions/contribution_repository.dart';
import '../../services/demo/demo_trip.dart';
import '../../services/radar/geofence_engine.dart';
import '../../ui/widgets/app_toast.dart';
import '../../ui/widgets/hazard_detail_sheet.dart';
import '../../ui/widgets/hazard_marker.dart' as ui;
import '../../ui/widgets/app_status_badge.dart';
import '../demo/demo_trip_widgets.dart';
import 'report_receipt.dart';

/// Connects the UI kit [HazardDetailSheet] to live [EnrichedHazard] data and
/// [ContributionRepository] voting.
///
/// Reflects the persisted outbox state for the hazard's verification vote so
/// reopening the sheet still shows whether the vote was recorded, queued
/// offline, waiting on a busy server, waiting for sign-in, or rejected.
class HazardDetailPanel extends StatefulWidget {
  const HazardDetailPanel({
    super.key,
    required this.hazard,
    required this.contributions,
    required this.dataMode,
    this.userLocation,
    this.currentPosition,
    this.now,
    this.onVoteFinished,
  });

  final EnrichedHazard hazard;
  final ContributionRepository contributions;
  final String dataMode;
  final GeoPoint? userLocation;
  final Position? currentPosition;
  final DateTime Function()? now;

  /// Optional callback fired after a vote attempt finishes (used mainly by tests
  /// or callers that want to react to the resulting [OutboxItem]).
  final ValueChanged<OutboxItem?>? onVoteFinished;

  static Future<void> show(
    BuildContext context, {
    required EnrichedHazard hazard,
    required ContributionRepository contributions,
    required String dataMode,
    GeoPoint? userLocation,
    Position? currentPosition,
    DateTime Function()? now,
  }) {
    return showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (_) => HazardDetailPanel(
        hazard: hazard,
        contributions: contributions,
        dataMode: dataMode,
        userLocation: userLocation,
        currentPosition: currentPosition,
        now: now,
      ),
    );
  }

  /// Finds the most recent verification outbox item for [hazardId].
  static OutboxItem? latestVerificationItem(
    ContributionRepository repository,
    String hazardId,
  ) {
    final targetPath = '/api/v1/hazards/${Uri.encodeComponent(hazardId)}/verifications';
    OutboxItem? latest;
    for (final item in repository.items) {
      if (item.path != targetPath) continue;
      if (latest == null || !item.createdAt.isBefore(latest.createdAt)) {
        latest = item;
      }
    }
    return latest;
  }

  @override
  State<HazardDetailPanel> createState() => _HazardDetailPanelState();
}

class _HazardDetailPanelState extends State<HazardDetailPanel> {
  bool _submitting = false;
  String? _lastVoteEventId;

  DateTime _nowUtc() => (widget.now ?? DateTime.now)().toUtc();

  Future<void> _submitVote(VerificationResult result) async {
    if (_submitting) return;
    if (DemoTrip.isSampleHazard(widget.hazard.id)) {
      showSampleHazardVoteToast(context);
      return;
    }
    setState(() => _submitting = true);

    final eventId = newEventId();
    _lastVoteEventId = eventId;
    final pos = widget.currentPosition;
    final fallbackLoc = widget.userLocation ?? widget.hazard.location;

    await widget.contributions.enqueue(
      Contribution.verification(
        id: eventId,
        hazardId: widget.hazard.id,
        result: result,
        dataMode: widget.dataMode,
        latitude: pos?.latitude ?? fallbackLoc.latitude,
        longitude: pos?.longitude ?? fallbackLoc.longitude,
        accuracyM: pos?.accuracy,
        observedAt: _nowUtc(),
      ),
    );

    if (!mounted) return;
    setState(() => _submitting = false);

    final item = findOutboxItem(widget.contributions, eventId);
    widget.onVoteFinished?.call(item);

    switch (item?.status) {
      case OutboxStatus.sent:
        final receipt = VerificationReceipt.tryParse(
          item!.result,
          expectedClientEventId: eventId,
        );
        if (receipt != null && receipt.isCounted) {
          showAppToast(
            context,
            type: AppToastType.success,
            title: 'Đã ghi nhận phiếu của bạn',
            message: 'Cảm ơn! Điểm này đã được cập nhật',
          );
        } else if (receipt != null && receipt.needsReview) {
          showAppToast(
            context,
            type: AppToastType.info,
            title: 'Đã nhận phiếu · chờ xem xét',
            message: receipt.reasonSummaryVi != null
                ? 'Phiếu chưa được tính (${receipt.reasonSummaryVi}).'
                : 'Phiếu đang chờ xem xét.',
          );
        } else if (receipt != null) {
          showAppToast(
            context,
            type: AppToastType.error,
            title: 'Phiếu không được tính',
            message: receipt.reasonSummaryVi != null
                ? 'Lý do: ${receipt.reasonSummaryVi}.'
                : 'Máy chủ không tính phiếu này.',
          );
        } else {
          showAppToast(
            context,
            type: AppToastType.info,
            title: 'Đã gửi phiếu',
            message: 'Chưa đọc được biên nhận chi tiết từ máy chủ.',
          );
        }
      case OutboxStatus.rejected:
        showAppToast(
          context,
          type: AppToastType.error,
          title: 'Chưa gửi được phiếu',
          message: 'Bấm lại Vẫn còn / Đã hết để thử lại',
        );
      case OutboxStatus.queued || null:
        final serverBusy = isServerBusy(widget.contributions);
        showAppToast(
          context,
          type: serverBusy ? AppToastType.info : AppToastType.offline,
          title: 'Đã lưu phiếu trên máy',
          message: widget.contributions.waitingForLogin
              ? 'Sẽ gửi sau khi đăng nhập lại.'
              : serverBusy
                  ? 'Máy chủ đang bận · sẽ tự gửi lại sau.'
                  : 'Đang offline · sẽ tự gửi khi có mạng',
        );
    }
  }

  @override
  Widget build(BuildContext context) {
    final hazard = widget.hazard;
    return ListenableBuilder(
      listenable: widget.contributions,
      builder: (context, _) {
        final now = _nowUtc();
        final voteItem = (_lastVoteEventId != null
                ? findOutboxItem(widget.contributions, _lastVoteEventId!)
                : null) ??
            HazardDetailPanel.latestVerificationItem(widget.contributions, hazard.id);

        final (voteSummary, voteError) = _describeVoteState(
          voteItem,
          widget.contributions,
          now,
        );

        final uiType = _mapType(hazard.category);
        final verified = !hazard.isUnverified;
        final (badgeStatus, badgeLabel) = _mapStatus(hazard);
        final hasStats = hazard.confidenceScore != null || hazard.lastObservedAt != null;
        final (confidenceLabel, confidenceValue) = _mapConfidence(hazard.confidenceScore);
        final (updatedValue, updatedSuffix) = _formatUpdated(hazard.lastObservedAt, now);

        final photos = <ImageProvider>[
          for (final photo in hazard.photos)
            if (!photo.isExpired(now))
              photo.isBundledAsset
                  ? AssetImage(photo.assetPath)
                  : NetworkImage(photo.url),
        ];

        final subtitle = _buildSubtitle(hazard, widget.userLocation);

        return SafeArea(
          top: false,
          child: SingleChildScrollView(
            child: HazardDetailSheet(
              type: uiType,
              title: _titleFor(hazard, verified: verified),
              subtitle: subtitle,
              status: badgeStatus,
              statusLabel: badgeLabel,
              verified: verified,
              showMarker: !hasStats || !verified,
              showStats: hasStats,
              confidenceLabel: confidenceLabel,
              confidence: confidenceValue,
              confirmations: '—',
              confirmationsWindow: 'chưa rõ',
              updated: updatedValue,
              updatedSuffix: updatedSuffix,
              photos: photos,
              question: _questionFor(hazard.category),
              footnote: _footnoteFor(hazard, now, verified: verified),
              voteSummary: voteSummary,
              voteError: voteError,
              voting: _submitting,
              onStillThere: () => _submitVote(VerificationResult.stillPresent),
              onGone: () => _submitVote(VerificationResult.cleared),
            ),
          ),
        );
      },
    );
  }

  static (String?, String?) _describeVoteState(
    OutboxItem? item,
    ContributionRepository repository,
    DateTime now,
  ) {
    if (item == null) return (null, null);
    switch (item.status) {
      case OutboxStatus.sent:
        if (now.difference(item.createdAt) < const Duration(hours: 24)) {
          final receipt = VerificationReceipt.tryParse(
            item.result,
            expectedClientEventId: item.id,
          );
          if (receipt != null && !receipt.isCounted) {
            final reason = receipt.reasonSummaryVi;
            if (receipt.needsReview) {
              return (
                reason != null
                    ? 'Phiếu đang chờ xem xét ($reason)'
                    : 'Phiếu đang chờ xem xét',
                null,
              );
            }
            return (
              null,
              reason != null
                  ? 'Phiếu trước không được tính: $reason.'
                  : 'Phiếu trước không được máy chủ tính.',
            );
          }
          if (receipt != null) {
            return ('Bạn đã bỏ phiếu cho điểm này hôm nay', null);
          }
          return ('Bạn đã gửi phiếu · chưa rõ kết quả tính điểm', null);
        }
        return (null, null);
      case OutboxStatus.queued:
        if (repository.waitingForLogin) {
          return ('Bạn đã bỏ phiếu · chờ đăng nhập để gửi', null);
        }
        if (isServerBusy(repository)) {
          return ('Bạn đã bỏ phiếu · máy chủ đang bận, sẽ tự gửi lại', null);
        }
        return ('Bạn đã bỏ phiếu · chờ gửi khi có mạng', null);
      case OutboxStatus.rejected:
        return (
          null,
          'Chưa gửi được phiếu (${item.result ?? 'REJECTED'}). Bấm lại Vẫn còn / Đã hết để thử lại.',
        );
    }
  }

  static ui.HazardType _mapType(HazardCategory category) => switch (category) {
        HazardCategory.pothole => ui.HazardType.pothole,
        HazardCategory.flood => ui.HazardType.flood,
        HazardCategory.roadwork => ui.HazardType.construction,
        HazardCategory.unknown => ui.HazardType.unknown,
      };

  static (HazardStatus, String?) _mapStatus(EnrichedHazard hazard) {
    if (hazard.isDisputed) return (HazardStatus.pending, 'Đang tranh chấp');
    return switch (hazard.status.toLowerCase()) {
      'resolved' || 'cleared' => (HazardStatus.resolved, null),
      'expired' => (HazardStatus.expired, null),
      _ => hazard.isUnverified
          ? (HazardStatus.pending, null)
          : (HazardStatus.active, null),
    };
  }

  static String _titleFor(EnrichedHazard hazard, {required bool verified}) {
    return switch (hazard.category) {
      HazardCategory.pothole => verified
          ? (hazard.severity.toLowerCase() == 'high' ? 'Ổ gà lớn' : 'Ổ gà')
          : 'Ổ gà vừa được báo',
      HazardCategory.flood =>
        verified ? 'Đoạn đường ngập' : 'Đoạn ngập vừa được báo',
      HazardCategory.roadwork =>
        verified ? 'Công trình trên đường' : 'Rào chắn thi công',
      HazardCategory.unknown => 'Sự cố chưa rõ loại',
    };
  }

  static String _buildSubtitle(EnrichedHazard hazard, GeoPoint? userLocation) {
    final locationLabel = (hazard.roadRef != null && hazard.roadRef!.trim().isNotEmpty)
        ? hazard.roadRef!.trim()
        : '${hazard.location.latitude.toStringAsFixed(4)}, ${hazard.location.longitude.toStringAsFixed(4)}';
    if (userLocation == null) return locationLabel;
    final meters = GeofenceEngine.haversineMeters(
      userLocation.latitude,
      userLocation.longitude,
      hazard.location.latitude,
      hazard.location.longitude,
    );
    final distanceText = meters < 1000
        ? '${meters.round()}\u00A0m'
        : '${(meters / 1000).toStringAsFixed(1).replaceAll('.', ',')}\u00A0km';
    return '$locationLabel · cách\u00A0$distanceText';
  }

  static (String, double) _mapConfidence(double? score) {
    if (score == null) return ('—', 0);
    final clamped = score.clamp(0.0, 100.0);
    final label = clamped >= 70
        ? 'Cao'
        : (clamped >= 40 ? 'Trung bình' : 'Thấp');
    return (label, clamped / 100.0);
  }

  static (String, String) _formatUpdated(DateTime? lastObservedAt, DateTime now) {
    if (lastObservedAt == null) return ('—', 'chưa rõ');
    final diff = now.difference(lastObservedAt.toUtc());
    if (diff.inSeconds < 60) return ('Vừa xong', '');
    if (diff.inMinutes < 60) return ('${diff.inMinutes} phút', 'trước');
    if (diff.inHours < 24) return ('${diff.inHours} giờ', 'trước');
    return ('${diff.inDays} ngày', 'trước');
  }

  static String _questionFor(HazardCategory category) => switch (category) {
        HazardCategory.pothole => 'Bạn vừa đi qua? Điểm này còn không?',
        HazardCategory.flood => 'Bạn vừa đi qua? Đoạn này còn ngập không?',
        HazardCategory.roadwork => 'Bạn vừa đi qua? Công trình này còn không?',
        HazardCategory.unknown => 'Bạn vừa đi qua? Sự cố này còn không?',
      };

  static String _footnoteFor(
    EnrichedHazard hazard,
    DateTime now, {
    required bool verified,
  }) {
    final expiresAt = hazard.expiresAt?.toUtc();
    if (expiresAt != null) {
      if (!expiresAt.isAfter(now)) return 'Đã quá hạn bằng chứng.';
      final local = expiresAt.toLocal();
      final hh = local.hour.toString().padLeft(2, '0');
      final mm = local.minute.toString().padLeft(2, '0');
      final dd = local.day.toString().padLeft(2, '0');
      final mo = local.month.toString().padLeft(2, '0');
      return 'Hạn bằng chứng: đến $hh:$mm ngày $dd/$mo.';
    }
    return switch (hazard.category) {
      HazardCategory.pothole => verified
          ? 'Tự hết hạn sau 7 ngày nếu không ai xác nhận lại.'
          : 'Hạn bằng chứng: 7 ngày từ lần ghi nhận.',
      HazardCategory.roadwork => 'Hạn bằng chứng: 3 ngày từ lần ghi nhận.',
      HazardCategory.flood => 'Hạn bằng chứng: 6 giờ từ lần ghi nhận.',
      HazardCategory.unknown => 'Hạn bằng chứng: 1 ngày từ lần ghi nhận.',
    };
  }
}
