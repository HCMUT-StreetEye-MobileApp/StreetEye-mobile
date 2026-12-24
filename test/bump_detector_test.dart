import 'dart:math' as math;
import 'package:flutter_test/flutter_test.dart';
import 'package:streeteye_test/services/sensors/bump_detector_p4.dart';

void main() {
  const g = 9.80665;
  late BumpDetector detector;
  late DateTime t;
  GpsFix? fix;

  GpsFix fixAt(double speed) => GpsFix(
      lat: 10.88, lng: 106.799, accuracyM: 5, speedKmh: speed, heading: 90, at: t);

  // Đưa n mẫu "đứng yên" với trọng lực nằm trên trục cho trước, mỗi mẫu cách 20 ms (50 Hz).
  List<BumpEvent> feed(int n, double x, double y, double z, double speed,
      {bool gps = true}) {
    final out = <BumpEvent>[];
    for (var i = 0; i < n; i++) {
      t = t.add(const Duration(milliseconds: 20));
      if (gps) fix = fixAt(speed);
      final c = detector.add(AccelSample(x, y, z, t), fix);
      if (c != null) out.add(c);
    }
    return out;
  }

  setUp(() {
    detector = BumpDetector();
    t = DateTime(2026, 1, 1);
    fix = null;
  });

  test('phát hiện xung khi máy nằm ngửa và xe chạy 30 km/h', () {
    feed(200, 0, 0, g, 30);
    feed(1, 0, 0, g + 2.5 * g, 30); // xung 2.5g theo phương thẳng đứng
    final events = feed(100, 0, 0, g, 30); // chờ hết cửa sổ refractory
    expect(events.length, 1);
    expect(events.first.peakG, greaterThan(1.5));
  });

  test('vẫn phát hiện khi máy dựng đứng trên giá đỡ (trọng lực trên trục Y)', () {
    feed(200, 0, g, 0, 30);
    feed(1, 0, g + 2.5 * g, 0, 30);
    expect(feed(100, 0, g, 0, 30).length, 1);
  });

  test('bỏ qua khi tốc độ dưới 15 km/h', () {
    feed(200, 0, 0, g, 10);
    feed(1, 0, 0, g + 2.5 * g, 10);
    expect(feed(100, 0, 0, g, 10), isEmpty);
  });

  test('hai xung trong 0.5 giây chỉ tính một sự kiện', () {
    feed(200, 0, 0, g, 30);
    feed(1, 0, 0, g + 2.0 * g, 30);
    feed(25, 0, 0, g, 30); // 0.5 s
    feed(1, 0, 0, g + 3.0 * g, 30);
    final events = feed(100, 0, 0, g, 30);
    expect(events.length, 1);
    expect(events.first.peakG, greaterThan(2.0)); // giữ đỉnh lớn hơn
  });

  test('rung nhẹ trên đường bằng không bị tính là xóc', () {
    feed(200, 0, 0, g, 30);
    for (var i = 0; i < 200; i++) {
      feed(1, 0.3, -0.2, g + (i.isEven ? 0.4 * g : -0.4 * g), 30);
    }
    expect(detector.flush(), isNull);
  });

  test('đỉnh gồm cả trọng lực, không bị bộ lọc làm giảm; ngưỡng là 2.5g', () {
    feed(200, 0, g, 0, 30);
    feed(1, 0, 2.4 * g, 0, 30);
    expect(feed(200, 0, g, 0, 30), isEmpty);
    feed(1, 0, 3 * g, 0, 30);
    expect(feed(100, 0, g, 0, 30).single.peakG, closeTo(3, 0.01));
  });

  test('phanh gấp và va ngang không phải xóc', () {
    feed(200, 0, g, 0, 30);
    feed(1, 3 * g, g, 0, 30);
    feed(100, 0, g, g, 30);
    expect(feed(100, 0, g, 0, 30), isEmpty);
    expect(detector.ignored.values, everyElement(0));
  });

  test('bỏ qua khi tọa độ GPS đã cũ quá 3 giây', () {
    feed(200, 0, g, 0, 30);
    feed(200, 0, g, 0, 30, gps: false);
    feed(1, 0, 3 * g, 0, 30, gps: false);
    expect(feed(100, 0, g, 0, 30), isEmpty);
    expect(detector.ignored[BumpIgnoreReason.noGps], 1);
  });

  test('bỏ qua khi máy đang xoay trên tay', () {
    void swing(int n) {
      for (var i = 0; i < n; i++) {
        final tilt = 40 * math.pi / 180 * math.sin(2 * math.pi * i / 100);
        feed(1, g * math.sin(tilt), g * math.cos(tilt), 0, 30);
      }
    }

    swing(200);
    feed(1, 0, 4 * g, 0, 30);
    swing(100);
    expect(detector.flush(), isNull);
    expect(detector.ignored[BumpIgnoreReason.notMounted], 1);
  });

  test('cảm biến ngắt quãng thì học lại tư thế gắn máy', () {
    feed(200, 0, g, 0, 30);
    t = t.add(const Duration(seconds: 5));
    feed(5, 0, 0, g, 30); // máy đã đổi tư thế
    expect(detector.isMounted, isFalse);
    feed(200, 0, 0, g, 30);
    expect(detector.isMounted, isTrue);
  });

  test('đoạn đường xấu dài chỉ cho vài cú xóc', () {
    feed(200, 0, g, 0, 30);
    var count = 0;
    for (var i = 0; i < 20; i++) {
      count += feed(1, 0, 3 * g, 0, 30).length;
      count += feed(24, 0, g, 0, 30).length; // 10 giây, 2 xung mỗi giây
    }
    if (detector.flush() != null) count++;
    expect(count, inInclusiveRange(2, 4));
  });
}
