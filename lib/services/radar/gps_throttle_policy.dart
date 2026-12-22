import 'dart:math';
import 'geofence_engine.dart';

/// Decides when the bike is standing still so GPS can be sampled less often.
///
/// Errs on the side of "moving": a wrong "stopped" delays hazard alerts, while a
/// wrong "moving" only costs battery. Thresholds are starting points to be tuned
/// during field testing.
class GpsThrottlePolicy {
  static const double stopSpeedMps = 2 / 3.6;
  static const double resumeSpeedMps = 5 / 3.6;
  static const Duration stopDelay = Duration(seconds: 5);
  static const double driftMeters = 10;
  static const double maxAccuracyToStop = 25;

  bool _stopped = false;
  ({double lat, double lng, DateTime at})? _anchor;

  bool get isStopped => _stopped;

  void reset() {
    _stopped = false;
    _anchor = null;
  }

  /// Feed every raw GPS fix. Returns true when [isStopped] changed.
  bool update({
    required double lat,
    required double lng,
    required double speedMps,
    required double accuracyM,
    required DateTime at,
  }) {
    final anchor = _anchor;
    // Geolocator reports speed 0 when the fix carries no speed at all, so the
    // distance travelled has to agree before we believe the bike is stopped.
    final drifted = anchor != null &&
        GeofenceEngine.haversineMeters(anchor.lat, anchor.lng, lat, lng) >
            max(driftMeters, accuracyM);

    if (_stopped) {
      if (speedMps <= resumeSpeedMps && !drifted) return false;
      reset();
      return true;
    }

    if (speedMps >= stopSpeedMps) {
      _anchor = null;
      return false;
    }
    if (accuracyM > maxAccuracyToStop) return false;
    if (anchor == null || drifted) {
      _anchor = (lat: lat, lng: lng, at: at);
      return false;
    }
    if (at.difference(anchor.at) < stopDelay) return false;
    _stopped = true;
    return true;
  }
}
