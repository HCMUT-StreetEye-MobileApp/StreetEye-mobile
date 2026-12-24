// P4 – Thuật toán phát hiện cú xóc (TASK-09). Không phụ thuộc Flutter, nên test được dễ.
//
// Vì sao không đọc thẳng trục Z?
//   Trục Z của điện thoại chỉ hướng thẳng đứng khi máy nằm ngửa. Trên giá đỡ xe máy, máy
//   thường dựng đứng hoặc nghiêng, nên phương thẳng đứng lại là tổ hợp của x, y, z:
//     1. Ước lượng vector trọng lực g bằng bộ lọc thông thấp (g thay đổi chậm).
//     2. Chiếu gia tốc lên phương của g => gia tốc thẳng đứng, đã gồm 1g trọng lực.
//   Như vậy thuật toán đúng với mọi tư thế đặt máy, và phanh gấp không bị tính là xóc.
//
// Điều kiện ghi nhận (US05/F5): xung thẳng đứng > 2.5g, xe chạy > 15 km/h, máy gắn chắc
// trên giá, và GPS còn mới để biết tốc độ và vị trí.
//   Ngưỡng 2.5g chỉ là giá trị khởi đầu, phải hiệu chỉnh bằng dữ liệu chạy thử thực tế.
import 'dart:math' as math;

class AccelSample {
  final double x, y, z; // m/s^2, đã gồm trọng lực (accelerometerEvents của sensors_plus)
  final DateTime time;
  AccelSample(this.x, this.y, this.z, this.time);
}

/// Tọa độ GPS, đóng dấu thời gian bằng đồng hồ điện thoại lúc nhận được.
class GpsFix {
  final double lat, lng;
  final double accuracyM;
  final double speedKmh;
  final double? heading; // null nếu máy không đo được hướng
  final DateTime at;
  const GpsFix({
    required this.lat,
    required this.lng,
    required this.accuracyM,
    required this.speedKmh,
    required this.heading,
    required this.at,
  });
}

class BumpEvent {
  final double peakG; // đỉnh gia tốc thẳng đứng, đã gồm 1g trọng lực
  final DateTime time; // thời điểm xung đầu tiên
  final GpsFix fix; // tọa độ gần nhất trước xung đầu tiên
  const BumpEvent(this.peakG, this.time, this.fix);
}

/// Vì sao một xung vượt ngưỡng không được ghi nhận (hiển thị khi hiệu chỉnh).
enum BumpIgnoreReason {
  noGps, // không có tọa độ mới, không biết tốc độ và vị trí
  slow, // chưa vượt 15 km/h: có thể đang dắt xe hoặc cầm máy
  notMounted, // máy đang xoay, ví dụ cầm trên tay
}

class BumpDetectorConfig {
  final double thresholdG; // ngưỡng gia tốc thẳng đứng, gồm trọng lực
  final double minSpeedKmh; // chỉ phát hiện khi xe chạy nhanh hơn mức này
  final Duration maxFixAge; // tọa độ cũ hơn mức này thì không tin
  final Duration refractory; // gộp các xung gần nhau (bánh trước, bánh sau)
  final Duration cooldown; // nghỉ sau mỗi sự kiện để đường xấu không sinh hàng chục cú xóc
  final double gravityTimeConstant; // giây, hằng số thời gian của bộ lọc trọng lực
  final Duration mountedWindow; // máy phải giữ nguyên tư thế trong khoảng này
  final double maxTiltDeg; // góc xoay tối đa trong mountedWindow
  final Duration maxSampleGap; // cảm biến ngắt lâu hơn mức này thì học lại trọng lực

  const BumpDetectorConfig({
    this.thresholdG = 2.5,
    this.minSpeedKmh = 15,
    this.maxFixAge = const Duration(seconds: 3),
    this.refractory = const Duration(milliseconds: 1500),
    this.cooldown = const Duration(seconds: 2),
    this.gravityTimeConstant = 1,
    this.mountedWindow = const Duration(seconds: 3),
    this.maxTiltDeg = 25,
    this.maxSampleGap = const Duration(seconds: 1),
  });
}

class BumpDetector {
  BumpDetector({this.config = const BumpDetectorConfig()});

  static const double g0 = 9.80665;
  static const _historyStep = Duration(milliseconds: 250);
  final BumpDetectorConfig config;

  double _gx = 0, _gy = 0, _gz = 0;
  DateTime? _firstAt, _lastAt;
  // Hướng trọng lực (vector đơn vị) trong mountedWindow vừa qua.
  final _history = <(DateTime, double, double, double)>[];

  // Sự kiện đang mở: lấy đỉnh lớn nhất trong cửa sổ refractory rồi mới phát ra.
  // _openFix null nghĩa là xung bị bỏ qua, vẫn mở để không đếm trùng.
  DateTime? _openAt;
  GpsFix? _openFix;
  double _openPeak = 0;
  DateTime? _cooldownUntil;

  double _lastVerticalG = 0;
  double _maxVerticalG = 0;
  final _ignored = {for (final r in BumpIgnoreReason.values) r: 0};

  /// Gia tốc thẳng đứng (g) của mẫu gần nhất; đứng yên là khoảng 1.
  double get lastVerticalG => _lastVerticalG;

  /// Đỉnh lớn nhất từ đầu chuyến, dùng để hiệu chỉnh ngưỡng.
  double get maxVerticalG => _maxVerticalG;
  Map<BumpIgnoreReason, int> get ignored => Map.unmodifiable(_ignored);

  /// Đưa vào một mẫu gia tốc và tọa độ gần nhất (null nếu chưa có).
  /// Trả về BumpEvent khi một sự kiện kết thúc, ngược lại trả về null.
  BumpEvent? add(AccelSample s, GpsFix? fix) {
    final last = _lastAt;
    if (last == null || s.time.isBefore(last) || s.time.difference(last) > config.maxSampleGap) {
      final closed = _close(s.time);
      _restartGravity(s);
      return closed;
    }
    final dt = s.time.difference(last).inMicroseconds / 1e6;
    _lastAt = s.time;

    BumpEvent? emitted;
    if (_openAt != null && s.time.difference(_openAt!) > config.refractory) {
      emitted = _close(s.time);
    }

    // Đo trước khi cập nhật trọng lực, để chính cú xóc không làm lệch phép đo.
    final gNorm = _norm(_gx, _gy, _gz);
    final verticalG =
        gNorm < 1e-6 ? 0.0 : ((s.x * _gx + s.y * _gy + s.z * _gz) / gNorm).abs() / g0;
    _lastVerticalG = verticalG;
    _maxVerticalG = math.max(_maxVerticalG, verticalG);
    if (verticalG > config.thresholdG) _spike(verticalG, s.time, fix);

    // Hệ số lọc tính theo dt vì mỗi máy lấy mẫu ở tần số khác nhau.
    final k = dt / (config.gravityTimeConstant + dt);
    _gx += k * (s.x - _gx);
    _gy += k * (s.y - _gy);
    _gz += k * (s.z - _gz);
    _remember(s.time);
    return emitted;
  }

  /// Máy có giữ nguyên tư thế trong vài giây qua không.
  bool get isMounted {
    final first = _firstAt, last = _lastAt;
    if (first == null || last == null || last.difference(first) < config.mountedWindow) {
      return false;
    }
    final g = _norm(_gx, _gy, _gz);
    if (g < 0.7 * g0 || g > 1.3 * g0) return false;
    final minCos = math.cos(config.maxTiltDeg * math.pi / 180);
    return _history.every((h) => (h.$2 * _gx + h.$3 * _gy + h.$4 * _gz) / g >= minCos);
  }

  /// Gọi khi kết thúc chuyến để lấy sự kiện còn đang mở (nếu có).
  BumpEvent? flush() => _close(_lastAt);

  void reset() {
    _firstAt = _lastAt = null;
    _history.clear();
    _openAt = null;
    _openFix = null;
    _cooldownUntil = null;
    _lastVerticalG = 0;
    _maxVerticalG = 0;
    _ignored.updateAll((_, _) => 0);
  }

  void _spike(double verticalG, DateTime at, GpsFix? fix) {
    if (_openAt != null) {
      // Giữ thời điểm bắt đầu để cửa sổ không bị kéo dài mãi.
      _openPeak = math.max(_openPeak, verticalG);
      return;
    }
    final until = _cooldownUntil;
    if (until != null && at.isBefore(until)) return;

    final reason = _gate(at, fix);
    if (reason != null) _ignored[reason] = _ignored[reason]! + 1;
    _openAt = at;
    _openFix = reason == null ? fix : null;
    _openPeak = verticalG;
  }

  BumpIgnoreReason? _gate(DateTime at, GpsFix? fix) {
    if (fix == null || at.difference(fix.at) > config.maxFixAge) return BumpIgnoreReason.noGps;
    if (fix.speedKmh <= config.minSpeedKmh) return BumpIgnoreReason.slow;
    if (!isMounted) return BumpIgnoreReason.notMounted;
    return null;
  }

  BumpEvent? _close(DateTime? at) {
    final openAt = _openAt, fix = _openFix;
    _openAt = null;
    _openFix = null;
    if (openAt == null || fix == null) return null;
    _cooldownUntil = at?.add(config.cooldown);
    return BumpEvent(_openPeak, openAt, fix);
  }

  void _restartGravity(AccelSample s) {
    _gx = s.x;
    _gy = s.y;
    _gz = s.z;
    _firstAt = _lastAt = s.time;
    _history.clear();
    _remember(s.time);
  }

  void _remember(DateTime at) {
    if (_history.isNotEmpty && at.difference(_history.last.$1) < _historyStep) return;
    final g = _norm(_gx, _gy, _gz);
    if (g < 1e-6) return;
    _history.add((at, _gx / g, _gy / g, _gz / g));
    final oldest = at.subtract(config.mountedWindow);
    _history.removeWhere((h) => h.$1.isBefore(oldest));
  }

  static double _norm(double x, double y, double z) => math.sqrt(x * x + y * y + z * z);
}
