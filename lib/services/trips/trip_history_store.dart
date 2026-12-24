import 'package:sqflite/sqflite.dart';
import '../offline/local_db.dart';

/// Summary of one completed navigation trip stored locally in `trips`.
class TripRecord {
  const TripRecord({
    required this.tripId,
    required this.startedAt,
    required this.endedAt,
    required this.distanceM,
    required this.bumpCount,
    this.reviewedAt,
    this.destinationLabel,
  });

  factory TripRecord.fromRow(Map<String, Object?> row) => TripRecord(
        tripId: row['trip_id'] as String,
        startedAt: DateTime.fromMillisecondsSinceEpoch(row['started_at'] as int, isUtc: true),
        endedAt: DateTime.fromMillisecondsSinceEpoch(row['ended_at'] as int, isUtc: true),
        distanceM: (row['distance_m'] as num).toDouble(),
        bumpCount: (row['bump_count'] as num).toInt(),
        reviewedAt: row['reviewed_at'] is int
            ? DateTime.fromMillisecondsSinceEpoch(row['reviewed_at'] as int, isUtc: true)
            : null,
        destinationLabel: row['destination_label'] as String?,
      );

  final String tripId;
  final DateTime startedAt;
  final DateTime endedAt;
  final double distanceM;
  final int bumpCount;
  final DateTime? reviewedAt;
  final String? destinationLabel;

  Map<String, Object?> toRow() => {
        'trip_id': tripId,
        'started_at': startedAt.millisecondsSinceEpoch,
        'ended_at': endedAt.millisecondsSinceEpoch,
        'distance_m': distanceM,
        'bump_count': bumpCount,
        'reviewed_at': reviewedAt?.millisecondsSinceEpoch,
        'destination_label': destinationLabel,
      };
}

/// Persists completed trip summaries in `LocalDb` for the Trips tab.
class TripHistoryStore {
  TripHistoryStore({LocalDb? db}) : _db = db ?? LocalDb.instance;

  final LocalDb _db;

  Future<void> recordTrip(TripRecord trip) async {
    final db = await _db.database;
    await db.insert(
      'trips',
      trip.toRow(),
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  }

  /// Recent trips, newest first.
  Future<List<TripRecord>> listTrips() async {
    final db = await _db.database;
    final rows = await db.query('trips', orderBy: 'ended_at DESC, trip_id DESC');
    return rows.map(TripRecord.fromRow).toList(growable: false);
  }

  /// Counts unreviewed rows in `bump_events` grouped by `trip_id`.
  Future<Map<String, int>> pendingBumpCountsByTrip() async {
    final db = await _db.database;
    final rows = await db.rawQuery(
      'SELECT trip_id, COUNT(*) AS c FROM bump_events GROUP BY trip_id',
    );
    return {
      for (final row in rows)
        row['trip_id'] as String: (row['c'] as int?) ?? 0,
    };
  }

  /// Counts total `bump_events` currently attached to [tripId].
  Future<int> bumpCountForTrip(String tripId) async {
    final db = await _db.database;
    final rows = await db.rawQuery(
      'SELECT COUNT(*) AS c FROM bump_events WHERE trip_id = ?',
      [tripId],
    );
    return (rows.first['c'] as int?) ?? 0;
  }

  Future<void> markReviewed(String tripId, DateTime at) async {
    final db = await _db.database;
    await db.update(
      'trips',
      {'reviewed_at': at.millisecondsSinceEpoch},
      where: 'trip_id = ?',
      whereArgs: [tripId],
    );
  }
}
