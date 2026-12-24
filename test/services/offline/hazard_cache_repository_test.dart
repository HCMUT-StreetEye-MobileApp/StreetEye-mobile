import 'package:flutter_test/flutter_test.dart';
import 'package:streeteye_test/services/offline/hazard_cache_repository.dart';
import 'package:streeteye_test/services/offline/local_db.dart';
import 'package:streeteye_test/services/offline/route_snapshot.dart';
import '../../helpers/route_fixtures.dart';
import '../../helpers/temp_database.dart';

CachedRoute cached(String revision) => CachedRoute(
      request: routeRequest(revision),
      snapshot: RouteSnapshot.fromJson(snapshotJson(revision: revision)),
      receivedAt: serverStart,
    );

void main() {
  late String path;
  late LocalDb db;

  setUp(() {
    path = tempDatabasePath();
    db = LocalDb(factory: databaseFactoryFfi, path: path);
    addTearDown(() => db.close());
  });

  test('tuyến, điểm nguy hiểm và mốc rẽ còn nguyên sau khi mở lại app', () async {
    await HazardCacheRepository(db: db).saveRoute(cached('route-a'));
    await db.close();
    db = LocalDb(factory: databaseFactoryFfi, path: path);

    final route = (await HazardCacheRepository(db: db).loadRoute())!;
    expect(route.request.routeRevision, 'route-a');
    expect(route.liveHazards(serverStart).single.id, 'h1');
    expect(route.liveTurnCues(serverStart).single.maneuverId, 'turn-1');
    expect(route.remaining(serverStart), const Duration(minutes: 30));
  });

  test('chỉ giữ một tuyến', () async {
    final repo = HazardCacheRepository(db: db);
    await repo.saveRoute(cached('route-a'));
    await repo.saveRoute(cached('route-b'));
    expect(await (await db.database).query('cached_routes'), hasLength(1));
    expect((await repo.loadRoute())!.request.routeRevision, 'route-b');
    await repo.clear();
    expect(await repo.loadRoute(), isNull);
  });

  test('dữ liệu hỏng bị xóa thay vì làm sập app', () async {
    final repo = HazardCacheRepository(db: db);
    await repo.saveRoute(cached('route-a'));
    await (await db.database).update('cached_routes', {'snapshot_json': '{"complete":true}'});
    expect(await repo.loadRoute(), isNull);
    expect(await (await db.database).query('cached_routes'), isEmpty);
  });
}
