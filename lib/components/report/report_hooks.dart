import 'package:material_ui/material_ui.dart';
import 'package:geolocator/geolocator.dart';
import '../../screens/post_ride_review_screen.dart';
import '../../services/adapters/p2_hooks.dart';
import '../../services/contributions/contribution.dart';
import '../../services/radar/radar_models.dart';
import '../../state/navigation_controller.dart';
import '../../ui/widgets/app_toast.dart';
import 'hazard_detail_panel.dart';
import 'post_pass_verification_card.dart';
import 'quick_report_controller.dart';
import 'quick_report_sheet.dart';
import 'report_receipt.dart';

/// Fills [P2IntegrationHooks] with the report and verification screens:
/// - `onQuickFlagPressed`: 1-tap Quick Flag with 4-second countdown and send
///   status (TASK-07).
/// - `verificationBarBuilder`: "Vẫn còn / Đã hết" card after passing a hazard,
///   with a toast for sent / saved offline / rejected.
/// - `postRideTabBuilder`: post-ride review to confirm or skip bumps and see
///   what was sent (TASK-09 UI).
/// - `onHazardTap`: hazard detail panel with live stats, approved photos, and
///   persistent vote status.
P2IntegrationHooks buildReportHooks(NavigationController controller) {
  return P2IntegrationHooks(
    onQuickFlagPressed: (context, position, dataMode) =>
        _openQuickReport(context, controller, position, dataMode),
    verificationBarBuilder: (context, hazard) {
      if (hazard == null) return const SizedBox.shrink();
      return PostPassVerificationCard(
        key: ValueKey(hazard.id),
        hazard: hazard,
        onVote: (result) => _votePostPass(context, controller, hazard, result),
        onDismiss: controller.clearRecentlyPassedHazard,
      );
    },
    postRideTabBuilder: (context, contributions) => PostRideReviewScreen(contributions: contributions),
    onHazardTap: (context, hazard) => HazardDetailPanel.show(
      context,
      hazard: hazard,
      contributions: controller.contributions,
      dataMode: controller.env.dataMode,
      userLocation: controller.userLocation,
      currentPosition: controller.currentPosition,
    ),
  );
}

Future<void> _openQuickReport(
  BuildContext context,
  NavigationController c,
  Position? position,
  String dataMode,
) {
  // Only a real GPS fix goes into a report. Dev simulation (QA only) has no
  // Position, so it falls back to the simulated rider location.
  final QuickReportFix? fix = position != null
      ? QuickReportFix.fromPosition(position)
      : (c.env.devSimulationEnabled
          ? QuickReportFix(latitude: c.userLocation.latitude, longitude: c.userLocation.longitude)
          : null);

  return QuickReportSheet.show(
    context,
    controller: QuickReportController(
      repository: c.contributions,
      fix: fix,
      dataMode: dataMode,
    ),
    onSavedDraft: () {
      if (!context.mounted) return;
      showAppToast(
        context,
        type: AppToastType.info,
        title: 'Đã lưu tạm · Chưa gửi',
        message: 'Xem lại ở tab Sau chuyến để gửi.',
        duration: const Duration(seconds: 4),
      );
    },
    onRelogin: c.contributions.flush,
  );
}

/// Queues the vote through the outbox and tells the rider
/// whether it was sent, saved for later, or rejected.
Future<void> _votePostPass(
  BuildContext context,
  NavigationController c,
  HazardPoint hazard,
  VerificationResult result,
) async {
  final pos = c.currentPosition;
  final eventId = newEventId();
  c.clearRecentlyPassedHazard();
  await c.contributions.enqueue(
    Contribution.verification(
      id: eventId,
      hazardId: hazard.id,
      result: result,
      dataMode: c.env.dataMode,
      latitude: pos?.latitude ?? hazard.lat,
      longitude: pos?.longitude ?? hazard.lng,
      accuracyM: pos?.accuracy,
      observedAt: DateTime.now().toUtc(),
    ),
  );
  if (!context.mounted) return;

  final item = findOutboxItem(c.contributions, eventId);
  final label = result == VerificationResult.stillPresent ? 'Vẫn còn' : 'Đã hết';
  switch (item?.status) {
    case OutboxStatus.sent:
      showAppToast(
        context,
        type: AppToastType.success,
        title: 'Đã ghi nhận · cảm ơn bạn',
        message: 'Phiếu "$label" đã được gửi.',
      );
    case OutboxStatus.rejected:
      showAppToast(
        context,
        type: AppToastType.error,
        title: 'Chưa gửi được phiếu',
        message: 'Server từ chối (${item?.result ?? "REJECTED"}).',
      );
    case OutboxStatus.queued || null:
      final serverBusy = isServerBusy(c.contributions);
      showAppToast(
        context,
        type: serverBusy ? AppToastType.info : AppToastType.offline,
        title: 'Đã lưu phiếu trên máy',
        message: c.contributions.waitingForLogin
            ? 'Sẽ gửi sau khi đăng nhập lại.'
            : serverBusy
                ? 'Máy chủ đang bận · sẽ tự gửi lại sau.'
                : 'Đang offline · sẽ tự gửi khi có mạng.',
      );
  }
}
