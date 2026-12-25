import 'dart:async';
import 'package:material_ui/material_ui.dart';
import 'package:geolocator/geolocator.dart';
import '../../screens/contributions_screen.dart';
import '../../screens/email_sign_in_screen.dart';
import '../../screens/post_ride_review_screen.dart';
import '../../screens/profile_screen.dart';
import '../../screens/trips_screen.dart';
import '../../services/adapters/p2_hooks.dart';
import '../../services/adapters/supabase_anon_session_provider.dart';
import '../../services/auth/api_session.dart';
import '../../services/contributions/contribution.dart';
import '../../services/demo/demo_trip.dart';
import '../../services/offline/streeteye_api.dart';
import '../../services/photos/photo_upload_service.dart';
import '../../services/preferences/app_preferences.dart';
import '../../services/radar/radar_models.dart';
import '../../services/trips/trip_history_store.dart';
import '../../state/navigation_controller.dart';
import '../../ui/widgets/app_toast.dart';
import '../demo/demo_trip_widgets.dart';
import 'hazard_detail_panel.dart';
import 'post_pass_verification_card.dart';
import 'quick_report_controller.dart';
import 'quick_report_sheet.dart';
import 'report_receipt.dart';

/// Fills [P2IntegrationHooks] with the report, verification, and tab screens:
/// - `onQuickFlagPressed`: 1-tap Quick Flag with 4-second countdown and send
///   status (TASK-07).
/// - `verificationBarBuilder`: "Vẫn còn / Đã hết" card after passing a hazard,
///   with a toast for sent / saved offline / rejected.
/// - `postRideTabBuilder`: post-ride review to confirm or skip bumps, send
///   manual weak-GPS drafts, edit unknown report types, and attach photos.
/// - `onHazardTap`: hazard detail panel with live stats, approved photos, and
///   persistent vote status.
/// - `tripsTabBuilder`, `contributionsTabBuilder`, `profileTabBuilder`:
///   primary 4-tab layout when [tripHistory] is supplied.
P2IntegrationHooks buildReportHooks(
  NavigationController controller, {
  EmailOtpAuthClient? emailAuth,
  StreetEyeApi? api,
  SessionProvider? sessions,
  PhotoUploadService? photoService,
  TripHistoryStore? tripHistory,
  AppPreferences? preferences,
  Future<void> Function()? onSignOut,
}) {
  return P2IntegrationHooks(
    onQuickFlagPressed: (context, position, dataMode) =>
        _openQuickReport(context, controller, position, dataMode, emailAuth: emailAuth),
    verificationBarBuilder: (context, hazard) {
      if (hazard == null) return const SizedBox.shrink();
      return PostPassVerificationCard(
        key: ValueKey(hazard.id),
        hazard: hazard,
        onVote: (result) => _votePostPass(context, controller, hazard, result),
        onDismiss: controller.clearRecentlyPassedHazard,
      );
    },
    postRideTabBuilder: (context, contributions) => PostRideReviewScreen(
      contributions: contributions,
      api: api,
      sessions: sessions,
      emailAuth: emailAuth,
      photoService: photoService,
      tileUrlTemplate: controller.env.tileUrlTemplate,
    ),
    onHazardTap: (context, hazard) => HazardDetailPanel.show(
      context,
      hazard: hazard,
      contributions: controller.contributions,
      dataMode: controller.env.dataMode,
      userLocation: controller.userLocation,
      currentPosition: controller.currentPosition,
    ),
    tripsTabBuilder: tripHistory == null
        ? null
        : (context, onStartTrip) => TripsScreen(
              tripHistory: tripHistory,
              contributions: controller.contributions,
              onStartTrip: onStartTrip,
              api: api,
              sessions: sessions,
              emailAuth: emailAuth,
              photoService: photoService,
              tileUrlTemplate: controller.env.tileUrlTemplate,
            ),
    contributionsTabBuilder: tripHistory == null
        ? null
        : (context, contributions) => ContributionsScreen(
              contributions: contributions,
              api: api,
              sessions: sessions,
              emailAuth: emailAuth,
              photoService: photoService,
              onSignInTap: emailAuth == null
                  ? null
                  : () => _signInFromTab(context, controller, emailAuth),
            ),
    profileTabBuilder: tripHistory == null
        ? null
        : (context) => ListenableBuilder(
              listenable: Listenable.merge([controller, controller.contributions]),
              builder: (context, _) => ProfileScreen(
                voiceAlertsEnabled: controller.audioEnabled,
                hazardAlertsEnabled: controller.hazardAlertsEnabled,
                onVoiceAlertsChanged: controller.setAudioEnabled,
                onHazardAlertsChanged: controller.setHazardAlertsEnabled,
                preferences: preferences ?? controller.preferences,
                accountEmail: emailAuth?.currentEmail,
                isAnonymous: emailAuth?.isAnonymous ?? true,
                queuedCount: controller.contributions.count(OutboxStatus.queued),
                onSignInTap: emailAuth == null
                    ? null
                    : () => unawaited(_signInFromTab(context, controller, emailAuth)),
                onSignOutTap: onSignOut == null
                    ? null
                    : () => unawaited(_signOutFromTab(controller, onSignOut)),
              ),
            ),
  );
}

Future<void> _signInFromTab(
  BuildContext context,
  NavigationController c,
  EmailOtpAuthClient auth,
) async {
  final expectedUserId = auth.currentUserId;
  final queuedBefore = c.contributions.count(OutboxStatus.queued);
  final verified = await EmailSignInFlow.show(
    context,
    auth: auth,
    queuedCount: queuedBefore,
    initialEmail: auth.currentEmail,
    expectedUserId: expectedUserId,
    preferredMode: !auth.isAnonymous ? OtpFlowMode.existingAccount : null,
    title: 'Đăng nhập bằng email',
  );
  if (verified == null) return;
  await c.contributions.flush();
  await c.contributions.refresh();
  if (!context.mounted) return;
  showAppToast(
    context,
    type: AppToastType.success,
    title: 'Đã đăng nhập',
    message: verified.accountSwitched
        ? 'Đã chuyển sang tài khoản ${verified.email}.'
        : 'Tài khoản ${verified.email} đã sẵn sàng.',
  );
}

Future<void> _signOutFromTab(
  NavigationController c,
  Future<void> Function() onSignOut,
) async {
  await onSignOut();
  await c.contributions.refresh();
}

Future<void> _openQuickReport(
  BuildContext context,
  NavigationController c,
  Position? position,
  String dataMode, {
  EmailOtpAuthClient? emailAuth,
}) {
  // Only a real GPS fix goes into a report. Dev simulation (QA only) has no
  // Position, so it falls back to the simulated rider location.
  final QuickReportFix? fix = position != null
      ? QuickReportFix.fromPosition(position, age: c.latestFixAge ?? Duration.zero)
      : (c.env.devSimulationEnabled
          ? QuickReportFix(latitude: c.userLocation.latitude, longitude: c.userLocation.longitude)
          : null);

  return QuickReportSheet.show(
    context,
    controller: QuickReportController(
      repository: c.contributions,
      fix: fix,
      dataMode: dataMode,
      isOffline: c.isEffectivelyOffline,
      gpsSignalWeak: c.isGpsWeak,
      isSessionExpired: c.contributions.waitingForLogin,
      tripId: c.activeTripId,
    ),
    onSavedDraft: () {
      if (!context.mounted) return;
      showAppToast(
        context,
        type: AppToastType.info,
        title: 'Đã lưu tạm · Chưa gửi',
        message: 'Xem lại ở tab Chuyến đi để gửi.',
        duration: const Duration(seconds: 4),
      );
    },
    onRelogin: () {
      if (emailAuth == null) {
        c.contributions.flush();
        return;
      }
      _reloginAndFlush(context, c, emailAuth);
    },
  );
}

Future<void> _reloginAndFlush(
  BuildContext context,
  NavigationController c,
  EmailOtpAuthClient auth,
) async {
  final expectedUserId = auth.currentUserId;
  final queuedBefore = c.contributions.count(OutboxStatus.queued);
  final verified = await EmailSignInFlow.show(
    context,
    auth: auth,
    queuedCount: queuedBefore,
    initialEmail: auth.currentEmail,
    expectedUserId: expectedUserId,
    preferredMode: !auth.isAnonymous ? OtpFlowMode.existingAccount : null,
    title: 'Đăng nhập lại để gửi báo cáo',
  );
  if (verified == null || !context.mounted) return;

  final switched = verified.accountSwitched ||
      (expectedUserId != null && verified.session.userId != expectedUserId);
  await c.contributions.flush();
  if (!context.mounted) return;

  if (switched) {
    showAppToast(
      context,
      type: AppToastType.info,
      title: 'Đã chuyển tài khoản',
      message: 'Báo cáo của tài khoản cũ vẫn lưu trên máy và không gửi bằng tài khoản mới.',
      duration: const Duration(seconds: 4),
    );
    return;
  }

  final queuedAfter = c.contributions.count(OutboxStatus.queued);
  if (queuedBefore > 0 && queuedAfter == 0) {
    showAppToast(
      context,
      type: AppToastType.success,
      title: 'Đã đăng nhập',
      message: 'Báo cáo bạn bấm lúc nãy đã được gửi',
    );
    return;
  }

  showAppToast(
    context,
    type: AppToastType.success,
    title: 'Đã đăng nhập',
    message: queuedAfter > 0
        ? (isServerBusy(c.contributions)
            ? 'Máy chủ đang bận · báo cáo sẽ tự gửi lại sau.'
            : 'Báo cáo đã sẵn sàng gửi khi có mạng.')
        : 'Tài khoản ${verified.email} đã sẵn sàng.',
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
  if (DemoTrip.isSampleHazard(hazard.id)) {
    showSampleHazardVoteToast(context);
    return;
  }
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
      final receipt = VerificationReceipt.tryParse(
        item!.result,
        expectedClientEventId: eventId,
      );
      if (receipt != null && receipt.isCounted) {
        showAppToast(
          context,
          type: AppToastType.success,
          title: 'Đã ghi nhận · cảm ơn bạn',
          message: 'Phiếu "$label" đã được tính.',
        );
      } else if (receipt != null && receipt.needsReview) {
        showAppToast(
          context,
          type: AppToastType.info,
          title: 'Đã nhận phiếu · chờ xem xét',
          message: receipt.reasonSummaryVi != null
              ? 'Phiếu "$label" chưa được tính (${receipt.reasonSummaryVi}).'
              : 'Phiếu "$label" đang chờ xem xét.',
        );
      } else if (receipt != null) {
        showAppToast(
          context,
          type: AppToastType.error,
          title: 'Phiếu không được tính',
          message: receipt.reasonSummaryVi != null
              ? 'Lý do: ${receipt.reasonSummaryVi}.'
              : 'Máy chủ không tính phiếu "$label" này.',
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
