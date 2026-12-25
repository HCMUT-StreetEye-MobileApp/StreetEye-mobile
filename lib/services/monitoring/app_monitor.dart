import 'dart:async';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:sentry_flutter/sentry_flutter.dart';

/// Crash reports and usage counts, sent to Sentry (report section 6.2).
///
/// Nothing is sent unless the build has a `STREETEYE_SENTRY_DSN`. Counts carry
/// no position, account, or report id, and [scrub] removes coordinates and URL
/// paths from error texts.
abstract final class AppMonitor {
  /// Receives counts instead of Sentry in tests.
  @visibleForTesting
  static void Function(String name, Map<String, String> attributes)? debugSink;

  /// Runs [appRunner], with crash reporting when [dsn] is set.
  static Future<void> run(String dsn, FutureOr<void> Function() appRunner) async {
    if (dsn.trim().isEmpty) {
      await appRunner();
      return;
    }
    await SentryFlutter.init(
      (options) {
        options
          ..dsn = dsn.trim()
          // Keeps the team's debug runs out of the user-testing numbers.
          ..environment = kReleaseMode ? 'release' : 'debug'
          ..sendDefaultPii = false
          // App start and screen timings. Counts and crashes are never sampled.
          ..tracesSampleRate = kReleaseMode ? 0.1 : 1.0
          // debugPrint lines can hold request URLs with coordinates.
          ..enablePrintBreadcrumbs = false
          ..beforeBreadcrumb = _scrubBreadcrumb
          ..beforeSend = _scrubEvent;
      },
      appRunner: appRunner,
    );
  }

  /// The rider opened the quick-report sheet.
  static void quickReportStarted({required bool weakGps}) =>
      _count('quick_report_started', {'gps': weakGps ? 'weak' : 'ok'});

  /// The rider finished the sheet. [outcome] is `chosen`, `timeout`, or
  /// `draft` (weak GPS, kept on the phone). It does not mean the server has
  /// received the report.
  static void quickReportCompleted(String outcome) =>
      _count('quick_report_completed', {'outcome': outcome});

  static void quickReportCancelled() => _count('quick_report_cancelled');

  /// The rider confirmed or skipped one item in the post-ride review.
  static void tripReviewDecided({required bool confirmed}) =>
      _count('trip_review_decided', {'decision': confirmed ? 'confirmed' : 'skipped'});

  /// A hazard voice alert was queued to play.
  static void ttsAlertTriggered(String hazardType) =>
      _count('tts_alert_triggered', {'hazard_type': hazardType});

  /// GPS went from usable to weak.
  static void gpsSignalWeak() => _count('gps_signal_weak');

  /// [reason] is `http_<status>`, `timeout`, or `network`.
  static void apiRequestFailed({required String endpoint, required String reason}) =>
      _count('api_request_failed', {'endpoint': endpoint, 'reason': reason});

  static void _count(String name, [Map<String, String> attributes = const {}]) {
    final sink = debugSink;
    if (sink != null) {
      sink(name, attributes);
      return;
    }
    // Does nothing until SentryFlutter.init has run.
    Sentry.metrics.count(name, 1, attributes: {
      for (final MapEntry(:key, :value) in attributes.entries)
        key: SentryAttribute.string(value),
    });
  }

  static final _url = RegExp(r'(https?://[^\s/?#,]+)[^\s]*');
  static final _coordinate = RegExp(r'-?\d{1,3}\.\d{3,}');

  /// Keeps only the host of each URL and hides numbers that look like coordinates.
  @visibleForTesting
  static String scrub(String text) => text
      .replaceAllMapped(_url, (m) => '${m[1]}/…')
      .replaceAll(_coordinate, '[số]');

  static Breadcrumb? _scrubBreadcrumb(Breadcrumb? crumb, Hint hint) {
    final message = crumb?.message;
    if (message != null) crumb!.message = scrub(message);
    return crumb;
  }

  static SentryEvent? _scrubEvent(SentryEvent event, Hint hint) {
    for (final exception in event.exceptions ?? const <SentryException>[]) {
      final value = exception.value;
      if (value != null) exception.value = scrub(value);
    }
    final message = event.message;
    if (message != null) event.message = SentryMessage(scrub(message.formatted));
    return event;
  }
}

/// Counts failed StreetEye API requests, including ones slower than [timeout].
/// The API classes stop waiting by themselves, which a client cannot see.
class MonitoredClient extends http.BaseClient {
  MonitoredClient({http.Client? inner, required this.timeout}) : _inner = inner ?? http.Client();

  final http.Client _inner;
  final Duration timeout;

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    var reported = false;
    void failed(String reason) {
      if (reported) return;
      reported = true;
      AppMonitor.apiRequestFailed(endpoint: endpointOf(request), reason: reason);
    }

    final timer = Timer(timeout, () => failed('timeout'));
    try {
      final response = await _inner.send(request);
      if (response.statusCode >= 400) failed('http_${response.statusCode}');
      return response;
    } on Exception {
      failed('network');
      rethrow;
    } finally {
      timer.cancel();
    }
  }

  /// `GET /api/v1/reports/{id}/photos`: no ids and no query, which can hold coordinates.
  @visibleForTesting
  static String endpointOf(http.BaseRequest request) {
    final parts = [...request.url.pathSegments];
    if (parts.length > 3) parts[3] = '{id}';
    return '${request.method} /${parts.join('/')}';
  }

  @override
  void close() => _inner.close();
}
