import 'dart:async';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:streeteye_test/components/report/quick_report_controller.dart';
import 'package:streeteye_test/services/auth/api_session.dart';
import 'package:streeteye_test/services/contributions/contribution.dart';
import 'package:streeteye_test/services/contributions/contribution_repository.dart';
import 'package:streeteye_test/services/monitoring/app_monitor.dart';
import 'package:streeteye_test/services/offline/local_db.dart';
import 'package:streeteye_test/services/offline/streeteye_api.dart';
import '../../helpers/temp_database.dart';

void main() {
  late List<(String, Map<String, String>)> events;

  setUp(() {
    events = [];
    AppMonitor.debugSink = (name, attributes) => events.add((name, attributes));
  });
  tearDown(() => AppMonitor.debugSink = null);

  group('quick report', () {
    QuickReportController open({double accuracy = 6, Duration? countdown}) {
      final repo = ContributionRepository(
        api: StreetEyeApi(client: MockClient((_) async => http.Response('', 500))),
        db: LocalDb(factory: databaseFactoryFfi, path: tempDatabasePath()),
        connectivity: const Stream.empty(),
        sessions: const NoSessionProvider(),
      );
      addTearDown(repo.dispose);
      final c = QuickReportController(
        repository: repo,
        fix: QuickReportFix(latitude: 10.88, longitude: 106.799, accuracyM: accuracy),
        dataMode: 'demo',
        countdown: countdown ?? const Duration(seconds: 4),
      );
      addTearDown(c.dispose);
      return c;
    }

    List<String> names() => [for (final e in events) e.$1];

    test('counts one start and one completion when a type is chosen', () async {
      final c = open();
      await c.choose(HazardType.pothole);
      await c.choose(HazardType.flood);
      expect(names(), ['quick_report_started', 'quick_report_completed']);
      expect(events.first.$2, {'gps': 'ok'});
      expect(events.last.$2, {'outcome': 'chosen'});
    });

    test('marks a completion made by the countdown', () async {
      open(countdown: const Duration(milliseconds: 20));
      final deadline = DateTime.now().add(const Duration(seconds: 2));
      while (events.length < 2 && DateTime.now().isBefore(deadline)) {
        await Future<void>.delayed(const Duration(milliseconds: 10));
      }
      expect(names(), ['quick_report_started', 'quick_report_completed']);
      expect(events.last.$2, {'outcome': 'timeout'});
    });

    test('marks a weak-GPS draft', () async {
      final c = open(accuracy: 60);
      await c.saveDraft();
      expect(events.first.$2, {'gps': 'weak'});
      expect(names(), ['quick_report_started', 'quick_report_completed']);
      expect(events.last.$2, {'outcome': 'draft'});
    });

    test('closing the sheet with the Back button counts as cancelled, once', () {
      final repo = ContributionRepository(
        api: StreetEyeApi(client: MockClient((_) async => http.Response('', 500))),
        db: LocalDb(factory: databaseFactoryFfi, path: tempDatabasePath()),
        connectivity: const Stream.empty(),
        sessions: const NoSessionProvider(),
      );
      addTearDown(repo.dispose);
      QuickReportController report() => QuickReportController(
            repository: repo,
            fix: const QuickReportFix(latitude: 10.88, longitude: 106.799, accuracyM: 6),
            dataMode: 'demo',
          );
      report().dispose();
      expect(names(), ['quick_report_started', 'quick_report_cancelled']);

      events.clear();
      report()
        ..cancel()
        ..dispose();
      expect(names(), ['quick_report_started', 'quick_report_cancelled']);
    });

    test('a cancelled report is not a completed one', () {
      open().cancel();
      expect(names(), ['quick_report_started', 'quick_report_cancelled']);
    });
  });

  group('MonitoredClient', () {
    const base = 'https://api.test/api/v1';

    Future<void> get(MockClientHandler handler, String url,
        {Duration timeout = const Duration(seconds: 5)}) async {
      final client = MonitoredClient(inner: MockClient(handler), timeout: timeout);
      await client.get(Uri.parse(url));
    }

    test('ignores successful requests', () async {
      await get((_) async => http.Response('{}', 200), '$base/config');
      expect(events, isEmpty);
    });

    test('counts error answers without the id or query', () async {
      await get((_) async => http.Response('', 503), '$base/reports/abc-123/photos');
      await get((_) async => http.Response('', 500), '$base/hazards?min_latitude=10.771234');
      expect([for (final e in events) e.$1], ['api_request_failed', 'api_request_failed']);
      expect([for (final e in events) e.$2], [
        {'endpoint': 'GET /api/v1/reports/{id}/photos', 'reason': 'http_503'},
        {'endpoint': 'GET /api/v1/hazards', 'reason': 'http_500'},
      ]);
    });

    test('counts a lost connection and passes the error on', () async {
      await expectLater(
        get((_) async => throw http.ClientException('offline'), '$base/config'),
        throwsA(isA<http.ClientException>()),
      );
      expect(events.single.$2['reason'], 'network');
    });

    test('counts a slow request once, as a timeout', () async {
      await get((_) async {
        await Future<void>.delayed(const Duration(milliseconds: 60));
        return http.Response('', 503);
      }, '$base/config', timeout: const Duration(milliseconds: 10));
      expect(events.single.$2['reason'], 'timeout');
    });
  });

  test('scrub removes coordinates and URL paths but keeps the error', () {
    expect(
      AppMonitor.scrub('SocketException: Failed host lookup, '
          'uri=https://router.project-osrm.org/route/v1/driving/106.659812,10.772345?steps=true'),
      'SocketException: Failed host lookup, uri=https://router.project-osrm.org/…',
    );
    expect(AppMonitor.scrub('args [10.772345, 106.659812, 2.5]'), 'args [[số], [số], 2.5]');
  });

  test('without a DSN the app still starts', () async {
    var started = false;
    await AppMonitor.run('', () => started = true);
    expect(started, isTrue);
  });
}
