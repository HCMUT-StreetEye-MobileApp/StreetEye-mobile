import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:streeteye_test/models/p1_landmark_models.dart';
import 'package:streeteye_test/models/p1_route_models.dart';
import 'package:streeteye_test/state/landmark_card_controller.dart';

void main() {
  final fixedNow = DateTime.utc(2026, 12, 22, 8, 0);

  EnrichedTurnCue sampleCue({
    String maneuverId = 'turn-1',
    List<LandmarkImageInfo> images = const [],
    LandmarkFallbackReason? serverFallbackReason,
  }) =>
      EnrichedTurnCue(
        maneuverId: maneuverId,
        landmarkNameVi: 'Cây xăng Petrolimex bên phải',
        instructionVi: 'Rẽ ngay sau cây xăng bên phải',
        location: const GeoPoint(latitude: 10.7706, longitude: 106.6600),
        approachBearing: 0,
        exitBearing: 90,
        roadName: 'Tô Hiến Thành',
        images: images,
        serverFallbackReason: serverFallbackReason,
      );

  LandmarkImageInfo validMapillaryImage() => LandmarkImageInfo(
        imageId: 'img-mapillary-1',
        source: LandmarkImageSource.mapillary,
        url: 'https://images.example.com/turn1.jpg',
        attribution: '© Mapillary',
        urlExpiresAt: fixedNow.add(const Duration(hours: 1)),
        offlineAllowed: false,
      );

  LandmarkImageInfo offlineSeedImage() => LandmarkImageInfo(
        imageId: 'img-seed-1',
        source: LandmarkImageSource.teamSeed,
        url: 'https://images.example.com/seed1.jpg',
        attribution: '© StreetEye team',
        urlExpiresAt: fixedNow.add(const Duration(hours: 2)),
        offlineAllowed: true,
        offlineExpiresAt: fixedNow.add(const Duration(hours: 2)),
      );

  group('LandmarkCardController state machine (TASK-06)', () {
    test('Lifecycle HIDDEN -> APPROACHING (loading -> loaded) -> AUTO_HIDDEN on matching turnId', () {
      final controller = LandmarkCardController(now: () => fixedNow);
      addTearDown(controller.dispose);

      expect(controller.state.phase, LandmarkCardPhase.hidden);
      expect(controller.state.isVisible, isFalse);

      controller.onApproachingTurn(
        sampleCue(maneuverId: 'turn-1', images: [validMapillaryImage()]),
        isOffline: false,
        distanceMeters: 85,
      );

      expect(controller.state.phase, LandmarkCardPhase.approaching);
      expect(controller.state.imagePhase, LandmarkImagePhase.loading);
      expect(controller.state.isVisible, isTrue);
      expect(controller.state.distanceMeters, 85);

      controller.onImageLoaded('turn-1');
      expect(controller.state.imagePhase, LandmarkImagePhase.loaded);
      expect(controller.state.isTextFallback, isFalse);

      // Unrelated turnId must NOT auto-hide the active card.
      controller.onPassedTurn('turn-other');
      expect(controller.state.phase, LandmarkCardPhase.approaching);
      expect(controller.state.isVisible, isTrue);

      // Matching turnId auto-hides the card cleanly.
      controller.onPassedTurn('turn-1');
      expect(controller.state.phase, LandmarkCardPhase.autoHidden);
      expect(controller.state.isVisible, isFalse);
      expect(controller.state.hideReason, LandmarkHideReason.passedTurn);
      expect(controller.state.lastHiddenManeuverId, 'turn-1');
    });

    test('Falls back immediately to text mode when images list is empty or URL is blank', () {
      final controller = LandmarkCardController(now: () => fixedNow);
      addTearDown(controller.dispose);

      controller.onApproachingTurn(
        sampleCue(images: const []),
        isOffline: false,
      );

      expect(controller.state.phase, LandmarkCardPhase.approaching);
      expect(controller.state.imagePhase, LandmarkImagePhase.fallbackText);
      expect(controller.state.isTextFallback, isTrue);
      expect(controller.state.fallbackReason, LandmarkFallbackReason.missingImage);

      controller.reset();
      controller.onApproachingTurn(
        sampleCue(
          maneuverId: 'turn-blank-url',
          images: [
            LandmarkImageInfo(
              imageId: 'blank',
              source: LandmarkImageSource.teamSeed,
              url: '   ',
              attribution: 'StreetEye',
              urlExpiresAt: fixedNow.add(const Duration(hours: 1)),
            ),
          ],
        ),
        isOffline: false,
      );
      expect(controller.state.imagePhase, LandmarkImagePhase.fallbackText);
      expect(controller.state.fallbackReason, LandmarkFallbackReason.missingImage);
    });

    test('Falls back when image URL is expired or when offline with non-offline Mapillary image', () {
      final controller = LandmarkCardController(now: () => fixedNow);
      addTearDown(controller.dispose);

      // Expired online image -> fallback
      controller.onApproachingTurn(
        sampleCue(
          maneuverId: 'turn-expired',
          images: [
            LandmarkImageInfo(
              imageId: 'expired-1',
              source: LandmarkImageSource.mapillary,
              url: 'https://images.example.com/old.jpg',
              attribution: '© Mapillary',
              urlExpiresAt: fixedNow.subtract(const Duration(minutes: 5)),
            ),
          ],
        ),
        isOffline: false,
      );
      expect(controller.state.imagePhase, LandmarkImagePhase.fallbackText);
      expect(controller.state.fallbackReason, LandmarkFallbackReason.urlExpired);

      // Offline + Mapillary (offlineAllowed: false) -> fallback
      controller.onApproachingTurn(
        sampleCue(maneuverId: 'turn-offline-mapillary', images: [validMapillaryImage()]),
        isOffline: true,
      );
      expect(controller.state.imagePhase, LandmarkImagePhase.fallbackText);
      expect(controller.state.fallbackReason, LandmarkFallbackReason.offlineNoImage);

      // Offline + teamSeed (offlineAllowed: true) -> allowed
      controller.onApproachingTurn(
        sampleCue(maneuverId: 'turn-offline-seed', images: [offlineSeedImage()]),
        isOffline: true,
      );
      expect(controller.state.imagePhase, LandmarkImagePhase.loading);
      expect(controller.state.activeImage?.imageId, 'img-seed-1');
    });

    test('Transitions smoothly to text fallback on image load failure or timeout (never stuck loading)', () {
      fakeAsync((async) {
        final controller = LandmarkCardController(
          imageLoadTimeout: const Duration(seconds: 4),
          now: () => fixedNow,
        );

        // Case 1: Explicit decode/HTTP error
        controller.onApproachingTurn(
          sampleCue(maneuverId: 'turn-err', images: [validMapillaryImage()]),
          isOffline: false,
        );
        expect(controller.state.imagePhase, LandmarkImagePhase.loading);
        controller.onImageLoadFailed('turn-err');
        expect(controller.state.imagePhase, LandmarkImagePhase.fallbackText);
        expect(controller.state.fallbackReason, LandmarkFallbackReason.imageLoadError);

        // Case 2: Slow/stalled network hits 4-second timeout
        controller.onApproachingTurn(
          sampleCue(maneuverId: 'turn-timeout', images: [validMapillaryImage()]),
          isOffline: false,
        );
        expect(controller.state.imagePhase, LandmarkImagePhase.loading);
        async.elapse(const Duration(seconds: 4));
        expect(controller.state.imagePhase, LandmarkImagePhase.fallbackText);
        expect(controller.state.fallbackReason, LandmarkFallbackReason.imageTimeout);

        // Case 3: Losing connectivity mid-load switches immediately to offline fallback
        controller.onApproachingTurn(
          sampleCue(maneuverId: 'turn-drop', images: [validMapillaryImage()]),
          isOffline: false,
        );
        expect(controller.state.imagePhase, LandmarkImagePhase.loading);
        controller.onConnectivityChanged(isOffline: true);
        expect(controller.state.imagePhase, LandmarkImagePhase.fallbackText);
        expect(controller.state.fallbackReason, LandmarkFallbackReason.offlineNoImage);

        controller.dispose();
      });
    });

    test('Manual dismiss hides current turn and prevents re-opening until next turn', () {
      final controller = LandmarkCardController(now: () => fixedNow);
      addTearDown(controller.dispose);

      final cue1 = sampleCue(maneuverId: 'turn-1', images: [validMapillaryImage()]);
      controller.onApproachingTurn(cue1, isOffline: false);
      expect(controller.state.isVisible, isTrue);

      controller.dismissManually();
      expect(controller.state.phase, LandmarkCardPhase.autoHidden);
      expect(controller.state.hideReason, LandmarkHideReason.manualDismiss);

      // Repeat GPS tick on same maneuver stays dismissed.
      controller.onApproachingTurn(cue1, isOffline: false);
      expect(controller.state.isVisible, isFalse);

      // Next distinct maneuver opens normally.
      controller.onApproachingTurn(
        sampleCue(maneuverId: 'turn-2', images: const []),
        isOffline: false,
      );
      expect(controller.state.isVisible, isTrue);
      expect(controller.state.activeCue?.maneuverId, 'turn-2');
    });
  });
}
