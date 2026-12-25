import 'dart:async';
import 'package:flutter/widgets.dart';
import 'package:geolocator/geolocator.dart';
import 'gps_throttle_policy.dart';

enum GpsMode {
  /// One fix per second.
  moving(interval: Duration(seconds: 1), weakAfter: Duration(seconds: 10)),

  /// Bike is standing still. Accuracy stays high on purpose: "medium" means
  /// 100-500 m on Android, and those fixes are dropped by the 25 m filter, so
  /// the app could never tell that the bike has started moving again.
  stopped(interval: Duration(seconds: 5), weakAfter: Duration(seconds: 15));

  const GpsMode({required this.interval, required this.weakAfter});

  final Duration interval;
  final Duration weakAfter;
}

class LocationService {
  LocationService({Stream<Position> Function(LocationSettings settings)? openStream})
      : _openStream = openStream ??
            ((settings) => Geolocator.getPositionStream(locationSettings: settings));

  final Stream<Position> Function(LocationSettings settings) _openStream;
  Stream<Position> Function(LocationSettings settings)? _simulated;
  final GpsThrottlePolicy _policy = GpsThrottlePolicy();

  StreamSubscription<Position>? _sub;
  Timer? _weakGpsTimer;
  AppLifecycleListener? _lifecycle;
  Future<void> _queue = Future.value();

  bool _running = false;
  bool _appVisible = true;
  bool _autoThrottle = true;
  GpsMode? _activeMode;

  /// Fixes accurate enough for guidance and alerts.
  void Function(Position pos)? onPosition;

  /// Every fix, including those the 25 m filter keeps out of [onPosition].
  /// Reports need it: an older accurate fix would place them where the rider was.
  void Function(Position pos)? onRawFix;
  void Function(bool isWeak)? onGpsWeakState;
  void Function(GpsMode mode)? onModeChanged;

  /// Lowers the GPS rate while the bike is stopped. Turn off to compare battery use.
  bool get autoThrottle => _autoThrottle;
  set autoThrottle(bool enabled) {
    _autoThrottle = enabled;
    unawaited(_sync());
  }

  /// [simulated] replaces the phone's GPS until the next [start], for the demo trip.
  Future<void> start({Stream<Position> Function(LocationSettings settings)? simulated}) {
    _running = true;
    _simulated = simulated;
    _policy.reset();
    final state = WidgetsBinding.instance.lifecycleState;
    _appVisible = state == null || state == AppLifecycleState.resumed;
    _lifecycle ??= AppLifecycleListener(onStateChange: (state) {
      _appVisible = state == AppLifecycleState.resumed;
      unawaited(_sync());
    });
    return _sync();
  }

  Future<void> stop() {
    _running = false;
    _weakGpsTimer?.cancel();
    _lifecycle?.dispose();
    _lifecycle = null;
    return _sync();
  }

  /// Changing the rate makes geolocator stop and restart its foreground service.
  /// Android 12+ forbids that restart from the background, so only throttle while
  /// the app is visible and return to the full rate as soon as it is leaving.
  GpsMode get _targetMode =>
      _autoThrottle && _appVisible && _policy.isStopped ? GpsMode.stopped : GpsMode.moving;

  /// Runs one stream change at a time so quick toggles cannot leave two streams open.
  Future<void> _sync() {
    final run = _queue.then((_) => _applyTarget());
    _queue = run.catchError((_) {});
    return run;
  }

  Future<void> _applyTarget() async {
    final target = _running ? _targetMode : null;
    if (target == _activeMode) return;

    await _sub?.cancel();
    _sub = null;
    _activeMode = target;
    if (target == null) return;

    _sub = (_simulated ?? _openStream)(_settingsFor(target)).listen(
      _handleFix,
      onError: (Object _) => onGpsWeakState?.call(true),
    );
    _resetWeakGpsTimer();
    onModeChanged?.call(target);
  }

  LocationSettings _settingsFor(GpsMode mode) => AndroidSettings(
        accuracy: LocationAccuracy.bestForNavigation,
        // A distance filter would silence the stream while standing still, which
        // looks like lost GPS and hides the stop from the throttle policy.
        distanceFilter: 0,
        intervalDuration: mode.interval,
        foregroundNotificationConfig: const ForegroundNotificationConfig(
          notificationTitle: 'StreetEye đang dẫn đường',
          notificationText: 'Đang theo dõi GPS và cảnh báo nguy hiểm',
          notificationIcon: AndroidResource(name: 'ic_notification', defType: 'drawable'),
          enableWakeLock: true,
        ),
      );

  void _handleFix(Position pos) {
    if (!_running) return;
    onRawFix?.call(pos);

    final changed = _policy.update(
      lat: pos.latitude,
      lng: pos.longitude,
      speedMps: pos.speed,
      accuracyM: pos.accuracy,
      at: pos.timestamp,
    );
    if (changed) unawaited(_sync());

    // Drop noisy GPS fixes (> 25m accuracy)
    if (pos.accuracy > 25.0) {
      onGpsWeakState?.call(true);
      return;
    }

    onGpsWeakState?.call(false);
    _resetWeakGpsTimer();
    onPosition?.call(pos);
  }

  void _resetWeakGpsTimer() {
    _weakGpsTimer?.cancel();
    if (!_running) return;
    _weakGpsTimer = Timer((_activeMode ?? GpsMode.moving).weakAfter, () {
      onGpsWeakState?.call(true);
    });
  }
}
