import 'dart:async';
import 'package:fake_async/fake_async.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:geolocator/geolocator.dart';
import 'package:streeteye_test/services/radar/location_service.dart';

void main() {
  final binding = TestWidgetsFlutterBinding.ensureInitialized();
  final t0 = DateTime.utc(2026, 12, 21, 1);

  late List<AndroidSettings> opened;
  late List<StreamController<Position>> streams;
  late LocationService service;
  late List<bool> weak;
  late List<Position> delivered;

  int openStreams() => streams.where((s) => s.hasListener).length;

  void send(FakeAsync async, int second, {double kmh = 0, double accuracy = 5}) {
    streams.last.add(Position(
      latitude: 10.88,
      longitude: 106.799,
      timestamp: t0.add(Duration(seconds: second)),
      accuracy: accuracy,
      altitude: 0,
      altitudeAccuracy: 0,
      heading: 90,
      headingAccuracy: 0,
      speed: kmh / 3.6,
      speedAccuracy: 0,
    ));
    async.flushMicrotasks();
  }

  void standStill(FakeAsync async, {int from = 0}) {
    for (var s = from; s <= from + 5; s++) {
      send(async, s);
    }
  }

  void lifecycle(FakeAsync async, AppLifecycleState state) {
    binding.handleAppLifecycleStateChanged(state);
    async.flushMicrotasks();
  }

  void run(void Function(FakeAsync async) body) => fakeAsync((async) {
        binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
        opened = [];
        streams = [];
        weak = [];
        delivered = [];
        service = LocationService(openStream: (settings) {
          opened.add(settings as AndroidSettings);
          // The plugin cancels asynchronously. Returning a future from this zone
          // also lets fake_async drive the cancellation.
          streams.add(StreamController<Position>(onCancel: () => Future<void>.value()));
          return streams.last.stream;
        })
          ..onGpsWeakState = weak.add
          ..onPosition = delivered.add;
        service.start();
        async.flushMicrotasks();
        body(async);
        service.stop();
        async.flushMicrotasks();
        expect(openStreams(), 0);
      });

  test('Slows to 5 s when stopped and back to 1 s when moving', () {
    run((async) {
      expect(opened.single.intervalDuration, const Duration(seconds: 1));
      standStill(async);
      expect(opened.last.intervalDuration, const Duration(seconds: 5));
      send(async, 10, kmh: 20);
      expect(opened.last.intervalDuration, const Duration(seconds: 1));
      expect(opened.length, 3);
      expect(openStreams(), 1);
    });
  });

  test('Keeps high accuracy and no distance filter in both modes', () {
    run((async) {
      standStill(async);
      expect(opened.length, 2);
      for (final settings in opened) {
        expect(settings.accuracy, LocationAccuracy.bestForNavigation);
        expect(settings.distanceFilter, 0);
      }
    });
  });

  test('An inaccurate fix still ends the stopped mode but is not delivered', () {
    run((async) {
      standStill(async);
      final before = delivered.length;
      send(async, 10, kmh: 20, accuracy: 60);
      expect(opened.last.intervalDuration, const Duration(seconds: 1));
      expect(delivered.length, before);
      expect(weak.last, isTrue);
    });
  });

  test('Reports every fix as raw, but only accurate ones for guidance', () {
    run((async) {
      final raw = <double>[];
      service.onRawFix = (pos) => raw.add(pos.accuracy);
      send(async, 1, kmh: 20, accuracy: 6);
      send(async, 2, kmh: 20, accuracy: 30);
      send(async, 3, kmh: 20, accuracy: 60);
      expect(raw, [6, 30, 60]);
      expect(delivered.map((p) => p.accuracy), [6]);
    });
  });

  test('Never changes the stream while the app is in the background', () {
    run((async) {
      lifecycle(async, AppLifecycleState.inactive);
      lifecycle(async, AppLifecycleState.hidden);
      lifecycle(async, AppLifecycleState.paused);
      standStill(async);
      send(async, 10, kmh: 20);
      standStill(async, from: 11);
      expect(opened.length, 1);
      expect(delivered.length, 13);

      lifecycle(async, AppLifecycleState.hidden);
      lifecycle(async, AppLifecycleState.inactive);
      expect(opened.length, 1);
      lifecycle(async, AppLifecycleState.resumed);
      expect(opened.last.intervalDuration, const Duration(seconds: 5));
    });
  });

  test('Returns to the full rate as soon as the app starts leaving the screen', () {
    run((async) {
      standStill(async);
      lifecycle(async, AppLifecycleState.inactive);
      expect(opened.last.intervalDuration, const Duration(seconds: 1));
      expect(openStreams(), 1);
    });
  });

  test('Standing still is not reported as weak GPS, real silence is', () {
    run((async) {
      standStill(async);
      for (var s = 10; s <= 60; s += 5) {
        async.elapse(const Duration(seconds: 5));
        send(async, s);
      }
      expect(weak, everyElement(isFalse));
      async.elapse(const Duration(seconds: 16));
      expect(weak.last, isTrue);
    });
  });

  test('autoThrottle = false keeps the full rate', () {
    run((async) {
      service.autoThrottle = false;
      standStill(async);
      expect(opened.length, 1);
    });
  });

  test('Stopping right after a mode change leaves no stream open', () {
    run((async) {
      for (var s = 0; s <= 5; s++) {
        streams.last.add(Position(
          latitude: 10.88, longitude: 106.799, timestamp: t0.add(Duration(seconds: s)),
          accuracy: 5, altitude: 0, altitudeAccuracy: 0, heading: 90, headingAccuracy: 0,
          speed: 0, speedAccuracy: 0,
        ));
      }
      service.stop();
      async.flushMicrotasks();
      expect(openStreams(), 0);
    });
  });
}
