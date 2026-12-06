import 'dart:async';
import 'dart:math';

import 'package:arenasoldout_macs/data/repositories.dart';
import 'package:arenasoldout_macs/domain/models.dart';
import 'package:arenasoldout_macs/offline/crypto.dart';
import 'package:arenasoldout_macs/offline/engine.dart';
import 'package:arenasoldout_macs/offline/store.dart';
import 'package:arenasoldout_macs/offline/sync.dart';
import 'package:flutter_test/flutter_test.dart';

import 'offline_test.dart' show Rig, tk;

/// A store whose every queue write finds its state dropped meanwhile.
class _DroppingStore extends OfflineStore {
  _DroppingStore({required super.files, required super.keys})
      : super(sealer: Sealer(random: Random(3)));

  bool dropWrites = false;
  int drops = 0;

  @override
  Future<bool> persistQueue(SessionState s) {
    if (!dropWrites) return super.persistQueue(s);
    drops++;
    s.dropped = true;
    return Future.value(false);
  }
}

/// Holds the next write of the queue file until [release].
({Future<void> writing, void Function() release}) _holdQueueWrite(Rig r) {
  final writing = Completer<void>();
  final allow = Completer<void>();
  r.files.beforeWrite = (name) async {
    if (!name.endsWith('.queue') || writing.isCompleted) return;
    writing.complete();
    await allow.future;
  };
  return (writing: writing.future, release: allow.complete);
}

void main() {
  group('a pass closed while the admitting record is written', () {
    test('a stored scan stays green and is the queued entry', () async {
      final r = await Rig().ready(tickets: [tk('t1')]);
      r.server.offline = true;
      final hold = _holdQueueWrite(r);
      final scan = r.repo.submit('s1', 'CODE-t1');
      await hold.writing;
      r.engine.markPassClosed('o1');
      hold.release();
      final res = await scan;
      expect(res.verdict, ScanVerdict.admitted);
      expect(r.engine.findQueued('o1', res.scanId!), isNotNull,
          reason: 'the screen shows what the file holds');
      expect(r.store.peek('o1', 's1')!.overlay.map((o) => o.scanId),
          contains(res.scanId));
      // the next scan meets the closure
      await expectLater(
          r.repo.submit('s1', 'CODE-t1'), throwsA(isA<PassClosedException>()));
      await r.close();
    });

    test('a stored manual mark is returned as admitted', () async {
      final r = await Rig().ready(tickets: [tk('t1')]);
      r.server.offline = true;
      final hold = _holdQueueWrite(r);
      final mark =
          r.engine.decideManual('o1', 's1', {'scan_id': 'manual'}, 't1');
      await hold.writing;
      r.engine.markPassClosed('o1');
      hold.release();
      final d = await mark;
      expect(d.admitted, isTrue);
      expect(r.engine.findQueued('o1', 'manual'), isNotNull);
      await r.close();
    });

    test('a stored yellow admit is kept without an exception', () async {
      final r = await Rig().ready(tickets: []);
      r.server.offline = true;
      final yellow = await r.repo.submit('s1', 'NEW');
      expect(yellow.verdict, ScanVerdict.needsDecision);
      final hold = _holdQueueWrite(r);
      final admit = r.engine.enqueue(
          'o1', 's1', {'scan_id': 'admit-new', 'code': 'NEW'},
          verdict: 'admitted', admitsCode: 'NEW');
      await hold.writing;
      r.engine.markPassClosed('o1');
      hold.release();
      await admit;
      expect(r.engine.findQueued('o1', 'admit-new'), isNotNull);
      await r.close();
    });

    test('a refused scan still answers that the pass is closed', () async {
      final r = await Rig().ready(tickets: [tk('t1', state: 'cancelled')]);
      r.server.offline = true;
      final hold = _holdQueueWrite(r);
      final scan = r.engine.decide(
          'o1', 's1', {'scan_id': 'refused'}, 'CODE-t1',
          checkOnly: false);
      await hold.writing;
      r.engine.markPassClosed('o1');
      hold.release();
      await expectLater(scan, throwsA(isA<PassClosedException>()));
      await r.close();
    });

    test('an erase during the write throws and keeps no record', () async {
      final r = await Rig().ready(tickets: [tk('t1')]);
      r.server.offline = true;
      final hold = _holdQueueWrite(r);
      final scan = r.engine.decide('o1', 's1', {'scan_id': 'erased'}, 'CODE-t1',
          checkOnly: false);
      final rejected =
          expectLater(scan, throwsA(isA<ScanNotConfirmedException>()));
      await hold.writing;
      final unpair = r.client.unpair('o1');
      hold.release();
      await rejected;
      await unpair;
      expect(r.engine.findQueued('o1', 'erased'), isNull);
      expect(r.files.files.keys.where((n) => n.endsWith('.queue')), isEmpty);
      await r.close();
    });
  });

  test('a queue whose state is dropped on every attempt is not confirmed',
      () async {
    final r = Rig();
    await r.client.init();
    r.server.tickets = [tk('t1')];
    final store = _DroppingStore(files: r.files, keys: r.keys);
    final engine = OfflineEngine(
        client: r.client,
        store: store,
        clock: r.clock,
        now: () => r.phone,
        downloader: CopyDownloader(r.client));
    await engine.syncSession('o1', 's1');
    await engine.idle;
    expect(await engine.hasUsableCopy('o1', 's1'), isTrue);
    r.server.offline = true;
    store.dropWrites = true;
    await expectLater(
        engine.decide('o1', 's1', {'scan_id': 'dropped'}, 'CODE-t1',
            checkOnly: false),
        throwsA(isA<ScanNotConfirmedException>()));
    expect(store.drops, 3);
    expect(engine.findQueued('o1', 'dropped'), isNull);
    for (final s in store.loaded('o1')) {
      expect(s.overlay.where((o) => o.scanId == 'dropped'), isEmpty);
    }
    store.dropWrites = false;
    await engine.idle;
    engine.dispose();
    await r.close();
  });
}
