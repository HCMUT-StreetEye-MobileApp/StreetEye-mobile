import 'dart:async';
import 'package:flutter_test/flutter_test.dart';
import 'package:geolocator/geolocator.dart';
import 'package:streeteye_test/services/offline/local_db.dart';
import 'package:streeteye_test/services/sensors/bump_detector_p4.dart';
import 'package:streeteye_test/services/sensors/trip_sensor_service.dart';
import '../../helpers/temp_database.dart';

const g = BumpDetector.g0;

void main() {
  late LocalDb db;
  late DateTime now;
  late List<StreamController<(double, double, double)>> sensors;
  late TripSensorService trip;
  late double lat;

  setUp(() {
    db = LocalDb(factory: databaseFactoryFfi, path: tempDatabasePath());
    addTearDown(() => db.close());
    now = DateTime.utc(2026, 12, 21, 1);
    lat = 10.88;
    sensors = [];
    trip = TripSensorService(
      db: db,
      now: () => now,
      openSensor: () {
        sensors.add(StreamController(sync: true));
        return sensors.last.stream;
      },
    );
    addTearDown(() => trip.endTrip());
  });

  /// [reported] false: máy không báo tốc độ (speed = 0, speedAccuracy = 0).
  void fix({double kmh = 30, bool reported = true, double heading = 90}) =>
      trip.onPosition(Position(
        latitude: lat, longitude: 106.799, timestamp: now, accuracy: 6,
        altitude: 0, altitudeAccuracy: 0, heading: heading, headingAccuracy: 0,
        speed: reported ? kmh / 3.6 : 0, speedAccuracy: reported ? 0.5 : 0,
      ));

  void samples(int n, double vertical) {
    for (var i = 0; i < n; i++) {
      now = now.add(const Duration(milliseconds: 20));
      if (sensors.last.hasListener) sensors.last.add((0, vertical, 0));
    }
  }

  /// Chạy [seconds] giây, mỗi giây một tọa độ, di chuyển thật theo [kmh].
  void ride(int seconds, {double kmh = 30, bool reported = true}) {
    for (var i = 0; i < seconds; i++) {
      fix(kmh: kmh, reported: reported);
      samples(50, g);
      lat += kmh / 3.6 / 111195;
    }
  }

  test('lưu cú xóc với vị trí và thời điểm lúc va chạm', () async {
    final saved = Completer<void>();
    trip.onBump = (_) => saved.complete();
    final id = trip.startTrip();
    ride(4);
    fix();
    final hitLat = lat;
    samples(3, 3 * g);
    lat += 0.001;
    ride(3);
    await saved.future;

    final bump = (await trip.pendingBumps(id)).single;
    expect(bump.latitude, hitLat);
    expect(bump.speedKmh, closeTo(30, 0.01));
    expect(bump.peakG, closeTo(3, 0.01));
    expect(bump.accuracyM, 6);
    expect(bump.headingDeg, 90);
  });

  test('kết thúc chuyến lưu cú xóc còn dở và tắt cảm biến', () async {
    trip.startTrip();
    ride(4);
    fix(heading: 0);
    samples(3, 3 * g);
    await trip.endTrip();
    expect(sensors.single.hasListener, isFalse);
    // Không còn tripId (như khi mở lại app) vẫn lấy được để xem lại.
    expect((await trip.pendingBumps()).single.headingDeg, isNull);
  });

  test('dừng xe thì tắt gia tốc kế, chạy lại thì bật', () {
    final changes = <bool>[];
    trip.onStoppedChanged = changes.add;
    trip.startTrip();
    ride(4);
    ride(7, kmh: 0);
    expect(trip.isStopped, isTrue);
    expect(trip.isRecording, isFalse);
    ride(1);
    expect(trip.isRecording, isTrue);
    expect(changes, [true, false]);
  });

  test('máy không báo tốc độ: tự tính từ quãng đường', () {
    trip.startTrip();
    ride(8, reported: false);
    expect(trip.speedKmh, closeTo(30, 2));
  });

  test('máy không báo tốc độ: GPS trôi khi đứng yên không thành tốc độ ảo', () {
    trip.startTrip();
    for (var i = 0; i < 12; i++) {
      lat = 10.88 + (i.isEven ? 5 : 0) / 111195; // trôi 5 m mỗi giây
      fix(reported: false);
      samples(50, g);
      expect(trip.speedKmh, 0);
    }
    expect(trip.isStopped, isTrue);
  });

  test('máy không có gia tốc kế thì báo lỗi thay vì sập app', () {
    Object? error;
    trip.onError = (e) => error = e;
    trip.startTrip();
    sensors.last.addError(StateError('No accelerometer'));
    expect(error, isStateError);
  });
}
