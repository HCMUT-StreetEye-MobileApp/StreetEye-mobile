import 'dart:convert';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:streeteye_test/components/report/report_receipt.dart';
import 'package:streeteye_test/services/auth/api_session.dart';
import 'package:streeteye_test/services/contributions/contribution.dart';
import 'package:streeteye_test/services/contributions/contribution_repository.dart';
import 'package:streeteye_test/services/offline/local_db.dart';
import 'package:streeteye_test/services/offline/outbox_sync_service.dart';
import 'package:streeteye_test/services/offline/streeteye_api.dart';
import '../../helpers/temp_database.dart';

final now = DateTime.utc(2026, 12, 21, 2);

/// Behaves like POST /reports on the backend: one stored copy per
/// (account, client_event_id), the first receipt replayed for an identical
/// resend, 409 for a changed one.
class FakeServer {
  final users = {'token-a': 'user-a', 'token-a-new': 'user-a', 'token-b': 'user-b'};
  final stored = <String, (String body, String receipt)>{};
  final requests = <http.Request>[];

  /// Forced outcomes for the next requests: an HTTP status, 'drop' (no
  /// answer, nothing stored) or 'lost-answer' (stored, answer lost).
  final script = <Object>[];

  Future<http.Response> handle(http.Request request) async {
    requests.add(request);
    final user = users[request.headers['authorization']?.replaceFirst('Bearer ', '')];
    if (user == null) return _error(401, 'UNAUTHENTICATED');
    final forced = script.isEmpty ? null : script.removeAt(0);
    if (forced == 'drop') throw http.ClientException('Connection reset');
    if (forced is int) return _error(forced, 'FORCED', retryAfter: forced == 429 ? 42 : null);

    final body = jsonDecode(request.body) as Map<String, dynamic>;
    final key = '$user/${body['client_event_id']}';
    final previous = stored[key];
    http.Response answer;
    if (previous != null) {
      answer = previous.$1 == request.body
          ? http.Response(previous.$2, 200, headers: {'idempotency-replayed': 'true'})
          : _error(409, 'IDEMPOTENCY_CONFLICT');
    } else if ((body['position']['latitude'] as num) > 11) {
      answer = _error(422, 'OUTSIDE_PILOT');
    } else {
      final receipt = jsonEncode({'report_id': 'report-${stored.length + 1}', 'eligibility': 'eligible'});
      stored[key] = (request.body, receipt);
      answer = http.Response(receipt, 201);
    }
    if (forced == 'lost-answer') throw http.ClientException('Timed out');
    return answer;
  }

  http.Response _error(int status, String code, {int? retryAfter}) => http.Response(
        jsonEncode({'error': {'code': code, 'message': code, 'requestId': 'x'}}),
        status,
        headers: {if (retryAfter != null) 'retry-after': '$retryAfter'},
      );
}

class FakeSessions implements SessionProvider {
  ApiSession? session = const ApiSession(userId: 'user-a', accessToken: 'token-a');
  ApiSession? afterRefresh;
  int refreshes = 0;
  SessionUnavailableException? outage;

  @override
  Future<ApiSession?> current({bool refresh = false}) async {
    if (outage case final error?) throw error;
    if (refresh) {
      refreshes++;
      session = afterRefresh;
    }
    return session;
  }
}

BumpCandidate bump(String id, {double latitude = 10.88}) => BumpCandidate(
      id: id,
      observedAt: now.subtract(const Duration(minutes: 3)),
      latitude: latitude,
      longitude: 106.799,
      accuracyM: 6,
      headingDeg: 90,
      speedKmh: 20,
      peakG: 2.8,
    );

void main() {
  late String path;
  late FakeServer server;
  late FakeSessions sessions;
  final repos = <ContributionRepository>[];
  final dbs = <LocalDb>[];

  /// Opens the app's database file again, like a restart does.
  ContributionRepository open() {
    final db = LocalDb(factory: databaseFactoryFfi, path: path);
    dbs.add(db);
    final repo = ContributionRepository(
      api: StreetEyeApi(client: MockClient(server.handle), baseUrl: 'https://api.test'),
      db: db,
      sessions: sessions,
      connectivity: const Stream.empty(),
      now: () => now,
    );
    repos.add(repo);
    return repo;
  }

  setUp(() {
    path = tempDatabasePath();
    server = FakeServer();
    sessions = FakeSessions();
    addTearDown(() async {
      for (final repo in repos) {
        repo.dispose();
      }
      repos.clear();
      // Let a send in progress stop before its database closes.
      await Future<void>.delayed(const Duration(milliseconds: 50));
      for (final db in dbs) {
        await db.close();
      }
      dbs.clear();
    });
  });

  test('A confirmed bump is sent once and leaves the review list', () async {
    final repo = open();
    await repo.recordBump(bump('e1'));
    expect(repo.pendingBumps.single.id, 'e1');

    await repo.confirmBump('e1');

    expect(repo.pendingBumps, isEmpty);
    expect(server.stored, hasLength(1));
    final request = server.requests.single;
    expect(request.url.path, '/api/v1/reports');
    expect(request.headers['authorization'], 'Bearer token-a');
    expect(jsonDecode(request.body)['client_event_id'], 'e1');
    expect(jsonDecode(request.body)['source'], 'sensor_confirmed');
    final item = repo.items.single;
    expect(item.status, OutboxStatus.sent);
    expect(jsonDecode(item.result!)['report_id'], 'report-1');
  });

  test('A bump saved straight into the database by the sensors appears after refresh', () async {
    final repo = open();
    final db = await dbs.single.database;
    await db.insert('bump_events', bumpToRow(bump('from-sensors'), 'trip-1'));
    expect(repo.pendingBumps, isEmpty);

    await repo.refresh();

    expect(repo.pendingBumps.single.id, 'from-sensors');
    expect(repo.pendingBumps.single.peakG, 2.8);
  });

  test('Confirming sends once, without a second attempt that would push the retry later', () async {
    final repo = open();
    await repo.recordBump(bump('e1'));
    server.script.add('drop');

    await repo.confirmBump('e1');

    expect(server.requests, hasLength(1));
    expect(repo.items.single.attempts, 1);
    expect(repo.nextRetryAt, now.add(const Duration(seconds: 15)));
  });

  test('A dismissed bump is deleted and never sent', () async {
    final repo = open();
    await repo.recordBump(bump('e1'));
    await repo.dismissBump('e1');

    expect(repo.pendingBumps, isEmpty);
    expect(repo.items, isEmpty);
    expect(server.requests, isEmpty);
  });

  test('Tapping confirm twice sends one report', () async {
    final repo = open();
    await repo.recordBump(bump('e1'));
    await Future.wait([repo.confirmBump('e1'), repo.confirmBump('e1')]);

    expect(server.requests, hasLength(1));
    expect(repo.items, hasLength(1));
  });

  test('When the answer is lost, the resend gets the first receipt, not a second copy', () async {
    final repo = open();
    await repo.recordBump(bump('e1'));
    server.script.add('lost-answer');

    await repo.confirmBump('e1');
    expect(repo.items.single.status, OutboxStatus.queued);
    expect(repo.lastError, isA<http.ClientException>());
    expect(repo.nextRetryAt, now.add(const Duration(seconds: 15)));

    await repo.flush();

    expect(server.stored, hasLength(1));
    expect(server.requests, hasLength(2));
    expect(server.requests[1].body, server.requests[0].body);
    expect(repo.items.single.status, OutboxStatus.sent);
    expect(repo.items.single.attempts, 2);
    expect(repo.lastError, isNull);
    expect(repo.nextRetryAt, isNull);
  });

  test('Offline: the queue survives an app restart and is sent later', () async {
    final first = open();
    await first.recordBump(bump('e1'));
    server.script.add('drop');
    await first.confirmBump('e1');
    expect(first.items.single.status, OutboxStatus.queued);
    first.dispose();
    repos.remove(first);

    final second = open();
    await second.start();

    expect(second.items.single.status, OutboxStatus.sent);
    expect(server.stored, hasLength(1));
  });

  test('A sign-in server out of reach is a connection problem, not an expired session', () async {
    sessions.outage = const SessionUnavailableException();
    final repo = open();
    await repo.recordBump(bump('e1'));
    await repo.confirmBump('e1');

    expect(repo.waitingForLogin, isFalse);
    expect(isServerBusy(repo), isFalse);
    expect(repo.nextRetryAt, isNotNull);
    expect(repo.items.single.status, OutboxStatus.queued);

    sessions.outage = const SessionUnavailableException(serverBusy: true);
    await repo.flush();
    expect(repo.waitingForLogin, isFalse);
    expect(isServerBusy(repo), isTrue);

    sessions.outage = null;
    await repo.flush();
    expect(repo.items.single.status, OutboxStatus.sent);
  });

  test('Without sign-in the queue waits, then sends', () async {
    sessions.session = null;
    final repo = open();
    await repo.recordBump(bump('e1'));
    await repo.confirmBump('e1');

    expect(repo.waitingForLogin, isTrue);
    expect(server.requests, isEmpty);
    expect(repo.items.single.status, OutboxStatus.queued);

    sessions.session = const ApiSession(userId: 'user-a', accessToken: 'token-a');
    await repo.flush();

    expect(repo.waitingForLogin, isFalse);
    expect(repo.items.single.status, OutboxStatus.sent);
  });

  test('An item is only ever resent by the account that first tried it', () async {
    final repo = open();
    await repo.recordBump(bump('e1'));
    server.script.add(503);
    await repo.confirmBump('e1');
    expect(repo.items.single.owner, 'user-a');

    sessions.session = const ApiSession(userId: 'user-b', accessToken: 'token-b');
    await repo.recordBump(bump('e2'));
    await repo.confirmBump('e2');
    final sentByB = server.requests.skip(1).map((r) => jsonDecode(r.body)['client_event_id']);
    expect(sentByB, ['e2']);
    expect(repo.items.firstWhere((i) => i.id == 'e1').status, OutboxStatus.queued);

    sessions.session = const ApiSession(userId: 'user-a', accessToken: 'token-a');
    await repo.flush();
    expect(repo.items.map((i) => i.status), everyElement(OutboxStatus.sent));
    expect(server.stored.keys, unorderedEquals(['user-a/e1', 'user-b/e2']));
  });

  test('An expired token is refreshed once and the item still goes out', () async {
    sessions
      ..session = const ApiSession(userId: 'user-a', accessToken: 'expired')
      ..afterRefresh = const ApiSession(userId: 'user-a', accessToken: 'token-a-new');
    final repo = open();
    await repo.recordBump(bump('e1'));
    await repo.confirmBump('e1');

    expect(sessions.refreshes, 1);
    expect(repo.items.single.status, OutboxStatus.sent);
    expect(server.requests.last.headers['authorization'], 'Bearer token-a-new');
  });

  test('A refused sign-in stops sending until the rider signs in again', () async {
    sessions
      ..session = const ApiSession(userId: 'user-a', accessToken: 'expired')
      ..afterRefresh = null;
    final repo = open();
    await repo.recordBump(bump('e1'));
    await repo.confirmBump('e1');

    expect(repo.waitingForLogin, isTrue);
    expect(repo.items.single.status, OutboxStatus.queued);
    expect(repo.nextRetryAt, isNull);
  });

  test('A refused item is not retried and the queue moves on', () async {
    sessions.session = null;
    final repo = open();
    await repo.recordBump(bump('outside', latitude: 12));
    await repo.recordBump(bump('inside'));
    await repo.confirmBump('outside');
    await repo.confirmBump('inside');

    sessions.session = const ApiSession(userId: 'user-a', accessToken: 'token-a');
    await repo.flush();
    await repo.flush();

    expect(server.requests, hasLength(2));
    final byId = {for (final i in repo.items) i.id: i};
    expect(byId['outside']!.status, OutboxStatus.rejected);
    expect(byId['outside']!.result, 'OUTSIDE_PILOT');
    expect(byId['inside']!.status, OutboxStatus.sent);
  });

  test('When the server is busy the queue waits as long as it asks', () async {
    sessions.session = null;
    final repo = open();
    await repo.recordBump(bump('e1'));
    await repo.recordBump(bump('e2'));
    await repo.confirmBump('e1');
    await repo.confirmBump('e2');

    sessions.session = const ApiSession(userId: 'user-a', accessToken: 'token-a');
    server.script.add(429);
    await repo.flush();

    expect(server.requests, hasLength(1));
    expect(repo.nextRetryAt, now.add(const Duration(seconds: 42)));
    expect(repo.items.map((i) => (i.status, i.attempts)), [
      (OutboxStatus.queued, 1),
      (OutboxStatus.queued, 0),
    ]);
  });

  test('Retries back off while the connection stays down', () async {
    final repo = open();
    await repo.recordBump(bump('e1'));
    server.script.addAll(['drop', 'drop', 'drop']);
    await repo.confirmBump('e1');
    expect(repo.nextRetryAt, now.add(const Duration(seconds: 15)));
    await repo.flush();
    expect(repo.nextRetryAt, now.add(const Duration(seconds: 30)));
    await repo.flush();
    expect(repo.nextRetryAt, now.add(const Duration(minutes: 1)));
    await repo.flush();
    expect(repo.items.single.status, OutboxStatus.sent);
    expect(repo.nextRetryAt, isNull);
  });

  test('Quick Flag and verifications use the same queue', () async {
    final repo = open();
    await repo.enqueue(Contribution.quickFlag(
      dataMode: 'demo',
      latitude: 10.88,
      longitude: 106.799,
      accuracyM: 5,
      headingDeg: 90,
      observedAt: now,
    ));
    await repo.enqueue(Contribution.verification(
      hazardId: '10000000-0000-4000-8000-000000000002',
      result: VerificationResult.stillPresent,
      dataMode: 'demo',
      latitude: 10.88,
      longitude: 106.799,
      accuracyM: 5,
      observedAt: now,
    ));

    expect(server.requests.map((r) => r.url.path), [
      '/api/v1/reports',
      '/api/v1/hazards/10000000-0000-4000-8000-000000000002/verifications',
    ]);
    expect(repo.count(OutboxStatus.sent), 2);
  });
}
