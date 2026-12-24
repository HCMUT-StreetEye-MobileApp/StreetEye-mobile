import 'dart:async';
import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:flutter/foundation.dart';
import 'package:sqflite/sqflite.dart';
import '../auth/api_session.dart';
import '../offline/local_db.dart';
import '../offline/outbox_sync_service.dart';
import '../offline/streeteye_api.dart';
import 'contribution.dart';

/// Bumps waiting for the post-ride review, and contributions waiting to
/// reach the server, as one listenable object for the screens.
///
/// Storage and sending belong to the offline layer: bumps live in the
/// `bump_events` table of [LocalDb] (written by `TripSensorService`), and
/// [OutboxSyncService] sends the `outbox` table. Each contribution is sent
/// once: its id and payload are frozen before the first attempt, and every
/// resend repeats them exactly.
///
/// Call [refresh] after something else writes to [LocalDb], such as a bump
/// saved by `TripSensorService`.
class ContributionRepository extends ChangeNotifier {
  ContributionRepository({
    required this._api,
    required SessionProvider sessions,
    LocalDb? db,
    this.dataMode = 'demo',
    Stream<List<ConnectivityResult>>? connectivity,
    DateTime Function()? now,
  }) : _db = db ?? LocalDb.instance {
    _outbox = OutboxSyncService(
      sender: _api.postContribution,
      sessions: sessions,
      db: _db,
      dataMode: dataMode,
      connectivity: connectivity,
      now: now,
    )..onChanged = _onOutboxChanged;
  }

  /// Trip id stored with bumps added through [recordBump] rather than by
  /// the sensors, such as a Quick Flag draft saved while GPS was weak.
  static const manualTripId = 'manual';

  final StreetEyeApi _api;
  final LocalDb _db;
  late final OutboxSyncService _outbox;

  /// Must match the server's DATA_MODE, otherwise every contribution is refused.
  final String dataMode;

  List<BumpCandidate> _bumps = const [];
  List<OutboxItem> _items = const [];
  Future<void>? _reloading;
  bool _reloadAgain = false;
  Object? _localError;
  bool _disposed = false;

  /// Bumps for the post-ride review, oldest first.
  List<BumpCandidate> get pendingBumps => _bumps;

  /// Everything in the outbox, including recently sent and rejected items.
  List<OutboxItem> get items => _items;
  int count(OutboxStatus status) => _items.where((i) => i.status == status).length;

  bool get isSending => _outbox.isSending;

  /// Items are waiting because nobody is signed in or the token was refused.
  bool get waitingForLogin => _outbox.waitingForLogin;

  /// Why the last attempt failed (connection lost, server down, local storage, ...).
  Object? get lastError => _outbox.lastError ?? _localError;

  /// When the next automatic attempt is due, if one is scheduled.
  DateTime? get nextRetryAt => _outbox.nextRetryAt;

  /// Drops expired rows, loads what was saved before the app closed, sends
  /// what is pending and resends whenever the connection comes back.
  Future<void> start() async {
    try {
      await _outbox.start();
    } catch (e) {
      // No SQLite (the web build) or a broken database: the screens show it.
      _localError = e;
    }
    await _reload();
  }

  /// Re-reads bumps and the outbox from [LocalDb].
  Future<void> refresh() => _reload();

  /// Saves a bump for the post-ride review. A second save of the same id does nothing.
  Future<void> recordBump(BumpCandidate bump, {String tripId = manualTripId}) async {
    final db = await _db.database;
    await db.insert('bump_events', bumpToRow(bump, tripId),
        conflictAlgorithm: ConflictAlgorithm.ignore);
    await _reload();
  }

  /// The rider confirmed the bump: queue it as a report and try to send it.
  /// Confirming twice does nothing the second time.
  Future<void> confirmBump(String id, {HazardType hazardType = HazardType.pothole}) async {
    // The outbox starts sending on its own; wait for that send, don't start another.
    await _outbox.confirmBump(id, hazardType: hazardType);
    await _outbox.idle;
    await _reload();
  }

  /// Sends a weak-GPS manual draft as a `manual` quick flag with the chosen type.
  Future<void> confirmManualDraft(String id, {required HazardType hazardType}) async {
    await _outbox.confirmManualDraft(id, hazardType: hazardType);
    await _outbox.idle;
    await _reload();
  }

  /// Returns `bump_events` rows scoped to [tripId] (plus manual drafts when
  /// [includeManualDrafts] is true).
  Future<List<BumpCandidate>> bumpsForTrip(
    String tripId, {
    bool includeManualDrafts = true,
  }) async {
    final db = await _db.database;
    final rows = includeManualDrafts
        ? await db.query(
            'bump_events',
            where: 'trip_id = ? OR source = ?',
            whereArgs: [tripId, BumpSource.manualDraft.dbValue],
            orderBy: 'detected_at, event_id',
          )
        : await db.query(
            'bump_events',
            where: 'trip_id = ?',
            whereArgs: [tripId],
            orderBy: 'detected_at, event_id',
          );
    return rows.map(bumpFromRow).toList(growable: false);
  }

  /// The rider dismissed the bump: it is deleted and never sent.
  Future<void> dismissBump(String id) async {
    await _outbox.dismissBump(id);
    await _reload();
  }

  /// Queues a Quick Flag or verification built with [Contribution].
  Future<void> enqueue(OutboxItem item) async {
    await _outbox.enqueue(item);
    await _outbox.idle;
    await _reload();
  }

  /// Sends what is queued. Safe to call at any time, for example after
  /// sign-in or when the app returns to the foreground. Calls made while a
  /// send is running join it.
  Future<void> flush() async {
    if (_disposed) return;
    await _outbox.flush();
    await _reload();
  }

  void _onOutboxChanged() => unawaited(_reload());

  /// Reloads are serialized: a call made during a reload joins it, and that
  /// reload reads the tables once more so the caller sees its own write.
  Future<void> _reload() {
    if (_disposed) return Future.value();
    final running = _reloading;
    if (running != null) {
      _reloadAgain = true;
      return running;
    }
    return _reloading = _runReload();
  }

  Future<void> _runReload() async {
    try {
      do {
        _reloadAgain = false;
        final db = await _db.database;
        final rows = await db.query('bump_events', orderBy: 'detected_at, event_id');
        final items = await _outbox.items();
        if (_disposed) return;
        _bumps = rows.map(bumpFromRow).toList(growable: false);
        _items = items;
        _localError = null;
        notifyListeners();
      } while (_reloadAgain && !_disposed);
    } catch (e) {
      if (_disposed) return;
      _localError = e;
      notifyListeners();
    } finally {
      _reloading = null;
    }
  }

  @override
  void dispose() {
    _disposed = true;
    _outbox.onChanged = null;
    // Closing the client aborts a request in flight, which ends the send loop.
    // The database belongs to whoever created it and stays open.
    unawaited(_outbox.dispose());
    _api.close();
    super.dispose();
  }
}
