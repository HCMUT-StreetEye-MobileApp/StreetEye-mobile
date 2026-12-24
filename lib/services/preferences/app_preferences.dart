import 'package:shared_preferences/shared_preferences.dart';

/// Stores small non-sensitive app flags and user preferences locally.
class AppPreferences {
  AppPreferences(this._prefs);

  static const hasSeenWelcomeKey = 'streeteye_has_seen_welcome';
  static const voiceAlertsEnabledKey = 'streeteye_voice_alerts_enabled';
  static const hazardAlertsEnabledKey = 'streeteye_hazard_alerts_enabled';

  final SharedPreferences _prefs;

  static Future<AppPreferences> load() async {
    return AppPreferences(await SharedPreferences.getInstance());
  }

  bool get hasSeenWelcome => _prefs.getBool(hasSeenWelcomeKey) ?? false;

  Future<bool> setHasSeenWelcome(bool value) =>
      _prefs.setBool(hasSeenWelcomeKey, value);

  bool get voiceAlertsEnabled =>
      _prefs.getBool(voiceAlertsEnabledKey) ?? true;

  Future<bool> setVoiceAlertsEnabled(bool value) =>
      _prefs.setBool(voiceAlertsEnabledKey, value);

  bool get hazardAlertsEnabled =>
      _prefs.getBool(hazardAlertsEnabledKey) ?? true;

  Future<bool> setHazardAlertsEnabled(bool value) =>
      _prefs.setBool(hazardAlertsEnabledKey, value);
}
