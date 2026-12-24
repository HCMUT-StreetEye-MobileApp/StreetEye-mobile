import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite/sqflite.dart';
import 'package:streeteye_test/services/contributions/contribution.dart';
import 'package:streeteye_test/services/offline/local_db.dart';
import 'package:streeteye_test/services/offline/outbox_sync_service.dart';
import 'package:streeteye_test/services/trips/trip_history_store.dart';
import '../../helpers/temp_database.dart';

void main() {
  test('migrates version 1 database to version 2 while keeping existing rows', () async {
    final path = tempDatabasePath();

    // Seed a legacy v1 schema with rows in all three original tables.
    final v1 = await databaseFactoryFfi.openDatabase(
      path,
      options: OpenDatabaseOptions(
        version: 1,
        onCreate: (db, _) async {
          await db.execute('''
            CREATE TABLE cached_routes (
              route_id TEXT PRIMARY KEY,
              request_json TEXT NOT NULL,
              snapshot_json TEXT NOT NULL,
              received_at INTEGER NOT NULL
            )''');
          await db.execute('''
            CREATE TABLE bump_events (
              event_id TEXT PRIMARY KEY,
              trip_id TEXT NOT NULL,
              lat REAL NOT NULL,
              lng REAL NOT NULL,
              accuracy_m REAL,
              heading REAL,
              speed_kmh REAL,
              peak_g REAL NOT NULL,
              detected_at INTEGER NOT NULL
            )''');
          await db.execute('''
            CREATE TABLE outbox (
              id TEXT PRIMARY KEY,
              path TEXT NOT NULL,
              payload TEXT NOT NULL,
              created_at INTEGER NOT NULL,
              status TEXT NOT NULL,
              owner TEXT,
              attempts INTEGER NOT NULL,
              updated_at INTEGER NOT NULL,
              result TEXT
            )''');
          await db.insert('cached_routes', {
            'route_id': 'rev-1',
            'request_json': '{}',
            'snapshot_json': '{}',
            'received_at': 1000,
          });
          await db.insert('bump_events', {
            'event_id': 'bump-1',
            'trip_id': 'trip-1',
            'lat': 10.77,
            'lng': 106.66,
            'accuracy_m': 5.0,
            'heading': 90.0,
            'speed_kmh': 25.0,
            'peak_g': 3.1,
            'detected_at': 2000,
          });
          await db.insert('outbox', {
            'id': 'ev-1',
            'path': '/api/v1/reports',
            'payload': '{}',
            'created_at': 3000,
            'status': 'queued',
            'owner': null,
            'attempts': 0,
            'updated_at': 3000,
            'result': null,
          });
        },
      ),
    );
    await v1.close();

    final localDb = LocalDb(factory: databaseFactoryFfi, path: path);
    addTearDown(localDb.close);
    final db = await localDb.database;

    final routes = await db.query('cached_routes');
    expect(routes.single['route_id'], 'rev-1');

    final bumps = await db.query('bump_events');
    expect(bumps, hasLength(1));
    expect(bumps.single['source'], 'sensor');
    expect(bumpFromRow(bumps.single).source, BumpSource.sensor);

    final outbox = await db.query('outbox');
    expect(outbox.single['id'], 'ev-1');

    // New tables exist and accept writes.
    final tripStore = TripHistoryStore(db: localDb);
    final now = DateTime.utc(2026, 12, 25, 3);
    await tripStore.recordTrip(
      TripRecord(
        tripId: 'trip-1',
        startedAt: now.subtract(const Duration(minutes: 15)),
        endedAt: now,
        distanceM: 5100,
        bumpCount: 1,
      ),
    );
    await tripStore.recordTrip(
      TripRecord(
        tripId: 'trip-old',
        startedAt: now.subtract(const Duration(days: 35)),
        endedAt: now.subtract(const Duration(days: 35)),
        distanceM: 2000,
        bumpCount: 0,
      ),
    );

    await db.insert('evidence_photos', {
      'id': 'p-recent',
      'report_event_id': 'ev-1',
      'report_id': null,
      'local_path': '/tmp/recent.jpg',
      'mime_type': 'image/jpeg',
      'idempotency_key': 'key-1',
      'status': 'queued',
      'photo_no': null,
      'error_message': null,
      'created_at': now.millisecondsSinceEpoch,
      'updated_at': now.millisecondsSinceEpoch,
    });
    await db.insert('evidence_photos', {
      'id': 'p-old',
      'report_event_id': 'ev-1',
      'report_id': null,
      'local_path': '/tmp/old.jpg',
      'mime_type': 'image/jpeg',
      'idempotency_key': 'key-2',
      'status': 'failed',
      'photo_no': null,
      'error_message': 'NETWORK_ERROR',
      'created_at': now.subtract(const Duration(days: 8)).millisecondsSinceEpoch,
      'updated_at': now.subtract(const Duration(days: 8)).millisecondsSinceEpoch,
    });

    await localDb.prune(now);

    final remainingTrips = await tripStore.listTrips();
    expect(remainingTrips.map((t) => t.tripId), ['trip-1']);

    final remainingPhotos = await db.query('evidence_photos');
    expect(remainingPhotos.map((r) => r['id']), ['p-recent']);
  });
}
