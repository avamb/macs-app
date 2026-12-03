import 'package:arenasoldout_macs/data/memory_repositories.dart';
import 'package:arenasoldout_macs/domain/models.dart';
import 'package:flutter_test/flutter_test.dart';

import 'helpers.dart';

void main() {
  late MemoryStore store;
  late MemoryScanRepository repo;

  setUp(() {
    store = MemoryStore(now: () => fixedNow, pairedAs: organizer);
    repo = MemoryScanRepository(store);
  });

  String codeWhere(bool Function(Guest) test, {String sid = 's1'}) =>
      store.guests(sid).firstWhere(test).code;

  Future<void> expectRefused(String code, RefusalReason reason) async {
    final r = await repo.submit('s1', code);
    expect(r.verdict, ScanVerdict.refused);
    expect(r.reason, reason);
  }

  test('the stand-in can answer every refusal reason', () async {
    await expectRefused(codeWhere((g) => g.entered), RefusalReason.alreadyUsed);
    await expectRefused(codeWhere((g) => g.status == GuestStatus.refunded),
        RefusalReason.refunded);
    await expectRefused(codeWhere((g) => g.status == GuestStatus.cancelled),
        RefusalReason.cancelled);
    await expectRefused(
        codeWhere((g) => true, sid: 's2'), RefusalReason.wrongSession);
    await expectRefused(
        codeWhere((g) => g.allowedGate != null), RefusalReason.wrongGate);
    await expectRefused(
        codeWhere((g) => g.opensAt != null), RefusalReason.gateNotOpen);
    await expectRefused(MemoryStore.sampleCode, RefusalReason.sample);
    await expectRefused('0000000000000', RefusalReason.unknown);
  });

  test('already used carries when, where and who', () async {
    final r = await repo.submit('s1', codeWhere((g) => g.entered));
    expect(r.enteredAt, isNotNull);
    expect(r.enteredGate, 'Side door');
    expect(r.enteredBy, 'Anna');
  });

  test('wrong gate names the gate, not open names the time', () async {
    final gate =
        await repo.submit('s1', codeWhere((g) => g.allowedGate != null));
    expect(gate.gate, 'Side door');
    final late = await repo.submit('s1', codeWhere((g) => g.opensAt != null));
    expect(late.opensAt!.isAfter(fixedNow), isTrue);
  });

  test('admission knows the place in the order and the note', () async {
    final first = store.guests('s1').first;
    final r = await repo.submit('s1', first.code);
    expect(r.verdict, ScanVerdict.admitted);
    expect(r.ticketInOrder, 1);
    expect(r.ticketsInOrder, 2);
    final noted = await repo.submit('s1', codeWhere((g) => g.message != null));
    expect(noted.message, 'Check the ID');
    // The second pass of the same ticket is a refusal.
    await expectRefused(first.code, RefusalReason.alreadyUsed);
  });

  test('only a missing connection makes an unknown code yellow', () async {
    store.setOffline(true);
    final r = await repo.submit('s1', '0000000000000');
    expect(r.verdict, ScanVerdict.needsDecision);
    expect(r.code, '0000000000000');
    // Known problems stay red offline.
    await expectRefused(MemoryStore.sampleCode, RefusalReason.sample);
  });

  test('offline admissions and decisions pile up; going online sends them',
      () async {
    store.setOffline(true);
    expect((await repo.status('s1')).offlineSince, fixedNow);
    await repo.submit('s1', store.guests('s1').first.code);
    await repo.decide('s1', '0000000000000', admit: true);
    await repo.decide('s1', '1111111111111', admit: false);
    var s = await repo.status('s1');
    expect(s.connection, LinkState.offline);
    expect(s.unsynced, 3);
    expect(store.queue.map((q) => q.admit), [true, true, false]);

    await repo.syncNow(); // still no connection: nothing leaves the queue
    expect((await repo.status('s1')).unsynced, 3);

    store.setOffline(false);
    s = await repo.status('s1');
    expect(s.connection, LinkState.online);
    expect(s.unsynced, 0);
    expect(s.offlineSince, isNull);
  });

  test('offline refusals are queued too, so the server hears every scan',
      () async {
    store.setOffline(true);
    final usedCode = codeWhere((g) => g.entered);
    final wrongCode = codeWhere((g) => true, sid: 's2');
    expect((await repo.submit('s1', MemoryStore.sampleCode)).verdict,
        ScanVerdict.refused);
    expect((await repo.submit('s1', usedCode)).verdict, ScanVerdict.refused);
    expect((await repo.submit('s1', wrongCode)).reason,
        RefusalReason.wrongSession);

    expect(store.queue.map((q) => q.code),
        [MemoryStore.sampleCode, usedCode, wrongCode]);
    expect(store.queue.map((q) => q.admit), [false, false, false]);
    expect((await repo.status('s1')).unsynced, 3);
  });

  test('online refusals are not queued', () async {
    await expectRefused(MemoryStore.sampleCode, RefusalReason.sample);
    expect(store.queue, isEmpty);
  });

  test('syncNow empties the queue while online', () async {
    store.queue.add((code: '1', at: fixedNow, admit: true));
    expect((await repo.status('s1')).unsynced, 1);
    await repo.syncNow();
    expect((await repo.status('s1')).unsynced, 0);
  });

  test('check only gives the verdict of an entry and marks nothing', () async {
    final g = store.guests('s1').firstWhere((g) =>
        !g.entered && g.isActive && g.allowedGate == null && g.opensAt == null);
    final before = await repo.status('s1');
    store.setOffline(true);
    final r = await repo.submit('s1', g.code, checkOnly: true);
    expect(r.verdict, ScanVerdict.admitted);
    expect(
        store.guests('s1').firstWhere((x) => x.ticketId == g.ticketId).entered,
        isFalse);
    expect(store.queue, isEmpty);
    final used = store.guests('s1').firstWhere((g) => g.entered).code;
    final denied = await repo.submit('s1', used, checkOnly: true);
    expect(denied.verdict, ScanVerdict.refused);
    expect(denied.reason, RefusalReason.alreadyUsed);
    expect(store.queue, isEmpty);
    store.setOffline(false);
    final after = await repo.status('s1');
    expect(after.entered, before.entered);
    // The same ticket is still enterable for real afterwards.
    final real = await repo.submit('s1', g.code);
    expect(real.verdict, ScanVerdict.admitted);
    expect((await repo.status('s1')).entered, before.entered + 1);
  });
}
