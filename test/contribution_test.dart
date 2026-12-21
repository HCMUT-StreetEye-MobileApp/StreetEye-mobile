import 'dart:convert';
import 'package:flutter_test/flutter_test.dart';
import 'package:streeteye_test/services/auth/api_session.dart';
import 'package:streeteye_test/services/contributions/contribution.dart';

// Field names from the backend's request schemas (src/contracts/schemas.ts),
// which set additionalProperties: false.
const sensorFields = {
  'client_event_id', 'data_mode', 'position', 'observed_at', 'accuracy_m', 'hazard_type',
  'severity', 'heading_deg', 'source', 'confirmed_at', 'peak_accel_g', 'speed_kmh',
};
const manualFields = {
  'client_event_id', 'data_mode', 'position', 'observed_at', 'accuracy_m', 'hazard_type',
  'severity', 'heading_deg', 'source', 'classification_method',
};
const verificationFields = {
  'client_event_id', 'data_mode', 'position', 'observed_at', 'accuracy_m', 'result',
};
final apiTime = RegExp(r'^\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}(?:\.\d{1,3})?Z$');

final observed = DateTime.utc(2026, 12, 21, 1, 0, 0, 123, 456);

BumpCandidate bump({double? heading = 90}) => BumpCandidate(
      id: '30000000-0000-4000-8000-000000000001',
      observedAt: observed,
      latitude: 10.88,
      longitude: 106.799,
      accuracyM: 6,
      headingDeg: heading,
      speedKmh: 21.6,
      peakG: 2.8312,
    );

Map<String, dynamic> body(OutboxItem item) => jsonDecode(item.payload) as Map<String, dynamic>;

void main() {
  test('Times have exactly millisecond precision, in UTC', () {
    expect(isoMillis(observed), '2026-12-21T01:00:00.123Z');
    expect(isoMillis(DateTime.utc(2026, 12, 21)), '2026-12-21T00:00:00.000Z');
    expect(isoMillis(observed.toLocal()), '2026-12-21T01:00:00.123Z');
    expect(apiTime.hasMatch(isoMillis(DateTime.now())), isTrue);
  });

  test('Event ids are random v4 UUIDs', () {
    final ids = List.generate(100, (_) => newEventId());
    final uuidV4 = RegExp(r'^[0-9a-f]{8}-[0-9a-f]{4}-4[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$');
    expect(ids, everyElement(matches(uuidV4)));
    expect(ids.toSet(), hasLength(100));
  });

  test('A confirmed bump becomes a sensor report the server accepts', () {
    final item = Contribution.sensorReport(bump(),
        confirmedAt: observed.add(const Duration(minutes: 5)), dataMode: 'demo');
    final json = body(item);

    expect(item.id, bump().id);
    expect(item.path, '/api/v1/reports');
    expect(sensorFields.containsAll(json.keys), isTrue, reason: '${json.keys}');
    expect(json, {
      'client_event_id': bump().id,
      'data_mode': 'demo',
      'source': 'sensor_confirmed',
      'hazard_type': 'pothole',
      'position': {'longitude': 106.799, 'latitude': 10.88},
      'observed_at': '2026-12-21T01:00:00.123Z',
      'confirmed_at': '2026-12-21T01:05:00.123Z',
      'accuracy_m': 6.0,
      'heading_deg': 90.0,
      'speed_kmh': 21.6,
      'peak_accel_g': 2.83,
    });
  });

  test('Confirmation never precedes the bump, even if the clock went back', () {
    final json = body(Contribution.sensorReport(bump(),
        confirmedAt: observed.subtract(const Duration(minutes: 1)), dataMode: 'demo'));
    expect(json['confirmed_at'], json['observed_at']);
  });

  test('Headings are sent in [0, 360) or as null', () {
    String? heading(double? h) =>
        body(Contribution.sensorReport(bump(heading: h), confirmedAt: observed, dataMode: 'demo'))['heading_deg']
            ?.toString();
    expect(heading(360), '0.0');
    expect(heading(359.5), '359.5');
    expect(heading(-1), isNull);
    expect(heading(null), isNull);
    expect(heading(double.nan), isNull);
  });

  test('Quick Flag records whether the rider picked a type in time', () {
    OutboxItem flag(HazardType? type) => Contribution.quickFlag(
          dataMode: 'demo',
          latitude: 10.88,
          longitude: 106.799,
          accuracyM: 5,
          headingDeg: 45,
          observedAt: observed,
          hazardType: type,
        );
    final timedOut = body(flag(null));
    final chosen = body(flag(HazardType.flood));

    expect(manualFields.containsAll(timedOut.keys), isTrue);
    expect(timedOut['source'], 'manual');
    expect(timedOut['classification_method'], 'timeout');
    expect(timedOut['hazard_type'], 'unknown');
    expect(chosen['classification_method'], 'chosen');
    expect(chosen['hazard_type'], 'flood');
    expect(flag(null).id, isNot(flag(null).id));
  });

  test('Verification goes to the hazard it is about', () {
    final item = Contribution.verification(
      hazardId: '10000000-0000-4000-8000-000000000002',
      result: VerificationResult.cleared,
      dataMode: 'demo',
      latitude: 10.88,
      longitude: 106.799,
      accuracyM: 5,
      observedAt: observed,
    );
    final json = body(item);

    expect(item.path, '/api/v1/hazards/10000000-0000-4000-8000-000000000002/verifications');
    expect(item.isVerification, isTrue);
    expect(verificationFields.containsAll(json.keys), isTrue);
    expect(json['result'], 'cleared');
    expect(json['client_event_id'], item.id);
  });

  test('A debug token gives the user id from its sub claim', () async {
    String part(Object json) => base64Url.encode(utf8.encode(jsonEncode(json))).replaceAll('=', '');
    final token = '${part({'alg': 'ES256'})}.${part({'sub': 'user-a', 'exp': 1})}.signature';

    final session = await FixedTokenSessionProvider.fromJwt(token)!.current();
    expect(session!.userId, 'user-a');
    expect(session.accessToken, token);
    expect(FixedTokenSessionProvider.fromJwt(''), isNull);
    expect(FixedTokenSessionProvider.fromJwt('a.b.c'), isNull);
    expect(FixedTokenSessionProvider.fromJwt('${part({'alg': 'ES256'})}.${part({'exp': 1})}.s'), isNull);
  });
}
