import 'dart:async';
import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:streeteye_test/services/offline/offline_route_repository.dart';
import 'package:streeteye_test/services/offline/route_cache_store.dart';
import 'package:streeteye_test/services/offline/route_snapshot.dart';
import 'package:streeteye_test/services/offline/streeteye_api.dart';
import '../../helpers/route_fixtures.dart';

class FakeApi implements StreetEyeApi {
  final List<RouteRequest> calls = [];
  late Future<RouteSnapshot> Function(RouteRequest request) respond;

  @override
  Future<RouteSnapshot> createRouteSnapshot(RouteRequest request) {
    calls.add(request);
    return respond(request);
  }

  @override
  void close() {}

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class MemoryStore implements RouteCacheStore {
  CachedRoute? saved;
  bool broken = false;

  @override
  Future<void> save(CachedRoute route) async {
    if (broken) throw Exception('disk full');
    saved = route;
  }

  @override
  Future<CachedRoute?> load() async {
    if (broken) throw Exception('disk error');
    return saved;
  }

  @override
  Future<void> clear() async => saved = null;

  @override
  Future<void> close() async {}
}

void main() {
  late FakeApi api;
  late MemoryStore store;
  late OfflineRouteRepository repo;

  /// How far the phone clock is ahead of the server clock.
  var phoneSkew = Duration.zero;
  late DateTime Function() serverNow;

  Future<RouteSnapshot> online(RouteRequest request) async => RouteSnapshot.fromJson(
      snapshotJson(revision: request.routeRevision, generatedAt: serverNow()));
  Future<RouteSnapshot> offline(RouteRequest _) async => throw http.ClientException('no network');

  OfflineRouteRepository newRepo() => OfflineRouteRepository(
      api: api, store: store, now: () => serverNow().add(phoneSkew));

  void run(void Function(FakeAsync async) body, {Duration skew = Duration.zero}) =>
      fakeAsync((async) {
        phoneSkew = skew;
        serverNow = () => serverStart.add(async.elapsed);
        api = FakeApi()..respond = online;
        store = MemoryStore();
        repo = newRepo();
        body(async);
        repo.dispose();
        async.flushMicrotasks();
        expect(async.pendingTimers, isEmpty);
      });

  void start(FakeAsync async, [String revision = 'route-a']) {
    repo.startRoute(routeRequest(revision));
    async.flushMicrotasks();
  }

  test('Online: loads, stores and exposes the route', () {
    run((async) {
      expect(repo.status, RouteDataStatus.none);
      start(async);
      expect(repo.status, RouteDataStatus.fresh);
      expect(repo.hazards.single.id, 'h1');
      expect(repo.turnCues.single.maneuverId, 'turn-1');
      expect(store.saved!.request.routeRevision, 'route-a');
    });
  });

  test('Signal lost mid-ride: keeps alerting until the 30 minutes run out', () {
    run((async) {
      start(async);
      api.respond = offline;
      async.elapse(const Duration(minutes: 29, seconds: 59));
      expect(repo.status, RouteDataStatus.offline);
      expect(repo.hazards, isNotEmpty);

      var notified = 0;
      repo.addListener(() => notified++);
      async.elapse(const Duration(seconds: 1));
      expect(repo.status, RouteDataStatus.expired);
      expect(repo.hazards, isEmpty);
      expect(repo.turnCues, isEmpty);
      expect(notified, greaterThan(0));
    });
  });

  test('Recovers by itself within 2 minutes of the signal returning', () {
    run((async) {
      start(async);
      api.respond = offline;
      async.elapse(const Duration(minutes: 45));
      expect(repo.status, RouteDataStatus.expired);
      api.respond = online;
      async.elapse(const Duration(minutes: 2));
      expect(repo.status, RouteDataStatus.fresh);
      expect(repo.lastError, isNull);
      expect(repo.hazards, isNotEmpty);
    });
  });

  test('Refreshes 10 minutes before expiry, so a long online ride never expires', () {
    run((async) {
      start(async);
      for (var minute = 0; minute < 120; minute++) {
        async.elapse(const Duration(minutes: 1));
        expect(repo.status, RouteDataStatus.fresh, reason: 'minute $minute');
      }
      expect(api.calls, hasLength(7));
    });
  });

  test('App reopened without signal: alerts come back from the cache', () {
    run((async) {
      start(async);
      repo.dispose();
      api.respond = offline;
      async.elapse(const Duration(minutes: 5));

      repo = newRepo();
      repo.restore();
      async.flushMicrotasks();
      expect(repo.route!.routeRevision, 'route-a');
      expect(repo.status, RouteDataStatus.offline);
      expect(repo.hazards, isNotEmpty);
      expect(repo.remaining, const Duration(minutes: 25));
    });
  });

  test('New route without signal never shows the previous route', () {
    run((async) {
      start(async);
      api.respond = offline;
      start(async, 'route-b');
      expect(repo.status, RouteDataStatus.none);
      expect(repo.hazards, isEmpty);
    });
  });

  test('Late answer for the previous route is ignored', () {
    run((async) {
      final slow = Completer<RouteSnapshot>();
      api.respond = (_) => slow.future;
      start(async, 'route-a');
      api.respond = online;
      start(async, 'route-b');
      slow.complete(RouteSnapshot.fromJson(snapshotJson()));
      async.flushMicrotasks();
      expect(store.saved!.request.routeRevision, 'route-b');
      expect(repo.route!.routeRevision, 'route-b');
      expect(repo.status, RouteDataStatus.fresh);
    });
  });

  test('Snapshot of another route does not replace good data', () {
    run((async) {
      start(async);
      api.respond = (_) async => RouteSnapshot.fromJson(snapshotJson(revision: 'other'));
      repo.refresh();
      async.flushMicrotasks();
      expect(repo.lastError, isFormatException);
      expect(repo.hazards, isNotEmpty);
      expect(store.saved!.snapshot.routeRevision, 'route-a');
    });
  });

  test('A hazard that expires before the snapshot is dropped on time', () {
    run((async) {
      api.respond = (_) async => RouteSnapshot.fromJson(snapshotJson(
          hazards: const {'short': Duration(minutes: 5), 'long': Duration(hours: 1)}));
      start(async);
      expect(repo.hazards, hasLength(2));
      async.elapse(const Duration(minutes: 5));
      expect(repo.hazards.single.id, 'long');
    });
  });

  test('A wrong phone clock does not change how long data is valid', () {
    for (final skew in const [Duration(hours: 3), Duration(hours: -3)]) {
      run((async) {
        start(async);
        api.respond = offline;
        async.elapse(const Duration(minutes: 29));
        expect(repo.hazards, isNotEmpty, reason: '$skew');
        async.elapse(const Duration(minutes: 1));
        expect(repo.hazards, isEmpty, reason: '$skew');
      }, skew: skew);
    }
  });

  test('Bad requests are not repeated, server errors are', () {
    run((async) {
      api.respond = (_) async => throw const ApiException(422);
      start(async);
      async.elapse(const Duration(hours: 1));
      expect(api.calls, hasLength(1));

      api.respond = (_) async => throw const ApiException(503);
      start(async, 'route-b');
      async.elapse(const Duration(seconds: 45));
      expect(api.calls, hasLength(4));
    });
  });

  test('Ending the route clears memory and disk, even with a request running', () {
    run((async) {
      start(async);
      final slow = Completer<RouteSnapshot>();
      api.respond = (_) => slow.future;
      repo.refresh();
      repo.endRoute();
      slow.complete(RouteSnapshot.fromJson(snapshotJson()));
      async.flushMicrotasks();
      expect(repo.status, RouteDataStatus.none);
      expect(repo.isRefreshing, isFalse);
      expect(store.saved, isNull);
      async.elapse(const Duration(hours: 1));
      expect(api.calls, hasLength(2));
    });
  });

  test('Broken storage does not stop alerts from working', () {
    run((async) {
      store.broken = true;
      start(async);
      expect(repo.status, RouteDataStatus.fresh);
      expect(repo.hazards, isNotEmpty);
    });
  });
}
