import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:geolocator/geolocator.dart';
import 'package:streeteye_test/components/common/permission_rationale_view.dart';
import 'package:streeteye_test/components/navigation/turn_landmark_card.dart';
import 'package:streeteye_test/config/streeteye_env.dart';
import 'package:streeteye_test/models/p1_landmark_models.dart';
import 'package:streeteye_test/models/p1_route_models.dart';
import 'package:streeteye_test/screens/active_navigation_screen.dart';
import 'package:streeteye_test/screens/route_preview_screen.dart';
import 'package:streeteye_test/services/adapters/route_planner_service.dart';
import 'package:streeteye_test/services/adapters/streeteye_catalog_adapter.dart';
import 'package:streeteye_test/services/auth/api_session.dart';
import 'package:streeteye_test/services/contributions/contribution_repository.dart';
import 'package:streeteye_test/services/offline/local_db.dart';
import 'package:streeteye_test/services/offline/hazard_cache_repository.dart';
import 'package:streeteye_test/services/offline/route_sync_service.dart';
import 'package:streeteye_test/services/offline/streeteye_api.dart';
import 'package:streeteye_test/services/radar/audio_radar_service.dart';
import 'package:streeteye_test/services/radar/geofence_engine.dart';
import 'package:streeteye_test/services/radar/location_service.dart';
import 'package:streeteye_test/services/sensors/trip_sensor_service.dart';
import 'package:streeteye_test/state/landmark_card_controller.dart';
import 'package:streeteye_test/state/location_permission_controller.dart';
import 'package:streeteye_test/state/navigation_controller.dart';
import 'package:streeteye_test/theme/streeteye_theme.dart';
import '../helpers/temp_database.dart';

void main() {
  group('TurnLandmarkBanner widget tests (TASK-06)', () {
    testWidgets('Shows photo + attribution when loaded, switches to text fallback on error, and auto-hides on passedTurn', (tester) async {
      final controller = LandmarkCardController();
      addTearDown(controller.dispose);

      late VoidCallback triggerFailed;
      late VoidCallback triggerLoaded;

      await tester.pumpWidget(
        MaterialApp(
          theme: StreetEyeTheme.light(),
          home: Scaffold(
            body: TurnLandmarkBanner(
              controller: controller,
              imageBuilder: (_, image, onLoaded, onFailed) {
                triggerLoaded = onLoaded;
                triggerFailed = onFailed;
                return const ColoredBox(
                  key: Key('mock-landmark-photo'),
                  color: Colors.blueGrey,
                );
              },
            ),
          ),
        ),
      );

      final cue = EnrichedTurnCue(
        maneuverId: 'turn-q10',
        landmarkNameVi: 'Cây xăng Petrolimex bên phải',
        instructionVi: 'Rẽ ngay sau cây xăng bên phải',
        location: const GeoPoint(latitude: 10.7706, longitude: 106.6600),
        approachBearing: 0,
        exitBearing: 90,
        roadName: 'Tô Hiến Thành',
        images: [
          LandmarkImageInfo(
            imageId: 'img-1',
            source: LandmarkImageSource.teamSeed,
            url: 'https://images.example.com/petrolimex.jpg',
            attribution: '© Mapillary · minh họa',
            urlExpiresAt: DateTime.now().toUtc().add(const Duration(hours: 1)),
          ),
        ],
      );

      // 1. Approaching turn -> photo card visible (pump briefly while loading spinner animates)
      controller.onApproachingTurn(cue, isOffline: false, distanceMeters: 90);
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.byKey(const Key('mock-landmark-photo')), findsOneWidget);
      expect(find.text('© Mapillary · minh họa'), findsOneWidget);
      expect(find.text('Rẽ ngay sau cây xăng bên phải'), findsOneWidget);

      triggerLoaded();
      await tester.pumpAndSettle();
      expect(controller.state.imagePhase, LandmarkImagePhase.loaded);

      // 2. Image fails -> smoothly renders text fallback (no stuck loading)
      triggerFailed();
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('mock-landmark-photo')), findsNothing);
      expect(find.textContaining('Mốc: Cây xăng Petrolimex bên phải'), findsOneWidget);
      expect(find.text('Không tải được ảnh · chỉ dẫn chữ'), findsOneWidget);

      // 3. Passed turn -> card auto-hides completely
      controller.onPassedTurn('turn-q10');
      await tester.pumpAndSettle();
      expect(find.textContaining('Mốc: Cây xăng Petrolimex bên phải'), findsNothing);
    });
  });

  group('PermissionRationaleBanner widget tests', () {
    testWidgets('Shows request CTA on temporary denial and Open Settings CTA on permanent denial', (tester) async {
      var requested = 0;
      var openedSettings = 0;

      await tester.pumpWidget(
        MaterialApp(
          theme: StreetEyeTheme.light(),
          home: Scaffold(
            body: PermissionRationaleBanner(
              phase: LocationPermissionPhase.deniedTemporarily,
              onRequestPermission: () => requested++,
              onOpenSettings: () => openedSettings++,
            ),
          ),
        ),
      );

      expect(find.text('Cấp quyền vị trí'), findsOneWidget);
      await tester.tap(find.text('Cấp quyền vị trí'));
      expect(requested, 1);

      await tester.pumpWidget(
        MaterialApp(
          theme: StreetEyeTheme.light(),
          home: Scaffold(
            body: PermissionRationaleBanner(
              phase: LocationPermissionPhase.permanentlyDenied,
              onRequestPermission: () => requested++,
              onOpenSettings: () => openedSettings++,
            ),
          ),
        ),
      );

      expect(find.text('Mở Cài đặt Android'), findsOneWidget);
      await tester.tap(find.text('Mở Cài đặt Android'));
      expect(openedSettings, 1);
    });
  });

  group('RoutePreviewScreen widget tests (TASK-01)', () {
    testWidgets('Renders primary route hazards and swaps cleanly to alternative flood-avoiding route', (tester) async {
      final env = const StreetEyeEnv(useMockData: true, devSimulationEnabled: true);
      final localDb = LocalDb(factory: databaseFactoryFfi, path: tempDatabasePath());
      final offlineRoutes = RouteSyncService(
        api: StreetEyeApi(),
        cache: HazardCacheRepository(db: localDb),
      );
      final contributions = ContributionRepository(
        api: StreetEyeApi(),
        db: localDb,
        connectivity: const Stream.empty(),
        sessions: const NoSessionProvider(),
      );
      final bumps = TripSensorService(db: localDb, openSensor: () => const Stream.empty());
      final permissions = LocationPermissionController();
      final landmarkCard = LandmarkCardController();

      final controller = NavigationController(
        env: env,
        routePlanner: OsrmRoutePlannerService(
          osrmBaseUrl: env.osrmBaseUrl,
          useMockOnly: true,
        ),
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
        contributions.dispose();
        offlineRoutes.dispose();
      });

      await controller.selectDestination(StreetEyePilotData.presets.first);

      await tester.pumpWidget(
        MaterialApp(
          theme: StreetEyeTheme.light(),
          home: Scaffold(
            body: RoutePreviewScreen(
              controller: controller,
              disableNetworkTiles: true,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Primary Q10 route: 15 phút, 3 điểm nguy hiểm, alternative 17 phút.
      expect(find.text('15 phút'), findsOneWidget);
      expect(find.text('3 điểm nguy hiểm trên tuyến'), findsOneWidget);
      expect(find.text('Tuyến khác · 17 phút'), findsOneWidget);
      expect(find.text('Bắt đầu'), findsOneWidget);

      // Tap alternative route -> switches to 17 phút route with 1 hazard.
      final altFinder = find.text('Tuyến khác · 17 phút');
      await tester.ensureVisible(altFinder);
      await tester.pumpAndSettle();
      await tester.tap(altFinder);
      await tester.pumpAndSettle();
      expect(find.text('17 phút'), findsOneWidget);
      expect(find.text('1 điểm nguy hiểm trên tuyến'), findsOneWidget);
    });

    testWidgets('Steps through maneuvers via Xem từng bước and opens HazardDetailSheet with photo', (tester) async {
      final env = const StreetEyeEnv(useMockData: true, devSimulationEnabled: true);
      final localDb = LocalDb(factory: databaseFactoryFfi, path: tempDatabasePath());
      final offlineRoutes = RouteSyncService(
        api: StreetEyeApi(),
        cache: HazardCacheRepository(db: localDb),
      );
      final contributions = ContributionRepository(
        api: StreetEyeApi(),
        db: localDb,
        connectivity: const Stream.empty(),
        sessions: const NoSessionProvider(),
      );
      final bumps = TripSensorService(db: localDb, openSensor: () => const Stream.empty());
      final permissions = LocationPermissionController();
      final landmarkCard = LandmarkCardController();

      final controller = NavigationController(
        env: env,
        routePlanner: OsrmRoutePlannerService(
          osrmBaseUrl: env.osrmBaseUrl,
          useMockOnly: true,
        ),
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
        contributions.dispose();
        offlineRoutes.dispose();
      });

      await controller.selectDestination(StreetEyePilotData.presets.first);

      await tester.pumpWidget(
        MaterialApp(
          theme: StreetEyeTheme.light(),
          home: Scaffold(
            body: RoutePreviewScreen(
              controller: controller,
              disableNetworkTiles: true,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Open Google-Maps-style step preview card
      await tester.tap(find.text('Xem từng bước'));
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.textContaining('Bước 1/2'), findsOneWidget);
      expect(find.textContaining('Rẽ phải vào Tô Hiến Thành'), findsOneWidget);

      // Next step
      await tester.tap(find.text('Tiếp'));
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.textContaining('Bước 2/2'), findsOneWidget);

      // Previous step
      await tester.tap(find.text('Trước'));
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.textContaining('Bước 1/2'), findsOneWidget);

      // Close back to full route
      await tester.tap(find.text('Toàn tuyến'));
      await tester.pumpAndSettle();
      expect(find.textContaining('Bước 1/2'), findsNothing);

      // Expand hazards and open photo detail sheet
      final expandFinder = find.text('Xem danh sách');
      await tester.ensureVisible(expandFinder);
      await tester.pumpAndSettle();
      await tester.tap(expandFinder);
      await tester.pumpAndSettle();
      final hazardRowFinder = find.textContaining('Ổ gà · Lý Thường Kiệt');
      await tester.ensureVisible(hazardRowFinder);
      await tester.pumpAndSettle();
      await tester.tap(hazardRowFinder);
      await tester.pumpAndSettle();
      expect(find.text('Ảnh minh họa hiện trường · mẫu kiểm thử'), findsOneWidget);
    });
  });

  group('ActiveNavigationScreen stability widget tests', () {
    testWidgets('Full-bleed map keeps constant size across audio toggle, landmark expand/collapse, and pan', (tester) async {
      final env = const StreetEyeEnv(useMockData: true, devSimulationEnabled: true);
      final localDb = LocalDb(factory: databaseFactoryFfi, path: tempDatabasePath());
      final offlineRoutes = RouteSyncService(
        api: StreetEyeApi(),
        cache: HazardCacheRepository(db: localDb),
      );
      final contributions = ContributionRepository(
        api: StreetEyeApi(),
        db: localDb,
        connectivity: const Stream.empty(),
        sessions: const NoSessionProvider(),
      );
      final bumps = TripSensorService(db: localDb, openSensor: () => const Stream.empty());
      final permissions = LocationPermissionController();
      final landmarkCard = LandmarkCardController();

      final controller = NavigationController(
        env: env,
        routePlanner: OsrmRoutePlannerService(
          osrmBaseUrl: env.osrmBaseUrl,
          useMockOnly: true,
        ),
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
        contributions.dispose();
        offlineRoutes.dispose();
      });

      await controller.selectDestination(StreetEyePilotData.presets.first);
      await controller.startNavigation(allowWithoutGps: true);

      await tester.pumpWidget(
        MaterialApp(
          theme: StreetEyeTheme.light(),
          home: Scaffold(
            resizeToAvoidBottomInset: false,
            body: ActiveNavigationScreen(
              controller: controller,
              disableNetworkTiles: true,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      final mapFinder = find.byKey(const ValueKey('active-nav-map'));
      final initialSize = tester.getSize(mapFinder);

      // Toggle audio
      await tester.tap(find.byIcon(Icons.volume_up_rounded));
      await tester.pumpAndSettle();
      expect(tester.getSize(mapFinder), initialSize);
      expect(controller.audioEnabled, isFalse);

      // Expand & collapse landmark photo banner over the map
      controller.devSimulateApproachingTurn(withPhoto: true);
      await tester.pump(const Duration(milliseconds: 300));
      expect(tester.getSize(mapFinder), initialSize);

      controller.devSimulatePassedTurn();
      await tester.pump(const Duration(milliseconds: 300));
      expect(tester.getSize(mapFinder), initialSize);

      // User pans map -> reveals "Về giữa" button without resizing map
      controller.onUserPannedMap();
      await tester.pumpAndSettle();
      expect(find.text('Về giữa'), findsOneWidget);
      expect(tester.getSize(mapFinder), initialSize);
    });

    testWidgets('RoutePreviewScreen shows offline route error without overflow and recovers on Thử lại', (tester) async {
      final dest = const DestinationPlace(
        id: 'dest-ben-thanh',
        name: 'Chợ Bến Thành',
        address: 'Quận 1, TP.HCM',
        location: GeoPoint(latitude: 10.7725, longitude: 106.6981),
        regionKey: 'custom',
      );
      final realRoute = PlannedRouteOption(
        id: 'real-route-bt',
        routeRevision: 'bt-1',
        label: 'Tuyến thật',
        summaryNote: 'Qua Lê Lợi',
        distanceMeters: 4200,
        durationSeconds: 12 * 60,
        originLabel: 'Vị trí của bạn',
        destination: dest,
        dataMode: 'demo',
        geometry: const [
          GeoPoint(latitude: 10.7642, longitude: 106.6562),
          GeoPoint(latitude: 10.7725, longitude: 106.6981),
        ],
        maneuvers: const [
          RouteManeuver(
            maneuverId: 'm1',
            location: GeoPoint(latitude: 10.7725, longitude: 106.6981),
            instructionVi: 'Đến Chợ Bến Thành',
          ),
        ],
      );

      var offline = true;
      final planner = _ToggleablePlanner(
        onPlan: (_) async {
          if (offline) throw Exception('no internet');
          return [realRoute];
        },
      );

      final env = const StreetEyeEnv(useMockData: true, devSimulationEnabled: true);
      final localDb = LocalDb(factory: databaseFactoryFfi, path: tempDatabasePath());
      final offlineRoutes = RouteSyncService(
        api: StreetEyeApi(),
        cache: HazardCacheRepository(db: localDb),
      );
      final contributions = ContributionRepository(
        api: StreetEyeApi(),
        db: localDb,
        connectivity: const Stream.empty(),
        sessions: const NoSessionProvider(),
      );
      final bumps = TripSensorService(db: localDb, openSensor: () => const Stream.empty());
      final permissions = LocationPermissionController();
      final landmarkCard = LandmarkCardController();

      final controller = NavigationController(
        env: env,
        routePlanner: planner,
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
        contributions.dispose();
        offlineRoutes.dispose();
      });

      await controller.selectDestination(dest);

      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);

      await tester.pumpWidget(
        MaterialApp(
          theme: StreetEyeTheme.light(),
          home: Scaffold(
            body: RoutePreviewScreen(
              controller: controller,
              disableNetworkTiles: true,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Không tạo được lộ trình'), findsOneWidget);
      expect(find.text('Thử lại'), findsOneWidget);
      expect(find.text('Chọn điểm đến khác'), findsOneWidget);
      expect(tester.takeException(), isNull);

      offline = false;
      await tester.tap(find.text('Thử lại'));
      await tester.pumpAndSettle();

      expect(find.text('12 phút'), findsOneWidget);
      expect(find.text('Bắt đầu'), findsOneWidget);
    });

    testWidgets('ActiveNavigationScreen shows reroute error banner while keeping active turn and map size', (tester) async {
      final dest = StreetEyePilotData.presets.first;
      final activeRoute = PlannedRouteOption(
        id: 'active-keep',
        routeRevision: 'keep-1',
        label: 'Tuyến chính',
        summaryNote: 'Tô Hiến Thành',
        distanceMeters: 900,
        durationSeconds: 180,
        originLabel: 'A',
        destination: dest,
        dataMode: 'demo',
        geometry: const [
          GeoPoint(latitude: 10.7700, longitude: 106.6600),
          GeoPoint(latitude: 10.7760, longitude: 106.6600),
        ],
        maneuvers: const [
          RouteManeuver(
            maneuverId: 'keep-m1',
            location: GeoPoint(latitude: 10.7740, longitude: 106.6600),
            instructionVi: 'Rẽ phải vào Lý Thường Kiệt',
            roadName: 'Lý Thường Kiệt',
          ),
        ],
      );

      var failReroute = false;
      final planner = _ToggleablePlanner(
        onPlan: (_) async {
          if (failReroute) throw Exception('offline');
          return [activeRoute];
        },
      );

      final env = const StreetEyeEnv(useMockData: true, devSimulationEnabled: true);
      final localDb = LocalDb(factory: databaseFactoryFfi, path: tempDatabasePath());
      final offlineRoutes = RouteSyncService(
        api: StreetEyeApi(),
        cache: HazardCacheRepository(db: localDb),
      );
      final contributions = ContributionRepository(
        api: StreetEyeApi(),
        db: localDb,
        connectivity: const Stream.empty(),
        sessions: const NoSessionProvider(),
      );
      final bumps = TripSensorService(db: localDb, openSensor: () => const Stream.empty());
      final permissions = LocationPermissionController();
      final landmarkCard = LandmarkCardController();

      final controller = NavigationController(
        env: env,
        routePlanner: planner,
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
        contributions.dispose();
        offlineRoutes.dispose();
      });

      await controller.selectDestination(dest);
      await controller.startNavigation(allowWithoutGps: true);
      controller.devInjectSampleHazardsOnRoute();
      controller.locationService.onPosition!(
        Position(
          latitude: 10.7720,
          longitude: 106.6615,
          timestamp: DateTime.now(),
          accuracy: 5,
          altitude: 0,
          altitudeAccuracy: 0,
          heading: 0,
          headingAccuracy: 5,
          speed: 5,
          speedAccuracy: 0.5,
        ),
      );

      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);

      await tester.pumpWidget(
        MaterialApp(
          theme: StreetEyeTheme.light(),
          home: Scaffold(
            resizeToAvoidBottomInset: false,
            body: ActiveNavigationScreen(
              controller: controller,
              disableNetworkTiles: true,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      final mapFinder = find.byKey(const ValueKey('active-nav-map'));
      final initialSize = tester.getSize(mapFinder);
      expect(find.text('Bạn đang lệch khỏi tuyến đường'), findsOneWidget);

      failReroute = true;
      await tester.tap(find.text('Tính lại'));
      await tester.pumpAndSettle();

      expect(
        find.text('Không tính lại được tuyến đường. Kiểm tra mạng và thử lại.'),
        findsOneWidget,
      );
      expect(find.text('Thử lại'), findsOneWidget);
      expect(find.text('Rẽ phải vào Lý Thường Kiệt'), findsOneWidget);
      expect(controller.activeHazards, hasLength(3));
      expect(tester.getSize(mapFinder), initialSize);
    });
  });
}

class _ToggleablePlanner implements RoutePlannerService {
  _ToggleablePlanner({required this.onPlan});

  final Future<List<PlannedRouteOption>> Function(DestinationPlace destination)
      onPlan;

  @override
  List<DestinationPlace> get pilotPresets => StreetEyePilotData.presets;

  @override
  Future<List<DestinationPlace>> searchDestinations(String query) async =>
      pilotPresets;

  @override
  Future<DestinationPlace> reverseGeocode(GeoPoint point) async =>
      pilotPresets.first;

  @override
  Future<List<PlannedRouteOption>> planRoutes({
    required GeoPoint origin,
    required String originLabel,
    required DestinationPlace destination,
    required String dataMode,
  }) =>
      onPlan(destination);

  @override
  void close() {}
}
