import 'dart:async';
import 'package:flutter/foundation.dart';
import '../models/p1_landmark_models.dart';

/// Top-level lifecycle state of the Turn Landmark Card (TASK-06).
enum LandmarkCardPhase {
  /// No turn is currently active.
  hidden,

  /// Rider is approaching a turn; card is visible (photo or text fallback).
  approaching,

  /// Card was auto-hidden after passing the turn or dismissed manually.
  autoHidden,
}

/// Visual rendering mode inside the active Turn Landmark Card.
enum LandmarkImagePhase {
  none,
  loading,
  loaded,
  fallbackText,
}

enum LandmarkHideReason {
  none,
  passedTurn,
  manualDismiss,
  routeReset,
}

/// Immutable snapshot of the Turn Landmark Card state.
class LandmarkCardState {
  const LandmarkCardState({
    required this.phase,
    required this.imagePhase,
    this.activeCue,
    this.activeImage,
    this.distanceMeters,
    this.fallbackReason,
    this.hideReason = LandmarkHideReason.none,
    this.lastHiddenManeuverId,
  });

  const LandmarkCardState.hidden()
      : phase = LandmarkCardPhase.hidden,
        imagePhase = LandmarkImagePhase.none,
        activeCue = null,
        activeImage = null,
        distanceMeters = null,
        fallbackReason = null,
        hideReason = LandmarkHideReason.none,
        lastHiddenManeuverId = null;

  final LandmarkCardPhase phase;
  final LandmarkImagePhase imagePhase;
  final EnrichedTurnCue? activeCue;
  final LandmarkImageInfo? activeImage;
  final double? distanceMeters;
  final LandmarkFallbackReason? fallbackReason;
  final LandmarkHideReason hideReason;
  final String? lastHiddenManeuverId;

  bool get isVisible =>
      phase == LandmarkCardPhase.approaching && activeCue != null;
  bool get isTextFallback => imagePhase == LandmarkImagePhase.fallbackText;
}

/// Pure, widget-independent state machine for TASK-06 Turn Landmark Card.
///
/// Lifecycle: `HIDDEN -> APPROACHING -> AUTO_HIDDEN`.
/// Guarantees:
/// - Auto-hides ONLY when `onPassedTurn` matches the active `maneuverId`.
/// - Never gets stuck in loading: enforces an explicit [imageLoadTimeout]
///   and smoothly transitions to [LandmarkImagePhase.fallbackText].
/// - Immediately falls back when image URL is null/empty, expired, offline
///   without `offlineAllowed`, or fails to decode.
class LandmarkCardController extends ChangeNotifier {
  LandmarkCardController({
    this.imageLoadTimeout = const Duration(seconds: 4),
    DateTime Function()? now,
  }) : _now = now ?? DateTime.now;

  final Duration imageLoadTimeout;
  final DateTime Function() _now;

  LandmarkCardState _state = const LandmarkCardState.hidden();
  String? _manuallyDismissedManeuverId;
  Timer? _timeoutTimer;
  bool _disposed = false;

  LandmarkCardState get state => _state;

  /// Called when P3 GeofenceEngine fires `onApproachingTurn` (or via Dev Sim).
  void onApproachingTurn(
    EnrichedTurnCue cue, {
    required bool isOffline,
    double? distanceMeters,
  }) {
    if (_disposed) return;

    // Respect manual dismissal for the same turn until a new maneuver arrives.
    if (_manuallyDismissedManeuverId == cue.maneuverId) return;

    // If the same turn is already displayed, only update distance/enriched photo.
    if (_state.phase == LandmarkCardPhase.approaching &&
        _state.activeCue?.maneuverId == cue.maneuverId) {
      final hasNewPhoto = _state.activeImage == null &&
          cue.selectUsableImage(isOffline: isOffline, now: _now()) != null;
      if (!hasNewPhoto) {
        if (distanceMeters != null && distanceMeters != _state.distanceMeters) {
          _emit(LandmarkCardState(
            phase: _state.phase,
            imagePhase: _state.imagePhase,
            activeCue: cue,
            activeImage: _state.activeImage,
            distanceMeters: distanceMeters,
            fallbackReason: _state.fallbackReason,
          ));
        }
        return;
      }
    }

    _manuallyDismissedManeuverId = null;
    _cancelTimeout();

    final now = _now();
    final usableImage = cue.selectUsableImage(isOffline: isOffline, now: now);

    if (usableImage == null) {
      final reason = cue.resolveFallbackReason(isOffline: isOffline, now: now);
      _emit(LandmarkCardState(
        phase: LandmarkCardPhase.approaching,
        imagePhase: LandmarkImagePhase.fallbackText,
        activeCue: cue,
        activeImage: null,
        distanceMeters: distanceMeters,
        fallbackReason: reason,
      ));
      return;
    }

    _emit(LandmarkCardState(
      phase: LandmarkCardPhase.approaching,
      imagePhase: LandmarkImagePhase.loading,
      activeCue: cue,
      activeImage: usableImage,
      distanceMeters: distanceMeters,
      fallbackReason: null,
    ));

    _timeoutTimer = Timer(imageLoadTimeout, () {
      if (_disposed) return;
      if (_state.phase == LandmarkCardPhase.approaching &&
          _state.activeCue?.maneuverId == cue.maneuverId &&
          _state.imagePhase == LandmarkImagePhase.loading) {
        _emit(LandmarkCardState(
          phase: LandmarkCardPhase.approaching,
          imagePhase: LandmarkImagePhase.fallbackText,
          activeCue: _state.activeCue,
          activeImage: null,
          distanceMeters: _state.distanceMeters,
          fallbackReason: LandmarkFallbackReason.imageTimeout,
        ));
      }
    });
  }

  /// Updates distance countdown while approaching an already-active turn.
  void updateDistance(String maneuverId, double distanceMeters) {
    if (_disposed) return;
    if (_state.phase != LandmarkCardPhase.approaching ||
        _state.activeCue?.maneuverId != maneuverId) {
      return;
    }
    _emit(LandmarkCardState(
      phase: _state.phase,
      imagePhase: _state.imagePhase,
      activeCue: _state.activeCue,
      activeImage: _state.activeImage,
      distanceMeters: distanceMeters,
      fallbackReason: _state.fallbackReason,
    ));
  }

  /// Called by UI image widget when the turn photo finishes decoding.
  void onImageLoaded(String maneuverId) {
    if (_disposed) return;
    if (_state.phase != LandmarkCardPhase.approaching ||
        _state.activeCue?.maneuverId != maneuverId ||
        _state.imagePhase != LandmarkImagePhase.loading) {
      return;
    }
    _cancelTimeout();
    _emit(LandmarkCardState(
      phase: LandmarkCardPhase.approaching,
      imagePhase: LandmarkImagePhase.loaded,
      activeCue: _state.activeCue,
      activeImage: _state.activeImage,
      distanceMeters: _state.distanceMeters,
      fallbackReason: null,
    ));
  }

  /// Called by UI image widget on HTTP error, decode error, or offline interruption.
  void onImageLoadFailed(
    String maneuverId, {
    LandmarkFallbackReason reason = LandmarkFallbackReason.imageLoadError,
  }) {
    if (_disposed) return;
    if (_state.phase != LandmarkCardPhase.approaching ||
        _state.activeCue?.maneuverId != maneuverId) {
      return;
    }
    _cancelTimeout();
    _emit(LandmarkCardState(
      phase: LandmarkCardPhase.approaching,
      imagePhase: LandmarkImagePhase.fallbackText,
      activeCue: _state.activeCue,
      activeImage: null,
      distanceMeters: _state.distanceMeters,
      fallbackReason: reason,
    ));
  }

  /// Called when connectivity drops mid-navigation so a loading spinner cannot hang.
  void onConnectivityChanged({required bool isOffline}) {
    if (_disposed || !isOffline) return;
    if (_state.phase != LandmarkCardPhase.approaching) return;
    final img = _state.activeImage;
    final stillUsableOffline = img != null && img.isOfflineUsable(_now());
    if (!stillUsableOffline && _state.imagePhase == LandmarkImagePhase.loading) {
      _cancelTimeout();
      _emit(LandmarkCardState(
        phase: LandmarkCardPhase.approaching,
        imagePhase: LandmarkImagePhase.fallbackText,
        activeCue: _state.activeCue,
        activeImage: null,
        distanceMeters: _state.distanceMeters,
        fallbackReason: LandmarkFallbackReason.offlineNoImage,
      ));
    }
  }

  /// Called when P3 GeofenceEngine fires `onPassedTurn(maneuverId)`.
  ///
  /// Ignores stale events for other turns so a late callback never hides the active card.
  void onPassedTurn(String maneuverId) {
    if (_disposed) return;
    if (_manuallyDismissedManeuverId == maneuverId) {
      _manuallyDismissedManeuverId = null;
    }
    if (_state.phase != LandmarkCardPhase.approaching ||
        _state.activeCue?.maneuverId != maneuverId) {
      return;
    }
    _cancelTimeout();
    _emit(LandmarkCardState(
      phase: LandmarkCardPhase.autoHidden,
      imagePhase: LandmarkImagePhase.none,
      activeCue: null,
      activeImage: null,
      distanceMeters: null,
      fallbackReason: null,
      hideReason: LandmarkHideReason.passedTurn,
      lastHiddenManeuverId: maneuverId,
    ));
  }

  /// User tapped close on the landmark card.
  void dismissManually() {
    if (_disposed || _state.phase != LandmarkCardPhase.approaching) return;
    final id = _state.activeCue?.maneuverId;
    _manuallyDismissedManeuverId = id;
    _cancelTimeout();
    _emit(LandmarkCardState(
      phase: LandmarkCardPhase.autoHidden,
      imagePhase: LandmarkImagePhase.none,
      activeCue: null,
      activeImage: null,
      distanceMeters: null,
      fallbackReason: null,
      hideReason: LandmarkHideReason.manualDismiss,
      lastHiddenManeuverId: id,
    ));
  }

  /// Resets the state machine when ending navigation or changing route.
  void reset() {
    if (_disposed) return;
    _cancelTimeout();
    _manuallyDismissedManeuverId = null;
    _emit(const LandmarkCardState(
      phase: LandmarkCardPhase.hidden,
      imagePhase: LandmarkImagePhase.none,
      hideReason: LandmarkHideReason.routeReset,
    ));
  }

  void _cancelTimeout() {
    _timeoutTimer?.cancel();
    _timeoutTimer = null;
  }

  void _emit(LandmarkCardState next) {
    _state = next;
    if (!_disposed) notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    _cancelTimeout();
    super.dispose();
  }
}
