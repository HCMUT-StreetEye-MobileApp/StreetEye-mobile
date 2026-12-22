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

  final String apiBaseUrl;
  final String dataMode;
  final bool useMockData;
  final bool devSimulationEnabled;
  final String osrmBaseUrl;
  final String tileUrlTemplate;
  final String devAccessToken;

  static StreetEyeEnv fromEnvironment() => StreetEyeEnv(
        devSimulationEnabled: defaultDevSimulationEnabled,
      );
}
