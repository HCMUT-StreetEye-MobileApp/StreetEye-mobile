import 'dart:convert';
import '../../services/auth/api_session.dart';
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
    switch (repository.lastError) {
      ApiException() => true,
      SessionUnavailableException(:final serverBusy) => serverBusy,
      _ => false,
    };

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

/// Server receipt for a verification (`POST /api/v1/hazards/{id}/verifications`).
class VerificationReceipt {
  const VerificationReceipt({
    required this.clientEventId,
    required this.eligibility,
    required this.reasonCodes,
    required this.eligibleForScore,
  });

  final String clientEventId;
  final String eligibility;
  final List<String> reasonCodes;
  final bool eligibleForScore;

  /// True only when the server explicitly accepted and counted this vote.
  bool get isCounted => eligibility == 'eligible' && eligibleForScore;

  bool get needsReview => eligibility == 'needs_review';

  /// Human-readable Vietnamese explanation when a vote is not counted.
  String? get reasonSummaryVi {
    if (reasonCodes.isEmpty) {
      return needsReview ? 'đang chờ xem xét' : null;
    }
    return reasonCodes.map(_reasonLabel).join(', ');
  }

  static String _reasonLabel(String code) => switch (code) {
        'TOO_FAR' => 'đang ở quá xa điểm này',
        'STALE_OBSERVATION' => 'thời điểm xác nhận đã quá cũ',
        'LOW_LOCATION_ACCURACY' => 'sai số GPS quá lớn',
        'MISSING_ACCURACY' => 'thiếu thông tin sai số GPS',
        'HAZARD_CLOSED' => 'điểm này đã đóng',
        'NEEDS_REVIEW' => 'đang chờ xem xét',
        _ => code,
      };

  static VerificationReceipt? tryParse(
    String? body, {
    required String expectedClientEventId,
  }) {
    if (body == null || body.isEmpty) return null;
    try {
      final decoded = jsonDecode(body);
      if (decoded is! Map) return null;
      if (decoded['accepted'] != true) return null;
      final clientEventId = decoded['client_event_id'];
      if (clientEventId != expectedClientEventId) return null;
      final reasonsRaw = decoded['reason_codes'];
      return VerificationReceipt(
        clientEventId: clientEventId as String,
        eligibility: (decoded['eligibility'] as String?) ?? 'unknown',
        reasonCodes: reasonsRaw is List
            ? [for (final r in reasonsRaw) if (r is String) r]
            : const <String>[],
        eligibleForScore: decoded['eligible_for_score'] == true,
      );
    } on FormatException {
      return null;
    }
  }
}
