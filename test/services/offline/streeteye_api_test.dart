import 'dart:async';
import 'dart:convert';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:streeteye_test/services/offline/streeteye_api.dart';
import '../../helpers/route_fixtures.dart';

void main() {
  StreetEyeApi api(MockClientHandler handler, {Duration timeout = const Duration(seconds: 60)}) =>
      StreetEyeApi(client: MockClient(handler), baseUrl: 'https://api.test', timeout: timeout);

  http.Response json(Object body, [int status = 200]) =>
      http.Response.bytes(utf8.encode(jsonEncode(body)), status);

  test('Sends the route in the shape the server expects', () async {
    late http.Request sent;
    final snapshot = await api((request) async {
      sent = request;
      return json(snapshotJson());
    }).createRouteSnapshot(routeRequest());

    expect(sent.method, 'POST');
    expect(sent.url.toString(), 'https://api.test/api/v1/route-snapshots');
    expect(sent.headers['content-type'], startsWith('application/json'));
    final body = jsonDecode(sent.body) as Map<String, dynamic>;
    expect(body.keys,
        unorderedEquals(['data_mode', 'route_revision', 'offline', 'geometry', 'maneuvers']));
    expect(body['offline'], isTrue);
    expect(body['geometry']['type'], 'LineString');
    expect(snapshot.turnCues.single.landmarkNameVi, 'Mốc minh họa dhqg');
    expect(snapshot.hazards.single.expiresAt, serverStart.add(const Duration(hours: 24)));
  });

  test('Separates errors worth retrying from bad requests', () async {
    for (final (status, canRetry) in [(503, true), (429, true), (422, false), (413, false)]) {
      await expectLater(
        api((_) async => json({}, status)).createRouteSnapshot(routeRequest()),
        throwsA(isA<ApiException>()
            .having((e) => e.statusCode, 'statusCode', status)
            .having((e) => e.canRetry, 'canRetry', canRetry)),
      );
    }
  });

  test('Rejects incomplete, malformed and non-JSON answers', () async {
    for (final response in [
      json(snapshotJson(complete: false)),
      json({'complete': true}),
      json([]),
      json({
        ...snapshotJson(),
        'hazards': [
          {'hazard_id': 'h1'},
        ],
      }),
      http.Response('<html>Wi-Fi login</html>', 200),
    ]) {
      await expectLater(api((_) async => response).createRouteSnapshot(routeRequest()),
          throwsFormatException);
    }
  });

  test('Gives up after the timeout', () async {
    await expectLater(
      api((_) => Completer<http.Response>().future, timeout: const Duration(milliseconds: 10))
          .createRouteSnapshot(routeRequest()),
      throwsA(isA<TimeoutException>()),
    );
  });

  test('Sends a contribution byte for byte, signed in', () async {
    late http.Request sent;
    const body = '{"client_event_id":"e1","position":{"latitude":10.88}}';
    final response = await api((request) async {
      sent = request;
      return http.Response('{"report_id":"r1"}', 201);
    }).postContribution('/api/v1/reports', body, 'token-a');

    expect(sent.url.toString(), 'https://api.test/api/v1/reports');
    expect(sent.headers['authorization'], 'Bearer token-a');
    expect(sent.headers['content-type'], startsWith('application/json'));
    expect(sent.body, body);
    expect(response.accepted, isTrue);
    expect(response.replayed, isFalse);
  });

  test('Reads replays, error codes and Retry-After from the answer', () async {
    Future<ContributionResponse> answer(http.Response r) =>
        api((_) async => r).postContribution('/api/v1/reports', '{}', 't');

    final replay = await answer(http.Response('{}', 200, headers: {'idempotency-replayed': 'true'}));
    expect((replay.accepted, replay.replayed), (true, true));

    final refused = await answer(json({
      'error': {'code': 'OUTSIDE_PILOT', 'message': 'Outside the configured region.', 'requestId': 'x'},
    }, 422));
    expect((refused.accepted, refused.canRetry, refused.errorCode), (false, false, 'OUTSIDE_PILOT'));

    final busy = await answer(http.Response('', 429, headers: {'retry-after': '30'}));
    expect((busy.canRetry, busy.retryAfter, busy.errorCode), (true, const Duration(seconds: 30), null));

    final down = await answer(http.Response('<html>Bad gateway</html>', 502));
    expect((down.canRetry, down.errorCode), (true, null));
  });
}
