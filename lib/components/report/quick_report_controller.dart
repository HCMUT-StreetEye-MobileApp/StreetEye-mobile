import 'dart:async';
import 'dart:math' as math;
import 'package:flutter/foundation.dart';
import 'package:geolocator/geolocator.dart';
import '../../services/contributions/contribution.dart';
import '../../services/contributions/contribution_repository.dart';
import '../../services/monitoring/app_monitor.dart';
import 'report_receipt.dart';

/// Phases of the quick-report sheet, from choosing a hazard to the send result.
enum QuickReportPhase {
  choosing,
  weakGps,
  savedDraft,
  sending,
  accepted,
  waitingNetwork,
  waitingLogin,
  rejected,
  invalidReceipt,
  cancelled,
}

/// The position captured the instant the rider pressed "Báo".
class QuickReportFix {
  const QuickReportFix({
    required this.latitude,
    required this.longitude,
    this.accuracyM,
    this.headingDeg,
    this.speedKmh,
  });

  /// [age] is how long ago [pos] arrived. Once the signal is lost, the rider has
  /// moved on, so the accuracy grows by the distance they may have covered.
  factory QuickReportFix.fromPosition(Position pos, {Duration age = Duration.zero}) {
    final speed = pos.speed.isFinite && pos.speed >= 0 ? pos.speed : null;
    final driftM = age < signalLostAfter
        ? 0.0
        : math.max(speed ?? 0, _cityRidingMps) * age.inMilliseconds / 1000;
    return QuickReportFix(
      latitude: pos.latitude,
      longitude: pos.longitude,
      accuracyM: pos.accuracy + driftM,
      headingDeg: pos.heading,
      speedKmh: speed == null ? null : speed * 3.6,
    );
  }

  /// No fix for this long means the GPS signal is lost.
  static const signalLostAfter = Duration(seconds: 10);

  /// 30 km/h.
  static const _cityRidingMps = 30 / 3.6;

  final double latitude;
  final double longitude;
  final double? accuracyM;
  final double? headingDeg;
  final double? speedKmh;
}

/// Manages one 1-Tap Quick Flag interaction (TASK-07).
///
/// - Captures `client_event_id`, timestamp, and position the instant the sheet opens.
/// - Weak or lost GPS (> 25 m) offers a local draft for post-ride review instead of sending a noisy coordinate.
/// - Canceling produces 0 queued reports.
/// - Choosing near the 4-second deadline races atomically with the timeout,
///   creating at most 1 outbox item.
/// - Shows "Đã nhận" ([QuickReportPhase.accepted]) only after a valid matching server
///   receipt (`accepted == true`, same `client_event_id`, non-empty `report_id`).
class QuickReportController extends ChangeNotifier {
  /// Matches [LocationService]'s 25 m filter so noisy fixes become local drafts.
  static const weakGpsAccuracyMeters = 25.0;

  QuickReportController({
    required this._repository,
    required QuickReportFix? fix,
    required this._dataMode,
    this._countdown = const Duration(seconds: 4),
    this.isOffline = false,
    this.gpsSignalWeak = false,
    bool? isSessionExpired,
    this.tripId,
    String? eventId,
    DateTime Function()? now,
  })  : _isSessionExpiredOverride = isSessionExpired,
        _now = now ?? DateTime.now,
        capturedEventId = eventId ?? newEventId(),
        capturedAt = (now ?? DateTime.now)().toUtc(),
        capturedFix = fix {
    _repository.addListener(_syncOutbox);
    AppMonitor.quickReportStarted(weakGps: isWeakGps);
    if (isWeakGps) {
      _phase = QuickReportPhase.weakGps;
    } else {
      _startCountdown();
    }
  }

  final ContributionRepository _repository;
  final String _dataMode;
  final Duration _countdown;
  final bool? _isSessionExpiredOverride;
  final DateTime Function() _now;

  /// True when the rider is offline while opening the sheet.
  final bool isOffline;

  /// True when navigation reports weak GPS, whatever accuracy the fix claims.
  final bool gpsSignalWeak;

  /// Active trip ID so weak-GPS drafts only appear under the trip where they occurred.
  final String? tripId;

  /// True when the session expired (either supplied by the host or flagged by the outbox).
  bool get isSessionExpired => _isSessionExpiredOverride ?? _repository.waitingForLogin;

  final String capturedEventId;
  final DateTime capturedAt;
  final QuickReportFix? capturedFix;

  Timer? _tickTimer;
  Timer? _expireTimer;
  bool _resolved = false;
  bool _disposed = false;
  double _remainingFraction = 1.0;

  QuickReportPhase _phase = QuickReportPhase.choosing;
  HazardType? _chosenType;
  bool _timedOut = false;
  ReportReceipt? _receipt;
  String? _rejectionCode;

  QuickReportPhase get phase => _phase;
  HazardType? get chosenType => _chosenType;
  bool get timedOut => _timedOut;
  double get remainingFraction => _remainingFraction;
  int get countdownSeconds => _countdown.inSeconds.clamp(1, 30);
  bool get hasValidLocation => capturedFix != null;
  double? get capturedAccuracyM => capturedFix?.accuracyM;
  bool get isWeakGps =>
      hasValidLocation &&
      (gpsSignalWeak || (capturedAccuracyM ?? 0) > weakGpsAccuracyMeters);
  int get queuedCount => _repository.count(OutboxStatus.queued);

  /// While [QuickReportPhase.waitingNetwork]: the rider is online but the
  /// server asked to retry later, so the sheet must not say "no network".
  bool get serverBusy => isServerBusy(_repository);
  ReportReceipt? get receipt => _receipt;
  String? get rejectionCode => _rejectionCode;

  void _startCountdown() {
    if (!hasValidLocation) return;
    final totalMs = _countdown.inMilliseconds.clamp(1000, 30000);
    final deadline = _now().add(_countdown);
    _tickTimer = Timer.periodic(const Duration(milliseconds: 100), (_) {
      if (_resolved || _disposed) return;
      final leftMs = deadline.difference(_now()).inMilliseconds;
      _remainingFraction = (leftMs / totalMs).clamp(0.0, 1.0);
      _changed();
    });
    _expireTimer = Timer(_countdown, () {
      _submit(hazardType: null, fromTimeout: true);
    });
  }

  /// Cancels the sheet without creating any report.
  void cancel() {
    if (_resolved) return;
    _resolved = true;
    _cancelTimers();
    _phase = QuickReportPhase.cancelled;
    AppMonitor.quickReportCancelled();
    _changed();
  }

  /// Saves a weak-GPS report locally for post-ride review instead of sending.
  Future<void> saveDraft() async {
    if (_resolved || _disposed) return;
    final fix = capturedFix;
    if (fix == null) {
      cancel();
      return;
    }
    _resolved = true;
    _cancelTimers();
    await _repository.recordBump(
      BumpCandidate(
        id: capturedEventId,
        observedAt: capturedAt,
        latitude: fix.latitude,
        longitude: fix.longitude,
        accuracyM: fix.accuracyM,
        headingDeg: cleanHeading(fix.headingDeg),
        speedKmh: fix.speedKmh,
        peakG: 0,
        source: BumpSource.manualDraft,
        tripId: tripId ?? ContributionRepository.manualTripId,
      ),
      tripId: tripId ?? ContributionRepository.manualTripId,
    );
    _phase = QuickReportPhase.savedDraft;
    AppMonitor.quickReportCompleted('draft');
    _changed();
  }

  /// Picks a hazard type atomically against the countdown timer.
  Future<void> choose(HazardType type) => _submit(hazardType: type, fromTimeout: false);

  Future<void> _submit({required HazardType? hazardType, required bool fromTimeout}) async {
    if (_resolved || _disposed) return;
    final fix = capturedFix;
    if (fix == null) {
      cancel();
      return;
    }
    _resolved = true;
    _cancelTimers();
    _chosenType = hazardType;
    _timedOut = fromTimeout;
    _phase = QuickReportPhase.sending;
    _changed();

    final item = Contribution.quickFlag(
      id: capturedEventId,
      dataMode: _dataMode,
      latitude: fix.latitude,
      longitude: fix.longitude,
      accuracyM: fix.accuracyM,
      headingDeg: fix.headingDeg,
      observedAt: capturedAt,
      hazardType: hazardType,
    );
    await _repository.enqueue(item);
    AppMonitor.quickReportCompleted(fromTimeout ? 'timeout' : 'chosen');
    _syncOutbox();
  }

  void _syncOutbox() {
    if (!_resolved ||
        _phase == QuickReportPhase.cancelled ||
        _phase == QuickReportPhase.savedDraft ||
        _disposed) {
      return;
    }
    final item = findOutboxItem(_repository, capturedEventId);
    if (item == null) return;

    switch (item.status) {
      case OutboxStatus.queued:
        if (_repository.isSending) {
          _phase = QuickReportPhase.sending;
        } else if (_repository.waitingForLogin) {
          _phase = QuickReportPhase.waitingLogin;
        } else {
          _phase = QuickReportPhase.waitingNetwork;
        }
      case OutboxStatus.sent:
        final parsed = ReportReceipt.tryParse(
          item.result,
          expectedClientEventId: capturedEventId,
        );
        _receipt = parsed;
        _phase = parsed != null ? QuickReportPhase.accepted : QuickReportPhase.invalidReceipt;
      case OutboxStatus.rejected:
        _rejectionCode = item.result ?? 'REJECTED';
        _phase = QuickReportPhase.rejected;
    }
    _changed();
  }

  void _cancelTimers() {
    _tickTimer?.cancel();
    _tickTimer = null;
    _expireTimer?.cancel();
    _expireTimer = null;
  }

  void _changed() {
    if (!_disposed) notifyListeners();
  }

  @override
  void dispose() {
    // The phone's Back button closes the sheet without calling [cancel].
    if (!_resolved) AppMonitor.quickReportCancelled();
    _disposed = true;
    _cancelTimers();
    _repository.removeListener(_syncOutbox);
    super.dispose();
  }
}
