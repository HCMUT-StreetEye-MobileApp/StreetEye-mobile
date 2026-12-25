// P4 – Hàng đợi đóng góp chờ gửi (outbox) và đồng bộ khi có mạng lại (TASK-10).
//
// Yêu cầu nghiệm thu: "mỗi đóng góp chỉ được gửi một lần".
//   - id và payload được đóng băng trong SQLite trước lần gửi đầu tiên, gửi lại y nguyên.
//   - Backend trả 201 cho sự kiện mới, 200 kèm biên nhận cũ khi nhận lại đúng sự kiện đó.
//     409 nghĩa là cùng id nhưng nội dung khác: đó là lỗi, không phải "đã gửi".
//   - Backend chống trùng theo (tài khoản, client_event_id), nên một đóng góp chỉ được
//     gửi lại bằng đúng tài khoản đã gửi lần đầu (cột owner).
//   - Lỗi dữ liệu (4xx) bị đánh dấu 'rejected' để không chặn các đóng góp phía sau.
import 'dart:async';
import 'dart:math' as math;

import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:sqflite/sqflite.dart';

import '../auth/api_session.dart';
import '../contributions/contribution.dart';
import 'local_db.dart';
import 'streeteye_api.dart';

/// Hàm gửi request thật, thường là `StreetEyeApi().postContribution`.
/// Ném exception nếu không nhận được trả lời. Tách ra để dễ viết unit test.
typedef OutboxSender = Future<ContributionResponse> Function(
    String path, String payload, String accessToken);

class OutboxSyncService {
  OutboxSyncService({
    required this.sender,
    required this.sessions,
    LocalDb? db,
    this.dataMode = 'demo',
    this._connectivity,
    DateTime Function()? now,
  })  : _db = db ?? LocalDb.instance,
        _now = now ?? DateTime.now;

  static const retryDelays = [
    Duration(seconds: 15),
    Duration(seconds: 30),
    Duration(minutes: 1),
    Duration(minutes: 2),
    Duration(minutes: 5),
  ];

  final OutboxSender sender;
  final SessionProvider sessions;

  /// Phải trùng DATA_MODE của server, nếu không mọi đóng góp đều bị từ chối.
  final String dataMode;

  final LocalDb _db;
  final Stream<List<ConnectivityResult>>? _connectivity;
  final DateTime Function() _now;

  StreamSubscription<List<ConnectivityResult>>? _connSub;
  Timer? _retryTimer;
  Future<void>? _flushing;
  bool _flushAgain = false;
  bool _disposed = false;
  int _failures = 0;

  /// Đang có đóng góp chờ nhưng chưa đăng nhập, hoặc token bị từ chối.
  /// Sau khi đăng nhập xong hãy gọi [flush].
  bool get waitingForLogin => _waitingForLogin;
  bool _waitingForLogin = false;

  /// Lý do lần gửi gần nhất chưa thành công.
  Object? get lastError => _lastError;
  Object? _lastError;

  /// Đang có một lượt gửi chạy.
  bool get isSending => _flushing != null;

  /// Xong khi lượt gửi đang chạy kết thúc. Không mở lượt mới như [flush].
  Future<void> get idle => _flushing ?? Future.value();

  /// Thời điểm tự thử lại kế tiếp, null nếu không hẹn.
  DateTime? get nextRetryAt => _nextRetryAt;
  DateTime? _nextRetryAt;

  /// Server yêu cầu chờ (Retry-After): trước thời điểm này [flush] không gửi gì.
  DateTime? _holdUntil;

  /// Báo cho giao diện mỗi khi hàng đợi thay đổi (không bắt buộc).
  void Function()? onChanged;

  /// Gọi một lần khi mở app.
  Future<void> start() async {
    await _db.prune(_now());
    if (_disposed) return;
    _connSub ??= (_connectivity ?? Connectivity().onConnectivityChanged).listen((results) {
      if (!results.contains(ConnectivityResult.none)) unawaited(flush());
    });
    await flush();
  }

  Future<void> dispose() async {
    _disposed = true;
    _retryTimer?.cancel();
    await _connSub?.cancel();
    await _flushing;
  }

  /// Thêm một đóng góp tạo bằng [Contribution] (quickFlag, verification).
  /// Luôn lưu xuống SQLite trước rồi mới thử gửi; không chờ gửi xong.
  Future<void> enqueue(OutboxItem item) async {
    final db = await _db.database;
    await db.insert('outbox', item.toRow(_now()), conflictAlgorithm: ConflictAlgorithm.ignore);
    _changed();
    unawaited(flush());
  }

  /// P2 gọi khi người dùng bấm Xác nhận một cú xóc hoặc gửi bản nháp GPS yếu.
  /// Chuyển từ bump_events sang outbox trong một transaction nên không mất và
  /// không vào hàng đợi hai lần. Bản nháp GPS yếu được gửi bằng [Contribution.quickFlag]
  /// (`source = 'manual'`, `classification_method = 'chosen'`, không kèm `peak_accel_g`).
  /// Trả về false nếu dòng đã được xử lý trước đó.
  Future<bool> confirmBump(String eventId, {HazardType hazardType = HazardType.pothole}) async {
    final now = _now();
    final db = await _db.database;
    final moved = await db.transaction((txn) async {
      final rows =
          await txn.query('bump_events', where: 'event_id = ?', whereArgs: [eventId]);
      if (rows.isEmpty) return false;
      final row = rows.single;
      final bump = bumpFromRow(row);
      final isDraft = bump.isManualDraft || (bump.peakG <= 0 && row['trip_id'] == 'manual');
      final item = isDraft
          ? Contribution.quickFlag(
              id: bump.id,
              dataMode: dataMode,
              latitude: bump.latitude,
              longitude: bump.longitude,
              accuracyM: bump.accuracyM,
              headingDeg: bump.headingDeg,
              observedAt: bump.observedAt,
              hazardType: hazardType,
            )
          : Contribution.sensorReport(
              bump,
              confirmedAt: now,
              dataMode: dataMode,
              hazardType: hazardType,
            );
      await txn.delete('bump_events', where: 'event_id = ?', whereArgs: [eventId]);
      await txn.insert('outbox', item.toRow(now), conflictAlgorithm: ConflictAlgorithm.ignore);
      return true;
    });
    if (moved) {
      _changed();
      unawaited(flush());
    }
    return moved;
  }

  /// Sends a saved weak-GPS manual draft with the rider's chosen hazard type.
  Future<bool> confirmManualDraft(String eventId, {required HazardType hazardType}) =>
      confirmBump(eventId, hazardType: hazardType);

  /// P2 gọi khi người dùng bấm Bỏ qua: xóa hẳn, không bao giờ gửi đi.
  Future<void> dismissBump(String eventId) async {
    final db = await _db.database;
    await db.delete('bump_events', where: 'event_id = ?', whereArgs: [eventId]);
  }

  /// Toàn bộ hàng đợi, gồm cả mục vừa gửi xong hoặc bị từ chối trong 24 giờ qua.
  Future<List<OutboxItem>> items() async {
    final db = await _db.database;
    final rows = await db.query('outbox', orderBy: 'created_at, id');
    return rows.map(OutboxItem.fromRow).toList();
  }

  /// Số đóng góp còn chờ gửi (P2 có thể hiển thị "Đang chờ gửi: N").
  Future<int> pendingCount() async {
    final db = await _db.database;
    final r = await db.rawQuery("SELECT COUNT(*) AS c FROM outbox WHERE status = 'queued'");
    return (r.first['c'] as int?) ?? 0;
  }

  /// Gửi lần lượt theo thứ tự tạo. Gọi lúc nào cũng an toàn; gọi khi đang gửi thì
  /// nhập vào lượt hiện tại và mục mới thêm vẫn được gửi ngay sau đó.
  /// Khi server còn yêu cầu chờ (Retry-After) thì không gửi, hẹn giờ cũ sẽ gửi sau.
  Future<void> flush() {
    if (_disposed) return Future.value();
    final running = _flushing;
    if (running != null) {
      _flushAgain = true;
      return running;
    }
    final hold = _holdUntil;
    if (hold != null && _now().isBefore(hold)) return Future.value();
    final run = _flushing = _runFlush();
    _changed(); // giao diện hiện "đang gửi" ngay
    return run;
  }

  Future<void> _runFlush() async {
    try {
      do {
        _flushAgain = false;
        await _sendQueued();
      } while (_flushAgain && !_disposed && _retryTimer == null && !_waitingForLogin);
    } on Exception catch (e) {
      // Lỗi ngoài phần gửi mạng (đăng nhập, SQLite): vẫn hẹn thử lại.
      _scheduleRetry(e, null);
    } finally {
      _flushing = null;
      _changed();
    }
  }

  Future<void> _sendQueued() async {
    _retryTimer?.cancel();
    _retryTimer = null;
    _nextRetryAt = null;
    _holdUntil = null;

    var session = await sessions.current();
    _waitingForLogin = session == null;
    if (session == null) return;

    final db = await _db.database;
    final rows = await db.query('outbox',
        where: "status = 'queued' AND (owner IS NULL OR owner = ?)",
        whereArgs: [session.userId],
        orderBy: 'created_at, id');

    for (final item in rows.map(OutboxItem.fromRow)) {
      if (_disposed) return;

      var response = await _attempt(db, item, session!);
      if (response == null) return;
      if (response.statusCode == 401) {
        // Token hết hạn: làm mới một lần. Không gửi lại bằng tài khoản khác.
        final fresh = await sessions.current(refresh: true);
        if (fresh == null || fresh.userId != session.userId) {
          _waitingForLogin = true;
          return;
        }
        session = fresh;
        response = await _attempt(db, item, session);
        if (response == null) return;
        if (response.statusCode == 401) {
          _waitingForLogin = true;
          return;
        }
      }

      if (response.accepted) {
        await _finish(db, item.id, OutboxStatus.sent, response.body);
      } else if (response.canRetry) {
        _scheduleRetry(ApiException(response.statusCode), response.retryAfter);
        return;
      } else {
        await _finish(db, item.id, OutboxStatus.rejected,
            response.errorCode ?? 'HTTP ${response.statusCode}');
      }
      _failures = 0;
      _lastError = null;
      _changed();
    }
  }

  /// Trả về null khi không nhận được trả lời; lúc đó đã hẹn thử lại.
  Future<ContributionResponse?> _attempt(
      Database db, OutboxItem item, ApiSession session) async {
    // Ghi owner trước khi gửi: server có thể đã lưu dù app không nhận được trả lời.
    await db.rawUpdate(
      'UPDATE outbox SET owner = ?, attempts = attempts + 1, updated_at = ? WHERE id = ?',
      [session.userId, _now().millisecondsSinceEpoch, item.id],
    );
    try {
      return await sender(item.path, item.payload, session.accessToken);
    } on Exception catch (e) {
      _scheduleRetry(e, null);
      return null;
    }
  }

  Future<void> _finish(Database db, String id, OutboxStatus status, String result) => db.update(
        'outbox',
        {
          'status': status.name,
          'result': result,
          'updated_at': _now().millisecondsSinceEpoch,
        },
        where: 'id = ?',
        whereArgs: [id],
      );

  /// Có Wi-Fi/4G chưa chắc có Internet, nên ngoài connectivity còn thử lại theo giờ,
  /// giãn dần, hoặc đúng khoảng server yêu cầu (Retry-After).
  void _scheduleRetry(Object error, Duration? serverHint) {
    _lastError = error;
    if (_disposed) return;
    final delay = serverHint ?? retryDelays[math.min(_failures, retryDelays.length - 1)];
    _failures++;
    _nextRetryAt = _now().add(delay);
    _holdUntil = serverHint == null ? null : _nextRetryAt;
    _retryTimer?.cancel();
    _retryTimer = Timer(delay, () {
      _retryTimer = null;
      _holdUntil = null; // đã chờ đủ, kể cả khi đồng hồ máy bị chỉnh lùi
      unawaited(flush());
    });
  }

  void _changed() {
    if (!_disposed) onChanged?.call();
  }
}

/// Một dòng của bảng bump_events, ngược với [bumpFromRow].
Map<String, Object?> bumpToRow(BumpCandidate bump, String tripId) => {
      'event_id': bump.id,
      'trip_id': tripId,
      'lat': bump.latitude,
      'lng': bump.longitude,
      'accuracy_m': bump.accuracyM,
      'heading': bump.headingDeg,
      'speed_kmh': bump.speedKmh,
      'peak_g': bump.peakG,
      'detected_at': bump.observedAt.millisecondsSinceEpoch,
      'source': bump.source.dbValue,
    };

/// Đọc một dòng của bảng bump_events.
BumpCandidate bumpFromRow(Map<String, Object?> row) => BumpCandidate(
      id: row['event_id'] as String,
      observedAt: DateTime.fromMillisecondsSinceEpoch(row['detected_at'] as int, isUtc: true),
      latitude: row['lat'] as double,
      longitude: row['lng'] as double,
      accuracyM: row['accuracy_m'] as double?,
      headingDeg: row['heading'] as double?,
      speedKmh: row['speed_kmh'] as double?,
      peakG: row['peak_g'] as double,
      source: BumpSource.fromDb(row['source'] as String?),
      tripId: row['trip_id'] as String?,
    );
