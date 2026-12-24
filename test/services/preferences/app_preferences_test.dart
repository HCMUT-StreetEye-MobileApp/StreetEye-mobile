import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:streeteye_test/services/preferences/app_preferences.dart';

void main() {
  test('defaults match first-launch expectations', () async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await AppPreferences.load();

    expect(prefs.hasSeenWelcome, isFalse);
    expect(prefs.voiceAlertsEnabled, isTrue);
    expect(prefs.hazardAlertsEnabled, isTrue);
  });

  test('saved flags persist across fresh loads', () async {
    SharedPreferences.setMockInitialValues({});
    final first = await AppPreferences.load();
    await first.setHasSeenWelcome(true);
    await first.setVoiceAlertsEnabled(false);
    await first.setHazardAlertsEnabled(false);

    final reloaded = await AppPreferences.load();
    expect(reloaded.hasSeenWelcome, isTrue);
    expect(reloaded.voiceAlertsEnabled, isFalse);
    expect(reloaded.hazardAlertsEnabled, isFalse);
  });
}
