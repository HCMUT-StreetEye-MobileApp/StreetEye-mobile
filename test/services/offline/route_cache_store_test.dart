import 'package:flutter_test/flutter_test.dart';
import 'package:streeteye_test/services/offline/route_cache_store.dart';
import 'package:streeteye_test/services/offline/route_snapshot.dart';
import '../../helpers/route_fixtures.dart';
import '../../helpers/temp_database.dart';

void main() {
  late String path;
  late RouteCacheStore store;

  RouteCacheStore open() => RouteCacheStore(factory: databaseFactoryFfi, path: path);

  CachedRoute route(String revision) => CachedRoute(
        request: routeRequest(revision),
        snapshot: RouteSnapshot.fromJson(snapshotJson(revision: revision)),
        receivedAt: serverStart,
      );

  setUp(() {
    path = tempDatabasePath();
    store = open();
    addTearDown(() => store.close());
  });

  test('Empty cache loads as null', () async {
    expect(await store.load(), isNull);
  });

  test('Route survives closing and reopening the app', () async {
    await store.save(route('route-a'));
    await store.close();
    store = open();

    final loaded = (await store.load())!;
    expect(loaded.request.toJson(), routeRequest().toJson());
    expect(loaded.snapshot.json, snapshotJson());
    expect(loaded.snapshot.hazards.single.id, 'h1');
    expect(loaded.snapshot.turnCues.single.instructionVi, 'Rẽ trái tại mốc minh họa');
    expect(loaded.receivedAt.isAtSameMomentAs(serverStart), isTrue);
  });

  test('Only the latest route is kept', () async {
    await store.save(route('route-a'));
    await store.save(route('route-b'));
    final db = await databaseFactoryFfi.openDatabase(path);
    expect(await db.query('route_cache'), hasLength(1));
    expect((await store.load())!.request.routeRevision, 'route-b');
  });

  test('Clear removes the route', () async {
    await store.save(route('route-a'));
    await store.clear();
    expect(await store.load(), isNull);
  });

  test('Unreadable row is dropped instead of crashing', () async {
    for (final broken in ['{"complete":', '{"complete":true}', '[]']) {
      await store.save(route('route-a'));
      final db = await databaseFactoryFfi.openDatabase(path);
      await db.update('route_cache', {'snapshot': broken});
      expect(await store.load(), isNull, reason: broken);
      expect(await db.query('route_cache'), isEmpty, reason: broken);
    }
  });
}
