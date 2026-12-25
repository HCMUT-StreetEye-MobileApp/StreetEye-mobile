import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:geolocator/geolocator.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:streeteye_test/components/report/report_hooks.dart';
import 'package:streeteye_test/components/report/post_pass_verification_card.dart';
import 'package:streeteye_test/components/report/quick_report_controller.dart';
import 'package:streeteye_test/components/report/quick_report_sheet.dart';
import 'package:streeteye_test/config/streeteye_env.dart';
import 'package:streeteye_test/screens/active_navigation_screen.dart';
import 'package:streeteye_test/screens/location_access_screen.dart';
import 'package:streeteye_test/screens/post_ride_review_screen.dart';
import 'package:streeteye_test/services/adapters/route_planner_service.dart';
import 'package:streeteye_test/services/adapters/streeteye_catalog_adapter.dart';
import 'package:streeteye_test/services/auth/api_session.dart';
import 'package:streeteye_test/services/contributions/contribution.dart';
import 'package:streeteye_test/services/contributions/contribution_repository.dart';
import 'package:streeteye_test/services/offline/local_db.dart';
import 'package:streeteye_test/services/offline/hazard_cache_repository.dart';
import 'package:streeteye_test/services/offline/route_sync_service.dart';
import 'package:streeteye_test/services/offline/streeteye_api.dart';
import 'package:streeteye_test/services/radar/audio_radar_service.dart';
import 'package:streeteye_test/services/radar/geofence_engine.dart';
import 'package:streeteye_test/services/radar/location_service.dart';
import 'package:streeteye_test/services/radar/radar_models.dart';
import 'package:streeteye_test/services/sensors/trip_sensor_service.dart';
import 'package:streeteye_test/state/landmark_card_controller.dart';
import 'package:streeteye_test/state/location_permission_controller.dart';
import 'package:streeteye_test/state/navigation_controller.dart';
import 'package:streeteye_test/theme/streeteye_theme.dart';
import 'package:streeteye_test/ui/widgets/app_button.dart';
import 'package:streeteye_test/ui/widgets/app_icon.dart';
import '../helpers/temp_database.dart';

class _Session implements SessionProvider {
  @override
  Future<ApiSession?> current({bool refresh = false}) async =>
      const ApiSession(userId: 'u1', accessToken: 'tok');
}

class _SilentAudio extends AudioRadarService {
  @override
  void speakHazard(HazardPoint h) {}

  @override
  void enqueue(String text) {}

  @override
  Future<void> dispose() async {}
}

class _FakeGateway implements LocationPermissionGateway {
  PermissionStatus checkResult = PermissionStatus.denied;
  PermissionStatus requestResult = PermissionStatus.denied;
  int openSettingsCount = 0;

  @override
  Future<PermissionStatus> checkLocationWhenInUse() async => checkResult;
  @override
  Future<PermissionStatus> requestLocationWhenInUse() async {
    checkResult = requestResult;
    return requestResult;
  }

  @override
  Future<PermissionStatus> requestNotificationIfNeeded() async => PermissionStatus.granted;
  @override
  Future<bool> isLocationServiceEnabled() async => true;
  @override
  Future<bool> openSystemAppSettings() async {
    openSettingsCount++;
    return true;
  }
}

/// Server that accepts every report and verification with a matching receipt.
MockClient _acceptingServer() => MockClient((req) async {
      final id = (jsonDecode(req.body) as Map)['client_event_id'];
      if (req.url.path.endsWith('/verifications')) {
        return http.Response(
          jsonEncode({
            'verification_id': 'v-$id',
            'client_event_id': id,
            'accepted': true,
            'eligibility': 'eligible',
            'eligible_for_score': true,
            'reason_codes': <String>[],
          }),
          201,
        );
      }
      return http.Response(
        jsonEncode({
          'report_id': 'r-$id',
          'client_event_id': id,
          'accepted': true,
          'eligibility': 'needs_review',
          'reason_codes': ['NEEDS_REVIEW'],
          'eligible_for_alert': false,
        }),
        201,
      );
    });

MockClient _offlineServer() => MockClient((_) async => throw const SocketException('no internet'));

/// Online, but the server cannot store contributions right now.
MockClient _busyServer() => MockClient((_) async => http.Response(
      jsonEncode({
        'error': {'code': 'SERVICE_UNAVAILABLE', 'message': 'Contribution database unavailable.'},
      }),
      503,
    ));

ContributionRepository _repo(MockClient client) {
  final repo = ContributionRepository(
    api: StreetEyeApi(baseUrl: 'https://api.test', client: client),
    db: LocalDb(factory: databaseFactoryFfi, path: tempDatabasePath()),
    connectivity: const Stream.empty(),
    sessions: _Session(),
  );
  addTearDown(repo.dispose);
  return repo;
}

/// Lets real SQLite work finish, then pumps frames until [done] holds.
Future<void> _waitUntil(WidgetTester tester, bool Function() done) async {
  final deadline = DateTime.now().add(const Duration(seconds: 5));
  while (!done() && DateTime.now().isBefore(deadline)) {
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
    await tester.pump(const Duration(milliseconds: 20));
  }
  expect(done(), isTrue, reason: 'condition not reached in time');
}

void _phoneViewport(WidgetTester tester) {
  tester.view.physicalSize = const Size(360, 800);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
}

/// Loads the app's font. The default test font is so wide that the bottom bar wraps
/// and covers the "Báo" button.
Future<void> _loadAppFont(WidgetTester tester) => tester.runAsync(() {
      final loader = FontLoader('BeVietnamPro');
      for (final weight in ['Regular', 'Medium', 'SemiBold', 'Bold']) {
        loader.addFont(rootBundle.load('assets/fonts/BeVietnamPro-$weight.ttf'));
      }
      return loader.load();
    });

/// A screen with one button that opens the sheet, like the "Báo" button in navigation.
Widget _sheetHost(QuickReportController Function() build, {VoidCallback? onSavedDraft}) => MaterialApp(
      home: Scaffold(
        body: Builder(
          builder: (context) => Center(
            child: TextButton(
              onPressed: () => QuickReportSheet.show(
                context,
                controller: build(),
                onSavedDraft: onSavedDraft,
              ),
              child: const Text('open'),
            ),
          ),
        ),
      ),
    );

void main() {
  group('Quick report sheet (TASK-07)', () {
    testWidgets('choose "Ổ gà" -> "Đã nhận" only after a matching receipt, then closes', (tester) async {
      _phoneViewport(tester);
      final repo = _repo(_acceptingServer());
      late QuickReportController c;
      await tester.pumpWidget(_sheetHost(() => c = QuickReportController(
            repository: repo,
            fix: const QuickReportFix(latitude: 10.880, longitude: 106.799, accuracyM: 6),
            dataMode: 'demo',
          )));
      await tester.tap(find.text('open'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      expect(find.text('Bạn thấy gì?'), findsOneWidget);
      await tester.tap(find.text('Ổ gà'));
      await _waitUntil(tester, () => c.phase == QuickReportPhase.accepted);

      expect(find.text('Đã nhận báo cáo'), findsOneWidget);
      expect(repo.items.single.status, OutboxStatus.sent);
      await tester.pump(const Duration(seconds: 2));
      await tester.pumpAndSettle();
      expect(find.text('Đã nhận báo cáo'), findsNothing);
    });

    testWidgets('Weak GPS -> "Lưu tạm trên máy" keeps a draft and fires onSavedDraft', (tester) async {
      _phoneViewport(tester);
      final repo = _repo(_offlineServer());
      var savedDraft = 0;
      await tester.pumpWidget(_sheetHost(
        () => QuickReportController(
          repository: repo,
          fix: const QuickReportFix(latitude: 10.880, longitude: 106.799, accuracyM: 60),
          dataMode: 'demo',
        ),
        onSavedDraft: () => savedDraft++,
      ));
      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();

      expect(find.text('GPS yếu · Vị trí có thể lệch 60 m.'), findsOneWidget);
      await tester.tap(find.text('Lưu tạm trên máy'));
      await _waitUntil(tester, () => savedDraft == 1);
      await tester.pumpAndSettle();

      expect(repo.items, isEmpty);
      expect(repo.pendingBumps, hasLength(1));
      expect(find.text('Lưu báo cáo để xem lại?'), findsNothing);
    });

    testWidgets('Server 503 says "Máy chủ đang bận", not "chờ mạng"', (tester) async {
      _phoneViewport(tester);
      // Disposed by hand: its retry timer must stop before the test ends.
      final repo = ContributionRepository(
        api: StreetEyeApi(baseUrl: 'https://api.test', client: _busyServer()),
        db: LocalDb(factory: databaseFactoryFfi, path: tempDatabasePath()),
        connectivity: const Stream.empty(),
        sessions: _Session(),
      );
      late QuickReportController c;
      await tester.pumpWidget(_sheetHost(() => c = QuickReportController(
            repository: repo,
            fix: const QuickReportFix(latitude: 10.880, longitude: 106.799, accuracyM: 6),
            dataMode: 'demo',
          )));
      await tester.tap(find.text('open'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      await tester.tap(find.text('Ổ gà'));
      await _waitUntil(
        tester,
        () => c.phase == QuickReportPhase.waitingNetwork && !repo.isSending && repo.lastError != null,
      );
      await tester.pump();

      expect(find.text('Máy chủ đang bận'), findsOneWidget);
      expect(find.text('Đang chờ mạng để gửi'), findsNothing);
      expect(find.textContaining('mã'), findsNothing, reason: 'riders do not need the ID');
      expect(repo.items.single.status, OutboxStatus.queued, reason: 'kept for the automatic retry');

      await tester.tap(find.text('Về dẫn đường'));
      await tester.pumpAndSettle();
      repo.dispose();
    });
  });

  testWidgets('Post-pass card closes itself after 5 s without a vote', (tester) async {
    var dismissed = 0;
    VerificationResult? voted;
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: PostPassVerificationCard(
          hazard: HazardPoint(id: 'h1', type: 'pothole', severity: 'high', lat: 10.88, lng: 106.8, alertEligible: true),
          onVote: (r) => voted = r,
          onDismiss: () => dismissed++,
        ),
      ),
    ));

    expect(find.text('Ổ gà vừa qua còn không?'), findsOneWidget);
    await tester.pump(const Duration(seconds: 4));
    expect(dismissed, 0);
    await tester.pump(const Duration(seconds: 1, milliseconds: 100));
    expect(dismissed, 1);
    expect(voted, isNull);
  });

  testWidgets('Post-pass card drops button icons in a narrow slot so the labels fit', (tester) async {
    Future<void> pumpAt(double width) => tester.pumpWidget(MaterialApp(
          home: Scaffold(
            body: Center(
              child: SizedBox(
                width: width,
                child: PostPassVerificationCard(
                  hazard: HazardPoint(id: 'h1', type: 'pothole', severity: 'high', lat: 10.88, lng: 106.8, alertEligible: true),
                  onVote: (_) {},
                  onDismiss: () {},
                ),
              ),
            ),
          ),
        ));
    final buttonIcons = find.descendant(of: find.byType(AppButton), matching: find.byType(AppIcon));

    // Navigation gives the card the screen width minus room for "Báo" (~280 dp).
    await pumpAt(280);
    expect(buttonIcons, findsNothing);
    expect(find.text('Vẫn còn'), findsOneWidget);
    expect(find.text('Đã hết'), findsOneWidget);

    await pumpAt(400);
    expect(buttonIcons, findsNWidgets(2));
  });

  group('Post-ride review tab (TASK-09 UI)', () {
    testWidgets('Confirm sends a bump with its receipt; skip deletes it locally', (tester) async {
      _phoneViewport(tester);
      final repo = _repo(_acceptingServer());
      await tester.runAsync(() async {
        await repo.start();
        for (final (id, minute) in [('b1', 0), ('b2', 1)]) {
          await repo.recordBump(BumpCandidate(
            id: id,
            observedAt: DateTime.utc(2026, 12, 25, 3, minute),
            latitude: 10.88,
            longitude: 106.8,
            accuracyM: 6,
            headingDeg: null,
            speedKmh: 28,
            peakG: 3.1,
          ));
        }
      });

      await tester.pumpWidget(MaterialApp(home: PostRideReviewScreen(contributions: repo)));
      await tester.pump();
      expect(find.text('Là ổ gà'), findsNWidgets(2));
      expect(find.text('Chưa có báo cáo nào.'), findsOneWidget);

      await tester.tap(find.text('Là ổ gà').first);
      await _waitUntil(tester, () => repo.items.any((i) => i.id == 'b1' && i.status == OutboxStatus.sent));
      expect(find.textContaining('Server đã nhận (chờ duyệt)'), findsOneWidget);
      expect(find.textContaining('mã'), findsNothing, reason: 'riders do not need the ID');

      await tester.tap(find.text('Bỏ qua').last);
      await _waitUntil(tester, () => repo.pendingBumps.isEmpty);
      expect(repo.items.where((i) => i.id == 'b2'), isEmpty, reason: 'skipped bumps never leave the device');
      expect(find.text('Là ổ gà'), findsNothing);
    });

    testWidgets('Offline: queued quick report shows "Chờ mạng" and a retry banner', (tester) async {
      _phoneViewport(tester);
      final repo = _repo(_offlineServer());
      await tester.runAsync(() async {
        await repo.start();
        await repo.enqueue(Contribution.quickFlag(
          dataMode: 'demo',
          latitude: 10.88,
          longitude: 106.8,
          accuracyM: 6,
          headingDeg: null,
          observedAt: DateTime.utc(2026, 12, 25, 3),
          hazardType: HazardType.pothole,
        ));
      });

      await tester.pumpWidget(MaterialApp(home: PostRideReviewScreen(contributions: repo)));
      await _waitUntil(tester, () => !repo.isSending);
      await tester.pump();

      expect(find.text('Báo nhanh · Ổ gà · Chờ mạng'), findsOneWidget);
      expect(find.text('1 báo cáo đã lưu trên máy · sẽ tự gửi khi có mạng.'), findsOneWidget);
      expect(find.text('Thử gửi'), findsOneWidget);
    });

    testWidgets('Server 503: queued report waits for the server, not the network', (tester) async {
      _phoneViewport(tester);
      final repo = _repo(_busyServer());
      await tester.runAsync(() async {
        await repo.start();
        await repo.enqueue(Contribution.quickFlag(
          dataMode: 'demo',
          latitude: 10.88,
          longitude: 106.8,
          accuracyM: 6,
          headingDeg: null,
          observedAt: DateTime.utc(2026, 12, 25, 3),
          hazardType: HazardType.pothole,
        ));
      });

      await tester.pumpWidget(MaterialApp(home: PostRideReviewScreen(contributions: repo)));
      await _waitUntil(tester, () => !repo.isSending);
      await tester.pump();

      expect(find.text('Báo nhanh · Ổ gà · Chờ máy chủ'), findsOneWidget);
      expect(
        find.text('1 báo cáo đã lưu trên máy · máy chủ đang bận, sẽ tự gửi lại sau.'),
        findsOneWidget,
      );
      expect(find.textContaining('khi có mạng'), findsNothing);
    });
  });

  group('Location permission gate', () {
    Future<(LocationPermissionController, _FakeGateway, List<int>)> pumpGate(
      WidgetTester tester,
      PermissionStatus atLaunch,
    ) async {
      _phoneViewport(tester);
      final gateway = _FakeGateway()..checkResult = atLaunch;
      final permissions = LocationPermissionController(gateway: gateway);
      addTearDown(permissions.dispose);
      final granted = <int>[];
      await tester.pumpWidget(MaterialApp(
        home: LocationGate(
          permissions: permissions,
          onGranted: () => granted.add(1),
          child: const Scaffold(body: Text('MAP')),
        ),
      ));
      await permissions.checkStatus();
      await tester.pumpAndSettle();
      return (permissions, gateway, granted);
    }

    testWidgets('Granted at launch goes straight to the map', (tester) async {
      final (_, _, granted) = await pumpGate(tester, PermissionStatus.granted);
      expect(find.text('MAP'), findsOneWidget);
      expect(granted, isEmpty, reason: 'the app already locates when permission was granted at launch');
    });

    testWidgets('Denied -> allow -> map, and the host is told to fetch GPS once', (tester) async {
      final (_, gateway, granted) = await pumpGate(tester, PermissionStatus.denied);
      expect(find.text('Cho phép vị trí để cảnh báo khi đi đường'), findsOneWidget);

      gateway.requestResult = PermissionStatus.denied;
      await tester.tap(find.text('Cho phép vị trí khi dùng app'));
      await tester.pumpAndSettle();
      expect(find.textContaining('Chưa được cấp quyền vị trí'), findsOneWidget);

      gateway.requestResult = PermissionStatus.granted;
      await tester.tap(find.text('Cho phép vị trí khi dùng app'));
      await tester.pumpAndSettle();
      expect(find.text('MAP'), findsOneWidget);
      expect(granted, [1]);
    });

    testWidgets('"Để sau" opens the map without location', (tester) async {
      final (_, _, granted) = await pumpGate(tester, PermissionStatus.denied);
      await tester.tap(find.text('Để sau · xem bản đồ'));
      await tester.pumpAndSettle();
      expect(find.text('MAP'), findsOneWidget);
      expect(granted, isEmpty);
    });

    testWidgets('Blocked in settings offers "Mở cài đặt ứng dụng"', (tester) async {
      final (_, gateway, _) = await pumpGate(tester, PermissionStatus.permanentlyDenied);
      expect(find.textContaining('Quyền vị trí đã bị chặn'), findsOneWidget);
      await tester.tap(find.text('Mở cài đặt ứng dụng'));
      expect(gateway.openSettingsCount, 1);
    });
  });

  testWidgets('"Báo" uses the newest fix, not the last accurate one', (tester) async {
    _phoneViewport(tester);
    await _loadAppFont(tester);
    var now = DateTime.utc(2026, 12, 25, 3);
    const env = StreetEyeEnv(useMockData: true, devSimulationEnabled: true);
    final contributions = _repo(_acceptingServer());
    final localDb = LocalDb(factory: databaseFactoryFfi, path: tempDatabasePath());
    final offlineRoutes = RouteSyncService(api: StreetEyeApi(), cache: HazardCacheRepository(db: localDb));
    final permissions = LocationPermissionController();
    final landmarkCard = LandmarkCardController();
    final gps = StreamController<Position>.broadcast();
    final location = LocationService(openStream: (_) => gps.stream);
    final controller = NavigationController(
      env: env,
      routePlanner: OsrmRoutePlannerService(osrmBaseUrl: env.osrmBaseUrl, useMockOnly: true),
      catalogAdapter: MockStreetEyeCatalogAdapter(simulatedDelay: Duration.zero),
      offlineRoutes: offlineRoutes,
      geofenceEngine: GeofenceEngine(),
      locationService: location,
      audioService: _SilentAudio(),
      tripSensors: TripSensorService(db: localDb, openSensor: () => const Stream.empty()),
      contributions: contributions,
      permissionController: permissions,
      landmarkCardController: landmarkCard,
      now: () => now,
    );
    addTearDown(() {
      controller.dispose();
      landmarkCard.dispose();
      permissions.dispose();
      offlineRoutes.dispose();
      gps.close();
    });

    Future<void> fix(double latitude, double accuracy) async {
      now = now.add(const Duration(seconds: 1));
      gps.add(Position(
        latitude: latitude,
        longitude: 106.6580,
        timestamp: now,
        accuracy: accuracy,
        altitude: 0,
        altitudeAccuracy: 0,
        heading: 0,
        headingAccuracy: 5,
        speed: 5,
        speedAccuracy: 1,
      ));
      await tester.idle(); // deliver the fix before drawing the frame
      await tester.pump();
    }

    Future<void> tapReport() async {
      await tester.tap(find.text('Báo'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
    }

    await controller.selectDestination(StreetEyePilotData.presets.first);
    await controller.startNavigation(allowWithoutGps: true);
    await location.start();
    await tester.pumpWidget(MaterialApp(
      theme: StreetEyeTheme.light(),
      home: Scaffold(
        body: ActiveNavigationScreen(
          controller: controller,
          p2Hooks: buildReportHooks(controller),
          disableNetworkTiles: true,
        ),
      ),
    ));

    // Accurate at first, then 250 m further on with only 30 m accuracy.
    await fix(10.7682, 6);
    await fix(10.77045, 30);
    expect(controller.currentPosition!.latitude, 10.7682, reason: 'guidance ignores the weak fix');
    await tapReport();
    expect(find.text('GPS yếu · Vị trí có thể lệch 30 m.'), findsOneWidget);
    await tester.tap(find.text('Lưu tạm trên máy'));
    await _waitUntil(tester, () => contributions.pendingBumps.isNotEmpty);
    expect(contributions.pendingBumps.single.latitude, 10.77045);
    expect(contributions.pendingBumps.single.accuracyM, 30);
    expect(contributions.pendingBumps.single.tripId, controller.activeTripId);
    expect(contributions.items, isEmpty, reason: 'nothing is sent while GPS is weak');
    // Let the sheet close and its toast disappear.
    await tester.pumpAndSettle();
    await tester.pump(const Duration(seconds: 5));
    await tester.pumpAndSettle();

    // Good GPS again: the normal sheet opens.
    await fix(10.7706, 6);
    await tapReport();
    expect(find.text('Bạn thấy gì?'), findsOneWidget);
    await tester.tap(find.text('Huỷ báo cáo'));
    await tester.pumpAndSettle();

    // No fix for 20 s, for example in a tunnel: 6 m + 20 s at 30 km/h.
    now = now.add(const Duration(seconds: 20));
    await tapReport();
    expect(find.text('GPS yếu · Vị trí có thể lệch 173 m.'), findsOneWidget);
    await tester.tap(find.text('Huỷ báo cáo'));
    await tester.pumpAndSettle();
    expect(contributions.items, isEmpty);

    unawaited(location.stop());
    await tester.pump();
  });

  testWidgets('report hooks replace the starter widgets inside active navigation', (tester) async {
    _phoneViewport(tester);
    const env = StreetEyeEnv(useMockData: true, devSimulationEnabled: true);
    final contributions = _repo(_acceptingServer());
    final localDb = LocalDb(factory: databaseFactoryFfi, path: tempDatabasePath());
    final offlineRoutes = RouteSyncService(api: StreetEyeApi(), cache: HazardCacheRepository(db: localDb));
    final bumps = TripSensorService(db: localDb, openSensor: () => const Stream.empty());
    final permissions = LocationPermissionController();
    final landmarkCard = LandmarkCardController();
    final controller = NavigationController(
      env: env,
      routePlanner: OsrmRoutePlannerService(osrmBaseUrl: env.osrmBaseUrl, useMockOnly: true),
      catalogAdapter: MockStreetEyeCatalogAdapter(simulatedDelay: Duration.zero),
      offlineRoutes: offlineRoutes,
      geofenceEngine: GeofenceEngine(),
      locationService: LocationService(),
      audioService: AudioRadarService(),
      tripSensors: bumps,
      contributions: contributions,
      permissionController: permissions,
      landmarkCardController: landmarkCard,
    );
    addTearDown(() {
      controller.dispose();
      landmarkCard.dispose();
      permissions.dispose();
      offlineRoutes.dispose();
    });

    await controller.selectDestination(StreetEyePilotData.presets.first);
    await controller.startNavigation(allowWithoutGps: true);
    await tester.pumpWidget(MaterialApp(
      theme: StreetEyeTheme.light(),
      home: Scaffold(
        body: ActiveNavigationScreen(
          controller: controller,
          p2Hooks: buildReportHooks(controller),
          disableNetworkTiles: true,
        ),
      ),
    ));
    await tester.pump();

    // "Vẫn còn / Đã hết": the report card, not the starter bar.
    controller.devSimulatePassedHazardForVerification();
    await tester.pump();
    expect(find.text('Ổ gà vừa qua còn không?'), findsOneWidget);
    expect(find.text('Ổ gà vừa đi qua?'), findsNothing);
    await tester.tap(find.text('Vẫn còn'));
    await _waitUntil(tester, () => find.text('Đã ghi nhận · cảm ơn bạn').evaluate().isNotEmpty);
    expect(contributions.items.single.isVerification, isTrue);
    expect(contributions.items.single.status, OutboxStatus.sent);
    expect(find.text('Ổ gà vừa qua còn không?'), findsNothing);
    await tester.pump(const Duration(seconds: 4));

    // "Báo" opens the quick report sheet (dev simulation has no Position, so it uses the simulated rider).
    await tester.tap(find.text('Báo'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('Bạn thấy gì?'), findsOneWidget);
    await tester.tap(find.text('Huỷ báo cáo'));
    await tester.pumpAndSettle();
    expect(find.text('Bạn thấy gì?'), findsNothing);
    expect(contributions.items.where((i) => !i.isVerification), isEmpty, reason: 'cancel sends nothing');
  });
}
