import 'dart:async';
import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';
import 'package:sentry_flutter/sentry_flutter.dart' show SentryNavigatorObserver;
import 'package:wakelock_plus/wakelock_plus.dart';
import 'components/report/report_hooks.dart';
import 'config/streeteye_env.dart';
import 'screens/app_shell_screen.dart';
import 'screens/location_access_screen.dart';
import 'screens/welcome_screen.dart';
import 'services/adapters/p2_hooks.dart';
import 'services/adapters/route_planner_service.dart';
import 'services/adapters/streeteye_catalog_adapter.dart';
import 'services/adapters/supabase_anon_session_provider.dart';
import 'services/auth/api_session.dart';
import 'services/auth/google_token_source.dart';
import 'services/contributions/contribution_repository.dart';
import 'services/monitoring/app_monitor.dart';
import 'services/offline/hazard_cache_repository.dart';
import 'services/offline/local_db.dart';
import 'services/offline/route_sync_service.dart';
import 'services/offline/streeteye_api.dart';
import 'services/photos/photo_upload_service.dart';
import 'services/preferences/app_preferences.dart';
import 'services/radar/audio_radar_service.dart';
import 'services/radar/geofence_engine.dart';
import 'services/radar/location_service.dart';
import 'services/sensors/trip_sensor_service.dart';
import 'services/trips/trip_history_store.dart';
import 'state/landmark_card_controller.dart';
import 'state/location_permission_controller.dart';
import 'state/navigation_controller.dart';
import 'theme/streeteye_theme.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  final preferences = await AppPreferences.load();
  await AppMonitor.run(
    StreetEyeEnv.sentryDsn,
    () => runApp(StreetEyeApp(preferences: preferences)),
  );
}

class StreetEyeApp extends StatefulWidget {
  const StreetEyeApp({
    super.key,
    this.env,
    this.reportHooks,
    this.preferences,
  });

  final StreetEyeEnv? env;

  /// Quick report, post-pass verification, hazard detail, and post-ride review.
  /// Null uses [buildReportHooks]; pass `const P2IntegrationHooks()` to fall
  /// back to the starter widgets.
  final P2IntegrationHooks? reportHooks;

  /// Optional preloaded preferences for testing or custom startup.
  final AppPreferences? preferences;

  @override
  State<StreetEyeApp> createState() => _StreetEyeAppState();
}

class _StreetEyeAppState extends State<StreetEyeApp> {
  late final StreetEyeEnv _env;
  late final StreetEyeApi _reportApi;
  late final RouteSyncService _offlineRoutes;
  late final ContributionRepository _contributions;
  late final PhotoUploadService _photoService;
  late final TripHistoryStore _tripHistory;
  SupabaseAnonSessionProvider? _supabaseSessions;
  late final TripSensorService _tripSensors;
  late final LocationService _locationService;
  late final AudioRadarService _audioService;
  late final LocationPermissionController _permissionController;
  late final LandmarkCardController _landmarkCardController;
  late final NavigationController _navigationController;
  late final P2IntegrationHooks _reportHooks;

  // Render's free plan needs around 20 seconds to wake up.
  static const _apiTimeout = Duration(seconds: 60);
  static const _catalogTimeout = Duration(seconds: 30);

  StreetEyeApi _monitoredApi() => StreetEyeApi(
        baseUrl: _env.apiBaseUrl,
        timeout: _apiTimeout,
        client: MonitoredClient(timeout: _apiTimeout),
      );

  @override
  void initState() {
    super.initState();
    _env = widget.env ?? StreetEyeEnv.fromEnvironment();

    final apiForRoutes = _monitoredApi();
    final apiForContributions = _monitoredApi();
    _reportApi = _monitoredApi();

    // One SQLite file for the route cache, bumps, trips, photos, and outbox.
    final localDb = LocalDb.instance;
    _tripHistory = TripHistoryStore(db: localDb);
    _offlineRoutes = RouteSyncService(
      api: apiForRoutes,
      cache: HazardCacheRepository(db: localDb),
    );
    final SessionProvider sessionProvider =
        FixedTokenSessionProvider.fromJwt(_env.devAccessToken) ??
            (_env.hasSupabaseAnonConfig
                ? (_supabaseSessions = SupabaseAnonSessionProvider(
                    supabaseUrl: _env.supabaseUrl,
                    anonKey: _env.supabaseAnonKey,
                    // Only the Android client is registered with Google.
                    google: _env.googleWebClientId.isNotEmpty &&
                            !kIsWeb &&
                            defaultTargetPlatform == TargetPlatform.android
                        ? GoogleSignInTokenSource(_env.googleWebClientId)
                        : null,
                  ))
                : const NoSessionProvider());

    _contributions = ContributionRepository(
      api: apiForContributions,
      db: localDb,
      sessions: sessionProvider,
      dataMode: _env.dataMode,
    );
    _photoService = PhotoUploadService(
      api: _reportApi,
      sessions: sessionProvider,
      contributions: _contributions,
      db: localDb,
    );
    // The sensors save each bump straight into LocalDb; the review list
    // re-reads it.
    _tripSensors = TripSensorService(db: localDb)
      ..onBump = ((_) => unawaited(_contributions.refresh()))
      ..onError = ((e) => debugPrint('Trip sensors: $e'));
    _locationService = LocationService();
    _audioService = AudioRadarService();
    _permissionController = LocationPermissionController();
    _landmarkCardController = LandmarkCardController();

    // Switch between Mock Repository and live P5 API via STREETEYE_USE_MOCK_DATA.
    final StreetEyeCatalogAdapter catalogAdapter = _env.useMockData
        ? MockStreetEyeCatalogAdapter()
        : LiveStreetEyeCatalogAdapter(
            baseUrl: _env.apiBaseUrl,
            timeout: _catalogTimeout,
            client: MonitoredClient(timeout: _catalogTimeout),
          );

    final RoutePlannerService routePlanner = OsrmRoutePlannerService(
      osrmBaseUrl: _env.osrmBaseUrl,
      useMockOnly: _env.useMockData,
    );

    _navigationController = NavigationController(
      env: _env,
      routePlanner: routePlanner,
      catalogAdapter: catalogAdapter,
      offlineRoutes: _offlineRoutes,
      geofenceEngine: GeofenceEngine(),
      locationService: _locationService,
      audioService: _audioService,
      tripSensors: _tripSensors,
      contributions: _contributions,
      permissionController: _permissionController,
      landmarkCardController: _landmarkCardController,
      preferences: widget.preferences,
      tripHistory: _tripHistory,
      onWakelockToggle: (enabled) => WakelockPlus.toggle(enable: enabled),
    );
    _reportHooks = widget.reportHooks ??
        buildReportHooks(
          _navigationController,
          emailAuth: _supabaseSessions,
          api: _reportApi,
          sessions: sessionProvider,
          photoService: _photoService,
          tripHistory: _tripHistory,
          preferences: widget.preferences,
          onSignOut: _supabaseSessions?.signOut,
        );

    unawaited(_navigationController.initialize());
    unawaited(_photoService.start());
  }

  @override
  void dispose() {
    _navigationController.dispose();
    _landmarkCardController.dispose();
    _permissionController.dispose();
    _photoService.dispose();
    _contributions.dispose();
    _reportApi.close();
    _supabaseSessions?.close();
    _offlineRoutes.dispose();
    unawaited(_locationService.stop());
    unawaited(_audioService.dispose());
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'StreetEye',
      debugShowCheckedModeBanner: false,
      theme: StreetEyeTheme.light(),
      navigatorObservers: [SentryNavigatorObserver()],
      home: WelcomeGate(
        preferences: widget.preferences,
        child: LocationGate(
          permissions: _permissionController,
          onGranted: () => unawaited(_navigationController.locateCurrentPosition()),
          child: StreetEyeAppShell(
            controller: _navigationController,
            p2Hooks: _reportHooks,
          ),
        ),
      ),
    );
  }
}
