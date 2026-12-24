// P4 – Nguồn dữ liệu duy nhất về điểm nguy hiểm và mốc rẽ của tuyến hiện tại (TASK-10).
//
// Tải snapshot từ backend, lưu qua HazardCacheRepository, tự tải lại trước khi hết hạn
// và tự thử lại khi mất mạng. Dữ liệu hết hạn không bao giờ được trả ra.
// Viết theo OfflineRouteRepository của nhánh feat/task-10-offline-cache-gps.
//
// Cách dùng: startRoute() khi bắt đầu dẫn đường, đọc hazards/turnCues ở mỗi tọa độ GPS,
// endRoute() khi kết thúc, restore() khi mở app.
import 'dart:async';
import 'package:flutter/foundation.dart';
import '../radar/radar_models.dart';
import 'hazard_cache_repository.dart';
import 'route_snapshot.dart';
import 'streeteye_api.dart';

enum RouteDataStatus {
  /// Chưa có dữ liệu cho tuyến này.
  none,

  /// Dữ liệu mới.
  fresh,

  /// Lần tải gần nhất lỗi, nhưng dữ liệu đã lưu còn hạn.
  offline,

  /// Dữ liệu đã lưu hết hạn, không được dùng để cảnh báo.
  expired,
}

class RouteSyncService extends ChangeNotifier {
  RouteSyncService({
    required this._api,
    required this._cache,
    DateTime Function()? now,
  }) : _now = now ?? DateTime.now;

  static const refreshBeforeExpiry = Duration(minutes: 10);
  static const minRefreshInterval = Duration(minutes: 1);
  static const retryDelays = [
    Duration(seconds: 15),
    Duration(seconds: 30),
    Duration(minutes: 1),
    Duration(minutes: 2),
  ];

  final StreetEyeApi _api;
  final HazardCacheRepository _cache;
  final DateTime Function() _now;

  RouteRequest? _route;
  CachedRoute? _cached;
  RouteRequest? _refreshing;
  Object? _lastError;
  int _failures = 0;
  Timer? _refreshTimer;
  Timer? _expiryTimer;
  bool _disposed = false;

  RouteRequest? get route => _route;
  bool get isRefreshing => _route != null && identical(_refreshing, _route);

  /// Lý do lần tải gần nhất lỗi; null nếu thành công.
  Object? get lastError => _lastError;

  List<HazardPoint> get hazards => _cached?.liveHazards(_now()) ?? const [];
  List<TurnCuePoint> get turnCues => _cached?.liveTurnCues(_now()) ?? const [];

  /// Thời gian còn lại trước khi dữ liệu hết hạn.
  Duration? get remaining => _cached?.remaining(_now());

  RouteDataStatus get status {
    final cached = _cached;
    if (cached == null) return RouteDataStatus.none;
    if (cached.isExpired(_now())) return RouteDataStatus.expired;
    return _failures > 0 ? RouteDataStatus.offline : RouteDataStatus.fresh;
  }

  /// Lấy lại tuyến đang đi khi app bị tắt. Trả về false nếu không có.
  Future<bool> restore() async {
    final cached = await _loadFromDisk();
    if (cached == null || _route != null || _disposed) return false;
    _route = cached.request;
    _cached = cached;
    _changed();
    await refresh();
    return true;
  }

  /// Dùng ngay bản đã lưu (nếu có), rồi hỏi server dữ liệu mới.
  Future<void> startRoute(RouteRequest request) async {
    _route = request;
    _failures = 0;
    _lastError = null;
    if (_cached?.request.isSameRoute(request) != true) _cached = null;
    _changed();

    if (_cached == null) {
      final cached = await _loadFromDisk();
      if (!_isCurrent(request)) return;
      if (cached != null && cached.request.isSameRoute(request)) {
        _cached = cached;
        _changed();
      }
    }
    await refresh();
  }

  /// Quên tuyến, cả trên đĩa, để không giữ lịch sử chuyến đi.
  Future<void> endRoute() async {
    _route = null;
    _cached = null;
    _failures = 0;
    _lastError = null;
    _changed();
    await _cache.clear();
  }

  Future<void> refresh() async {
    final route = _route;
    if (route == null || _disposed || identical(_refreshing, route)) return;
    _refreshing = route;
    _refreshTimer?.cancel();
    notifyListeners();

    try {
      final snapshot = await _api.createRouteSnapshot(route);
      // Người dùng có thể đã đổi/kết thúc tuyến trong lúc chờ server.
      if (!_isCurrent(route)) return;
      if (!snapshot.isFor(route)) {
        throw const FormatException('Snapshot belongs to another route');
      }
      final cached = CachedRoute(request: route, snapshot: snapshot, receivedAt: _now());
      _cached = cached;
      _failures = 0;
      _lastError = null;
      await _saveToDisk(cached);
    } on Exception catch (e) {
      if (!_isCurrent(route)) return;
      _failures++;
      _lastError = e;
    } finally {
      if (identical(_refreshing, route)) _refreshing = null;
      if (_isCurrent(route)) _changed();
    }
  }

  bool _isCurrent(RouteRequest route) => !_disposed && identical(_route, route);

  Future<CachedRoute?> _loadFromDisk() async {
    try {
      return await _cache.loadRoute();
    } on Exception catch (e) {
      debugPrint('Route cache could not be read: $e');
      return null;
    }
  }

  /// Đĩa đầy hoặc lỗi không được làm mất dữ liệu đang có trong bộ nhớ.
  Future<void> _saveToDisk(CachedRoute route) async {
    try {
      await _cache.saveRoute(route);
      if (_route == null) await _cache.clear();
    } on Exception catch (e) {
      debugPrint('Route cache could not be saved: $e');
    }
  }

  void _changed() {
    if (_disposed) return;
    _schedule();
    notifyListeners();
  }

  void _schedule() {
    _refreshTimer?.cancel();
    _expiryTimer?.cancel();
    final remaining = this.remaining;

    if (remaining != null && remaining > Duration.zero) {
      _expiryTimer = Timer(remaining, _changed);
    }
    if (_route == null || isRefreshing) return;

    final error = _lastError;
    if (error != null) {
      if (error is ApiException && !error.canRetry) return;
      final step = _failures.clamp(1, retryDelays.length) - 1;
      _refreshTimer = Timer(retryDelays[step], refresh);
    } else if (remaining != null) {
      final delay = remaining - refreshBeforeExpiry;
      _refreshTimer = Timer(delay > minRefreshInterval ? delay : minRefreshInterval, refresh);
    }
  }

  @override
  void dispose() {
    _disposed = true;
    _refreshTimer?.cancel();
    _expiryTimer?.cancel();
    _api.close();
    super.dispose();
  }
}
