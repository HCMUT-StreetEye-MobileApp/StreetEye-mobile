// P4 – Đọc/ghi tuyến hiện tại và điểm nguy hiểm dọc tuyến trong SQLite (TASK-10).
//
// Lớp này chỉ lo phần đĩa. Tải từ API, thử lại và hết hạn nằm ở RouteSyncService;
// giao diện và P3 dùng RouteSyncService, không gọi thẳng lớp này.
//
// Hạn dùng lấy từ `expires_at` của server (xem CachedRoute), không tự đặt TTL ở app.
import 'dart:convert';

import 'local_db.dart';
import 'route_snapshot.dart';

class HazardCacheRepository {
  HazardCacheRepository({LocalDb? db}) : _db = db ?? LocalDb.instance;

  final LocalDb _db;

  /// Thay tuyến đang lưu. Chỉ giữ một tuyến để không tạo ra lịch sử chuyến đi.
  Future<void> saveRoute(CachedRoute route) async {
    final db = await _db.database;
    await db.transaction((txn) async {
      await txn.delete('cached_routes');
      await txn.insert('cached_routes', {
        'route_id': route.request.routeRevision,
        'request_json': jsonEncode(route.request.toJson()),
        'snapshot_json': jsonEncode(route.snapshot.json),
        'received_at': route.receivedAt.millisecondsSinceEpoch,
      });
    });
  }

  /// Trả về null nếu chưa lưu tuyến nào, hoặc dữ liệu đã lưu không còn đọc được.
  Future<CachedRoute?> loadRoute() async {
    final db = await _db.database;
    final rows = await db.query('cached_routes', limit: 1);
    if (rows.isEmpty) return null;
    final r = rows.first;
    try {
      return CachedRoute(
        request: RouteRequest.fromJson(
            jsonDecode(r['request_json'] as String) as Map<String, dynamic>),
        snapshot: RouteSnapshot.fromJson(jsonDecode(r['snapshot_json'] as String)),
        receivedAt: DateTime.fromMillisecondsSinceEpoch(r['received_at'] as int),
      );
    } on FormatException {
      await clear();
    } on TypeError {
      await clear();
    }
    return null;
  }

  Future<void> clear() async {
    final db = await _db.database;
    await db.delete('cached_routes');
  }
}
