import 'dart:convert';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';
import 'package:streeteye_test/components/report/quick_report_controller.dart';
import 'package:streeteye_test/components/report/quick_report_sheet.dart';
import 'package:streeteye_test/screens/post_ride_review_screen.dart';
import 'package:streeteye_test/services/auth/api_session.dart';
import 'package:streeteye_test/services/contributions/contribution.dart';
import 'package:streeteye_test/services/contributions/contribution_repository.dart';
import 'package:streeteye_test/services/offline/local_db.dart';
import 'package:streeteye_test/services/offline/streeteye_api.dart';
import '../helpers/temp_database.dart';

class _Session implements SessionProvider {
  @override
  Future<ApiSession?> current({bool refresh = false}) async =>
      const ApiSession(userId: 'u1', accessToken: 'tok');
}

void _viewport(WidgetTester tester) {
  tester.view.physicalSize = const Size(390, 844);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
}

Future<void> _waitUntil(WidgetTester tester, bool Function() done) async {
  final deadline = DateTime.now().add(const Duration(seconds: 5));
  while (!done() && DateTime.now().isBefore(deadline)) {
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
    await tester.pump(const Duration(milliseconds: 20));
  }
  expect(done(), isTrue);
}

void main() {
  testWidgets('weak-GPS manual draft sends manual quick flag with chosen type and no peak_accel_g', (tester) async {
    _viewport(tester);
    final sentBodies = <Map<String, Object?>>[];
    final client = MockClient((req) async {
      final body = jsonDecode(req.body) as Map<String, Object?>;
      sentBodies.add(body);
      return http.Response(
        jsonEncode({
          'report_id': 'rep-${body['client_event_id']}',
          'client_event_id': body['client_event_id'],
          'accepted': true,
          'eligibility': 'needs_review',
          'reason_codes': ['NEEDS_REVIEW'],
          'eligible_for_alert': false,
        }),
        201,
      );
    });
    final repo = ContributionRepository(
      api: StreetEyeApi(baseUrl: 'https://api.test', client: client),
      db: LocalDb(factory: databaseFactoryFfi, path: tempDatabasePath()),
      connectivity: const Stream.empty(),
      sessions: _Session(),
    );
    addTearDown(repo.dispose);

    await tester.runAsync(() async {
      await repo.start();
      final qrc = QuickReportController(
        repository: repo,
        fix: const QuickReportFix(latitude: 10.77, longitude: 106.66, accuracyM: 48),
        dataMode: 'demo',
        eventId: 'draft-1',
      );
      await qrc.saveDraft();
      qrc.dispose();
    });

    expect(repo.pendingBumps.single.source, BumpSource.manualDraft);

    await tester.pumpWidget(MaterialApp(home: PostRideReviewScreen(contributions: repo)));
    await tester.pumpAndSettle();

    expect(find.text('Chưa gửi vì GPS yếu. Vị trí có thể lệch 48 m.'), findsOneWidget);
    expect(find.text('Chọn một loại trước khi gửi báo cáo.'), findsOneWidget);
    expect(find.text('Ổ gà'), findsOneWidget);
    expect(find.text('Ngập nước'), findsOneWidget);
    expect(find.text('Công trình'), findsOneWidget);
    expect(find.text('Khác'), findsOneWidget);

    // Tapping send before choosing does nothing.
    await tester.tap(find.text('Gửi báo cáo'));
    await tester.pump();
    expect(sentBodies, isEmpty);

    await tester.tap(find.text('Ngập nước'));
    await tester.pump();
    await tester.tap(find.text('Gửi báo cáo'));
    await _waitUntil(tester, () => sentBodies.length == 1);

    final body = sentBodies.single;
    expect(body['source'], 'manual');
    expect(body['classification_method'], 'chosen');
    expect(body['hazard_type'], 'flood');
    expect(body.containsKey('peak_accel_g'), isFalse);
  });

  testWidgets('weak-GPS manual draft allows deleting locally and choosing "Khác"', (tester) async {
    _viewport(tester);
    final sentBodies = <Map<String, Object?>>[];
    final client = MockClient((req) async {
      final body = jsonDecode(req.body) as Map<String, Object?>;
      sentBodies.add(body);
      return http.Response(
        jsonEncode({
          'report_id': 'rep-2',
          'client_event_id': body['client_event_id'],
          'accepted': true,
          'eligibility': 'needs_review',
          'reason_codes': ['NEEDS_REVIEW'],
          'eligible_for_alert': false,
        }),
        201,
      );
    });
    final repo = ContributionRepository(
      api: StreetEyeApi(baseUrl: 'https://api.test', client: client),
      db: LocalDb(factory: databaseFactoryFfi, path: tempDatabasePath()),
      connectivity: const Stream.empty(),
      sessions: _Session(),
    );
    addTearDown(repo.dispose);

    await tester.runAsync(() async {
      await repo.start();
      await repo.recordBump(
        BumpCandidate(
          id: 'draft-del',
          observedAt: DateTime.utc(2026, 12, 25, 3, 1),
          latitude: 10.77,
          longitude: 106.66,
          accuracyM: 52,
          headingDeg: null,
          speedKmh: null,
          peakG: 0,
          source: BumpSource.manualDraft,
        ),
      );
      await repo.recordBump(
        BumpCandidate(
          id: 'draft-other',
          observedAt: DateTime.utc(2026, 12, 25, 3, 2),
          latitude: 10.77,
          longitude: 106.66,
          accuracyM: 52,
          headingDeg: null,
          speedKmh: null,
          peakG: 0,
          source: BumpSource.manualDraft,
        ),
      );
    });

    await tester.pumpWidget(MaterialApp(home: PostRideReviewScreen(contributions: repo)));
    await tester.pumpAndSettle();

    await tester.tap(find.text('Xoá').first);
    await _waitUntil(tester, () => repo.pendingBumps.length == 1);
    expect(sentBodies, isEmpty);

    await tester.tap(find.text('Khác'));
    await tester.pump();
    await tester.tap(find.text('Gửi báo cáo'));
    await _waitUntil(tester, () => sentBodies.length == 1);

    expect(sentBodies.single['source'], 'manual');
    expect(sentBodies.single['classification_method'], 'chosen');
    expect(sentBodies.single['hazard_type'], 'unknown');
    expect(sentBodies.single.containsKey('peak_accel_g'), isFalse);
  });

  testWidgets('unknown sent quick report updates via PATCH online, disables offline, and reports expiry', (tester) async {
    _viewport(tester);
    final now = DateTime.utc(2026, 12, 25, 3, 10);
    final patchCalls = <String>[];
    var patchStatus = 200;
    var patchBody = jsonEncode({
      'report_id': 'rep-unknown-1',
      'hazard_type': 'roadwork',
      'original_hazard_type': 'unknown',
      'corrected_at': now.toIso8601String(),
      'editable_until': null,
      'hazard_id': 'haz-1',
      'eligibility': 'eligible',
    });

    final client = MockClient((req) async {
      if (req.method == 'GET' && req.url.path == '/api/v1/config') {
        return http.Response(
          jsonEncode({'experimental': {'report_type_edit_window_seconds': 1800}}),
          200,
        );
      }
      if (req.method == 'GET' && req.url.path == '/api/v1/reports/rep-unknown-1') {
        return http.Response(
          jsonEncode({
            'receipt': {
              'report_id': 'rep-unknown-1',
              'client_event_id': 'ev-unknown-1',
              'eligibility': 'eligible',
              'eligible_for_alert': false,
            },
            'classification': {
              'report_id': 'rep-unknown-1',
              'hazard_type': 'unknown',
              'original_hazard_type': 'unknown',
              'corrected_at': null,
              'editable_until': now.add(const Duration(minutes: 20)).toIso8601String(),
              'hazard_id': 'haz-1',
              'eligibility': 'eligible',
            },
            'photos': [],
          }),
          200,
        );
      }
      if (req.method == 'PATCH' && req.url.path == '/api/v1/reports/rep-unknown-1') {
        patchCalls.add(req.body);
        return http.Response(patchBody, patchStatus);
      }
      final body = jsonDecode(req.body) as Map;
      return http.Response(
        jsonEncode({
          'report_id': 'rep-unknown-1',
          'client_event_id': body['client_event_id'],
          'accepted': true,
          'eligibility': 'eligible',
          'reason_codes': [],
          'eligible_for_alert': false,
        }),
        201,
      );
    });

    final api = StreetEyeApi(baseUrl: 'https://api.test', client: client);
    final repo = ContributionRepository(
      api: api,
      db: LocalDb(factory: databaseFactoryFfi, path: tempDatabasePath()),
      connectivity: const Stream.empty(),
      sessions: _Session(),
      now: () => now.subtract(const Duration(minutes: 5)),
    );
    addTearDown(repo.dispose);

    await tester.runAsync(() async {
      await repo.start();
      await repo.enqueue(Contribution.quickFlag(
        id: 'ev-unknown-1',
        dataMode: 'demo',
        latitude: 10.77,
        longitude: 106.66,
        accuracyM: 6,
        headingDeg: null,
        observedAt: now.subtract(const Duration(minutes: 5)),
        hazardType: null,
      ));
    });

    // Offline disables chips and explains why.
    await tester.pumpWidget(MaterialApp(
      home: PostRideReviewScreen(
        contributions: repo,
        api: api,
        sessions: _Session(),
        isOnlineOverride: false,
        now: () => now,
      ),
    ));
    await tester.pumpAndSettle();
    expect(find.text('Bạn đã thấy gì?'), findsOneWidget);
    expect(find.text('Cần có mạng để sửa loại báo cáo (trong 30 phút sau khi gửi).'), findsOneWidget);
    expect(find.text('Khác'), findsNothing, reason: 'PATCH only accepts pothole, flood, roadwork');
    await tester.tap(find.text('Công trình'));
    await tester.pump();
    expect(patchCalls, isEmpty);

    // Online 409 EDIT_WINDOW_CLOSED shows clear expiry message.
    patchStatus = 409;
    patchBody = jsonEncode({'error': {'code': 'EDIT_WINDOW_CLOSED', 'message': 'Expired'}});
    await tester.pumpWidget(MaterialApp(
      key: const ValueKey('online-expired'),
      home: PostRideReviewScreen(
        contributions: repo,
        api: api,
        sessions: _Session(),
        isOnlineOverride: true,
        now: () => now,
      ),
    ));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Công trình'));
    await _waitUntil(tester, () => find.text('Đã hết thời gian sửa loại (30 phút sau khi gửi).').evaluate().isNotEmpty);

    // Online 200 updates classification cleanly.
    patchStatus = 200;
    patchBody = jsonEncode({
      'report_id': 'rep-unknown-1',
      'hazard_type': 'roadwork',
      'original_hazard_type': 'unknown',
      'corrected_at': now.toIso8601String(),
      'editable_until': null,
      'hazard_id': 'haz-1',
      'eligibility': 'eligible',
    });
    await tester.tap(find.text('Công trình'));
    await _waitUntil(tester, () => find.text('Báo nhanh · Công trình · Đã nhận').evaluate().isNotEmpty);
    expect(jsonDecode(patchCalls.last)['hazard_type'], 'roadwork');
  });

  testWidgets('quick report chooser copy matches 30-minute online edit window', (tester) async {
    _viewport(tester);
    final repo = ContributionRepository(
      api: StreetEyeApi(baseUrl: 'https://api.test', client: MockClient((_) async => http.Response('{}', 500))),
      db: LocalDb(factory: databaseFactoryFfi, path: tempDatabasePath()),
      connectivity: const Stream.empty(),
      sessions: _Session(),
    );
    addTearDown(repo.dispose);
    final controller = QuickReportController(
      repository: repo,
      fix: const QuickReportFix(latitude: 10.77, longitude: 106.66, accuracyM: 6),
      dataMode: 'demo',
    );
    await tester.pumpWidget(MaterialApp(home: QuickReportSheet(controller: controller)));
    await tester.pump();
    expect(find.textContaining('sửa loại được trong 30 phút khi có mạng'), findsOneWidget);
    controller.cancel();
    await tester.pump();
  });
}
