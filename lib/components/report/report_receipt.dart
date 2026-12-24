import 'dart:convert';
import '../../services/contributions/contribution.dart';
import '../../services/contributions/contribution_repository.dart';
import '../../services/offline/streeteye_api.dart';

/// Finds the outbox item for [id] (the `client_event_id`), or `null` while it
/// is not stored yet.
OutboxItem? findOutboxItem(ContributionRepository repository, String id) {
  for (final item in repository.items) {
    if (item.id == id) return item;
  }
  return null;
}

/// True when the last send got an answer the server asked us to retry
/// (5xx, 408, 429), so the rider is online and only the server is down.
/// False while offline (no answer at all) or when nothing failed.
bool isServerBusy(ContributionRepository repository) =>
    repository.lastError is ApiException;

/// Server receipt for a report (`POST /api/v1/reports` response body).
///
/// The app only shows "Đã nhận" after a receipt parses and matches the event the
/// rider created, so a malformed or foreign response never looks like success.
class ReportReceipt {
  const ReportReceipt({
    required this.reportId,
    required this.clientEventId,
    required this.eligibility,
    required this.reasonCodes,
    required this.eligibleForAlert,
  });

  final String reportId;
  final String clientEventId;
  final String eligibility;
  final List<String> reasonCodes;
  final bool eligibleForAlert;

  bool get needsReview => eligibility == 'needs_review';
  bool get isIneligible => eligibility == 'ineligible';

  /// Returns null when [body] is malformed, not accepted, missing
  /// `report_id`, or belongs to another event.
  static ReportReceipt? tryParse(String? body, {required String expectedClientEventId}) {
    if (body == null || body.isEmpty) return null;
    try {
      final decoded = jsonDecode(body);
      if (decoded is! Map) return null;
      if (decoded['accepted'] != true) return null;
      final clientEventId = decoded['client_event_id'];
      final reportId = decoded['report_id'];
      if (clientEventId != expectedClientEventId) return null;
      if (reportId is! String || reportId.isEmpty) return null;
      final reasonsRaw = decoded['reason_codes'];
      return ReportReceipt(
        reportId: reportId,
        clientEventId: clientEventId as String,
        eligibility: (decoded['eligibility'] as String?) ?? 'unknown',
        reasonCodes: reasonsRaw is List
            ? [for (final r in reasonsRaw) if (r is String) r]
            : const <String>[],
        eligibleForAlert: decoded['eligible_for_alert'] == true,
      );
    } on FormatException {
      return null;
    }
  }
}
