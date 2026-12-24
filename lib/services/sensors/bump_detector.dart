import 'dart:math' as math;

const standardGravity = 9.80665;

/// A GPS fix, stamped with the phone time at which it arrived.
class GpsFix {
  const GpsFix({
    required this.latitude,
    required this.longitude,
    required this.accuracyM,
    required this.speedMps,
    required this.headingDeg,
    required this.at,
  });

  final double latitude;
  final double longitude;
  final double accuracyM;
  final double speedMps;

  /// Null when the phone did not report a heading.
  final double? headingDeg;
  final DateTime at;

  double get speedKmh => speedMps * 3.6;
}

/// One strong bump: where and when it started, and how hard it was.
class BumpEvent {
  const BumpEvent({required this.at, required this.fix, required this.peakG});

  /// Time of the first spike.
  final DateTime at;

  /// Last GPS fix before the first spike.
  final GpsFix fix;

  /// Peak vertical acceleration in g, gravity included (1 g at rest).
  final double peakG;
}

/// Why a spike over the threshold was not recorded.
enum BumpIgnoreReason {
  /// No GPS fix in the last few seconds, so speed and position are unknown.
  noGps,

  /// Not faster than 15 km/h: the phone may be handled or the rider walking.
  slow,

  /// The phone is moving around, as in a hand or a loose mount.
  notMounted,
}

/// Finds strong road bumps in accelerometer samples (US05 / F5).
///
/// Wiki rule: a vertical spike over 2.5 g while faster than 15 km/h with the
/// phone held still in its mount. "Vertical" means along gravity, estimated
/// with a low-pass filter, not the phone's Z axis: on an upright handlebar
/// mount the Z axis points at the rider and would mostly measure braking.
///
/// The thresholds are a first guess and need tuning on a real motorbike.
class BumpDetector {
  static const thresholdG = 2.5;
  static const minSpeedKmh = 15.0;
  static const maxFixAge = Duration(seconds: 3);

  /// Spikes closer together than this belong to one bump (front then rear wheel).
  static const quietToClose = Duration(seconds: 1);

  /// After a bump, spikes are ignored for this long so rough road gives a few
  /// candidates rather than dozens.
  static const cooldown = Duration(seconds: 2);

  static const gravityTimeConstant = 1.0; // seconds
  static const mountedWindow = Duration(seconds: 3);
  static const maxTiltDeg = 25.0;

  /// A gap longer than this means the sensor stream paused, so the gravity
  /// estimate is stale and is rebuilt.
  static const maxSampleGap = Duration(seconds: 1);

  static const _historyStep = Duration(milliseconds: 250);
  static final _minCosTilt = math.cos(maxTiltDeg * math.pi / 180);

  GpsFix? _fix;

  // Gravity estimate in m/s², phone axes.
  double _gx = 0, _gy = 0, _gz = 0;
  DateTime? _firstSampleAt;
  DateTime? _lastSampleAt;
  final _history = <(DateTime, double, double, double)>[];

  bool _open = false;
  DateTime? _openAt;
  GpsFix? _openFix;
  BumpIgnoreReason? _openReason;
  double _peak = 0;
  DateTime? _lastSpikeAt;
  DateTime? _cooldownUntil;

  int _detected = 0;
  int _ignoredTotal = 0;
  final _ignored = {for (final r in BumpIgnoreReason.values) r: 0};
  double _tripMaxG = 0;

  int get detected => _detected;
  int get ignoredTotal => _ignoredTotal;
  Map<BumpIgnoreReason, int> get ignored => Map.unmodifiable(_ignored);

  /// Strongest vertical acceleration seen since [reset], for tuning the threshold.
  double get tripMaxG => _tripMaxG;

  void addFix(GpsFix fix) => _fix = fix;

  /// Feeds one accelerometer sample in m/s² (gravity included). Returns a bump
  /// once it is over, which is about a second after its last spike.
  BumpEvent? addSample(double x, double y, double z, DateTime at) {
    final last = _lastSampleAt;
    if (last == null || at.difference(last) > maxSampleGap || at.isBefore(last)) {
      final closed = _open ? _close(at) : null;
      _restartGravity(x, y, z, at);
      return closed;
    }
    final dt = at.difference(last).inMicroseconds / 1e6;
    _lastSampleAt = at;

    BumpEvent? closed;
    if (_open && at.difference(_lastSpikeAt!) >= quietToClose) closed = _close(at);

    final g = _norm(_gx, _gy, _gz);
    final vertical = g == 0 ? 0.0 : (x * _gx + y * _gy + z * _gz) / g / standardGravity;
    final magnitude = vertical.abs();
    if (magnitude > _tripMaxG) _tripMaxG = magnitude;
    if (magnitude >= thresholdG) _spike(magnitude, at);

    final alpha = dt / (gravityTimeConstant + dt);
    _gx += alpha * (x - _gx);
    _gy += alpha * (y - _gy);
    _gz += alpha * (z - _gz);
    _remember(at);
    return closed;
  }

  /// Ends a bump still in progress, e.g. when the trip ends.
  BumpEvent? flush(DateTime at) => _open ? _close(at) : null;

  /// True when the phone has kept the same orientation for the last few seconds.
  bool get mounted {
    final first = _firstSampleAt, last = _lastSampleAt;
    if (first == null || last == null || last.difference(first) < mountedWindow) return false;
    final g = _norm(_gx, _gy, _gz);
    if (g < 0.7 * standardGravity || g > 1.3 * standardGravity) return false;
    for (final (_, hx, hy, hz) in _history) {
      if ((hx * _gx + hy * _gy + hz * _gz) / g < _minCosTilt) return false;
    }
    return true;
  }

  void reset() {
    _fix = null;
    _firstSampleAt = null;
    _lastSampleAt = null;
    _history.clear();
    _open = false;
    _cooldownUntil = null;
    _detected = 0;
    _ignoredTotal = 0;
    _ignored.updateAll((_, _) => 0);
    _tripMaxG = 0;
  }

  void _spike(double magnitude, DateTime at) {
    if (_open) {
      _peak = math.max(_peak, magnitude);
      _lastSpikeAt = at;
      return;
    }
    final cooldownUntil = _cooldownUntil;
    if (cooldownUntil != null && at.isBefore(cooldownUntil)) return;
    _open = true;
    _openAt = at;
    _openFix = _fix;
    _openReason = _gate(at);
    _peak = magnitude;
    _lastSpikeAt = at;
  }

  BumpIgnoreReason? _gate(DateTime at) {
    final fix = _fix;
    if (fix == null || at.difference(fix.at) > maxFixAge) return BumpIgnoreReason.noGps;
    if (fix.speedKmh <= minSpeedKmh) return BumpIgnoreReason.slow;
    if (!mounted) return BumpIgnoreReason.notMounted;
    return null;
  }

  BumpEvent? _close(DateTime at) {
    _open = false;
    _cooldownUntil = at.add(cooldown);
    final reason = _openReason;
    if (reason != null) {
      _ignored[reason] = _ignored[reason]! + 1;
      _ignoredTotal++;
      return null;
    }
    _detected++;
    return BumpEvent(at: _openAt!, fix: _openFix!, peakG: _peak);
  }

  void _restartGravity(double x, double y, double z, DateTime at) {
    _gx = x;
    _gy = y;
    _gz = z;
    _firstSampleAt = at;
    _lastSampleAt = at;
    _history.clear();
    _remember(at);
  }

  void _remember(DateTime at) {
    if (_history.isNotEmpty && at.difference(_history.last.$1) < _historyStep) return;
    final g = _norm(_gx, _gy, _gz);
    if (g == 0) return;
    _history.add((at, _gx / g, _gy / g, _gz / g));
    final oldest = at.subtract(mountedWindow);
    _history.removeWhere((h) => h.$1.isBefore(oldest));
  }

  static double _norm(double x, double y, double z) => math.sqrt(x * x + y * y + z * z);
}
