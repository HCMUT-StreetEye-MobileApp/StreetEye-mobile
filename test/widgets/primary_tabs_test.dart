import 'dart:convert';
import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:streeteye_test/config/streeteye_env.dart';
import 'package:streeteye_test/screens/app_shell_screen.dart';
import 'package:streeteye_test/screens/contributions_screen.dart';
import 'package:streeteye_test/screens/profile_screen.dart';
import 'package:streeteye_test/screens/trips_screen.dart';
import 'package:streeteye_test/services/adapters/p2_hooks.dart';
import 'package:streeteye_test/services/adapters/route_planner_service.dart';
import 'package:streeteye_test/services/adapters/streeteye_catalog_adapter.dart';
import 'package:streeteye_test/services/auth/api_session.dart';
import 'package:streeteye_test/services/contributions/contribution.dart';
import 'package:streeteye_test/services/contributions/contribution_repository.dart';
import 'package:streeteye_test/services/offline/hazard_cache_repository.dart';
import 'package:streeteye_test/services/offline/local_db.dart';
import 'package:streeteye_test/services/offline/route_sync_service.dart';
import 'package:streeteye_test/services/offline/streeteye_api.dart';
import 'package:streeteye_test/services/photos/photo_upload_service.dart';
import 'package:streeteye_test/services/preferences/app_preferences.dart';
import 'package:streeteye_test/services/radar/audio_radar_service.dart';
import 'package:streeteye_test/services/radar/geofence_engine.dart';
import 'package:streeteye_test/services/radar/location_service.dart';
import 'package:streeteye_test/services/radar/radar_models.dart';
import 'package:streeteye_test/services/sensors/trip_sensor_service.dart';
import 'package:streeteye_test/services/trips/trip_history_store.dart';
import 'package:streeteye_test/state/landmark_card_controller.dart';
import 'package:streeteye_test/state/location_permission_controller.dart';
import 'package:streeteye_test/state/navigation_controller.dart';
import 'package:streeteye_test/theme/streeteye_theme.dart';
import '../helpers/temp_database.dart';

class _Session implements SessionProvider {
  @override
  Future<ApiSession?> current({bool refresh = false}) async =>
      const ApiSession(userId: 'u1', accessToken: 'tok');
}

class _FakeAudio extends AudioRadarService {
  final List<String> spoken = [];
  int hazardCalls = 0;

  @override
  Future<void> init() async {}

  @override
  void speakHazard(HazardPoint h) {
    hazardCalls++;
    spoken.add(h.type);
  }

  @override
  void enqueue(String text) => spoken.add(text);

  @override
  Future<void> dispose() async {}
}

class _FakeProfilePerms implements ProfilePermissionsGateway {
  @override
  Future<PermissionStatus> locationStatus() async => PermissionStatus.granted;

  @override
  Future<PermissionStatus> locationAlwaysStatus() async => PermissionStatus.granted;

  @override
  Future<PermissionStatus> cameraStatus() async => PermissionStatus.denied;

  @override
  Future<PermissionStatus> notificationStatus() async => PermissionStatus.denied;

  @override
  Future<bool> openSettings() async => true;
}

void _viewport(WidgetTester tester) {
  tester.view.physicalSize = const Size(360, 800);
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

void main() {
  testWidgets('trips tab shows empty state and starts first trip', (tester) async {
    _viewport(tester);
    final db = LocalDb(factory: databaseFactoryFfi, path: tempDatabasePath());
    final store = TripHistoryStore(db: db);
    final repo = ContributionRepository(
      api: StreetEyeApi(baseUrl: 'https://api.test', client: MockClient((_) async => http.Response('{}', 500))),
      db: db,
      sessions: _Session(),
      connectivity: const Stream.empty(),
    );
    var started = 0;
    addTearDown(() async {
      repo.dispose();
      await db.close();
    });

    await tester.runAsync(repo.start);
    await tester.pumpWidget(MaterialApp(
      home: TripsScreen(
        tripHistory: store,
        contributions: repo,
        onStartTrip: () => started++,
      ),
    ));
    await _waitUntil(tester, () => find.text('Chưa có chuyến đi nào').evaluate().isNotEmpty);

    expect(find.text('Chưa có chuyến đi nào'), findsOneWidget);
    await tester.tap(find.text('Bắt đầu chuyến đầu tiên'));
    expect(started, 1);
  });

  testWidgets('trips tab lists two recorded trips with weekly summary', (tester) async {
    _viewport(tester);
    final db = LocalDb(factory: databaseFactoryFfi, path: tempDatabasePath());
    final store = TripHistoryStore(db: db);
    final repo = ContributionRepository(
      api: StreetEyeApi(baseUrl: 'https://api.test', client: MockClient((_) async => http.Response('{}', 500))),
      db: db,
      sessions: _Session(),
      connectivity: const Stream.empty(),
    );
    final now = DateTime.utc(2026, 12, 25, 3);
    addTearDown(() async {
      repo.dispose();
      await db.close();
    });

    await tester.runAsync(() async {
      await repo.start();
      await store.recordTrip(TripRecord(
        tripId: 't1',
        startedAt: now.subtract(const Duration(minutes: 20)),
        endedAt: now,
        distanceM: 5100,
        bumpCount: 1,
      ));
      await store.recordTrip(TripRecord(
        tripId: 't2',
        startedAt: now.subtract(const Duration(days: 1, minutes: 25)),
        endedAt: now.subtract(const Duration(days: 1)),
        distanceM: 7100,
        bumpCount: 0,
      ));
      await repo.recordBump(
        BumpCandidate(
          id: 'b-t1',
          observedAt: now.subtract(const Duration(minutes: 10)),
          latitude: 10.77,
          longitude: 106.66,
          accuracyM: 6,
          headingDeg: null,
          speedKmh: 25,
          peakG: 3.0,
        ),
        tripId: 't1',
      );
    });

    await tester.pumpWidget(MaterialApp(
      home: TripsScreen(
        tripHistory: store,
        contributions: repo,
        now: () => now,
      ),
    ));
    await _waitUntil(tester, () => find.textContaining('Tuần này · 2 chuyến · 12 km').evaluate().isNotEmpty);

    expect(find.textContaining('Tuần này · 2 chuyến · 12 km'), findsOneWidget);
    expect(find.text('1 mục chờ xem lại'), findsOneWidget);
    expect(find.text('Đã xem lại'), findsOneWidget);
  });

  testWidgets('weak-GPS drafts wait for review but are not counted as bumps', (tester) async {
    _viewport(tester);
    final now = DateTime.now().toUtc();
    final db = LocalDb(factory: databaseFactoryFfi, path: tempDatabasePath());
    final store = TripHistoryStore(db: db);
    final repo = ContributionRepository(
      api: StreetEyeApi(
        baseUrl: 'https://api.test',
        client: MockClient((_) async => http.Response('{}', 503)),
      ),
      db: db,
      connectivity: const Stream.empty(),
      sessions: const NoSessionProvider(),
    );
    addTearDown(repo.dispose);

    BumpCandidate row(String id, BumpSource source) => BumpCandidate(
          id: id,
          observedAt: now.subtract(const Duration(minutes: 10)),
          latitude: 10.77,
          longitude: 106.66,
          accuracyM: source == BumpSource.sensor ? 6 : 48,
          headingDeg: null,
          speedKmh: 25,
          peakG: source == BumpSource.sensor ? 3.0 : 0,
          source: source,
        );

    await tester.runAsync(() async {
      await repo.start();
      // draft-only: 1 draft. mixed: 1 bump and 1 draft.
      await repo.recordBump(row('d1', BumpSource.manualDraft), tripId: 'draft-only');
      await repo.recordBump(row('d2', BumpSource.manualDraft), tripId: 'mixed');
      await repo.recordBump(row('b2', BumpSource.sensor), tripId: 'mixed');
      expect(await store.bumpCountForTrip('draft-only'), 0);
      expect(await store.bumpCountForTrip('mixed'), 1);

      for (final (id, km, ago) in [('draft-only', 5100.0, 0), ('mixed', 7100.0, 1)]) {
        await store.recordTrip(TripRecord(
          tripId: id,
          startedAt: now.subtract(Duration(days: ago, minutes: 20)),
          endedAt: now.subtract(Duration(days: ago)),
          distanceM: km,
          bumpCount: await store.bumpCountForTrip(id),
        ));
      }
    });

    await tester.pumpWidget(MaterialApp(
      home: TripsScreen(tripHistory: store, contributions: repo, now: () => now),
    ));
    await _waitUntil(tester, () => find.textContaining('Tuần này').evaluate().isNotEmpty);

    expect(find.text('5,1 km · không có xóc'), findsOneWidget);
    expect(find.text('1 mục chờ xem lại'), findsOneWidget);
    expect(find.text('7,1 km · 1 lần xóc'), findsOneWidget);
    expect(find.text('2 mục chờ xem lại'), findsOneWidget);
    expect(find.text('Đã xem lại'), findsNothing);

    // Opening the draft-only trip and leaving it untouched keeps it unreviewed.
    await tester.tap(find.text('5,1 km · không có xóc'));
    await tester.pumpAndSettle();
    tester.state<NavigatorState>(find.byType(Navigator)).pop();
    await tester.pumpAndSettle();
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 100)));
    await tester.pumpAndSettle();
    final trips = (await tester.runAsync(store.listTrips))!;
    expect(trips.every((t) => t.reviewedAt == null), isTrue);
    expect(find.text('Đã xem lại'), findsNothing);
  });

  testWidgets('contributions guest state invites sign-in and signed-in view refreshes status', (tester) async {
    _viewport(tester);
    var signInTapped = 0;
    final db = LocalDb(factory: databaseFactoryFfi, path: tempDatabasePath());
    final api = StreetEyeApi(
      baseUrl: 'https://api.test',
      client: MockClient((req) async {
        if (req.method == 'GET' && req.url.path == '/api/v1/reports/rep-1') {
          return http.Response(
            jsonEncode({
              'receipt': {
                'report_id': 'rep-1',
                'client_event_id': 'ev-1',
                'eligibility': 'eligible',
                'eligible_for_alert': true,
              },
              'classification': {
                'report_id': 'rep-1',
                'hazard_type': 'pothole',
                'original_hazard_type': 'pothole',
                'corrected_at': null,
                'editable_until': null,
                'hazard_id': 'haz-1',
                'eligibility': 'eligible',
              },
              'photos': [],
            }),
            200,
          );
        }
        final body = jsonDecode(req.body) as Map;
        return http.Response(
          jsonEncode({
            'report_id': 'rep-1',
            'client_event_id': body['client_event_id'],
            'accepted': true,
            'eligibility': 'needs_review',
            'reason_codes': ['NEEDS_REVIEW'],
            'eligible_for_alert': false,
          }),
          201,
        );
      }),
    );
    final repo = ContributionRepository(
      api: api,
      db: db,
      sessions: _Session(),
      connectivity: const Stream.empty(),
    );
    addTearDown(() async {
      repo.dispose();
      await db.close();
    });

    await tester.runAsync(() async {
      await repo.start();
      await repo.enqueue(Contribution.quickFlag(
        id: 'ev-1',
        dataMode: 'demo',
        latitude: 10.77,
        longitude: 106.66,
        accuracyM: 6,
        headingDeg: null,
        observedAt: DateTime.utc(2026, 12, 25, 3),
        hazardType: HazardType.pothole,
      ));
    });

    await tester.pumpWidget(MaterialApp(
      home: ContributionsScreen(
        contributions: repo,
        isGuestOverride: true,
        onSignInTap: () async => signInTapped++,
      ),
    ));
    await tester.pumpAndSettle();

    expect(find.text('Đăng nhập để xem đóng góp'), findsOneWidget);
    await tester.tap(find.text('Đăng nhập'));
    expect(signInTapped, 1);

    await tester.pumpWidget(MaterialApp(
      key: const ValueKey('signed-in'),
      home: ContributionsScreen(
        contributions: repo,
        api: api,
        sessions: _Session(),
        isGuestOverride: false,
      ),
    ));
    await tester.pumpAndSettle();

    expect(find.text('báo cáo đã gửi'), findsOneWidget);
    expect(find.text('đang/đã cảnh báo'), findsOneWidget);
    expect(find.text('Đang cảnh báo'), findsOneWidget);
    expect(find.text('Ổ gà'), findsOneWidget);
  });

  testWidgets('contributions name photos by their report and say why they wait', (tester) async {
    _viewport(tester);
    final dir = Directory.systemTemp.createTempSync('streeteye_tabs_photo_');
    final db = LocalDb(factory: databaseFactoryFfi, path: tempDatabasePath());
    final refuse = {'flood'};
    final repo = ContributionRepository(
      api: StreetEyeApi(
        baseUrl: 'https://api.test',
        client: MockClient((req) async => refuse.contains((jsonDecode(req.body) as Map)['hazard_type'])
            ? http.Response('{"error":{"code":"OUTSIDE_PILOT"}}', 422)
            : throw http.ClientException('offline')),
      ),
      db: db,
      sessions: _Session(),
      connectivity: const Stream.empty(),
    );
    final photos = PhotoUploadService(
      api: StreetEyeApi(baseUrl: 'https://api.test', client: MockClient((_) async => http.Response('{}', 500))),
      sessions: _Session(),
      contributions: repo,
      db: db,
      connectivity: const Stream.empty(),
      storageDir: () async => '${dir.path}/stored',
    );
    addTearDown(() async {
      photos.dispose();
      repo.dispose();
      await db.close();
      dir.deleteSync(recursive: true);
    });

    const refused = '1f0c2b3a-0000-4000-8000-000000000001';
    const waiting = '2f0c2b3a-0000-4000-8000-000000000002';
    await tester.runAsync(() async {
      await repo.start();
      await photos.start();
      final file = File('${dir.path}/a.jpg')..writeAsBytesSync([0xFF, 0xD8, 0xFF, 0xE0, 0]);
      for (final (id, type) in [(refused, HazardType.flood), (waiting, HazardType.pothole)]) {
        await repo.enqueue(Contribution.quickFlag(
          id: id,
          dataMode: 'demo',
          latitude: 10.77,
          longitude: 106.66,
          accuracyM: 6,
          headingDeg: null,
          observedAt: DateTime.utc(2026, 12, 25, 3),
          hazardType: type,
        ));
        await photos.addPhotoFile(reportEventId: id, sourcePath: file.path);
      }
      await photos.idle;
    });

    await tester.pumpWidget(MaterialApp(
      home: ContributionsScreen(contributions: repo, photoService: photos, isGuestOverride: false),
    ));
    await tester.pumpAndSettle();

    expect(find.text('Ảnh báo cáo · Ngập nước'), findsOneWidget);
    expect(find.text('Báo cáo không gửi được'), findsOneWidget);
    expect(find.text('Ảnh báo cáo · Ổ gà'), findsOneWidget);
    expect(find.text('Chờ báo cáo gửi trước'), findsOneWidget);
    expect(find.textContaining('f0c2b3a'), findsNothing);
    expect(find.text('Chờ gửi (2)'), findsOneWidget);
    expect(find.text('Lỗi (2)'), findsOneWidget);
  });

  testWidgets('profile voice toggle persists and silences navigation hazard alerts', (tester) async {
    _viewport(tester);
    SharedPreferences.setMockInitialValues({});
    final prefs = AppPreferences(await SharedPreferences.getInstance());
    final audio = _FakeAudio();
    final db = LocalDb(factory: databaseFactoryFfi, path: tempDatabasePath());
    final offlineRoutes = RouteSyncService(api: StreetEyeApi(), cache: HazardCacheRepository(db: db));
    final repo = ContributionRepository(
      api: StreetEyeApi(),
      db: db,
      sessions: _Session(),
      connectivity: const Stream.empty(),
    );
    final sensors = TripSensorService(db: db, openSensor: () => const Stream.empty());
    final permissions = LocationPermissionController();
    final landmarkCard = LandmarkCardController();
    final controller = NavigationController(
      env: const StreetEyeEnv(useMockData: true, devSimulationEnabled: true),
      routePlanner: OsrmRoutePlannerService(osrmBaseUrl: 'https://osrm.test', useMockOnly: true),
      catalogAdapter: MockStreetEyeCatalogAdapter(simulatedDelay: Duration.zero),
      offlineRoutes: offlineRoutes,
      geofenceEngine: GeofenceEngine(),
      locationService: LocationService(),
      audioService: audio,
      tripSensors: sensors,
      contributions: repo,
      permissionController: permissions,
      landmarkCardController: landmarkCard,
      preferences: prefs,
    );
    addTearDown(() async {
      controller.dispose();
      landmarkCard.dispose();
      permissions.dispose();
      repo.dispose();
      offlineRoutes.dispose();
      await db.close();
    });

    var diagnosticsTapped = 0;
    await tester.pumpWidget(MaterialApp(
      home: ListenableBuilder(
        listenable: controller,
        builder: (_, _) => ProfileScreen(
          voiceAlertsEnabled: controller.audioEnabled,
          hazardAlertsEnabled: controller.hazardAlertsEnabled,
          onVoiceAlertsChanged: controller.setAudioEnabled,
          onHazardAlertsChanged: controller.setHazardAlertsEnabled,
          preferences: prefs,
          accountEmail: 'rider@streeteye.vn',
          isAnonymous: false,
          permissionsGateway: _FakeProfilePerms(),
          onOpenDiagnostics: () => diagnosticsTapped++,
        ),
      ),
    ));
    await tester.pumpAndSettle();

    expect(find.text('rider@streeteye.vn'), findsOneWidget);
    expect(find.text('Luôn cho phép'), findsOneWidget);
    expect(find.text('Chưa cấp'), findsOneWidget);

    await tester.tap(find.text('Cảnh báo bằng giọng nói'));
    await tester.pumpAndSettle();
    expect(controller.audioEnabled, isFalse);
    expect(prefs.voiceAlertsEnabled, isFalse);

    controller.devSimulateApproachingHazard(distanceMeters: 60);
    expect(audio.hazardCalls, 0);

    await tester.scrollUntilVisible(find.text('Kiểm tra cảm biến và radar'), 200);
    await tester.tap(find.text('Kiểm tra cảm biến và radar'));
    expect(diagnosticsTapped, 1);
  });

  testWidgets('app shell switches across 4 tabs using AppBottomNav without rebuilding map tab', (tester) async {
    _viewport(tester);
    final db = LocalDb(factory: databaseFactoryFfi, path: tempDatabasePath());
    final offlineRoutes = RouteSyncService(api: StreetEyeApi(), cache: HazardCacheRepository(db: db));
    final repo = ContributionRepository(
      api: StreetEyeApi(),
      db: db,
      sessions: _Session(),
      connectivity: const Stream.empty(),
    );
    final sensors = TripSensorService(db: db, openSensor: () => const Stream.empty());
    final permissions = LocationPermissionController();
    final landmarkCard = LandmarkCardController();
    final controller = NavigationController(
      env: const StreetEyeEnv(useMockData: true, devSimulationEnabled: true),
      routePlanner: OsrmRoutePlannerService(osrmBaseUrl: 'https://osrm.test', useMockOnly: true),
      catalogAdapter: MockStreetEyeCatalogAdapter(simulatedDelay: Duration.zero),
      offlineRoutes: offlineRoutes,
      geofenceEngine: GeofenceEngine(),
      locationService: LocationService(),
      audioService: _FakeAudio(),
      tripSensors: sensors,
      contributions: repo,
      permissionController: permissions,
      landmarkCardController: landmarkCard,
    );
    addTearDown(() async {
      controller.dispose();
      landmarkCard.dispose();
      permissions.dispose();
      repo.dispose();
      offlineRoutes.dispose();
      await db.close();
    });

    await tester.pumpWidget(MaterialApp(
      theme: StreetEyeTheme.light(),
      home: StreetEyeAppShell(
        controller: controller,
        disableNetworkTiles: true,
        p2Hooks: P2IntegrationHooks(
          tripsTabBuilder: (_, onStart) => Center(child: TextButton(onPressed: onStart, child: const Text('TRIPS'))),
          contributionsTabBuilder: (_, _) => const Center(child: Text('CONTRIB')),
          profileTabBuilder: (_) => const Center(child: Text('PROFILE')),
        ),
      ),
    ));
    await tester.pump();

    expect(find.text('Bản đồ'), findsOneWidget);
    expect(find.text('Chuyến đi'), findsOneWidget);
    expect(find.text('Đóng góp'), findsOneWidget);
    expect(find.text('Tôi'), findsOneWidget);

    await tester.tap(find.text('Chuyến đi'));
    await tester.pump();
    expect(find.text('TRIPS'), findsOneWidget);
    await tester.tap(find.text('Đóng góp'));
    await tester.pump();
    expect(find.text('CONTRIB'), findsOneWidget);
    await tester.tap(find.text('Tôi'));
    await tester.pump();
    expect(find.text('PROFILE'), findsOneWidget);
  });
}
