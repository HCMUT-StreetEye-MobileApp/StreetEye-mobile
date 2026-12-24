import 'dart:async';
import 'dart:convert';
import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:streeteye_test/config/streeteye_env.dart';
import 'package:streeteye_test/models/p1_landmark_models.dart';
import 'package:streeteye_test/models/p1_route_models.dart';
import 'package:streeteye_test/services/adapters/route_planner_service.dart';
import 'package:streeteye_test/services/adapters/streeteye_catalog_adapter.dart';
import 'package:streeteye_test/services/auth/api_session.dart';
import 'package:streeteye_test/services/contributions/contribution_repository.dart';
import 'package:streeteye_test/services/offline/hazard_cache_repository.dart';
import 'package:streeteye_test/services/offline/local_db.dart';
import 'package:streeteye_test/services/offline/route_sync_service.dart';
import 'package:streeteye_test/services/offline/streeteye_api.dart';
import 'package:streeteye_test/services/radar/audio_radar_service.dart';
import 'package:streeteye_test/services/radar/geofence_engine.dart';
import 'package:streeteye_test/services/radar/location_service.dart';
import 'package:streeteye_test/services/sensors/trip_sensor_service.dart';
import 'package:streeteye_test/state/landmark_card_controller.dart';
import 'package:streeteye_test/state/location_permission_controller.dart';
import 'package:streeteye_test/state/navigation_controller.dart';
import '../helpers/temp_database.dart';

class _FakeRoutePlanner implements RoutePlannerService {
  _FakeRoutePlanner({
    required this.routesToReturn,
    this.searchHandler,
  });

  List<PlannedRouteOption> routesToReturn;
  final Future<List<DestinationPlace>> Function(String query)? searchHandler;
  final List<String> searchedQueries = [];

  @override
  List<DestinationPlace> get pilotPresets => StreetEyePilotData.presets;

  @override
  Future<List<DestinationPlace>> searchDestinations(String query) async {
    searchedQueries.add(query);
    if (searchHandler != null) return searchHandler!(query);
    return pilotPresets;
  }

  @override
  Future<DestinationPlace> reverseGeocode(GeoPoint point) async =>
      pilotPresets.first;

  @override
  Future<List<PlannedRouteOption>> planRoutes({
    required GeoPoint origin,
    required String originLabel,
    required DestinationPlace destination,
    required String dataMode,
  }) async =>
      routesToReturn;

  @override
  void close() {}
}

NavigationController _buildController(RoutePlannerService planner) {
  const env = StreetEyeEnv(useMockData: true, devSimulationEnabled: true);
  final localDb = LocalDb(factory: databaseFactoryFfi, path: tempDatabasePath());
  final offlineRoutes = RouteSyncService(
    api: StreetEyeApi(),
    cache: HazardCacheRepository(db: localDb),
  );
  final contributions = ContributionRepository(
    api: StreetEyeApi(),
    db: localDb,
    sessions: const NoSessionProvider(),
    connectivity: const Stream.empty(),
  );
  return NavigationController(
    env: env,
    routePlanner: planner,
    catalogAdapter: MockStreetEyeCatalogAdapter(),
    offlineRoutes: offlineRoutes,
    geofenceEngine: GeofenceEngine(),
    locationService: LocationService(),
    audioService: AudioRadarService(),
    tripSensors: TripSensorService(db: localDb, openSensor: () => const Stream.empty()),
    contributions: contributions,
    permissionController: LocationPermissionController(),
    landmarkCardController: LandmarkCardController(),
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('P1 bug fixes verification', () {
    test('rerouteFromCurrentPosition immediately updates next maneuver distance and resets landmark card', () async {
      final dest = StreetEyePilotData.presets.first;
      final farRoute = PlannedRouteOption(
        id: 'r-far',
        routeRevision: 'far-1',
        label: 'Far',
        summaryNote: 'Far',
        distanceMeters: 20000,
        durationSeconds: 1800,
        originLabel: 'A',
        destination: dest,
        dataMode: 'demo',
        geometry: const [
          GeoPoint(latitude: 10.7642, longitude: 106.6562),
          GeoPoint(latitude: 10.8200, longitude: 106.7500),
        ],
        maneuvers: const [
          RouteManeuver(
            maneuverId: 'm-far',
            location: GeoPoint(latitude: 10.8200, longitude: 106.7500),
            instructionVi: 'Rẽ trái',
          ),
        ],
      );
      final nearRoute = PlannedRouteOption(
        id: 'r-near',
        routeRevision: 'near-1',
        label: 'Near',
        summaryNote: 'Near',
        distanceMeters: 300,
        durationSeconds: 60,
        originLabel: 'B',
        destination: dest,
        dataMode: 'demo',
        geometry: const [
          GeoPoint(latitude: 10.7642, longitude: 106.6562),
          GeoPoint(latitude: 10.7660, longitude: 106.6562),
        ],
        maneuvers: const [
          RouteManeuver(
            maneuverId: 'm-near',
            location: GeoPoint(latitude: 10.7660, longitude: 106.6562),
            instructionVi: 'Rẽ phải',
          ),
        ],
      );

      final planner = _FakeRoutePlanner(routesToReturn: [farRoute]);
      final controller = _buildController(planner);
      addTearDown(controller.dispose);

      await controller.selectDestination(dest);
      await controller.startNavigation(allowWithoutGps: true);
      controller.landmarkCardController.onApproachingTurn(
        const EnrichedTurnCue(
          maneuverId: 'm-far',
          landmarkNameVi: 'Mốc cũ',
          instructionVi: 'Rẽ trái',
          location: GeoPoint(latitude: 10.82, longitude: 106.75),
          approachBearing: 0,
        ),
        isOffline: false,
        distanceMeters: 18500,
      );
      expect(controller.landmarkCardController.state.isVisible, isTrue);

      planner.routesToReturn = [nearRoute];
      await controller.rerouteFromCurrentPosition();

      expect(controller.landmarkCardController.state.isVisible, isFalse);
      expect(controller.distanceToNextManeuverMeters, isNotNull);
      expect(controller.distanceToNextManeuverMeters!, lessThan(400));
      expect(controller.remainingDistanceMeters, 300);
    });

    test('searchDestination debounces rapid keystrokes and drops stale out-of-order results', () {
      fakeAsync((async) {
        final pending = <String, Completer<List<DestinationPlace>>>{};
        final planner = _FakeRoutePlanner(
          routesToReturn: const [],
          searchHandler: (query) {
            final c = Completer<List<DestinationPlace>>();
            pending[query] = c;
            return c.future;
          },
        );
        final controller = _buildController(planner);

        // Rapid typing should only fire one remote call after 350ms
        controller.searchDestination('Chợ');
        async.elapse(const Duration(milliseconds: 100));
        controller.searchDestination('Chợ Bến');
        async.elapse(const Duration(milliseconds: 100));
        controller.searchDestination('Chợ Bến Thành');
        expect(planner.searchedQueries, isEmpty);

        async.elapse(const Duration(milliseconds: 350));
        expect(planner.searchedQueries, ['Chợ Bến Thành']);

        // Immediate newer search supersedes previous in-flight search
        controller.searchDestination('Bách Khoa', immediate: true);
        expect(planner.searchedQueries, ['Chợ Bến Thành', 'Bách Khoa']);

        final newPlace = StreetEyePilotData.presets.first;
        final stalePlace = StreetEyePilotData.presets.last;
        pending['Bách Khoa']!.complete([newPlace]);
        async.flushMicrotasks();
        expect(controller.searchResults, [newPlace]);

        pending['Chợ Bến Thành']!.complete([stalePlace]);
        async.flushMicrotasks();
        expect(controller.searchResults, [newPlace]);

        controller.dispose();
      });
    });

    test('OsrmRoutePlannerService sends lang=default to Photon and produces distinct via summaries', () async {
      final seenUris = <Uri>[];
      final client = MockClient((req) async {
        seenUris.add(req.url);
        if (req.url.host == 'photon.komoot.io') {
          return http.Response(
            jsonEncode({
              'features': [
                {
                  'properties': {
                    'osm_id': 1,
                    'name': 'Chợ Bến Thành',
                    'street': 'Lê Lợi',
                    'city': 'Thành phố Hồ Chí Minh',
                  },
                  'geometry': {
                    'coordinates': [106.6981, 10.7725],
                  },
                },
              ],
            }),
            200,
            headers: const {'content-type': 'application/json; charset=utf-8'},
          );
        }

        // Two OSRM routes sharing "Đường Chung" first, then diverging
        return http.Response(
          jsonEncode({
            'routes': [
              {
                'distance': 4000,
                'duration': 600,
                'geometry': {
                  'coordinates': [
                    [106.65, 10.76],
                    [106.66, 10.77],
                  ],
                },
                'legs': [
                  {
                    'steps': [
                      {
                        'name': 'Đường Chung',
                        'distance': 1500,
                        'maneuver': {'type': 'depart', 'location': [106.65, 10.76]},
                      },
                      {
                        'name': 'Lý Thường Kiệt',
                        'distance': 1200,
                        'maneuver': {'type': 'turn', 'modifier': 'right', 'location': [106.655, 10.765]},
                      },
                    ],
                  },
                ],
              },
              {
                'distance': 4600,
                'duration': 720,
                'geometry': {
                  'coordinates': [
                    [106.65, 10.76],
                    [106.67, 10.77],
                  ],
                },
                'legs': [
                  {
                    'steps': [
                      {
                        'name': 'Đường Chung',
                        'distance': 1500,
                        'maneuver': {'type': 'depart', 'location': [106.65, 10.76]},
                      },
                      {
                        'name': 'Cách Mạng Tháng 8',
                        'distance': 1300,
                        'maneuver': {'type': 'turn', 'modifier': 'left', 'location': [106.66, 10.762]},
                      },
                    ],
                  },
                ],
              },
            ],
          }),
          200,
          headers: const {'content-type': 'application/json; charset=utf-8'},
        );
      });

      final service = OsrmRoutePlannerService(
        osrmBaseUrl: 'https://router.project-osrm.org',
        client: client,
      );
      addTearDown(service.close);

      final places = await service.searchDestinations('Chợ Bến Thành');
      expect(places.first.name, 'Chợ Bến Thành');
      final photonSearch = seenUris.firstWhere((u) => u.path == '/api/');
      expect(photonSearch.queryParameters['lang'], 'default');

      await service.reverseGeocode(const GeoPoint(latitude: 10.77, longitude: 106.69));
      final photonReverse = seenUris.firstWhere((u) => u.path == '/reverse');
      expect(photonReverse.queryParameters['lang'], 'default');

      final routes = await service.planRoutes(
        origin: StreetEyePilotData.defaultQ10Origin,
        originLabel: 'A',
        destination: StreetEyePilotData.presets.first,
        dataMode: 'demo',
      );
      expect(routes.length, 2);
      expect(routes[0].summaryNote, 'Qua Lý Thường Kiệt');
      expect(routes[1].summaryNote, 'Qua Cách Mạng Tháng 8');
      expect(routes[0].maneuvers.first.segmentDistanceMeters, 1500);
      expect(routes[0].maneuvers.first.afterTurnDistanceMeters, 1200);
      expect(routes[1].maneuvers.first.segmentDistanceMeters, 1500);
      expect(routes[1].maneuvers.first.afterTurnDistanceMeters, 1300);
    });
  });
}
