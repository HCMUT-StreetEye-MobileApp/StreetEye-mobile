import 'dart:async';
import 'package:geolocator/geolocator.dart';

class LocationService {
  StreamSubscription<Position>? _sub;
  Timer? _weakGpsTimer;
  bool _isStoppedMode = false;

  void Function(Position pos)? onPosition;
  void Function(bool isWeak)? onGpsWeakState;

  /// P4 calls this when bike stops at a red light (speed == 0) to save battery.
  void setStoppedMode(bool stopped) {
    if (_isStoppedMode == stopped) return;
    _isStoppedMode = stopped;
    if (_sub != null) {
      _restartStream();
    }
  }

  Future<void> start() async {
    await _restartStream();
  }

  Future<void> _restartStream() async {
    await _sub?.cancel();

    final settings = AndroidSettings(
      accuracy: _isStoppedMode ? LocationAccuracy.medium : LocationAccuracy.bestForNavigation,
      distanceFilter: _isStoppedMode ? 10 : 2,
      intervalDuration: Duration(seconds: _isStoppedMode ? 5 : 1),
      foregroundNotificationConfig: const ForegroundNotificationConfig(
        notificationTitle: 'StreetEye đang dẫn đường',
        notificationText: 'Đang theo dõi GPS và cảnh báo nguy hiểm',
        enableWakeLock: true,
      ),
    );

    _sub = Geolocator.getPositionStream(locationSettings: settings).listen((pos) {
      // Drop noisy GPS fixes (> 25m accuracy)
      if (pos.accuracy > 25.0) {
        onGpsWeakState?.call(true);
        return;
      }

      onGpsWeakState?.call(false);
      _resetWeakGpsTimer();
      onPosition?.call(pos);
    });
  }

  void _resetWeakGpsTimer() {
    _weakGpsTimer?.cancel();
    _weakGpsTimer = Timer(const Duration(seconds: 10), () {
      onGpsWeakState?.call(true);
    });
  }

  Future<void> stop() async {
    _weakGpsTimer?.cancel();
    await _sub?.cancel();
    _sub = null;
  }
}
