import 'dart:async';
import 'dart:convert';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';
import 'package:streeteye_test/components/navigation/route_status_banner.dart';
import 'package:streeteye_test/components/navigation/turn_landmark_card.dart';
import 'package:streeteye_test/components/report/quick_report_controller.dart';
import 'package:streeteye_test/components/report/quick_report_sheet.dart';
import 'package:streeteye_test/screens/saved_report_review_screen.dart';
import 'package:streeteye_test/services/auth/api_session.dart';
import 'package:streeteye_test/services/contributions/contribution.dart';
import 'package:streeteye_test/services/contributions/contribution_repository.dart';
import 'package:streeteye_test/services/offline/local_db.dart';
import 'package:streeteye_test/services/offline/route_sync_service.dart';
import 'package:streeteye_test/services/offline/streeteye_api.dart';
import 'package:streeteye_test/state/landmark_card_controller.dart';
import 'package:streeteye_test/theme/streeteye_theme.dart';
import '../helpers/temp_database.dart';

class _Session implements SessionProvider {
  @override
  Future<ApiSession?> current({bool refresh = false}) async =>
      const ApiSession(userId: 'u1', accessToken: 'tok');
}

void _viewport(WidgetTester tester) {
  tester.view.physicalSize = const Size(390, 844);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
}

Future<void> _waitUntil(WidgetTester tester, bool Function() done) async {
  final deadline = DateTime.now().add(const Duration(seconds: 5));
  while (!done() && DateTime.now().isBefore(deadline)) {
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 25)));
    await tester.pump(const Duration(milliseconds: 25));
  }
  expect(done(), isTrue, reason: 'condition not reached in time');
}

BumpCandidate _weakDraft() => BumpCandidate(
      id: 'draft-weak-1',
      observedAt: DateTime.utc(2026, 12, 25, 2, 54),
      latitude: 10.77210,
      longitude: 106.65980,
      accuracyM: 48,
      headingDeg: null,
      speedKmh: null,
      peakG: 0,
      source: BumpSource.manualDraft,
    );

void main() {
  testWidgets('navigation banners show combined weak-GPS + offline + expired state', (tester) async {
    _viewport(tester);
    final landmark = LandmarkCardController();
    addTearDown(landmark.dispose);

    await tester.pumpWidget(MaterialApp(
      theme: StreetEyeTheme.light(),
      home: Scaffold(
        body: Column(
          children: [
            TurnLandmarkBanner(
              controller: landmark,
              isGpsWeak: true,
              isDataExpiredOffline: true,
            ),
            const RouteStatusBanner(
              routeDataStatus: RouteDataStatus.expired,
              isGpsWeak: true,
              isRefreshing: false,
            ),
          ],
        ),
      ),
    ));
    await tester.pump();

    expect(find.text('GPS yếu'), findsOneWidget);
    expect(find.text('Dừng nhắc rẽ và cảnh báo'), findsOneWidget);
    expect(find.text('Mất mạng'), findsOneWidget);
    expect(find.text('Dữ liệu tuyến đã hết hạn. Chờ có mạng để cập nhật.'), findsOneWidget);
    expect(find.textContaining('Tín hiệu GPS yếu'), findsNothing);
  });

  testWidgets('navigation banners show recovered GPS with saved local draft when expired', (tester) async {
    _viewport(tester);
    final landmark = LandmarkCardController();
    addTearDown(landmark.dispose);

    await tester.pumpWidget(MaterialApp(
      theme: StreetEyeTheme.light(),
      home: Scaffold(
        body: Column(
          children: [
            TurnLandmarkBanner(
              controller: landmark,
              isGpsWeak: false,
              isDataExpiredOffline: true,
            ),
            const RouteStatusBanner(
              routeDataStatus: RouteDataStatus.expired,
              isGpsWeak: false,
              isRefreshing: false,
              hasSavedDraft: true,
            ),
          ],
        ),
      ),
    ));
    await tester.pump();

    expect(find.text('Đã có GPS'), findsOneWidget);
    expect(find.text('Mất mạng · Dữ liệu hết hạn'), findsOneWidget);
    expect(find.text('Đã lưu trên máy · Chưa gửi'), findsOneWidget);
    expect(find.text('Kết thúc chuyến đi để xem lại và xác nhận vị trí.'), findsOneWidget);
  });

  testWidgets('weak-GPS quick report sheet merges offline and expired-session notice and saves locally', (tester) async {
    _viewport(tester);
    final repo = ContributionRepository(
      api: StreetEyeApi(baseUrl: 'https://api.test', client: MockClient((_) async => http.Response('{}', 503))),
      db: LocalDb(factory: databaseFactoryFfi, path: tempDatabasePath()),
      connectivity: const Stream.empty(),
      sessions: _Session(),
    );
    addTearDown(repo.dispose);
    var saved = 0;

    final controller = QuickReportController(
      repository: repo,
      fix: const QuickReportFix(latitude: 10.77, longitude: 106.66, accuracyM: 48),
      dataMode: 'demo',
      isOffline: true,
      isSessionExpired: true,
    );

    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: Builder(
          builder: (context) => TextButton(
            onPressed: () => QuickReportSheet.show(
              context,
              controller: controller,
              onSavedDraft: () => saved++,
            ),
            child: const Text('open'),
          ),
        ),
      ),
    ));
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();

    expect(find.text('Lưu tạm báo cáo?'), findsOneWidget);
    expect(find.text('GPS yếu · Có thể lệch 48 m'), findsOneWidget);
    expect(find.text('Mất mạng · Phiên đã hết hạn.'), findsOneWidget);
    expect(find.text('Cuối chuyến, đăng nhập lại và kiểm tra vị trí trước khi gửi.'), findsOneWidget);

    await tester.tap(find.text('Lưu trên máy'));
    await _waitUntil(tester, () => saved == 1);
    expect(repo.pendingBumps.single.source, BumpSource.manualDraft);
    expect(repo.items, isEmpty);
  });

  testWidgets('saved report flow walks offline -> needs login -> confirm -> sending -> accepted', (tester) async {
    _viewport(tester);
    final completer = Completer<http.Response>();
    final client = MockClient((req) => completer.future);
    final repo = ContributionRepository(
      api: StreetEyeApi(baseUrl: 'https://api.test', client: client),
      db: LocalDb(factory: databaseFactoryFfi, path: tempDatabasePath()),
      connectivity: const Stream.empty(),
      sessions: _Session(),
    );
    final draft = _weakDraft();
    addTearDown(repo.dispose);

    await tester.runAsync(() async {
      await repo.start();
      await repo.recordBump(draft);
    });

    var onlineNow = false;
    var reloginCalled = 0;

    await tester.pumpWidget(MaterialApp(
      theme: StreetEyeTheme.light(),
      home: SavedReportReviewScreen(
        draft: draft,
        contributions: repo,
        streetLabel: 'Tô Hiến Thành',
        initialHazardType: HazardType.pothole,
        isSessionExpiredOverride: true,
        onCheckConnectivity: () async => onlineNow,
        onRelogin: (_) async {
          reloginCalled++;
          return true;
        },
        now: () => DateTime.utc(2026, 12, 25, 3),
        initialStage: SavedReportStage.offline,
      ),
    ));
    await tester.pump();

    // Still offline state.
    expect(find.text('Vẫn mất mạng'), findsOneWidget);
    expect(find.text('Tô Hiến Thành'), findsOneWidget);
    expect(find.text('GPS yếu lúc báo. Vị trí có thể lệch 48 m.'), findsOneWidget);

    // Network returns -> online but expired session.
    onlineNow = true;
    await tester.tap(find.text('Kiểm tra kết nối'));
    await tester.pumpAndSettle();
    expect(find.text('Đã có mạng · Hết phiên'), findsOneWidget);

    // Sign back in -> confirm saved original location.
    await tester.tap(find.text('Đăng nhập lại'));
    await tester.pumpAndSettle();
    expect(reloginCalled, 1);
    expect(find.text('Kiểm tra vị trí'), findsOneWidget);
    expect(find.text('Đã đăng nhập lại'), findsOneWidget);
    expect(find.text('Tô Hiến Thành'), findsOneWidget);

    // Confirm and send -> stays in sending state while awaiting server response.
    await tester.tap(find.text('Xác nhận và gửi'));
    await tester.pump();
    expect(find.text('Đang gửi báo cáo'), findsOneWidget);
    expect(find.text('Đang chờ phản hồi'), findsOneWidget);
    expect(find.text('Đang gửi...'), findsOneWidget);

    // Server accepts with low location accuracy -> shows honest >30m warning.
    completer.complete(
      http.Response(
        jsonEncode({
          'report_id': 'rep-weak-1',
          'client_event_id': draft.id,
          'accepted': true,
          'eligibility': 'ineligible',
          'reason_codes': ['LOW_LOCATION_ACCURACY'],
          'eligible_for_alert': false,
        }),
        201,
      ),
    );
    await _waitUntil(tester, () => find.text('Báo cáo đã gửi').evaluate().isNotEmpty);
    await tester.pumpAndSettle();

    expect(find.text('Đã nhận báo cáo'), findsOneWidget);
    expect(find.text('Sai số GPS vượt 30 m nên báo cáo này không dùng để phát cảnh báo.'), findsOneWidget);
    expect(find.text('Về bản đồ'), findsOneWidget);
  });

  testWidgets('deferring keeps the draft locally and reopening returns to review', (tester) async {
    _viewport(tester);
    final repo = ContributionRepository(
      api: StreetEyeApi(baseUrl: 'https://api.test', client: MockClient((_) async => http.Response('{}', 503))),
      db: LocalDb(factory: databaseFactoryFfi, path: tempDatabasePath()),
      connectivity: const Stream.empty(),
      sessions: _Session(),
    );
    final draft = _weakDraft();
    addTearDown(repo.dispose);

    await tester.runAsync(() async {
      await repo.start();
      await repo.recordBump(draft);
    });

    await tester.pumpWidget(MaterialApp(
      theme: StreetEyeTheme.light(),
      home: SavedReportReviewScreen(
        draft: draft,
        contributions: repo,
        streetLabel: 'Tô Hiến Thành',
        isOnlineOverride: true,
        isSessionExpiredOverride: false,
        now: () => DateTime.utc(2026, 12, 25, 3),
      ),
    ));
    await tester.pumpAndSettle();

    await tester.tap(find.text('Để sau'));
    await tester.pumpAndSettle();
    expect(find.text('Bản lưu trên máy'), findsOneWidget);
    expect(find.text('Chưa gửi báo cáo'), findsOneWidget);
    expect(repo.pendingBumps, hasLength(1));

    await tester.tap(find.text('Mở lại báo cáo'));
    await tester.pumpAndSettle();
    expect(find.text('Kiểm tra vị trí'), findsOneWidget);
  });
}
