import 'dart:async';
import 'dart:convert';
import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:geolocator/geolocator.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:streeteye_test/config/streeteye_env.dart';
import 'package:streeteye_test/models/p1_hazard_models.dart';
import 'package:streeteye_test/models/p1_landmark_models.dart';
import 'package:streeteye_test/models/p1_route_models.dart';
import 'package:streeteye_test/services/adapters/route_planner_service.dart';
import 'package:streeteye_test/services/adapters/snapshot_enrichment_adapter.dart';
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
import 'package:streeteye_test/services/radar/radar_models.dart';
import 'package:streeteye_test/services/sensors/trip_sensor_service.dart';
import 'package:streeteye_test/state/landmark_card_controller.dart';
import 'package:streeteye_test/state/location_permission_controller.dart';
import 'package:streeteye_test/state/navigation_controller.dart';
import '../helpers/temp_database.dart';

class _FakeRoutePlanner implements RoutePlannerService {
  _FakeRoutePlanner({
    required this.routesToReturn,
    this.searchHandler,
    this.planHandler,
  });

  List<PlannedRouteOption> routesToReturn;
  final Future<List<DestinationPlace>> Function(String query)? searchHandler;
  final Future<List<PlannedRouteOption>> Function(
    GeoPoint origin,
    DestinationPlace destination,
  )? planHandler;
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
  }) async {
    if (planHandler != null) {
      return planHandler!(origin, destination);
    }
    return routesToReturn;
  }

  @override
  void close() {}
}

class _ControllableCatalogAdapter extends MockStreetEyeCatalogAdapter {
  _ControllableCatalogAdapter({this.previewHandler})
      : super(simulatedDelay: Duration.zero);

  final Future<EnrichedSnapshotData> Function(PlannedRouteOption route)?
      previewHandler;

  @override
  Future<EnrichedSnapshotData> fetchRoutePreviewData(
    PlannedRouteOption route, {
    bool requestOnlineImages = true,
  }) async {
    if (previewHandler != null) return previewHandler!(route);
    return super.fetchRoutePreviewData(
      route,
      requestOnlineImages: requestOnlineImages,
    );
  }
}

Position _gpsPos(
  double lat,
  double lng, {
  double heading = 0,
  double speed = 5,
  double accuracy = 5,
}) {
  return Position(
    latitude: lat,
    longitude: lng,
    timestamp: DateTime.now(),
    accuracy: accuracy,
    altitude: 0,
    altitudeAccuracy: 0,
    heading: heading,
    headingAccuracy: 5,
    speed: speed,
    speedAccuracy: 0.5,
  );
}

class _SilentAudioRadarService extends AudioRadarService {
  @override
  void speakHazard(HazardPoint hazard) {}

  @override
  void enqueue(String text) {}

  @override
  Future<void> dispose() async {}
}

NavigationController _buildController(
  RoutePlannerService planner, {
  StreetEyeCatalogAdapter? catalogAdapter,
  StreetEyeEnv env = const StreetEyeEnv(
    useMockData: true,
    devSimulationEnabled: true,
  ),
}) {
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
    catalogAdapter: catalogAdapter ?? MockStreetEyeCatalogAdapter(),
    offlineRoutes: offlineRoutes,
    geofenceEngine: GeofenceEngine(),
    locationService: LocationService(),
    audioService: _SilentAudioRadarService(),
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

    test('arrival is kept when GPS jumps after parking and cleared by a new route', () async {
      final dest = StreetEyePilotData.presets.first;
      PlannedRouteOption route(String id, double endLat) => PlannedRouteOption(
            id: id,
            routeRevision: id,
            label: id,
            summaryNote: id,
            distanceMeters: 300,
            durationSeconds: 60,
            originLabel: 'A',
            destination: dest,
            dataMode: 'demo',
            geometry: [
              const GeoPoint(latitude: 10.7642, longitude: 106.6562),
              GeoPoint(latitude: endLat, longitude: 106.6562),
            ],
            maneuvers: const [],
          );
      final planner = _FakeRoutePlanner(routesToReturn: [route('near', 10.7660)]);
      final controller = _buildController(planner);
      addTearDown(controller.dispose);
      await controller.selectDestination(dest);
      await controller.startNavigation(allowWithoutGps: true);
      final onPosition = controller.locationService.onPosition!;

      onPosition(_gpsPos(10.7650, 106.6562));
      expect(controller.arrivedAt, isNull);
      onPosition(_gpsPos(10.7659, 106.6562));
      final arrivedAt = controller.arrivedAt;
      expect(arrivedAt, isNotNull);
      onPosition(_gpsPos(10.7664, 106.6562, speed: 0));
      expect(controller.arrivedAt, arrivedAt, reason: '44 m off is GPS noise at a standstill');

      planner.routesToReturn = [route('far', 10.7760)];
      await controller.rerouteFromCurrentPosition();
      expect(controller.arrivedAt, isNull);
    });

    test('landmark card near the destination does not show a turn', () async {
      final dest = StreetEyePilotData.presets.first;
      const end = GeoPoint(latitude: 10.7660, longitude: 106.6562);
      final planner = _FakeRoutePlanner(routesToReturn: [
        PlannedRouteOption(
          id: 'r',
          routeRevision: 'r',
          label: 'r',
          summaryNote: 'r',
          distanceMeters: 200,
          durationSeconds: 60,
          originLabel: 'A',
          destination: dest,
          dataMode: 'demo',
          geometry: const [GeoPoint(latitude: 10.7642, longitude: 106.6562), end],
          maneuvers: const [
            RouteManeuver(
              maneuverId: 'end',
              location: end,
              instructionVi: 'Đến nhà',
              isArrival: true,
            ),
          ],
        ),
      ]);
      final controller = _buildController(
        planner,
        catalogAdapter: _ControllableCatalogAdapter(
          previewHandler: (_) async => const EnrichedSnapshotData(
            hazards: [],
            turnCues: [
              EnrichedTurnCue(
                maneuverId: 'end',
                landmarkNameVi: 'Nhà',
                instructionVi: 'Đến nhà',
                location: end,
                approachBearing: 0,
                exitBearing: 90,
              ),
            ],
            cueFallbackReasons: {},
            warnings: [],
          ),
        ),
      );
      addTearDown(controller.dispose);
      await controller.selectDestination(dest);
      await controller.startNavigation(allowWithoutGps: true);

      controller.locationService.onPosition!(_gpsPos(10.7654, 106.6562));
      final cue = controller.landmarkCardController.state.activeCue!;
      expect(cue.direction, TurnDirection.arrive);
      expect(controller.arrivedAt, isNull);
    });

    test('OSRM arrival step is shown as a destination, not as a turn', () async {
      final client = MockClient((_) async => http.Response(
            jsonEncode({
              'routes': [
                {
                  'distance': 1055,
                  'duration': 150,
                  'geometry': {
                    'coordinates': [
                      [106.6581, 10.7704],
                      [106.6647, 10.7773],
                    ],
                  },
                  'legs': [
                    {
                      'steps': [
                        {
                          'name': 'Tô Hiến Thành',
                          'distance': 1055,
                          'maneuver': {'type': 'depart', 'location': [106.6581, 10.7704]},
                        },
                        {
                          'name': 'Tô Hiến Thành',
                          'distance': 0,
                          'maneuver': {
                            'type': 'arrive',
                            'bearing_before': 51,
                            'bearing_after': 0,
                            'location': [106.6647, 10.7773],
                          },
                        },
                      ],
                    },
                  ],
                },
              ],
            }),
            200,
            headers: const {'content-type': 'application/json; charset=utf-8'},
          ));
      final planner = OsrmRoutePlannerService(osrmBaseUrl: 'https://osrm.test', client: client);
      final routes = await planner.planRoutes(
        origin: const GeoPoint(latitude: 10.7704, longitude: 106.6581),
        originLabel: 'A',
        destination: const DestinationPlace(
          id: 'd',
          name: '300 Tô Hiến Thành',
          address: '',
          location: GeoPoint(latitude: 10.7773, longitude: 106.6647),
          regionKey: 'q10',
        ),
        dataMode: 'live',
      );
      final last = routes.first.maneuvers.single;
      expect(last.instructionVi, 'Đến 300 Tô Hiến Thành');
      expect(last.direction, TurnDirection.arrive);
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

  group('Issue #16: turn progression & segment-based off-route detection', () {
    test('skips missed turns 1 & 2 and shows turn 3 (~55m ahead)', () async {
      final dest = const DestinationPlace(
        id: 'dest-16-1',
        name: 'Điểm đến #16-1',
        address: 'Quận 10',
        location: GeoPoint(latitude: 10.7795, longitude: 106.6600),
        regionKey: 'q10',
      );
      final route = PlannedRouteOption(
        id: 'route-16-1',
        routeRevision: 'rev-1',
        label: 'Tuyến test',
        summaryNote: 'Đường thẳng',
        distanceMeters: 1050,
        durationSeconds: 180,
        originLabel: 'Start',
        destination: dest,
        dataMode: 'demo',
        geometry: [
          for (var i = 0; i <= 19; i++)
            GeoPoint(latitude: 10.7700 + i * 0.0005, longitude: 106.6600),
        ],
        maneuvers: const [
          RouteManeuver(
            maneuverId: 't1',
            location: GeoPoint(latitude: 10.7730, longitude: 106.6600),
            instructionVi: 'Rẽ 1',
          ),
          RouteManeuver(
            maneuverId: 't2',
            location: GeoPoint(latitude: 10.7760, longitude: 106.6600),
            instructionVi: 'Rẽ 2',
          ),
          RouteManeuver(
            maneuverId: 't3',
            location: GeoPoint(latitude: 10.7790, longitude: 106.6600),
            instructionVi: 'Rẽ 3',
          ),
        ],
      );

      final controller = _buildController(_FakeRoutePlanner(routesToReturn: [route]));
      addTearDown(controller.dispose);

      await controller.selectDestination(dest);
      await controller.startNavigation(allowWithoutGps: true);

      for (final lat in const [10.7726, 10.7735, 10.7759, 10.7785]) {
        controller.locationService.onPosition!(_gpsPos(lat, 106.6600));
      }

      expect(controller.nextManeuver?.maneuverId, 't3');
      expect(controller.distanceToNextManeuverMeters, closeTo(55.6, 5.0));
      expect(controller.isOffRoute, isFalse);
    });

    test('long 400m straight segment is not off-route at midpoint, off-route past 90m', () async {
      final dest = const DestinationPlace(
        id: 'dest-16-2',
        name: 'Điểm đến #16-2',
        address: 'Quận 10',
        location: GeoPoint(latitude: 10.7736, longitude: 106.6600),
        regionKey: 'q10',
      );
      final route = PlannedRouteOption(
        id: 'route-16-2',
        routeRevision: 'rev-1',
        label: 'Đường thẳng',
        summaryNote: '400m',
        distanceMeters: 400,
        durationSeconds: 60,
        originLabel: 'Start',
        destination: dest,
        dataMode: 'demo',
        geometry: const [
          GeoPoint(latitude: 10.7700, longitude: 106.6600),
          GeoPoint(latitude: 10.7736, longitude: 106.6600),
        ],
        maneuvers: const [
          RouteManeuver(
            maneuverId: 'dest',
            location: GeoPoint(latitude: 10.7736, longitude: 106.6600),
            instructionVi: 'Đến điểm đến',
          ),
        ],
      );

      final controller = _buildController(_FakeRoutePlanner(routesToReturn: [route]));
      addTearDown(controller.dispose);

      await controller.selectDestination(dest);
      await controller.startNavigation(allowWithoutGps: true);

      controller.locationService.onPosition!(_gpsPos(10.7718, 106.6600));
      expect(controller.isOffRoute, isFalse);

      // > 90m away from the straight segment
      controller.locationService.onPosition!(_gpsPos(10.7718, 106.6610));
      expect(controller.isOffRoute, isTrue);
    });

    test('starting a new trip or rerouting resets turn progression to maneuver 0', () async {
      final dest = StreetEyePilotData.presets.first;
      final routeA = PlannedRouteOption(
        id: 'route-a',
        routeRevision: 'rev-a',
        label: 'A',
        summaryNote: 'A',
        distanceMeters: 700,
        durationSeconds: 120,
        originLabel: 'Start',
        destination: dest,
        dataMode: 'demo',
        geometry: const [
          GeoPoint(latitude: 10.7700, longitude: 106.6600),
          GeoPoint(latitude: 10.7760, longitude: 106.6600),
        ],
        maneuvers: const [
          RouteManeuver(
            maneuverId: 'a1',
            location: GeoPoint(latitude: 10.7720, longitude: 106.6600),
            instructionVi: 'A1',
          ),
          RouteManeuver(
            maneuverId: 'a2',
            location: GeoPoint(latitude: 10.7750, longitude: 106.6600),
            instructionVi: 'A2',
          ),
        ],
      );
      final routeB = PlannedRouteOption(
        id: 'route-b',
        routeRevision: 'rev-b',
        label: 'B',
        summaryNote: 'B',
        distanceMeters: 500,
        durationSeconds: 90,
        originLabel: 'New',
        destination: dest,
        dataMode: 'demo',
        geometry: const [
          GeoPoint(latitude: 10.7740, longitude: 106.6620),
          GeoPoint(latitude: 10.7780, longitude: 106.6620),
        ],
        maneuvers: const [
          RouteManeuver(
            maneuverId: 'b1',
            location: GeoPoint(latitude: 10.7760, longitude: 106.6620),
            instructionVi: 'B1',
          ),
          RouteManeuver(
            maneuverId: 'b2',
            location: GeoPoint(latitude: 10.7780, longitude: 106.6620),
            instructionVi: 'B2',
          ),
        ],
      );

      final planner = _FakeRoutePlanner(routesToReturn: [routeA]);
      final controller = _buildController(planner);
      addTearDown(controller.dispose);

      await controller.selectDestination(dest);
      await controller.startNavigation(allowWithoutGps: true);
      controller.locationService.onPosition!(_gpsPos(10.7735, 106.6600));
      expect(controller.nextManeuver?.maneuverId, 'a2');

      // Exit and restart -> starts at maneuver 0 again
      await controller.exitNavigation(keepPreview: true);
      await controller.startNavigation(allowWithoutGps: true);
      expect(controller.nextManeuver?.maneuverId, 'a1');

      // Advance again, then reroute -> resets to first maneuver of new route
      controller.locationService.onPosition!(_gpsPos(10.7735, 106.6600));
      expect(controller.nextManeuver?.maneuverId, 'a2');
      planner.routesToReturn = [routeB];
      await controller.rerouteFromCurrentPosition();
      expect(controller.nextManeuver?.maneuverId, 'b1');
    });
  });

  group('Issue #21: no silent demo route fallback & safe reroute errors', () {
    test('OsrmRoutePlannerService propagates errors when useMockOnly is false and keeps demo routes when true', () async {
      final failingClient = MockClient((_) async => http.Response('fail', 500));
      final liveService = OsrmRoutePlannerService(
        osrmBaseUrl: 'https://router.project-osrm.org',
        useMockOnly: false,
        client: failingClient,
      );
      addTearDown(liveService.close);

      await expectLater(
        liveService.planRoutes(
          origin: const GeoPoint(latitude: 10.80, longitude: 106.70),
          originLabel: 'Origin',
          destination: StreetEyePilotData.presets.first,
          dataMode: 'demo',
        ),
        throwsException,
      );

      final mockService = OsrmRoutePlannerService(
        osrmBaseUrl: 'https://router.project-osrm.org',
        useMockOnly: true,
        client: failingClient,
      );
      addTearDown(mockService.close);

      final mockRoutes = await mockService.planRoutes(
        origin: StreetEyePilotData.defaultQ10Origin,
        originLabel: 'Origin',
        destination: StreetEyePilotData.presets.first,
        dataMode: 'demo',
      );
      expect(mockRoutes, isNotEmpty);
    });

    test('selectDestination shows error offline and retryRoutePreview fetches real route after recovery', () async {
      final dest = const DestinationPlace(
        id: 'dest-far',
        name: 'Bến Thành',
        address: 'Quận 1',
        location: GeoPoint(latitude: 10.7725, longitude: 106.6981),
        regionKey: 'custom',
      );
      final realRoute = PlannedRouteOption(
        id: 'real-ben-thanh',
        routeRevision: 'real-1',
        label: 'Tuyến thật',
        summaryNote: 'Qua Võ Thị Sáu',
        distanceMeters: 4200,
        durationSeconds: 720,
        originLabel: 'Start',
        destination: dest,
        dataMode: 'demo',
        geometry: const [
          GeoPoint(latitude: 10.7642, longitude: 106.6562),
          GeoPoint(latitude: 10.7725, longitude: 106.6981),
        ],
        maneuvers: const [
          RouteManeuver(
            maneuverId: 'bt-1',
            location: GeoPoint(latitude: 10.7725, longitude: 106.6981),
            instructionVi: 'Đến Chợ Bến Thành',
          ),
        ],
      );

      var isOffline = true;
      final planner = _FakeRoutePlanner(
        routesToReturn: const [],
        planHandler: (_, _) async {
          if (isOffline) throw Exception('no network');
          return [realRoute];
        },
      );
      final controller = _buildController(planner);
      addTearDown(controller.dispose);

      await controller.selectDestination(dest);
      expect(controller.selectedRoute, isNull);
      expect(controller.routeError, isNotNull);

      isOffline = false;
      await controller.retryRoutePreview();
      expect(controller.selectedRoute?.id, 'real-ben-thanh');
      expect(controller.routeError, isNull);
    });

    test('rerouteFromCurrentPosition failure (exception or empty) preserves active route, cues, hazards, and off-route flag', () async {
      final dest = StreetEyePilotData.presets.first;
      final activeRoute = PlannedRouteOption(
        id: 'keep-me',
        routeRevision: 'keep-1',
        label: 'Giữ nguyên',
        summaryNote: 'Tuyến hiện tại',
        distanceMeters: 800,
        durationSeconds: 180,
        originLabel: 'Start',
        destination: dest,
        dataMode: 'demo',
        geometry: const [
          GeoPoint(latitude: 10.7700, longitude: 106.6600),
          GeoPoint(latitude: 10.7750, longitude: 106.6600),
        ],
        maneuvers: const [
          RouteManeuver(
            maneuverId: 'keep-m1',
            location: GeoPoint(latitude: 10.7730, longitude: 106.6600),
            instructionVi: 'Rẽ giữ nguyên',
          ),
        ],
      );

      var mode = 'ok';
      final planner = _FakeRoutePlanner(
        routesToReturn: [activeRoute],
        planHandler: (_, _) async {
          if (mode == 'throw') throw Exception('network down');
          if (mode == 'empty') return const [];
          return [activeRoute];
        },
      );
      final controller = _buildController(planner);
      addTearDown(controller.dispose);

      await controller.selectDestination(dest);
      await controller.startNavigation(allowWithoutGps: true);
      controller.devInjectSampleHazardsOnRoute();
      controller.devSimulateApproachingTurn(withPhoto: false);
      controller.devSimulateApproachingHazard(distanceMeters: 80);
      controller.locationService.onPosition!(_gpsPos(10.7720, 106.6615)); // >90m off-route

      expect(controller.isOffRoute, isTrue);
      final savedRouteId = controller.selectedRoute!.id;
      final savedManeuverId = controller.nextManeuver!.maneuverId;
      final savedDistance = controller.distanceToNextManeuverMeters;
      final savedHazardIds = controller.activeHazards.map((h) => h.id).toList();
      final savedApproachingId = controller.approachingHazard?.hazard.id;
      final savedCueId = controller.landmarkCardController.state.activeCue?.maneuverId;

      for (final failMode in const ['throw', 'empty']) {
        mode = failMode;
        await controller.rerouteFromCurrentPosition();

        expect(controller.selectedRoute?.id, savedRouteId);
        expect(controller.nextManeuver?.maneuverId, savedManeuverId);
        expect(controller.distanceToNextManeuverMeters, savedDistance);
        expect(controller.activeHazards.map((h) => h.id).toList(), savedHazardIds);
        expect(controller.approachingHazard?.hazard.id, savedApproachingId);
        expect(controller.landmarkCardController.state.activeCue?.maneuverId, savedCueId);
        expect(controller.isOffRoute, isTrue);
        expect(controller.rerouteError, isNotNull);
        expect(controller.routeError, isNotNull);
        expect(controller.isRerouting, isFalse);
      }
    });
  });

  group('Issue #25: stale route & snapshot request cancellation', () {
    PlannedRouteOption simpleRoute(String id, DestinationPlace dest) =>
        PlannedRouteOption(
          id: id,
          routeRevision: '$id-1',
          label: id,
          summaryNote: id,
          distanceMeters: 500,
          durationSeconds: 100,
          originLabel: 'A',
          destination: dest,
          dataMode: 'demo',
          geometry: [StreetEyePilotData.defaultQ10Origin, dest.location],
          maneuvers: [
            RouteManeuver(
              maneuverId: '$id-m1',
              location: dest.location,
              instructionVi: 'Đến ${dest.name}',
            ),
          ],
        );

    EnrichedHazard simpleHazard(String id) => EnrichedHazard(
          id: id,
          category: HazardCategory.pothole,
          severity: 'high',
          location: StreetEyePilotData.defaultQ10Origin,
          alertEligible: true,
          status: 'active',
        );

    test('rapid destination switch A -> B ignores late route A and late error from A', () async {
      final destA = StreetEyePilotData.presets[0];
      final destB = StreetEyePilotData.presets[1];
      final compA = Completer<List<PlannedRouteOption>>();
      final compB = Completer<List<PlannedRouteOption>>();

      final planner = _FakeRoutePlanner(
        routesToReturn: const [],
        planHandler: (_, dest) => dest.id == destA.id ? compA.future : compB.future,
      );
      final controller = _buildController(planner);
      addTearDown(controller.dispose);

      final futA = controller.selectDestination(destA);
      final futB = controller.selectDestination(destB);

      compB.complete([simpleRoute('route-b', destB)]);
      await futB;
      expect(controller.selectedDestination?.id, destB.id);
      expect(controller.selectedRoute?.id, 'route-b');

      // Late A result must not overwrite B
      compA.complete([simpleRoute('route-a', destA)]);
      await futA;
      expect(controller.selectedDestination?.id, destB.id);
      expect(controller.selectedRoute?.id, 'route-b');
      expect(controller.routeError, isNull);

      // Now test late error from A after B succeeded
      final errA = Completer<List<PlannedRouteOption>>();
      final okB = Completer<List<PlannedRouteOption>>();
      final planner2 = _FakeRoutePlanner(
        routesToReturn: const [],
        planHandler: (_, dest) => dest.id == destA.id ? errA.future : okB.future,
      );
      final controller2 = _buildController(planner2);
      addTearDown(controller2.dispose);

      final futErrA = controller2.selectDestination(destA);
      final futOkB = controller2.selectDestination(destB);
      okB.complete([simpleRoute('route-b2', destB)]);
      await futOkB;

      errA.completeError(Exception('late failure A'));
      await futErrA;
      expect(controller2.selectedRoute?.id, 'route-b2');
      expect(controller2.routeError, isNull);
    });

    test('late snapshot result or error from A does not overwrite B hazards or routeError', () async {
      final destA = StreetEyePilotData.presets[0];
      final destB = StreetEyePilotData.presets[1];
      final snapA = Completer<EnrichedSnapshotData>();
      final snapB = Completer<EnrichedSnapshotData>();

      final catalog = _ControllableCatalogAdapter(
        previewHandler: (r) => r.id == 'route-a' ? snapA.future : snapB.future,
      );
      final planner = _FakeRoutePlanner(
        routesToReturn: const [],
        planHandler: (_, dest) async => [
          simpleRoute(dest.id == destA.id ? 'route-a' : 'route-b', dest),
        ],
      );
      final controller = _buildController(planner, catalogAdapter: catalog);
      addTearDown(controller.dispose);

      final futA = controller.selectDestination(destA);
      await Future<void>.delayed(Duration.zero);
      final futB = controller.selectDestination(destB);

      snapB.complete(EnrichedSnapshotData(
        hazards: [simpleHazard('hazard-b')],
        turnCues: const [],
        cueFallbackReasons: const {},
        warnings: const [],
      ));
      await futB;
      expect(controller.activeHazards.map((h) => h.id), ['hazard-b']);

      snapA.completeError(Exception('late snapshot error A'));
      await futA;
      expect(controller.activeHazards.map((h) => h.id), ['hazard-b']);
      expect(controller.routeError, isNull);
    });

    test('exiting navigation while reroute is in-flight ignores late success and late error', () async {
      final dest = StreetEyePilotData.presets.first;
      final initialRoute = simpleRoute('initial', dest);
      final rerouteComp = Completer<List<PlannedRouteOption>>();
      var callCount = 0;
      final planner = _FakeRoutePlanner(
        routesToReturn: [initialRoute],
        planHandler: (_, _) {
          callCount++;
          if (callCount == 1) return Future.value([initialRoute]);
          return rerouteComp.future;
        },
      );
      final controller = _buildController(planner);
      addTearDown(controller.dispose);

      await controller.selectDestination(dest);
      await controller.startNavigation(allowWithoutGps: true);

      final rerouteFuture = controller.rerouteFromCurrentPosition();
      expect(controller.isRerouting, isTrue);

      await controller.exitNavigation();
      expect(controller.phase, P1NavigationPhase.explore);
      expect(controller.isRerouting, isFalse);

      rerouteComp.complete([simpleRoute('stale-reroute', dest)]);
      await rerouteFuture;
      expect(controller.phase, P1NavigationPhase.explore);
      expect(controller.selectedRoute?.id, 'initial');
      expect(controller.rerouteError, isNull);
      expect(controller.routeError, isNull);
      expect(controller.isRerouting, isFalse);
    });

    test('backToExplore while selectDestination is in-flight ignores late route and error', () async {
      final dest = StreetEyePilotData.presets.first;
      final pending = Completer<List<PlannedRouteOption>>();
      final planner = _FakeRoutePlanner(
        routesToReturn: const [],
        planHandler: (_, _) => pending.future,
      );
      final controller = _buildController(planner);
      addTearDown(controller.dispose);

      final fut = controller.selectDestination(dest);
      controller.backToExplore();
      expect(controller.phase, P1NavigationPhase.explore);
      expect(controller.isLoadingRoutes, isFalse);

      pending.completeError(Exception('late error after back'));
      await fut;
      expect(controller.phase, P1NavigationPhase.explore);
      expect(controller.routeError, isNull);
      expect(controller.selectedRoute, isNull);
    });
  });
}
