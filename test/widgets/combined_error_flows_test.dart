import 'dart:async';
import 'dart:convert';
import 'package:flutter_map/flutter_map.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';
import 'package:streeteye_test/components/navigation/route_status_banner.dart';
import 'package:streeteye_test/components/navigation/turn_landmark_card.dart';
import 'package:streeteye_test/components/report/quick_report_controller.dart';
import 'package:streeteye_test/components/report/quick_report_sheet.dart';
import 'package:streeteye_test/models/p1_landmark_models.dart';
import 'package:streeteye_test/models/p1_route_models.dart';
import 'package:streeteye_test/screens/post_ride_review_screen.dart';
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

  testWidgets('banner near the destination names it instead of a turn', (tester) async {
    _viewport(tester);
    final landmark = LandmarkCardController();
    addTearDown(landmark.dispose);
    landmark.onApproachingTurn(
      const EnrichedTurnCue(
        maneuverId: 'end',
        landmarkNameVi: 'Tô Hiến Thành',
        instructionVi: 'Đến 300 Tô Hiến Thành',
        location: GeoPoint(latitude: 10.7773, longitude: 106.6647),
        approachBearing: 51,
        exitBearing: 0,
        roadName: 'Tô Hiến Thành',
        isArrival: true,
      ),
      isOffline: false,
      distanceMeters: 80,
    );

    await tester.pumpWidget(MaterialApp(
      theme: StreetEyeTheme.light(),
      home: Scaffold(body: TurnLandmarkBanner(controller: landmark)),
    ));
    await tester.pump();

    expect(find.text('80 m'), findsOneWidget);
    expect(find.text('Đến 300 Tô Hiến Thành'), findsWidgets);
    expect(find.textContaining('Chếch trái'), findsNothing);
    expect(find.byIcon(Icons.flag_rounded), findsWidgets);
  });

  testWidgets('arrival stays on the banner when GPS turns weak and the data expires', (tester) async {
    _viewport(tester);
    final landmark = LandmarkCardController();
    addTearDown(landmark.dispose);

    await tester.pumpWidget(MaterialApp(
      theme: StreetEyeTheme.light(),
      home: Scaffold(
        body: TurnLandmarkBanner(
          controller: landmark,
          destinationName: 'Trường ĐH Bách Khoa',
          isGpsWeak: true,
          isDataExpiredOffline: true,
          hasArrived: true,
        ),
      ),
    ));
    await tester.pump();

    expect(find.text('Đã đến'), findsOneWidget);
    expect(find.text('Trường ĐH Bách Khoa'), findsOneWidget);
    expect(find.text('GPS yếu'), findsNothing);
    expect(find.text('Mất mạng · Dữ liệu hết hạn'), findsNothing);
  });

  testWidgets('navigation banners keep turn guidance and show both expired reload and saved draft', (tester) async {
    _viewport(tester);
    final landmark = LandmarkCardController();
    addTearDown(landmark.dispose);
    var reloaded = 0;

    const maneuver = RouteManeuver(
      maneuverId: 'm1',
      approachBearing: 0,
      exitBearing: 90,
      instructionVi: 'Rẽ phải vào Tô Hiến Thành',
      location: GeoPoint(latitude: 10.77, longitude: 106.66),
      distanceFromStartMeters: 120,
      roadName: 'Tô Hiến Thành',
    );

    await tester.pumpWidget(MaterialApp(
      theme: StreetEyeTheme.light(),
      home: Scaffold(
        body: Column(
          children: [
            TurnLandmarkBanner(
              controller: landmark,
              fallbackManeuver: maneuver,
              fallbackDistanceMeters: 80,
              isGpsWeak: false,
              isDataExpiredOffline: true,
            ),
            RouteStatusBanner(
              routeDataStatus: RouteDataStatus.expired,
              isGpsWeak: false,
              isRefreshing: false,
              hasSavedDraft: true,
              onRetryRefresh: () => reloaded++,
            ),
          ],
        ),
      ),
    ));
    await tester.pump();

    expect(find.text('80 m'), findsOneWidget);
    expect(find.text('Rẽ phải vào Tô Hiến Thành'), findsOneWidget);
    expect(find.text('Mất mạng · Dữ liệu hết hạn'), findsOneWidget);
    expect(find.text('Dữ liệu tuyến đã hết hạn · tạm ngừng cảnh báo tự động'), findsOneWidget);
    expect(find.text('Đã lưu trên máy · Chưa gửi'), findsOneWidget);
    await tester.tap(find.text('Tải lại'));
    expect(reloaded, 1);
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
        onBackToMap: () {},
        disableNetworkTiles: true,
        now: () => DateTime.utc(2026, 12, 25, 3),
        initialStage: SavedReportStage.offline,
      ),
    ));
    await tester.pump();

    // Real map widget centered on saved draft coordinates.
    final map = tester.widget<FlutterMap>(find.byType(FlutterMap));
    expect(map.options.initialCenter.latitude, closeTo(draft.latitude, 0.0001));
    expect(map.options.initialCenter.longitude, closeTo(draft.longitude, 0.0001));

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
        disableNetworkTiles: true,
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

  testWidgets('queued draft locks hazard type, says auto-send when deferred, and uses back label when no map callback', (tester) async {
    _viewport(tester);
    final sentTypes = <String>[];
    var failFirst = true;
    final repo = ContributionRepository(
      api: StreetEyeApi(
        baseUrl: 'https://api.test',
        client: MockClient((req) async {
          final body = jsonDecode(req.body) as Map;
          if (failFirst) {
            failFirst = false;
            return http.Response('{"error":{"code":"SERVICE_UNAVAILABLE"}}', 503);
          }
          sentTypes.add(body['hazard_type'] as String);
          return http.Response(
            jsonEncode({
              'report_id': 'rep-locked',
              'client_event_id': body['client_event_id'],
              'accepted': true,
              'eligibility': 'eligible',
              'reason_codes': <String>[],
              'eligible_for_alert': true,
            }),
            201,
          );
        }),
      ),
      db: LocalDb(factory: databaseFactoryFfi, path: tempDatabasePath()),
      connectivity: const Stream.empty(),
      sessions: _Session(),
    );
    final draft = BumpCandidate(
      id: 'draft-lock-1',
      observedAt: DateTime.utc(2026, 12, 25, 2, 54),
      latitude: 10.77210,
      longitude: 106.65980,
      accuracyM: 20,
      headingDeg: null,
      speedKmh: null,
      peakG: 0,
      source: BumpSource.manualDraft,
    );
    await tester.runAsync(() async {
      await repo.start();
      await repo.recordBump(draft, tripId: 'trip-a');
    });

    await tester.pumpWidget(MaterialApp(
      theme: StreetEyeTheme.light(),
      home: SavedReportReviewScreen(
        draft: draft,
        contributions: repo,
        streetLabel: 'Tô Hiến Thành',
        initialHazardType: HazardType.pothole,
        isOnlineOverride: true,
        isSessionExpiredOverride: false,
        disableNetworkTiles: true,
        now: () => DateTime.utc(2026, 12, 25, 3),
      ),
    ));
    await tester.pumpAndSettle();

    // First send hits 503 -> item is now frozen in outbox as pothole.
    await tester.tap(find.text('Xác nhận và gửi'));
    await _waitUntil(tester, () => repo.items.isNotEmpty && !repo.isSending && find.text('Để sau').evaluate().isNotEmpty);
    await tester.pumpAndSettle();

    // Deferring a queued item must state it will auto-send, not "Chưa gửi báo cáo".
    await tester.tap(find.text('Để sau'));
    await tester.pumpAndSettle();
    expect(find.text('Đang chờ gửi'), findsOneWidget);
    expect(find.text('Đã xếp hàng · chờ máy chủ'), findsOneWidget);

    // Reopening shows locked type and cannot switch to flood.
    await tester.tap(find.text('Mở lại báo cáo'));
    await tester.pumpAndSettle();
    expect(find.text('Loại đã chốt: Ổ gà'), findsOneWidget);
    await tester.tap(find.text('Ngập nước'));
    await tester.pump();

    await tester.tap(find.text('Thử gửi lại'));
    await _waitUntil(
      tester,
      () => sentTypes.length == 1 && find.text('Báo cáo đã gửi').evaluate().isNotEmpty,
    );
    await tester.pumpAndSettle();
    expect(sentTypes, ['pothole']);
    // No onBackToMap callback supplied -> button honestly says "Quay lại".
    expect(find.text('Quay lại'), findsOneWidget);
    expect(find.text('Về bản đồ'), findsNothing);
    repo.dispose();
  });

  testWidgets('weak-GPS draft saved during trip A only appears in trip A review', (tester) async {
    _viewport(tester);
    final repo = ContributionRepository(
      api: StreetEyeApi(baseUrl: 'https://api.test', client: MockClient((_) async => http.Response('{}', 503))),
      db: LocalDb(factory: databaseFactoryFfi, path: tempDatabasePath()),
      connectivity: const Stream.empty(),
      sessions: _Session(),
    );
    addTearDown(repo.dispose);

    await tester.runAsync(() async {
      await repo.start();
      final qrc = QuickReportController(
        repository: repo,
        fix: const QuickReportFix(latitude: 10.77, longitude: 106.66, accuracyM: 48),
        dataMode: 'demo',
        tripId: 'trip-a',
        eventId: 'draft-trip-a',
      );
      await qrc.saveDraft();
      qrc.dispose();
    });

    expect(repo.pendingBumps.single.tripId, 'trip-a');

    await tester.pumpWidget(MaterialApp(
      theme: StreetEyeTheme.light(),
      home: PostRideReviewScreen(contributions: repo, tripId: 'trip-b'),
    ));
    await tester.pumpAndSettle();
    expect(find.textContaining('GPS yếu'), findsNothing);

    await tester.pumpWidget(MaterialApp(
      key: const ValueKey('trip-a'),
      theme: StreetEyeTheme.light(),
      home: PostRideReviewScreen(contributions: repo, tripId: 'trip-a'),
    ));
    await _waitUntil(
      tester,
      () => find.text('Chưa gửi vì GPS yếu. Vị trí có thể lệch 48 m.').evaluate().isNotEmpty,
    );
    expect(find.text('Chưa gửi vì GPS yếu. Vị trí có thể lệch 48 m.'), findsOneWidget);
  });
}
