import '../contributions/contribution.dart';
import '../contributions/contribution_store.dart';

/// In-memory [ContributionStore] used exclusively on Flutter Web previews where
/// native SQLite (`sqflite`) is unavailable. Android continues to use the real
/// SQLite [ContributionStore] untouched.
class InMemoryContributionStore implements ContributionStore {
  final List<BumpCandidate> _candidates = [];
  final List<OutboxItem> _outbox = [];

  @override
  Future<void> addCandidate(BumpCandidate bump) async {
    if (_candidates.any((c) => c.id == bump.id)) return;
    _candidates.add(bump);
    _candidates.sort(_compareCandidates);
  }

  @override
  Future<List<BumpCandidate>> candidates() async =>
      List<BumpCandidate>.unmodifiable(_candidates);

  @override
  Future<void> dismissCandidate(String id) async {
    _candidates.removeWhere((c) => c.id == id);
  }

  @override
  Future<OutboxItem?> confirmCandidate(
    String id,
    OutboxItem Function(BumpCandidate bump) build,
    DateTime now,
  ) async {
    final idx = _candidates.indexWhere((c) => c.id == id);
    if (idx < 0) return null;
    final bump = _candidates.removeAt(idx);
    final item = build(bump);
    if (!_outbox.any((e) => e.id == item.id)) {
      _outbox.add(item);
      _outbox.sort(_compareOutbox);
    }
    return item;
  }

  @override
  Future<void> enqueue(OutboxItem item, DateTime now) async {
    if (_outbox.any((e) => e.id == item.id)) return;
    _outbox.add(item);
    _outbox.sort(_compareOutbox);
  }

  @override
  Future<List<OutboxItem>> items() async =>
      List<OutboxItem>.unmodifiable(_outbox);

  @override
  Future<List<OutboxItem>> sendable(String owner) async => _outbox
      .where(
        (i) =>
            i.status == OutboxStatus.queued &&
            (i.owner == null || i.owner == owner),
      )
      .toList(growable: false);

  @override
  Future<bool> claim(String id, String owner, DateTime now) async {
    final idx = _outbox.indexWhere((e) => e.id == id);
    if (idx < 0) return false;
    final existing = _outbox[idx];
    if (existing.owner == null) {
      _outbox[idx] = _copyItem(existing, owner: owner);
      return true;
    }
    return existing.owner == owner;
  }

  @override
  Future<void> recordAttempt(String id, DateTime now) async {
    final idx = _outbox.indexWhere((e) => e.id == id);
    if (idx < 0) return;
    final existing = _outbox[idx];
    _outbox[idx] = _copyItem(existing, attempts: existing.attempts + 1);
  }

  @override
  Future<void> markSent(String id, String receipt, DateTime now) =>
      _finish(id, OutboxStatus.sent, receipt);

  @override
  Future<void> markRejected(String id, String reason, DateTime now) =>
      _finish(id, OutboxStatus.rejected, reason);

  Future<void> _finish(String id, OutboxStatus status, String result) async {
    final idx = _outbox.indexWhere((e) => e.id == id);
    if (idx < 0) return;
    final existing = _outbox[idx];
    if (existing.status != OutboxStatus.queued) return;
    _outbox[idx] = _copyItem(existing, status: status, result: result);
  }

  @override
  Future<void> prune(DateTime now) async {
    final candidateCutoff = now.subtract(ContributionStore.candidateLifetime);
    final resultCutoff = now.subtract(ContributionStore.resultLifetime);
    final queueCutoff = now.subtract(ContributionStore.queueLifetime);

    _candidates.removeWhere((c) => c.observedAt.isBefore(candidateCutoff));
    _outbox.removeWhere((i) {
      if (i.status == OutboxStatus.queued) {
        return i.createdAt.isBefore(queueCutoff);
      }
      return i.createdAt.isBefore(resultCutoff);
    });
  }

  @override
  Future<void> close() async {}

  static int _compareCandidates(BumpCandidate a, BumpCandidate b) {
    final cmp = a.observedAt.compareTo(b.observedAt);
    return cmp != 0 ? cmp : a.id.compareTo(b.id);
  }

  static int _compareOutbox(OutboxItem a, OutboxItem b) {
    final cmp = a.createdAt.compareTo(b.createdAt);
    return cmp != 0 ? cmp : a.id.compareTo(b.id);
  }

  static OutboxItem _copyItem(
    OutboxItem item, {
    OutboxStatus? status,
    String? owner,
    int? attempts,
    String? result,
  }) =>
      OutboxItem(
        id: item.id,
        path: item.path,
        payload: item.payload,
        createdAt: item.createdAt,
        status: status ?? item.status,
        owner: owner ?? item.owner,
        attempts: attempts ?? item.attempts,
        result: result ?? item.result,
      );
}
