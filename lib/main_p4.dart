// Màn hình debug riêng của P4. Chạy bằng:
//   flutter run -t lib/main_p4.dart
// Không đụng vào lib/main.dart của P3, nên không gây xung đột khi merge.
import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:geolocator/geolocator.dart';
import 'package:http/http.dart' as http;
import 'package:permission_handler/permission_handler.dart';

import 'services/auth/api_session.dart';
import 'services/contributions/contribution.dart';
import 'services/offline/hazard_cache_repository.dart';
import 'services/offline/outbox_sync_service.dart';
import 'services/offline/route_snapshot.dart';
import 'services/offline/route_sync_service.dart';
import 'services/offline/streeteye_api.dart';
import 'services/radar/location_service.dart';
import 'services/sensors/bump_detector_p4.dart';
import 'services/sensors/trip_sensor_service.dart';

void main() => runApp(const MaterialApp(home: P4DebugScreen()));

/// HTTP client thật, nhưng lỗi như mất mạng khi [offline] bật.
class _SwitchableClient extends http.BaseClient {
  final _inner = http.Client();
  bool offline = false;

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) =>
      offline ? throw http.ClientException('mất mạng (giả lập)') : _inner.send(request);

  @override
  void close() => _inner.close();
}

class P4DebugScreen extends StatefulWidget {
  const P4DebugScreen({super.key});
  @override
  State<P4DebugScreen> createState() => _P4DebugScreenState();
}

class _P4DebugScreenState extends State<P4DebugScreen> {
  final _location = LocationService();
  final _trip = TripSensorService();
  final _client = _SwitchableClient();
  late final _api = StreetEyeApi(client: _client);
  // Tuyến tải từ backend thật (API này không cần đăng nhập).
  late final _routes = RouteSyncService(api: _api, cache: HazardCacheRepository());

  // Có token thì gửi báo cáo lên backend thật:
  //   flutter run -t lib/main_p4.dart --dart-define=STREETEYE_ACCESS_TOKEN=<token Supabase>
  // Không có thì dùng "server giả" bên dưới để thử hàng đợi.
  static const _devToken = String.fromEnvironment('STREETEYE_ACCESS_TOKEN');
  final _realSession = FixedTokenSessionProvider.fromJwt(_devToken);
  late final OutboxSyncService _outbox;
  final Map<String, int> _serverReceived = {}; // client_event_id -> số lần nhận

  static const _demoRoute = RouteRequest(
    routeRevision: 'demo-dhqg-1',
    coordinates: [
      [106.798, 10.880],
      [106.800, 10.880],
      [106.800, 10.882],
    ],
    maneuvers: [
      {
        'maneuver_id': 'turn-1',
        'location': {'longitude': 106.800, 'latitude': 10.880},
        'approach_bearing': 90,
        'exit_bearing': 0,
      },
    ],
  );

  bool _running = false;
  List<OutboxItem> _items = [];
  List<BumpCandidate> _bumps = [];
  final List<String> _logs = [];
  Timer? _uiTimer;

  @override
  void initState() {
    super.initState();
    _outbox = OutboxSyncService(
      sender: _realSession == null ? _fakeSender : _api.postContribution,
      sessions: _realSession ??
          const FixedTokenSessionProvider(ApiSession(userId: 'debug', accessToken: 'debug')),
    )..onChanged = _refreshOutbox;
    unawaited(_outbox.start().then((_) => _refreshOutbox()));
    _routes.addListener(_onRoute);
    unawaited(_routes.restore());
    unawaited(_refreshBumps()); // cú xóc của chuyến trước chưa xem lại

    _location.onPosition = (pos) => _trip.onPosition(pos);
    _location.onModeChanged =
        (mode) => _log('GPS mỗi ${mode.interval.inSeconds} giây (${mode.name})');
    _location.onGpsWeakState = (weak) {
      if (weak) _log('GPS yếu');
    };
    _trip.onBump = (b) {
      _log('XÓC: ${b.peakG.toStringAsFixed(2)} g');
      _refreshBumps();
    };
    _trip.onStoppedChanged = (stopped) =>
        _log(stopped ? 'Xe dừng → tắt gia tốc kế' : 'Xe chạy lại → bật gia tốc kế');
    _trip.onError = (e) => _log('LỖI cảm biến/lưu trữ: $e');

    // Cập nhật số đo trên màn hình 5 lần/giây.
    _uiTimer = Timer.periodic(const Duration(milliseconds: 200), (_) {
      if (_running) setState(() {});
    });
  }

  /// Trả lời giống backend: 201 lần đầu, 200 khi nhận lại đúng sự kiện đó.
  Future<ContributionResponse> _fakeSender(String path, String payload, String token) async {
    await Future<void>.delayed(const Duration(milliseconds: 300));
    if (_client.offline) throw http.ClientException('mất mạng (giả lập)');
    final id = (jsonDecode(payload) as Map)['client_event_id'] as String;
    final n = (_serverReceived[id] ?? 0) + 1;
    _serverReceived[id] = n;
    _log('Server giả nhận $path (${id.substring(0, 8)}) lần $n');
    return ContributionResponse(statusCode: n == 1 ? 201 : 200, body: '{}', replayed: n > 1);
  }

  RouteDataStatus _routeStatus = RouteDataStatus.none;
  void _onRoute() {
    if (!mounted) return;
    if (_routes.status != _routeStatus) _log('Dữ liệu tuyến: ${_routes.status.name}');
    setState(() => _routeStatus = _routes.status);
  }

  String get _routeText {
    final minutes = _routes.remaining?.inMinutes ?? 0;
    final points = '${_routes.hazards.length} điểm nguy hiểm, ${_routes.turnCues.length} mốc rẽ';
    return [
      switch (_routes.status) {
        RouteDataStatus.none => 'Chưa có dữ liệu tuyến',
        RouteDataStatus.fresh => 'Dữ liệu mới: $points, còn $minutes phút',
        RouteDataStatus.offline => 'Ngoại tuyến, dùng bản đã lưu: $points, còn $minutes phút',
        RouteDataStatus.expired => 'Dữ liệu ĐÃ HẾT HẠN, tạm ngừng cảnh báo',
      },
      if (_routes.isRefreshing) 'Đang tải...',
      if (_routes.lastError != null) 'Lỗi: ${_routes.lastError}',
    ].join('\n');
  }

  int _count(OutboxStatus s) => _items.where((i) => i.status == s).length;

  void _log(String msg) {
    if (!mounted) return;
    setState(() => _logs.insert(0, '${DateTime.now().toIso8601String().substring(11, 19)}  $msg'));
  }

  Future<void> _refreshOutbox() async {
    final items = await _outbox.items();
    if (mounted) setState(() => _items = items);
  }

  Future<void> _refreshBumps() async {
    final rows = await _trip.pendingBumps();
    if (mounted) setState(() => _bumps = rows);
  }

  Future<void> _toggleTrip() async {
    if (_running) {
      await _trip.endTrip();
      await _location.stop();
      await _refreshBumps(); // gồm cú xóc vừa được lưu lúc kết thúc
      if (!mounted) return;
      setState(() => _running = false);
      _log('Kết thúc chuyến');
    } else {
      await Permission.locationWhenInUse.request();
      await Permission.notification.request();

      // Kiểm tra trước để biết vì sao không có tọa độ (nếu có).
      if (!await Geolocator.isLocationServiceEnabled()) {
        _log('LỖI: Định vị của máy đang TẮT (bật Location trong Cài đặt/Quick settings)');
      }
      final perm = await Geolocator.checkPermission();
      _log('Quyền vị trí: ${perm.name}');
      if (perm == LocationPermission.denied || perm == LocationPermission.deniedForever) {
        _log('LỖI: Chưa có quyền vị trí, không thể nhận GPS');
        return;
      }

      await _location.start();
      final id = _trip.startTrip();
      if (!mounted) return;
      setState(() => _running = true);
      _log('Bắt đầu chuyến ${id.substring(0, 8)}');
    }
  }

  Future<void> _sendTestReport() async {
    final item = Contribution.quickFlag(
      dataMode: _outbox.dataMode,
      latitude: 10.880,
      longitude: 106.799,
      accuracyM: 8,
      headingDeg: 90,
      observedAt: DateTime.now(),
      hazardType: HazardType.pothole,
    );
    await _outbox.enqueue(item);
    _log('Đưa vào hàng đợi: ${item.id.substring(0, 8)}');
  }

  Future<void> _review(String eventId, bool confirm) async {
    if (confirm) {
      await _outbox.confirmBump(eventId);
    } else {
      await _outbox.dismissBump(eventId);
    }
    await _refreshBumps();
  }

  @override
  void dispose() {
    _uiTimer?.cancel();
    unawaited(_trip.endTrip());
    unawaited(_location.stop());
    unawaited(_outbox.dispose());
    _routes.removeListener(_onRoute);
    _routes.dispose(); // đóng luôn _api
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final duplicates = _serverReceived.values.where((n) => n > 1).length;
    return Scaffold(
      appBar: AppBar(title: const Text('StreetEye P4 Debug')),
      body: ListView(
        padding: const EdgeInsets.all(12),
        children: [
          // ---- Cảm biến ----
          Text('Cảm biến & GPS', style: Theme.of(context).textTheme.titleMedium),
          Text(
            'Số tọa độ đã nhận: ${_trip.fixCount}   '
            'GPS báo: ${_trip.rawSpeedKmh.toStringAsFixed(1)} km/h\n'
            'Vị trí: ${_trip.lastPosition == null ? "-" : "${_trip.lastPosition!.latitude.toStringAsFixed(5)}, ${_trip.lastPosition!.longitude.toStringAsFixed(5)}"}\n'
            'Tốc độ dùng: ${_trip.speedKmh.toStringAsFixed(1)} km/h   '
            '${_trip.isStopped ? "(ĐANG DỪNG)" : ""}\n'
            'Gia tốc thẳng đứng: ${_trip.lastVerticalG.toStringAsFixed(2)} g   '
            'Lớn nhất: ${_trip.maxVerticalG.toStringAsFixed(2)} g\n'
            '${_trip.isMounted ? "Máy đã cố định" : "Máy chưa cố định"}   '
            'Bỏ qua: chậm ${_trip.ignored[BumpIgnoreReason.slow]}, '
            'mất GPS ${_trip.ignored[BumpIgnoreReason.noGps]}, '
            'máy xoay ${_trip.ignored[BumpIgnoreReason.notMounted]}',
            style: const TextStyle(fontFamily: 'monospace'),
          ),
          ElevatedButton(
            onPressed: _toggleTrip,
            child: Text(_running ? 'Kết thúc chuyến' : 'Bắt đầu chuyến'),
          ),
          const Divider(),

          // ---- Post-Ride Review tạm ----
          Text('Cú xóc chờ xác nhận (${_bumps.length})',
              style: Theme.of(context).textTheme.titleMedium),
          for (final b in _bumps)
            ListTile(
              dense: true,
              title: Text('${b.peakG.toStringAsFixed(2)} g  @ '
                  '${b.speedKmh?.toStringAsFixed(0) ?? "?"} km/h'),
              subtitle: Text('${b.latitude}, ${b.longitude}'),
              trailing: Row(mainAxisSize: MainAxisSize.min, children: [
                IconButton(
                    icon: const Icon(Icons.check),
                    onPressed: () => _review(b.id, true)),
                IconButton(
                    icon: const Icon(Icons.close),
                    onPressed: () => _review(b.id, false)),
              ]),
            ),
          const Divider(),

          // ---- Offline cache ----
          Text('Bộ nhớ đệm tuyến', style: Theme.of(context).textTheme.titleMedium),
          Text(_routeText),
          Wrap(spacing: 8, children: [
            ElevatedButton(
                onPressed: () => _routes.startRoute(_demoRoute),
                child: const Text('Tải tuyến demo')),
            ElevatedButton(onPressed: _routes.refresh, child: const Text('Tải lại')),
            ElevatedButton(onPressed: _routes.endRoute, child: const Text('Kết thúc tuyến')),
          ]),
          const Divider(),

          // ---- Outbox ----
          Text('Hàng đợi gửi: ${_count(OutboxStatus.queued)} chờ, '
              '${_count(OutboxStatus.sent)} đã gửi, ${_count(OutboxStatus.rejected)} bị từ chối',
              style: Theme.of(context).textTheme.titleMedium),
          Text([
            _realSession == null
                ? 'Server giả nhận ${_serverReceived.length}, gửi lại $duplicates'
                : 'Đang gửi lên backend thật',
            if (_outbox.waitingForLogin) 'Chờ đăng nhập để gửi',
            if (_outbox.lastError != null) 'Lỗi: ${_outbox.lastError}',
            for (final i in _items.where((i) => i.status == OutboxStatus.rejected))
              '${i.id.substring(0, 8)} bị từ chối: ${i.result}',
          ].join('\n')),
          SwitchListTile(
            dense: true,
            title: const Text('Giả lập mất mạng'),
            value: _client.offline,
            onChanged: (v) => setState(() => _client.offline = v),
          ),
          Wrap(spacing: 8, children: [
            ElevatedButton(onPressed: _sendTestReport, child: const Text('Gửi báo cáo thử')),
            ElevatedButton(
              onPressed: _outbox.flush,
              child: const Text('Gửi lại ngay'),
            ),
          ]),
          const Divider(),

          // ---- Log ----
          for (final l in _logs.take(50)) Text(l, style: const TextStyle(fontSize: 12)),
        ],
      ),
    );
  }
}
