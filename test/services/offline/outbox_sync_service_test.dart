import 'dart:async';
import 'dart:convert';
import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:streeteye_test/services/auth/api_session.dart';
import 'package:streeteye_test/services/contributions/contribution.dart';
import 'package:streeteye_test/services/offline/local_db.dart';
import 'package:streeteye_test/services/offline/outbox_sync_service.dart';
import 'package:streeteye_test/services/offline/streeteye_api.dart';
import '../../helpers/temp_database.dart';

final now = DateTime.utc(2026, 12, 21, 2);
const userA = ApiSession(userId: 'user-a', accessToken: 'token-a');
const userB = ApiSession(userId: 'user-b', accessToken: 'token-b');

/// Giống backend: một bản ghi cho mỗi (tài khoản, client_event_id), nhận lại thì trả
/// biên nhận cũ với mã 200.
class FakeServer {
  final users = {'token-a': 'user-a', 'token-a-new': 'user-a', 'token-b': 'user-b'};
  final stored = <String, String>{};
  final requests = <(String path, String payload, String token)>[];

  /// Kết quả ép buộc cho các request tới: mã HTTP, 'drop' (mất mạng, chưa lưu),
  /// 'lost-answer' (server đã lưu nhưng mất trả lời), hoặc cả một trả lời cụ thể.
  final script = <Object>[];
  Completer<void>? gate;

  Future<ContributionResponse> send(String path, String payload, String token) async {
    requests.add((path, payload, token));
    await gate?.future;
    final user = users[token];
    if (user == null) return const ContributionResponse(statusCode: 401, body: '');
    final forced = script.isEmpty ? null : script.removeAt(0);
    if (forced == 'drop') throw http.ClientException('no network');
    if (forced is ContributionResponse) return forced;
    if (forced is int) {
      return ContributionResponse(
        statusCode: forced,
        body: '',
        errorCode: forced == 422 ? 'OUTSIDE_PILOT' : null,
        retryAfter: forced == 429 ? const Duration(seconds: 42) : null,
      );
    }
    final key = '$user/${jsonDecode(payload)['client_event_id']}';
    final replay = stored.containsKey(key);
    if (replay && stored[key] != payload) {
      return const ContributionResponse(statusCode: 409, body: '');
    }
    stored[key] = payload;
    if (forced == 'lost-answer') throw http.ClientException('timed out');
    return ContributionResponse(statusCode: replay ? 200 : 201, body: '{}');
  }
}

/// Server bận, yêu cầu chờ 5 phút.
const busyFor5Min =
    ContributionResponse(statusCode: 503, body: '', retryAfter: Duration(seconds: 300));

/// Hẹn giờ do test tự bấm, để thử đúng 300 giây mà không phải chờ thật.
class ManualTimer implements Timer {
  ManualTimer(this._callback);
  final void Function() _callback;

  @override
  bool isActive = true;
  @override
  int get tick => isActive ? 0 : 1;
  @override
  void cancel() => isActive = false;

  void fire() {
    isActive = false;
    _callback();
  }
}

/// Chạy [body], thay mọi hẹn giờ 300 giây bằng [ManualTimer] gom vào `timers`.
Future<void> withManualTimers(Future<void> Function(List<ManualTimer> timers) body) {
  final timers = <ManualTimer>[];
  return runZoned(
    () => body(timers),
    zoneSpecification: ZoneSpecification(createTimer: (self, parent, zone, duration, callback) {
      if (duration != busyFor5Min.retryAfter) return parent.createTimer(zone, duration, callback);
      final timer = ManualTimer(callback);
      timers.add(timer);
      return timer;
    }),
  );
}

class FakeSessions implements SessionProvider {
  ApiSession? session = userA;
  ApiSession? afterRefresh;

  @override
  Future<ApiSession?> current({bool refresh = false}) async =>
      refresh ? session = afterRefresh : session;
}

OutboxItem flag(String id) => Contribution.quickFlag(
    id: id, dataMode: 'demo', latitude: 10.88, longitude: 106.799,
    accuracyM: 5, headingDeg: 90, observedAt: now);

void main() {
  late LocalDb db;
  late FakeServer server;
  late FakeSessions sessions;
  late StreamController<List<ConnectivityResult>> connectivity;
  late DateTime clock; // giờ điện thoại, test có thể chỉnh
  final services = <OutboxSyncService>[];

  OutboxSyncService open() {
    final s = OutboxSyncService(
        sender: server.send, sessions: sessions, db: db,
        connectivity: connectivity.stream, now: () => clock);
    services.add(s);
    return s;
  }

  Future<void> add(OutboxSyncService s, String id) async {
    await s.enqueue(flag(id));
    await s.flush();
  }

  Future<OutboxItem> item(OutboxSyncService s, String id) async =>
      (await s.items()).firstWhere((i) => i.id == id);

  Future<void> insertBump(String id, {Duration ago = const Duration(minutes: 3)}) async =>
      (await db.database).insert('bump_events', {
        'event_id': id, 'trip_id': 't1', 'lat': 10.88, 'lng': 106.799, 'accuracy_m': 6.0,
        'heading': 90.0, 'speed_kmh': 20.0, 'peak_g': 2.8,
        'detected_at': now.subtract(ago).millisecondsSinceEpoch,
      });

  List<String> sentIds() => [
        for (final (_, payload, _) in server.requests)
          (jsonDecode(payload) as Map)['client_event_id'] as String,
      ];

  setUp(() {
    clock = now;
    db = LocalDb(factory: databaseFactoryFfi, path: tempDatabasePath());
    server = FakeServer();
    sessions = FakeSessions();
    connectivity = StreamController.broadcast();
    addTearDown(() async {
      for (final s in services) {
        await s.dispose();
      }
      services.clear();
      await connectivity.close();
      await db.close();
    });
  });

  test('xác nhận cú xóc hai lần chỉ gửi một báo cáo, đúng định dạng của backend', () async {
    final s = open();
    await insertBump('e1');
    expect(await s.confirmBump('e1'), isTrue);
    expect(await s.confirmBump('e1'), isFalse);
    await s.flush();

    final (path, payload, _) = server.requests.single;
    expect(path, '/api/v1/reports');
    final body = jsonDecode(payload) as Map;
    expect(body['client_event_id'], 'e1');
    expect(body['source'], 'sensor_confirmed');
    expect(body['peak_accel_g'], 2.8);
    expect(body['confirmed_at'], '2026-12-21T02:00:00.000Z');
    expect((await item(s, 'e1')).status, OutboxStatus.sent);
    expect(await (await db.database).query('bump_events'), isEmpty);
  });

  test('bỏ qua cú xóc thì xóa hẳn, không gửi', () async {
    final s = open();
    await insertBump('e1');
    await s.dismissBump('e1');
    await s.flush();
    expect(await (await db.database).query('bump_events'), isEmpty);
    expect(server.requests, isEmpty);
  });

  test('mất trả lời: gửi lại y nguyên, server chỉ có một bản ghi', () async {
    final s = open();
    server.script.add('lost-answer');
    await add(s, 'e1'); // flush() thứ hai có thể đã gửi lại ngay
    await s.flush();

    expect(server.stored, hasLength(1));
    expect(server.requests.map((r) => r.$2).toSet(), hasLength(1));
    expect((await item(s, 'e1')).status, OutboxStatus.sent);
    expect(s.lastError, isNull);
    expect(s.nextRetryAt, isNull);
  });

  test('hàng đợi còn sau khi tắt app, và tự gửi khi có mạng lại', () async {
    sessions.session = null;
    final first = open();
    await add(first, 'e1');
    await add(first, 'e2');
    await first.dispose();
    sessions.session = userA;

    server.script.add('drop');
    final second = open();
    await second.start();
    expect(await second.pendingCount(), 2);
    expect(second.nextRetryAt, now.add(const Duration(seconds: 15)));

    connectivity.add([ConnectivityResult.none]);
    await pumpEventQueue();
    expect(server.requests, hasLength(1));

    connectivity.add([ConnectivityResult.mobile]);
    await pumpEventQueue();
    await second.flush();
    expect(await second.pendingCount(), 0);
    expect(server.stored, hasLength(2));
  });

  test('mục thêm vào khi đang gửi được gửi ngay trong lượt đó', () async {
    final s = open();
    server.gate = Completer();
    await s.enqueue(flag('e1'));
    while (server.requests.isEmpty) {
      await Future<void>.delayed(const Duration(milliseconds: 1));
    }
    await s.enqueue(flag('e2'));
    final running = s.flush();
    server.gate!.complete();
    await running;
    expect(server.requests, hasLength(2));
    expect(await s.pendingCount(), 0);
  });

  test('mục bị từ chối không thử lại và không chặn mục sau', () async {
    sessions.session = null;
    final s = open();
    await add(s, 'e1');
    await add(s, 'e2');
    sessions.session = userA;
    server.script.add(422);
    await s.flush();
    await s.flush();

    expect(server.requests, hasLength(2));
    expect((await item(s, 'e1')).status, OutboxStatus.rejected);
    expect((await item(s, 'e1')).result, 'OUTSIDE_PILOT');
    expect((await item(s, 'e2')).status, OutboxStatus.sent);
  });

  test('server bận: chờ đúng Retry-After', () async {
    sessions.session = null;
    final s = open();
    await add(s, 'e1');
    expect(s.waitingForLogin, isTrue);
    sessions.session = userA;
    server.script.add(429);
    await s.flush();
    expect(s.nextRetryAt, now.add(const Duration(seconds: 42)));
    expect((await item(s, 'e1')).status, OutboxStatus.queued);
  });

  test('Retry-After 300: trong lúc chờ không gửi, hết giờ tự gửi cả hàng đợi theo thứ tự',
      () => withManualTimers((timers) async {
            final s = open();
            await s.start();
            server.script.add(busyFor5Min);
            await s.enqueue(flag('e1'));
            await s.idle;
            final retryAt = now.add(const Duration(minutes: 5));
            expect(sentIds(), ['e1']);
            expect(s.nextRetryAt, retryAt);

            // Thêm báo cáo: lưu vào máy ngay nhưng chưa gửi.
            clock = now.add(const Duration(minutes: 1));
            await s.enqueue(flag('e2'));
            await s.idle;
            expect(await s.pendingCount(), 2);
            clock = now.add(const Duration(minutes: 2));
            await insertBump('e3');
            await s.confirmBump('e3');
            await s.idle;
            expect(await s.pendingCount(), 3);

            // Có mạng lại.
            connectivity.add([ConnectivityResult.none]);
            connectivity.add([ConnectivityResult.mobile]);
            await pumpEventQueue();
            await s.idle;

            // Mở lại màn hình app, sát lúc hết giờ.
            clock = retryAt.subtract(const Duration(milliseconds: 1));
            await s.flush();

            expect(sentIds(), ['e1']);
            expect(s.nextRetryAt, retryAt);
            expect(s.lastError, isA<ApiException>()); // giao diện vẫn báo máy chủ bận
            expect(timers.single.isActive, isTrue); // giữ nguyên hẹn giờ cũ

            clock = retryAt;
            timers.single.fire();
            await s.idle;
            expect(sentIds(), ['e1', 'e1', 'e2', 'e3']);
            expect(await s.pendingCount(), 0);
            expect(s.nextRetryAt, isNull);
          }));

  test('Retry-After: máy ngủ làm hẹn giờ trễ thì mở lại app là gửi ngay',
      () => withManualTimers((timers) async {
            final s = open();
            server.script.add(busyFor5Min);
            await s.enqueue(flag('e1'));
            await s.idle;

            clock = now.add(const Duration(minutes: 5));
            await s.flush();
            expect(sentIds(), ['e1', 'e1']);
            expect(await s.pendingCount(), 0);
            expect(timers.single.isActive, isFalse);
          }));

  test('Retry-After: đồng hồ máy bị chỉnh lùi vẫn gửi khi hết giờ, sau đó không còn chặn',
      () => withManualTimers((timers) async {
            final s = open();
            await s.start();
            server.script.addAll([busyFor5Min, 'drop']);
            await s.enqueue(flag('e1'));
            await s.idle;

            clock = now.subtract(const Duration(hours: 1));
            timers.single.fire();
            await s.idle;
            expect(sentIds(), ['e1', 'e1']);

            // Lần này chỉ mất mạng, không có Retry-After: có mạng lại là gửi ngay.
            connectivity.add([ConnectivityResult.mobile]);
            await pumpEventQueue();
            await s.idle;
            expect(sentIds(), ['e1', 'e1', 'e1']);
            expect(await s.pendingCount(), 0);
          }));

  test('token hết hạn được làm mới một lần rồi gửi tiếp', () async {
    sessions
      ..session = const ApiSession(userId: 'user-a', accessToken: 'expired')
      ..afterRefresh = const ApiSession(userId: 'user-a', accessToken: 'token-a-new');
    final s = open();
    await add(s, 'e1');
    expect((await item(s, 'e1')).status, OutboxStatus.sent);
    expect(server.requests.last.$3, 'token-a-new');
  });

  test('chỉ tài khoản gửi lần đầu mới được gửi lại', () async {
    sessions.session = null;
    final s = open();
    await add(s, 'e1');
    sessions.session = userA;
    server.script.add('lost-answer');
    await s.flush();

    sessions.session = userB;
    await s.flush();
    expect(server.requests, hasLength(1));

    sessions.session = userA;
    await s.flush();
    expect(server.stored.keys, ['user-a/e1']);
  });

  test('dọn cú xóc và hàng đợi quá hạn khi mở app', () async {
    sessions.session = null;
    await insertBump('old', ago: const Duration(hours: 25));
    await insertBump('new');
    final s = open();
    await s.start();
    expect((await (await db.database).query('bump_events')).single['event_id'], 'new');
  });
}
