import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:streeteye_test/services/contributions/contribution.dart';
import 'package:streeteye_test/services/contributions/contribution_store.dart';

final now = DateTime.utc(2026, 12, 21, 2);

BumpCandidate bump(String id, {Duration ago = const Duration(minutes: 10)}) => BumpCandidate(
      id: id,
      observedAt: now.subtract(ago),
      latitude: 10.88,
      longitude: 106.799,
      accuracyM: 6,
      headingDeg: null,
      speedKmh: 20,
      peakG: 2.8,
    );

OutboxItem report(BumpCandidate b) =>
    Contribution.sensorReport(b, confirmedAt: now, dataMode: 'demo');

void main() {
  sqfliteFfiInit();
  late Directory dir;
  late ContributionStore store;

  ContributionStore open() =>
      ContributionStore(factory: databaseFactoryFfi, path: '${dir.path}/contributions.db');

  setUp(() {
    dir = Directory.systemTemp.createTempSync('streeteye_contrib_test');
    store = open();
  });

  tearDown(() async {
    await store.close();
    dir.deleteSync(recursive: true);
  });

  test('Bumps survive the app being killed', () async {
    await store.addCandidate(bump('b', ago: const Duration(minutes: 1)));
    await store.addCandidate(bump('a', ago: const Duration(minutes: 2)));
    await store.close();
    store = open();

    final saved = await store.candidates();
    expect(saved.map((b) => b.id), ['a', 'b']);
    expect(saved.first.headingDeg, isNull);
    expect(saved.first.observedAt, now.subtract(const Duration(minutes: 2)));
    expect(saved.first.observedAt.isUtc, isTrue);
  });

  test('Dismissing deletes the bump', () async {
    await store.addCandidate(bump('a'));
    await store.dismissCandidate('a');
    expect(await store.candidates(), isEmpty);
    expect(await store.items(), isEmpty);
  });

  test('Confirming moves the bump into the outbox exactly once', () async {
    await store.addCandidate(bump('a'));

    final item = await store.confirmCandidate('a', report, now);
    final again = await store.confirmCandidate('a', report, now);

    expect(item?.id, 'a');
    expect(again, isNull);
    expect(await store.candidates(), isEmpty);
    final queued = (await store.items()).single;
    expect(queued.status, OutboxStatus.queued);
    expect(queued.payload, item!.payload);
    expect(queued.owner, isNull);
  });

  test('Queueing the same event twice keeps one copy', () async {
    final item = report(bump('a'));
    await store.enqueue(item, now);
    await store.enqueue(item, now);
    expect(await store.items(), hasLength(1));
  });

  test('Once claimed, an item can only be sent by the same account', () async {
    await store.enqueue(report(bump('a')), now);
    await store.enqueue(report(bump('b', ago: const Duration(minutes: 5))), now);

    expect(await store.claim('a', 'user-a', now), isTrue);
    expect(await store.claim('a', 'user-b', now), isFalse);
    expect(await store.claim('a', 'user-a', now), isTrue);

    expect((await store.sendable('user-a')).map((i) => i.id), ['a', 'b']);
    expect((await store.sendable('user-b')).map((i) => i.id), ['b']);
  });

  test('Sent and rejected items leave the queue and keep their result', () async {
    await store.enqueue(report(bump('a')), now);
    await store.enqueue(report(bump('b', ago: const Duration(minutes: 5))), now);
    await store.recordAttempt('a', now);
    await store.recordAttempt('a', now);
    await store.markSent('a', '{"report_id":"r1"}', now);
    await store.markRejected('b', 'OUTSIDE_PILOT', now);
    await store.markRejected('a', 'LATE', now);

    final items = await store.items();
    expect(items.map((i) => (i.id, i.status, i.attempts, i.result)), [
      ('a', OutboxStatus.sent, 2, '{"report_id":"r1"}'),
      ('b', OutboxStatus.rejected, 0, 'OUTSIDE_PILOT'),
    ]);
    expect(await store.sendable('user-a'), isEmpty);
  });

  test('Old rows are deleted so no trip history builds up', () async {
    await store.addCandidate(bump('old-bump', ago: const Duration(hours: 25)));
    await store.addCandidate(bump('new-bump', ago: const Duration(hours: 1)));
    final old = now.subtract(const Duration(hours: 25));
    await store.enqueue(report(bump('old-sent')), old);
    await store.markSent('old-sent', '{}', old);
    await store.enqueue(report(bump('new-sent')), now);
    await store.markSent('new-sent', '{}', now);
    await store.enqueue(
        OutboxItem(id: 'stale-queued', path: '/api/v1/reports', payload: '{}',
            createdAt: now.subtract(const Duration(days: 8))),
        now);
    await store.enqueue(report(bump('queued')), old);

    await store.prune(now);

    expect((await store.candidates()).map((b) => b.id), ['new-bump']);
    expect((await store.items()).map((i) => i.id), unorderedEquals(['new-sent', 'queued']));
  });
}
