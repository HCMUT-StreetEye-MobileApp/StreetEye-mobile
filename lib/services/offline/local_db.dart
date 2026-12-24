// P4 – Lưu trữ cục bộ (SQLite) cho StreetEye.
//
// Năm bảng:
//   cached_routes   : tuyến hiện tại (request + snapshot gốc từ server), dùng khi mất mạng
//   bump_events     : cú xóc do gia tốc kế hoặc bản nháp GPS yếu, chờ xem lại cuối chuyến (P2)
//   outbox          : đóng góp chờ gửi lên backend (P5), id chính là client_event_id
//   trips           : tóm tắt các chuyến đi gần đây để hiển thị tab Chuyến đi
//   evidence_photos : hàng đợi ảnh chứng cứ chờ tải lên sau khi báo cáo có biên nhận
//
// Dòng nào hết tác dụng thì bị xóa: app không được tích lũy lịch sử di chuyển của người dùng.
import 'dart:io';
import 'package:sqflite/sqflite.dart';

class LocalDb {
  /// Test truyền [factory] và [path] riêng; app dùng [instance].
  LocalDb({this._factory, this._path = _dbName});

  static final LocalDb instance = LocalDb();

  // Không dùng lại tên 'streeteye_offline.db': bản trên main cũng tạo file tên đó
  // nhưng với các bảng khác, cài đè lên nhau sẽ lỗi "no such table".
  static const _dbName = 'streeteye_p4.db';
  static const _version = 3;

  /// Cú xóc chưa xem lại sau thời gian này thì bỏ.
  static const bumpLifetime = Duration(hours: 24);

  /// Giữ kết quả gửi (thành công / bị từ chối) để giao diện còn hiển thị được.
  static const resultLifetime = Duration(hours: 24);

  /// Backend chỉ tính bằng chứng ổ gà trong 7 ngày, gửi muộn hơn cũng vô ích.
  static const queueLifetime = Duration(days: 7);

  /// Giữ tóm tắt chuyến đi gần đây để hiển thị thống kê tuần ở tab Chuyến đi.
  static const tripLifetime = Duration(days: 30);

  final DatabaseFactory? _factory;
  final String _path;
  Future<Database>? _db;

  /// Giữ Future (không phải Database) để hai lời gọi cùng lúc không mở file hai lần.
  Future<Database> get database => _db ??= _open();

  Future<Database> _open() async {
    try {
      return await (_factory ?? databaseFactory).openDatabase(
        _path,
        options: OpenDatabaseOptions(
          version: _version,
          onCreate: _onCreate,
          onUpgrade: _onUpgrade,
        ),
      );
    } catch (_) {
      _db = null; // cho phép lần gọi sau thử mở lại
      rethrow;
    }
  }

  Future<void> _onCreate(Database db, int version) async {
    final batch = db.batch();

    batch.execute('''
      CREATE TABLE cached_routes (
        route_id      TEXT PRIMARY KEY,   -- route_revision
        request_json  TEXT    NOT NULL,   -- để tự tải lại sau khi mở lại app
        snapshot_json TEXT    NOT NULL,   -- JSON gốc từ API, gồm hazards và turn_cues
        received_at   INTEGER NOT NULL    -- epoch ms, đồng hồ điện thoại
      )''');

    batch.execute('''
      CREATE TABLE bump_events (
        event_id    TEXT PRIMARY KEY,     -- UUID, thành client_event_id khi xác nhận
        trip_id     TEXT    NOT NULL,
        lat         REAL    NOT NULL,
        lng         REAL    NOT NULL,
        accuracy_m  REAL,
        heading     REAL,
        speed_kmh   REAL,
        peak_g      REAL    NOT NULL,     -- gia tốc thẳng đứng, đã gồm 1g trọng lực
        detected_at INTEGER NOT NULL,     -- epoch ms
        source      TEXT    NOT NULL DEFAULT 'sensor' -- sensor | manual_draft
      )''');

    // Tên cột khớp với OutboxItem.toRow / fromRow.
    batch.execute('''
      CREATE TABLE outbox (
        id         TEXT PRIMARY KEY,      -- client_event_id, backend dùng để chống trùng
        path       TEXT    NOT NULL,
        payload    TEXT    NOT NULL,      -- đóng băng từ lúc tạo, gửi lại y nguyên
        created_at INTEGER NOT NULL,
        status     TEXT    NOT NULL,      -- queued | sent | rejected
        owner      TEXT,                  -- tài khoản đã gửi lần đầu
        attempts   INTEGER NOT NULL,
        updated_at INTEGER NOT NULL,
        result     TEXT                   -- biên nhận khi sent, mã lỗi khi rejected
      )''');

    batch.execute('''
      CREATE TABLE trips (
        trip_id           TEXT PRIMARY KEY,
        started_at        INTEGER NOT NULL,
        ended_at          INTEGER NOT NULL,
        distance_m        REAL    NOT NULL,
        bump_count        INTEGER NOT NULL,
        reviewed_at       INTEGER,
        destination_label TEXT
      )''');

    batch.execute('''
      CREATE TABLE evidence_photos (
        id              TEXT PRIMARY KEY,
        report_event_id TEXT    NOT NULL,
        report_id       TEXT,
        local_path      TEXT    NOT NULL,
        mime_type       TEXT    NOT NULL,
        idempotency_key TEXT    NOT NULL,
        owner           TEXT,             -- tài khoản gắn với ảnh, không gửi lại bằng tài khoản khác
        status          TEXT    NOT NULL, -- queued | uploading | pending_review | failed
        photo_no        INTEGER,
        error_message   TEXT,
        created_at      INTEGER NOT NULL,
        updated_at      INTEGER NOT NULL
      )''');

    batch.execute('CREATE INDEX idx_bumps_trip ON bump_events(trip_id, detected_at)');
    batch.execute('CREATE INDEX idx_outbox_status ON outbox(status, created_at)');
    batch.execute('CREATE INDEX idx_trips_ended ON trips(ended_at DESC)');
    batch.execute(
        'CREATE INDEX idx_photos_report ON evidence_photos(report_event_id, created_at)');
    batch.execute('CREATE INDEX idx_photos_status ON evidence_photos(status, created_at)');

    await batch.commit(noResult: true);
  }

  Future<void> _onUpgrade(Database db, int oldVersion, int newVersion) async {
    if (oldVersion < 2) {
      await db.execute(
        "ALTER TABLE bump_events ADD COLUMN source TEXT NOT NULL DEFAULT 'sensor'",
      );
      await db.execute('''
        CREATE TABLE IF NOT EXISTS trips (
          trip_id           TEXT PRIMARY KEY,
          started_at        INTEGER NOT NULL,
          ended_at          INTEGER NOT NULL,
          distance_m        REAL    NOT NULL,
          bump_count        INTEGER NOT NULL,
          reviewed_at       INTEGER,
          destination_label TEXT
        )''');
      await db.execute('''
        CREATE TABLE IF NOT EXISTS evidence_photos (
          id              TEXT PRIMARY KEY,
          report_event_id TEXT    NOT NULL,
          report_id       TEXT,
          local_path      TEXT    NOT NULL,
          mime_type       TEXT    NOT NULL,
          idempotency_key TEXT    NOT NULL,
          status          TEXT    NOT NULL,
          photo_no        INTEGER,
          error_message   TEXT,
          created_at      INTEGER NOT NULL,
          updated_at      INTEGER NOT NULL
        )''');
      await db.execute('CREATE INDEX IF NOT EXISTS idx_trips_ended ON trips(ended_at DESC)');
      await db.execute(
        'CREATE INDEX IF NOT EXISTS idx_photos_report ON evidence_photos(report_event_id, created_at)',
      );
      await db.execute(
        'CREATE INDEX IF NOT EXISTS idx_photos_status ON evidence_photos(status, created_at)',
      );
    }
    if (oldVersion < 3) {
      await db.execute('ALTER TABLE evidence_photos ADD COLUMN owner TEXT');
    }
  }

  /// Dọn dữ liệu quá hạn. OutboxSyncService.start() gọi mỗi lần mở app.
  Future<void> prune(DateTime now) async {
    final db = await database;
    int before(Duration age) => now.subtract(age).millisecondsSinceEpoch;
    await db.delete('bump_events', where: 'detected_at < ?', whereArgs: [before(bumpLifetime)]);
    await db.delete('outbox',
        where: "status <> 'queued' AND updated_at < ?", whereArgs: [before(resultLifetime)]);
    await db.delete('outbox', where: 'created_at < ?', whereArgs: [before(queueLifetime)]);
    await db.delete('trips', where: 'ended_at < ?', whereArgs: [before(tripLifetime)]);
    final expiredPhotos = await db.query(
      'evidence_photos',
      columns: ['id', 'local_path'],
      where: 'created_at < ?',
      whereArgs: [before(queueLifetime)],
    );
    if (expiredPhotos.isNotEmpty) {
      final expiredIds = <String>[];
      for (final row in expiredPhotos) {
        expiredIds.add(row['id'] as String);
        final path = row['local_path'] as String?;
        if (path == null || path.isEmpty) continue;
        try {
          final file = File(path);
          if (await file.exists()) {
            await file.delete();
          }
        } on FileSystemException {
          // File may already be deleted or inaccessible; still drop the DB row.
        }
      }
      final placeholders = List.filled(expiredIds.length, '?').join(',');
      await db.delete('evidence_photos', where: 'id IN ($placeholders)', whereArgs: expiredIds);
    }
  }

  Future<void> close() async {
    final db = _db;
    _db = null;
    await (await db)?.close();
  }

  /// Chỉ dùng khi kiểm thử: xóa toàn bộ dữ liệu cục bộ.
  Future<void> clearAll() async {
    final db = await database;
    await db.delete('cached_routes');
    await db.delete('bump_events');
    await db.delete('outbox');
    await db.delete('trips');
    await db.delete('evidence_photos');
  }
}
