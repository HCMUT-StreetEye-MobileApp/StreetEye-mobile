import 'package:flutter/foundation.dart';

/// Centralized runtime configuration from `--dart-define` / `.env`.
///
/// Switching between P1's Mock Repository and the real P5 API requires only
/// flipping `STREETEYE_USE_MOCK_DATA=true|false`.
class StreetEyeEnv {
  const StreetEyeEnv({
    this.apiBaseUrl = defaultApiBaseUrl,
    this.dataMode = defaultDataMode,
    this.useMockData = defaultUseMockData,
    this.devSimulationEnabled = defaultDevSimulationEnabled,
    this.osrmBaseUrl = defaultOsrmBaseUrl,
    this.tileUrlTemplate = defaultTileUrlTemplate,
    this.devAccessToken = defaultDevAccessToken,
    this.supabaseUrl = defaultSupabaseUrl,
    this.supabaseAnonKey = defaultSupabaseAnonKey,
    this.googleWebClientId = defaultGoogleWebClientId,
  });

  static const String defaultApiBaseUrl = String.fromEnvironment(
    'STREETEYE_API',
    defaultValue: 'https://streeteye-api.onrender.com',
  );

  static const String defaultDataMode = String.fromEnvironment(
    'STREETEYE_DATA_MODE',
    defaultValue: 'demo',
  );

  static const bool defaultUseMockData = bool.fromEnvironment(
    'STREETEYE_USE_MOCK_DATA',
    defaultValue: false,
  );

  static const bool _devSimFlag = bool.fromEnvironment(
    'STREETEYE_DEV_SIM',
    defaultValue: false,
  );

  /// Enabled automatically in debug builds (`kDebugMode`) or when explicitly toggled.
  static const bool defaultDevSimulationEnabled = kDebugMode || _devSimFlag;

  static const String defaultOsrmBaseUrl = String.fromEnvironment(
    'STREETEYE_OSRM_BASE_URL',
    defaultValue: 'https://router.project-osrm.org',
  );

  static const String defaultTileUrlTemplate = String.fromEnvironment(
    'STREETEYE_TILE_URL',
    defaultValue: 'https://tile.openstreetmap.org/{z}/{x}/{y}.png',
  );

  static const String defaultDevAccessToken = String.fromEnvironment(
    'STREETEYE_ACCESS_TOKEN',
    defaultValue: '',
  );

  static const String defaultSupabaseUrl = String.fromEnvironment(
    'STREETEYE_SUPABASE_URL',
    defaultValue: '',
  );

  static const String defaultSupabaseAnonKey = String.fromEnvironment(
    'STREETEYE_SUPABASE_ANON_KEY',
    defaultValue: '',
  );

  /// Web OAuth client ID from Google Cloud (public, not a secret). Without it
  /// the sign-in sheet offers only the email code.
  static const String defaultGoogleWebClientId = String.fromEnvironment(
    'STREETEYE_GOOGLE_WEB_CLIENT_ID',
    defaultValue: '',
  );

  /// Sentry project DSN (public, not a secret). Without it nothing is monitored.
  static const String sentryDsn = String.fromEnvironment(
    'STREETEYE_SENTRY_DSN',
    defaultValue: '',
  );

  final String apiBaseUrl;
  final String dataMode;
  final bool useMockData;
  final bool devSimulationEnabled;
  final String osrmBaseUrl;
  final String tileUrlTemplate;
  final String devAccessToken;
  final String supabaseUrl;
  final String supabaseAnonKey;
  final String googleWebClientId;

  bool get hasSupabaseAnonConfig =>
      supabaseUrl.trim().isNotEmpty && supabaseAnonKey.trim().isNotEmpty;

  static StreetEyeEnv fromEnvironment() => StreetEyeEnv(
        devSimulationEnabled: defaultDevSimulationEnabled,
      );
}
