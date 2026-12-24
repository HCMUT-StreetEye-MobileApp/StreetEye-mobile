// P4 – Ghép gia tốc kế + GPS trong một chuyến đi (TASK-09).
//
//  - Nhận vị trí từ LocationService của P3 (gọi onPosition mỗi khi có tọa độ mới).
//  - Đọc gia tốc kế, đưa qua BumpDetector, lưu cú xóc vào bảng bump_events.
//  - Khi xe dừng (đèn đỏ) thì tắt gia tốc kế để tiết kiệm pin. Việc giảm tần suất GPS
//    do LocationService tự làm; cả hai dùng chung luật GpsThrottlePolicy.
import 'dart:async';
import 'dart:math' as math;

import 'package:geolocator/geolocator.dart';
import 'package:sensors_plus/sensors_plus.dart';

import '../contributions/contribution.dart';
import '../offline/local_db.dart';
import '../offline/outbox_sync_service.dart' show bumpFromRow;
import '../radar/gps_throttle_policy.dart';
import 'bump_detector_p4.dart';

/// gameInterval ~ 50 Hz: đủ bắt xung ổ gà, ít tốn pin hơn fastest.
Stream<(double, double, double)> _accelerometer() =>
    accelerometerEventStream(samplingPeriod: SensorInterval.gameInterval)
        .map((e) => (e.x, e.y, e.z));

class TripSensorService {
  TripSensorService({
    BumpDetector? detector,
    LocalDb? db,
    Stream<(double, double, double)> Function()? openSensor,
    DateTime Function()? now,
  })  : _detector = detector ?? BumpDetector(),
        _db = db ?? LocalDb.instance,
        _openSensor = openSensor ?? _accelerometer,
        _now = now ?? DateTime.now;

  final BumpDetector _detector;
  final LocalDb _db;
  final Stream<(double, double, double)> Function() _openSensor;
  final DateTime Function() _now;
  final _stopPolicy = GpsThrottlePolicy();

  String? _tripId;
  Position? _lastPos;
  Position? _speedAnchor;
  GpsFix? _fix;
  double _speedKmh = 0;
  StreamSubscription<(double, double, double)>? _accSub;

  /// Gọi sau khi cú xóc đã được lưu.
  void Function(BumpEvent bump)? onBump;
  void Function(bool stopped)? onStoppedChanged;

  /// Lỗi cảm biến (máy không có gia tốc kế) hoặc lỗi ghi SQLite.
  void Function(Object error)? onError;

  bool get isStopped => _stopPolicy.isStopped;
  bool get isRecording => _accSub != null;
  bool get isMounted => _detector.isMounted;

  /// Tốc độ GPS báo về (chưa xử lý) và số tọa độ đã nhận – để debug.
  double rawSpeedKmh = 0;
  int fixCount = 0;
  Position? get lastPosition => _lastPos;
  double get speedKmh => _speedKmh;
  double get lastVerticalG => _detector.lastVerticalG;
  double get maxVerticalG => _detector.maxVerticalG;
  Map<BumpIgnoreReason, int> get ignored => _detector.ignored;
  String? get tripId => _tripId;

  /// Gọi khi người dùng bấm "Bắt đầu dẫn đường". Trả về tripId để P2 dùng ở Post-Ride Review.
  String startTrip() {
    final running = _tripId;
    if (running != null) return running;
    final id = _tripId = newEventId();
    // Không để tọa độ của chuyến trước lọt vào chuyến này.
    _lastPos = _speedAnchor = null;
    _fix = null;
    _speedKmh = rawSpeedKmh = 0;
    fixCount = 0;
    _stopPolicy.reset();
    _detector.reset();
    _startAccelerometer();
    return id;
  }

  /// Gọi khi kết thúc chuyến. Lưu luôn cú xóc còn đang dở.
  Future<void> endTrip() async {
    final tripId = _tripId;
    if (tripId == null) return;
    _tripId = null;
    final sub = _accSub;
    _accSub = null;
    _stopPolicy.reset();
    await sub?.cancel();
    final last = _detector.flush();
    if (last != null) await _saveBump(last, tripId);
  }

  /// P3/màn hình dẫn đường gọi hàm này trong LocationService.onPosition.
  void onPosition(Position pos) {
    if (_tripId == null) return;
    rawSpeedKmh = pos.speed.isFinite && pos.speed > 0 ? pos.speed * 3.6 : 0; // m/s -> km/h
    _speedKmh = _resolveSpeed(pos);
    _lastPos = pos;
    fixCount++;

    // Android để heading = 0 và headingAccuracy = 0 khi không đo được hướng.
    final hasHeading = pos.heading != 0 || pos.headingAccuracy != 0;
    _fix = GpsFix(
      lat: pos.latitude,
      lng: pos.longitude,
      accuracyM: pos.accuracy,
      speedKmh: _speedKmh,
      heading: hasHeading ? cleanHeading(pos.heading) : null,
      at: _now(),
    );

    final changed = _stopPolicy.update(
      lat: pos.latitude,
      lng: pos.longitude,
      speedMps: _speedKmh / 3.6,
      accuracyM: pos.accuracy,
      at: pos.timestamp,
    );
    if (!changed) return;
    if (isStopped) {
      // Hủy hẳn subscription để cảm biến ngừng chạy (pause không tắt cảm biến).
      unawaited(_accSub?.cancel());
      _accSub = null;
    } else {
      _startAccelerometer();
    }
    onStoppedChanged?.call(isStopped);
  }

  /// Một số máy (và vị trí giả lập) không báo tốc độ: speed = 0 và speedAccuracy = 0.
  /// Khi đó tự tính theo quãng đường trong ít nhất 3 giây. Không tính giữa hai tọa độ
  /// liên tiếp: GPS trôi vài mét mỗi giây lúc đứng yên sẽ thành 10-20 km/h ảo.
  double _resolveSpeed(Position pos) {
    if (rawSpeedKmh > 0.5 || pos.speedAccuracy > 0) {
      _speedAnchor = pos;
      return rawSpeedKmh;
    }
    final anchor = _speedAnchor;
    if (anchor == null) {
      _speedAnchor = pos;
      return 0;
    }
    final dt = pos.timestamp.difference(anchor.timestamp).inMilliseconds / 1000.0;
    if (dt >= 0 && dt < 3) return _speedKmh;
    _speedAnchor = pos;
    if (dt < 0) return 0;
    final d = Geolocator.distanceBetween(
        anchor.latitude, anchor.longitude, pos.latitude, pos.longitude);
    if (d <= math.max(10, pos.accuracy)) return 0; // trong sai số GPS
    final derived = d / dt * 3.6;
    return derived <= 150 ? derived : 0; // bước nhảy GPS vô lý
  }

  void _startAccelerometer() {
    unawaited(_accSub?.cancel());
    _accSub = _openSensor().listen((e) {
      final tripId = _tripId;
      if (tripId == null) return;
      final bump = _detector.add(AccelSample(e.$1, e.$2, e.$3, _now()), _fix);
      if (bump != null) unawaited(_saveBump(bump, tripId));
    }, onError: (Object e) => onError?.call(e));
  }

  Future<void> _saveBump(BumpEvent bump, String tripId) async {
    try {
      final db = await _db.database;
      await db.insert('bump_events', {
        'event_id': newEventId(),
        'trip_id': tripId,
        'lat': bump.fix.lat,
        'lng': bump.fix.lng,
        'accuracy_m': bump.fix.accuracyM,
        'heading': bump.fix.heading,
        'speed_kmh': bump.fix.speedKmh,
        'peak_g': bump.peakG,
        'detected_at': bump.time.millisecondsSinceEpoch,
        'source': BumpSource.sensor.dbValue,
      });
    } on Exception catch (e) {
      onError?.call(e);
      return;
    }
    onBump?.call(bump);
  }

  /// P2 dùng cho màn Post-Ride Review. Bỏ trống [tripId] để lấy cả cú xóc của chuyến
  /// bị ngắt giữa chừng (app bị tắt nên không còn tripId).
  /// Xác nhận / bỏ qua: OutboxSyncService.confirmBump / dismissBump.
  Future<List<BumpCandidate>> pendingBumps([String? tripId]) async {
    final db = await _db.database;
    final rows = await db.query('bump_events',
        where: tripId == null ? null : 'trip_id = ?',
        whereArgs: tripId == null ? null : [tripId],
        orderBy: 'detected_at, event_id');
    return rows.map(bumpFromRow).toList();
  }
}
