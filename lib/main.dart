import 'dart:async';
import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';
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
import 'services/adapters/web_contribution_store.dart';
import 'services/auth/api_session.dart';
import 'services/contributions/contribution_repository.dart';
import 'services/contributions/contribution_store.dart';
import 'services/offline/offline_route_repository.dart';
import 'services/offline/route_cache_store.dart';
import 'services/offline/streeteye_api.dart';
import 'services/preferences/app_preferences.dart';
import 'services/radar/audio_radar_service.dart';
import 'services/radar/geofence_engine.dart';
import 'services/radar/location_service.dart';
import 'services/sensors/bump_recorder.dart';
import 'state/landmark_card_controller.dart';
import 'state/location_permission_controller.dart';
import 'state/navigation_controller.dart';
import 'theme/streeteye_theme.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(const StreetEyeApp());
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
  late final OfflineRouteRepository _offlineRoutes;
  late final ContributionRepository _contributions;
  SupabaseAnonSessionProvider? _supabaseSessions;
  late final BumpRecorder _bumpRecorder;
  late final LocationService _locationService;
  late final AudioRadarService _audioService;
  late final LocationPermissionController _permissionController;
  late final LandmarkCardController _landmarkCardController;
  late final NavigationController _navigationController;
  late final P2IntegrationHooks _reportHooks;

  @override
  void initState() {
    super.initState();
    _env = widget.env ?? StreetEyeEnv.fromEnvironment();

    final apiForRoutes = StreetEyeApi(baseUrl: _env.apiBaseUrl);
    final apiForContributions = StreetEyeApi(baseUrl: _env.apiBaseUrl);

    _offlineRoutes = OfflineRouteRepository(
      api: apiForRoutes,
      store: RouteCacheStore(),
    );
    final SessionProvider sessionProvider =
        FixedTokenSessionProvider.fromJwt(_env.devAccessToken) ??
            (_env.hasSupabaseAnonConfig
                ? (_supabaseSessions = SupabaseAnonSessionProvider(
                    supabaseUrl: _env.supabaseUrl,
                    anonKey: _env.supabaseAnonKey,
                  ))
                : const NoSessionProvider());

    _contributions = ContributionRepository(
      api: apiForContributions,
      store: kIsWeb ? InMemoryContributionStore() : ContributionStore(),
      sessions: sessionProvider,
      dataMode: _env.dataMode,
    );
    _bumpRecorder = BumpRecorder(onBump: _contributions.recordBump);
    _locationService = LocationService();
    _audioService = AudioRadarService();
    _permissionController = LocationPermissionController();
    _landmarkCardController = LandmarkCardController();

    // Switch between Mock Repository and live P5 API via STREETEYE_USE_MOCK_DATA.
    final StreetEyeCatalogAdapter catalogAdapter = _env.useMockData
        ? MockStreetEyeCatalogAdapter()
        : LiveStreetEyeCatalogAdapter(baseUrl: _env.apiBaseUrl);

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
      bumpRecorder: _bumpRecorder,
      contributions: _contributions,
      permissionController: _permissionController,
      landmarkCardController: _landmarkCardController,
      onWakelockToggle: (enabled) => WakelockPlus.toggle(enable: enabled),
    );
    _reportHooks = widget.reportHooks ??
        buildReportHooks(_navigationController, emailAuth: _supabaseSessions);

    unawaited(_navigationController.initialize());
  }

  @override
  void dispose() {
    _navigationController.dispose();
    _landmarkCardController.dispose();
    _permissionController.dispose();
    _bumpRecorder.dispose();
    _contributions.dispose();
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
