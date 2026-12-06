// The 14 scenarios of the offline review (spec 69, appendices V and G): a
// queued scan is a person who already went in, an offline green is a person
// let in. Each test fails on the code before the fix it names.
import 'dart:async';
import 'dart:convert';

import 'package:arenasoldout_macs/api/scanner_models.dart';
import 'package:arenasoldout_macs/data/api_repositories.dart';
import 'package:arenasoldout_macs/data/repositories.dart';
import 'package:arenasoldout_macs/domain/models.dart';
import 'package:arenasoldout_macs/offline/copy.dart';
import 'package:arenasoldout_macs/offline/crypto.dart';
import 'package:arenasoldout_macs/offline/decider.dart';
import 'package:arenasoldout_macs/offline/engine.dart';
import 'package:arenasoldout_macs/offline/matcher.dart';
import 'package:arenasoldout_macs/offline/store.dart';
import 'package:arenasoldout_macs/offline/sync.dart';
import 'package:arenasoldout_macs/offline/uploader.dart';
import 'package:flutter/widgets.dart' show AppLifecycleState;
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;

import 'offline_test.dart' show Rig, tk;

final _t0 = DateTime.utc(2026, 12, 5, 17);

/// A server that remembers which tickets went in: an entry fact counts, a
/// question is refused `already_used` for a ticket that is inside.
void statefulScans(Rig r, {Set<String>? inside}) {
  final entered = inside ?? <String>{};
  r.server.scanResult = (rec) {
    final c = rec['code'] as String?;
    final tid = c == null ? null : c.replaceFirst('CODE-', '');
    final fact = rec['offline'] is Map &&
        (rec['offline'] as Map)['verdict'] == 'admitted';
    final base = {
      'scan_id': rec['scan_id'],
      'kind': rec['kind'],
      'replayed': false,
      'conflict': false,
      if (tid != null) 'ticket': {'ticket_id': tid, 'number': 'N-$tid'},
    };
    if (rec['kind'] != 'entry' || tid == null) {
      return {...base, 'verdict': 'admitted', 'marked': true};
    }
    if (fact) {
      entered.add(tid);
      return {...base, 'verdict': 'admitted', 'marked': true};
    }
    if (entered.contains(tid)) {
      return {
        ...base,
        'verdict': 'refused',
        'reason': 'already_used',
        'marked': false
      };
    }
    entered.add(tid);
    return {...base, 'verdict': 'admitted', 'marked': true};
  };
}

/// A new engine and scan repository over the same files and key: the app
/// after it was killed.
({OfflineEngine engine, ApiScanRepository repo}) restart(Rig r,
    {ServerClock? clock, OfflineKeyStore? keys}) {
  final c = clock ?? r.clock;
  final e = OfflineEngine(
      client: r.client,
      store: OfflineStore(files: r.files, keys: keys ?? r.keys),
      clock: c,
      now: () => r.phone,
      downloader: CopyDownloader(r.client, pageLimit: 2));
  final repo =
      ApiScanRepository(r.client, clock: c, now: () => r.phone, offline: e);
  return (engine: e, repo: repo);
}

/// Key storage whose reads fail while [failReads] is above zero; the next
/// read after [readGate] is set takes its value at once and hands it back
/// only when the gate opens (a slow keystore).
class FlakyKeys extends MemoryOfflineKeyStore {
  int failReads = 0;
  Completer<void>? readGate;
  @override
  Future<List<int>?> read(String orgId) async {
    final g = readGate;
    if (g != null) {
      readGate = null;
      final v = keys[orgId];
      await g.future;
      return v;
    }
    if (failReads > 0) {
      failReads--;
      throw Exception('keystore busy');
    }
    return super.read(orgId);
  }
}

/// Memory files whose deletes wait for [deleteGate].
class GatedFiles extends MemoryOfflineFiles {
  Completer<void>? deleteGate;
  @override
  Future<void> delete(String name) async {
    final g = deleteGate;
    if (g != null) await g.future;
    return super.delete(name);
  }
}

Future<ScanResult> offline(Rig r, String c, {ApiScanRepository? repo}) async {
  final was = r.server.offline;
  r.server.offline = true;
  try {
    return await (repo ?? r.repo).submit('s1', c);
  } finally {
    r.server.offline = was;
  }
}

void main() {
  group('1-4: own entries are never forgotten (overlay)', () {
    test(
        '1. offline entry T, connection back, T again: the queue goes up '
        'first, and the server is asked only after it', () async {
      final r = await Rig().ready(tickets: [tk('t1')]);
      statefulScans(r);
      final first = await offline(r, 'CODE-t1');
      expect(first.verdict, ScanVerdict.admitted);
      final again = await r.repo.submit('s1', 'CODE-t1');
      expect(again.verdict, isNot(ScanVerdict.admitted));
      expect(again.reason, RefusalReason.alreadyUsed);
      final batches = r.server.scanBatches;
      // the fact first, then the question: never the question first
      expect(batches.first.single['offline'], {'verdict': 'admitted'});
      expect(batches.last.single.containsKey('offline'), isFalse);
      await r.close();
    });

    test(
        '1b. connection back but the upload does not go through: the phone '
        'decides red, no question is asked', () async {
      final r = await Rig().ready(tickets: [tk('t1')]);
      statefulScans(r);
      await offline(r, 'CODE-t1');
      r.server.scansFailTimes = 5; // 500 on every upload and question
      final asked = r.server.scanBatches.length;
      final again = await r.repo.submit('s1', 'CODE-t1');
      expect(again.verdict, ScanVerdict.refused);
      expect(again.reason, RefusalReason.alreadyUsed);
      expect(again.decidedByPhone, isTrue);
      for (final b in r.server.scanBatches.sublist(asked)) {
        expect(b.every((x) => x.containsKey('offline')), isTrue,
            reason: 'only facts from the queue went out');
      }
      await r.close();
    });

    test('2. killed before the copy was written, restarted offline: T is red',
        () async {
      final r = await Rig().ready(tickets: [tk('t1')]);
      r.files.failCopyWrites = true;
      expect((await offline(r, 'CODE-t1')).verdict, ScanVerdict.admitted);
      // no idle, no flush: the phone dies here
      final app = restart(r);
      final res = await offline(r, 'CODE-t1', repo: app.repo);
      expect(res.verdict, ScanVerdict.refused);
      expect(res.reason, RefusalReason.alreadyUsed);
      app.engine.dispose();
      await r.close();
    });

    test(
        '3. page 2 of the changes fails: nothing of page 1 is applied and '
        'the own entry still counts', () async {
      final r = await Rig().ready(tickets: [tk('t1'), tk('t2')]);
      await offline(r, 'CODE-t1');
      await r.engine.uploadOrg('o1');
      final cursor = r.copy.cursor;
      r.server.changes.add({
        'cursor': 'half',
        'has_more': true,
        'tickets': [tk('t1'), tk('t2', state: 'cancelled')],
      });
      var n = 0;
      r.server.extra = (req) async {
        if (req.url.path.endsWith('/changes') && ++n == 2) {
          return r.server.error(500, 'x');
        }
        return null;
      };
      await r.engine.syncSession('o1', 's1');
      expect(r.copy.cursor, cursor, reason: 'the old copy, untouched');
      expect(r.copy.tickets['t2']!.state, 'active');
      expect((await offline(r, 'CODE-t1')).reason, RefusalReason.alreadyUsed);
      await r.close();
    });

    test(
        '4. the upload is answered, then older changes without the entry: '
        'T is still red offline', () async {
      final r = await Rig().ready(tickets: [tk('t1')]);
      await offline(r, 'CODE-t1');
      await r.engine.uploadOrg('o1');
      expect(await r.engine.unsynced('o1'), 0);
      r.server.changes.add({
        'tickets': [tk('t1')], // the journal has not reached the entry yet
      });
      await r.engine.syncSession('o1', 's1');
      expect(r.copy.tickets['t1']!.inside, isFalse);
      final res = await offline(r, 'CODE-t1');
      expect(res.verdict, ScanVerdict.refused);
      expect(res.reason, RefusalReason.alreadyUsed);
      await r.close();
    });

    test(
        '4b. changes that show the entry confirm it; two hours after the '
        'upload an unconfirmed one ends', () async {
      final r = await Rig().ready(tickets: [tk('t1'), tk('t2')]);
      await offline(r, 'CODE-t1');
      await offline(r, 'CODE-t2');
      await r.engine.uploadOrg('o1');
      r.server.changes.add({
        'tickets': [tk('t1', enteredAt: _t0, inside: true)],
      });
      await r.engine.syncSession('o1', 's1');
      final s = r.store.peek('o1', 's1')!;
      expect([for (final o in s.overlay) o.ticketId], ['t2']);
      r.phone = r.phone.add(const Duration(hours: 2, minutes: 1));
      await r.engine.syncSession('o1', 's1');
      expect(s.overlay, isEmpty);
      await r.close();
    });

    test('an entry the server admitted online is refused offline at once',
        () async {
      final r = await Rig().ready(tickets: [tk('t1')]);
      statefulScans(r);
      expect((await r.repo.submit('s1', 'CODE-t1')).decidedByPhone, isFalse);
      expect((await offline(r, 'CODE-t1')).reason, RefusalReason.alreadyUsed);
      await r.close();
    });
  });

  group('2: pairing an organization the phone already holds', () {
    Map<String, dynamic> pairAnswer() => {
          'access_token': 'a2',
          'access_expires_at':
              _t0.add(const Duration(days: 1)).toIso8601String(),
          'refresh_token': 'r2',
          'me': {
            'device': {'id': 'd2'},
            'organization': {'id': 'o1', 'name': 'Org'},
          },
        };

    Future<(Rig, ApiDeviceRepository)> setup() async {
      final r = await Rig().ready(tickets: [tk('t1'), tk('t2')]);
      await offline(r, 'CODE-t1');
      await offline(r, 'CODE-t2');
      r.server.extra = (req) async => req.url.path == '/v1/scanner-app/pair'
          ? http.Response(jsonEncode(pairAnswer()), 200,
              headers: {'content-type': 'application/json'})
          : null;
      return (
        r,
        ApiDeviceRepository(r.client,
            platform: 'android',
            offline: r.engine,
            unpairUploadTimeout: const Duration(seconds: 2))
      );
    }

    test(
        'the queue goes up with the OLD tokens first; nothing left, no '
        'question', () async {
      final (r, d) = await setup();
      var asked = 0;
      await d.pairConfirming('ABCDEFGH', confirmUnsent: (n) async {
        asked++;
        return false;
      });
      expect(asked, 0);
      final up = r.server.where('/scans').last;
      expect(up.headers['Authorization'], 'Bearer a');
      expect(r.client.state.orgs['o1']!.accessToken, 'a2');
      await r.close();
    });

    test(
        'scans left: asked with the count; "no" keeps the old device and '
        'its scans', () async {
      final (r, d) = await setup();
      r.server.scansFailTimes = 100;
      int? count;
      await expectLater(
          d.pairConfirming('ABCDEFGH', confirmUnsent: (n) async {
            count = n;
            return false;
          }),
          throwsA(isA<PairException>()
              .having((e) => e.failure, 'failure', PairFailure.unsentKept)));
      expect(count, 2);
      expect(r.client.state.orgs['o1']!.accessToken, 'a');
      expect(
          r.server.where('/device').map((req) => req.headers['Authorization']),
          ['Bearer a2']);
      expect(r.server.where('/device').single.method, 'DELETE');
      await r.engine.idle;
      expect(await r.engine.unsynced('o1'), 2);
      expect(r.keys.keys, contains('o1'));
      await r.close();
    });

    test('a failed local erase revokes only the provisional server device',
        () async {
      final (r, d) = await setup();
      r.server.scansFailTimes = 100;
      r.files.failDelete = true;
      final oldBinding = r.client.state.current!.pairingId;

      await expectLater(
          d.pairConfirming('ABCDEFGH', confirmUnsent: (_) async => true),
          throwsA(isA<PairException>().having(
              (error) => error.failure, 'failure', PairFailure.network)));

      final revocation = r.server.where('/device').single;
      expect(revocation.method, 'DELETE');
      expect(revocation.headers['Authorization'], 'Bearer a2');
      expect(r.client.state.current!.accessToken, 'a');
      expect(r.client.state.current!.pairingId, oldBinding);
      r.files.failDelete = false;
      await r.close();
    });

    test('scans left and "yes": erased only after the answer', () async {
      final (r, d) = await setup();
      r.server.scansFailTimes = 100;
      var erasedBeforeAnswer = false;
      await d.pairConfirming('ABCDEFGH', confirmUnsent: (n) async {
        erasedBeforeAnswer = r.keys.keys.isEmpty;
        return true;
      });
      expect(erasedBeforeAnswer, isFalse);
      await r.engine.idle;
      expect(r.client.state.orgs['o1']!.accessToken, 'a2');
      expect(r.files.files, isEmpty);
      await r.close();
    });

    test('the old scan queue is frozen throughout re-pair confirmation',
        () async {
      final (r, d) = await setup();
      r.server.scansFailTimes = 100;
      await d.pairConfirming('ABCDEFGH', confirmUnsent: (n) async {
        expect(n, 2);
        await expectLater(
            r.engine.enqueue(
                'o1',
                's1',
                {
                  'scan_id': 'late-scan',
                  'scanned_at': r.phone.toIso8601String(),
                  'code': 'CODE-t1',
                },
                verdict: 'admitted',
                admitsCode: 'CODE-t1'),
            throwsA(isA<ScanNotConfirmedException>()));
        expect(await r.engine.unsynced('o1'), 2);
        expect(r.client.state.orgs['o1']!.accessToken, 'a');
        return true;
      });
      expect(r.client.state.orgs['o1']!.accessToken, 'a2');
      expect(r.files.files, isEmpty);
      await r.close();
    });

    test('a late acknowledgment changes the re-pair warning', () async {
      final (r, d) = await setup();
      r.server.scansFailTimes = 100;
      final confirmedCounts = <int>[];

      await expectLater(
          d.pairConfirming('ABCDEFGH', confirmUnsent: (n) async {
            confirmedCounts.add(n);
            if (confirmedCounts.length > 1) return false;
            final acknowledged = r.store.peek('o1', 's1')!.queue.first;
            r.engine.resolve(
                'o1', ScanAnswer(scanId: acknowledged.scanId, admitted: false));
            return true;
          }),
          throwsA(isA<PairException>().having(
              (error) => error.failure, 'failure', PairFailure.unsentKept)));

      expect(confirmedCounts, [2, 1]);
      expect(await r.engine.unsynced('o1'), 1);
      expect(r.client.state.orgs['o1']!.accessToken, 'a');
      await r.close();
    });
  });

  group('3: no record is dropped without a result', () {
    Future<void> one(Rig r, String id) => r.engine.enqueue(
        'o1',
        's1',
        {
          'scan_id': id,
          'kind': 'entry',
          'session_ids': ['s1'],
          'code': 'C-$id',
          'scanned_at': _t0.toIso8601String(),
          'clock_synced': true,
        },
        verdict: 'admitted');

    test(
        'a single record answered 400: kept in the not-accepted list, '
        'counted, on disk', () async {
      final r = await Rig().ready(tickets: [tk('t1')]);
      await one(r, 'id-1');
      r.server
        ..scansStatus = 400
        ..scansFailTimes = 1;
      await r.engine.uploadOrg('o1');
      final s = r.store.peek('o1', 's1')!;
      expect(s.queue, isEmpty);
      expect(s.rejected.single.scanId, 'id-1');
      expect(s.rejected.single.reason, 'scanner_app.scan_failed');
      expect(await r.engine.notAccepted('o1'), 1);
      expect((await r.repo.status('s1')).notAccepted, 1);
      await r.engine.idle;
      final app = restart(r);
      expect(await app.engine.notAccepted('o1'), 1, reason: 'kept on disk');
      app.engine.dispose();
      await r.close();
    });

    test('a result the app cannot read stays queued under the same id',
        () async {
      final r = await Rig().ready(tickets: [tk('t1')]);
      await one(r, 'id-1');
      r.server.scanResult =
          (rec) => {'scan_id': rec['scan_id'], 'verdict': '?'};
      await r.engine.uploadOrg('o1');
      final s = r.store.peek('o1', 's1')!;
      expect(s.queue.single.scanId, 'id-1');
      expect(s.rejected, isEmpty);
      r.server.scanResult = null;
      await r.engine.uploadOrg('o1');
      expect(r.server.scanBatches.last.single['scan_id'], 'id-1');
      expect(s.queue, isEmpty);
      await r.close();
    });

    test('only invalid_batch splits a batch', () async {
      final r = await Rig().ready(tickets: [tk('t1')]);
      await one(r, 'id-1');
      await one(r, 'id-2');
      r.server
        ..scansCode = 'scanner_app.invalid_batch'
        ..scansStatus = 400
        ..scansFailTimes = 2;
      await r.engine.uploadOrg('o1');
      // the batch, then one by one: the first alone fails and is set aside
      expect(r.server.scanBatches.map((b) => b.length), [2, 1, 1]);
      expect(await r.engine.notAccepted('o1'), 1);
      expect(await r.engine.unsynced('o1'), 0);
      await r.close();
    });
  });

  group('4: a read that fails is never an empty state', () {
    test('an unreadable queue does not overwrite a staged intent', () async {
      final r = await Rig().ready(tickets: [tk('t1')]);
      final state = r.store.peek('o1', 's1')!;
      state.stagedIntents.add({
        'pairing_id': 'p',
        'record': {'scan_id': 'staged-1', 'kind': 'entry'},
      });
      expect(await r.store.persistQueue(state), isTrue);
      final keys = FlakyKeys()..keys.addAll(r.keys.keys);
      keys.failReads = 3;
      final app = restart(r, keys: keys);
      final before = Map.of(r.files.files);
      final result = await offline(r, 'CODE-t1', repo: app.repo);
      expect(result.verdict, ScanVerdict.needsDecision);
      expect(r.files.files, before);
      expect((await app.engine.open('o1', 's1')).stagedIntents, hasLength(1));
      app.engine.dispose();
      await r.close();
    });

    test('manual mark does not proceed after an unreadable preflight',
        () async {
      final r = await Rig().ready(tickets: [tk('t1')]);
      final keys = FlakyKeys()..keys.addAll(r.keys.keys);
      keys.failReads = 3;
      final app = restart(r, keys: keys);
      final before = Map.of(r.files.files);
      final calls = r.server.scanBatches.length;
      await expectLater(app.repo.markManual('s1', 't1'),
          throwsA(isA<ScanNotConfirmedException>()));
      expect(r.server.scanBatches.length, calls);
      expect(r.files.files, before);
      app.engine.dispose();
      await r.close();
    });

    test(
        'a key read error: yellow, nothing written over the files; the '
        'next access reads them and keeps both scans', () async {
      final r = await Rig().ready(tickets: [tk('t1')]);
      final first = await offline(r, 'CODE-t1');
      await r.engine.idle;
      final before = Map.of(r.files.files);
      final keys = FlakyKeys()..keys.addAll(r.keys.keys);
      keys.failReads = 3; // every read of this scan fails
      final app = restart(r, keys: keys);
      final res = await offline(r, 'CODE-t1', repo: app.repo);
      expect(res.verdict, ScanVerdict.needsDecision,
          reason: 'nothing known: yellow, never green');
      await app.engine.idle;
      for (final e in before.entries) {
        expect(r.files.files[e.key], e.value, reason: '${e.key} unchanged');
      }
      final s = await app.engine.open('o1', 's1');
      expect(s.unreadable, isFalse);
      expect([for (final q in s.queue) q.scanId],
          containsAll([first.scanId, res.scanId]));
      expect((await offline(r, 'CODE-t1', repo: app.repo)).reason,
          RefusalReason.alreadyUsed);
      app.engine.dispose();
      await r.close();
    });

    test('a file that does not authenticate is kept aside, not overwritten',
        () async {
      final r = await Rig().ready(tickets: [tk('t1')]);
      await offline(r, 'CODE-t1');
      await r.engine.idle;
      final qn = offlineQueueFileName('o1', 's1');
      final bad = List<int>.of(r.files.files[qn]!);
      bad[bad.length ~/ 2] ^= 1;
      r.files.files[qn] = bad;
      final app = restart(r);
      await app.engine.open('o1', 's1');
      await app.engine.enqueue(
          'o1',
          's1',
          {
            'scan_id': 'x',
            'kind': 'entry',
            'session_ids': ['s1'],
            'code': 'X',
            'scanned_at': _t0.toIso8601String(),
          },
          verdict: 'refused');
      await app.engine.idle;
      final aside = r.files.files.keys
          .where((n) => n.startsWith('$qn.') && n.endsWith('.bad'))
          .toList();
      expect(aside, hasLength(1));
      expect(r.files.files[aside.single], bad);
      app.engine.dispose();
      await r.close();
    });
  });

  group('5: the clock after a restart', () {
    test(
        'with a kept offset: decides as before; without one: the copy '
        'counts as expired (12 h margin)', () async {
      final kept = MemoryClockOffsetStore();
      final r = Rig();
      final c1 = ServerClock(store: kept);
      final e1 = OfflineEngine(
          client: r.client,
          store: r.store,
          clock: c1,
          now: () => r.phone,
          downloader: CopyDownloader(r.client));
      await r.client.init();
      r.server.tickets = [tk('t1'), tk('t2')];
      await e1.syncSession('o1', 's1');
      await e1.idle;
      expect(kept.sample, isNotNull);
      e1.dispose();
      r.phone = r.phone.add(const Duration(minutes: 5));

      final withOffset =
          restart(r, clock: ServerClock(store: kept, now: () => r.phone));
      expect((await offline(r, 'CODE-t1', repo: withOffset.repo)).verdict,
          ScanVerdict.admitted);
      await withOffset.engine.idle;
      withOffset.engine.dispose();

      final none = restart(r,
          clock:
              ServerClock(store: MemoryClockOffsetStore(), now: () => r.phone));
      final res = await offline(r, 'CODE-t2', repo: none.repo);
      expect(res.verdict, ScanVerdict.needsDecision);
      expect(none.engine.findQueued('o1', res.scanId!)!.record['offline'],
          {'verdict': 'needs_decision', 'reason': 'copy_expired'});
      none.engine.dispose();
      await r.close();
    });

    test('doors with the margin: closed until 12 h after they open', () {
      final copy = SessionCopy(
        sessionId: 's1',
        cursor: 'c',
        validUntil: _t0.add(const Duration(days: 2)),
        session: CopySessionInfo(
            doorsOpenAt: _t0.subtract(const Duration(hours: 1))),
        tickets: {
          't1': CopyTicket.fromJson(tk('t1')),
        },
      );
      expect(decideByCopy(copy, 'CODE-t1', serverNow: _t0).verdict,
          ScanVerdict.admitted);
      final d = decideByCopy(copy, 'CODE-t1',
          serverNow: _t0, margin: kUnsyncedClockMargin);
      expect(d.reason, RefusalReason.gateNotOpen);
    });
  });

  group('6: races', () {
    test('a drop never deletes the files of a newer state', () async {
      final files = GatedFiles();
      final store = OfflineStore(
          files: files, keys: MemoryOfflineKeyStore(), sealer: Sealer());
      final old = await store.state('o1', 's1');
      files.deleteGate = Completer<void>();
      final dropping = store.dropSession(old);
      final newer = () async {
        final s = await store.state('o1', 's1');
        s.queue.add(QueuedScan(
            seq: s.nextSeq++,
            record: {'scan_id': 'n1', 'kind': 'entry'},
            sessionId: 's1',
            phoneAdmitted: true));
        return store.persistQueue(s);
      }();
      await Future<void>.delayed(const Duration(milliseconds: 20));
      files.deleteGate!.complete();
      await dropping;
      expect(await newer, isTrue);
      expect(files.files.keys, contains(offlineQueueFileName('o1', 's1')));
      expect(await store.persistQueue(old), isFalse,
          reason: 'a dropped state is never written');
    });

    test(
        'a key read that began before an erase is discarded: the write of '
        'the new pairing gets its own key and is saved', () async {
      final keys = FlakyKeys();
      final files = MemoryOfflineFiles();
      final store = OfflineStore(files: files, keys: keys);
      QueuedScan rec(String id) => QueuedScan(
          seq: 0,
          record: {'scan_id': id, 'kind': 'entry'},
          sessionId: 's',
          phoneAdmitted: true);
      final old = await store.state('o1', 's1');
      final gate = keys.readGate = Completer<void>();
      old.queue.add(rec('old'));
      final oldWrite = store.persistQueue(old); // its key read is slow
      await Future<void>.delayed(Duration.zero);
      await store.eraseOrg('o1'); // disconnected, then paired again
      final fresh = await store.state('o1', 's2');
      fresh.queue.add(rec('new'));
      final newWrite = store.persistQueue(fresh);
      await Future<void>.delayed(const Duration(milliseconds: 10));
      gate.complete();
      expect(await oldWrite, isFalse, reason: 'erased: not on disk');
      expect(await newWrite, isTrue);
      expect(files.files.keys, [offlineQueueFileName('o1', 's2')]);
      final again =
          await OfflineStore(files: files, keys: keys).state('o1', 's2');
      expect(again.queue.single.scanId, 'new');
    });
  });

  group('7: names and old copies at the start', () {
    test(
        'names are erased for a session that was never opened, and a copy '
        'long past its term goes (the queue stays)', () async {
      final r = Rig();
      r.server
        ..namesIncluded = true
        ..namesEraseAt = _t0.add(const Duration(hours: 2));
      await r.ready(tickets: [tk('t1', holder: 'Jane Doe')]);
      await offline(r, 'CODE-t1');
      await r.engine.idle;
      // The old process cannot write back into the restarted one's files.
      r.engine.dispose();
      r.phone = _t0.add(const Duration(hours: 3));
      final app = restart(r);
      await app.engine.start();
      await app.engine.idle;
      final s =
          await OfflineStore(files: r.files, keys: r.keys).state('o1', 's1');
      expect(s.copy!.tickets['t1']!.holderName, isNull);
      expect(s.copy!.namesIncluded, isFalse);
      app.engine.dispose();

      r.phone = _t0.add(const Duration(hours: 12 + 49));
      final later = restart(r);
      await later.engine.start();
      await later.engine.idle;
      expect(r.files.files.keys, [offlineQueueFileName('o1', 's1')]);
      expect(await later.engine.unsynced('o1'), 1);
      later.engine.dispose();
      await r.close();
    });
  });

  group('8: matching as the server does', () {
    test('00123456789012 and 123456789012: the ticket the server would pick',
        () {
      final i = CopyIndex()
        ..addCode(
            const CodeHit('long', '00123456789012', CodeSource.barcode, false))
        ..addCode(
            const CodeHit('short', '123456789012', CodeSource.barcode, false));
      // read 0123456789012: candidates 0123456789012 and 123456789012
      expect(i.find('0123456789012')?.ticketId, 'short');
      // read 00123456789012: candidates 00123456789012 and 0123456789012
      expect(i.find('00123456789012')?.ticketId, 'long');
      // read 123456789012: candidates 123456789012 and 0123456789012
      expect(i.find('123456789012')?.ticketId, 'short');
    });

    test(
        'a revoked barcode wins over a later source (red cancelled); qr is '
        'exact, human only for 8 Crockford characters', () {
      final i = CopyIndex()
        ..addCode(const CodeHit('old', 'X1', CodeSource.barcode, true))
        ..addCode(const CodeHit('new', 'X1', CodeSource.number, false))
        ..addCode(const CodeHit('q', '0123456789012', CodeSource.qr, false))
        ..addCode(const CodeHit('h', 'M7KT2QV9', CodeSource.human, false));
      expect(i.find('X1')?.ticketId, 'old');
      expect(i.find('X1')?.revoked, isTrue);
      expect(i.find('123456789012'), isNull, reason: 'qr has no second form');
      expect(i.find('m7kt-2qv9')?.ticketId, 'h');
      expect(i.find('M7KT 2QV9 ')?.ticketId, 'h');
      expect(normalizeHuman('M7KT2QV'), isNull);
      expect(i.find('M7KT\u00012QV9'), isNull, reason: 'a control character');
    });
  });

  group('9: late answers', () {
    test('the phone refused, the server admitted: a notice', () async {
      final r = await Rig().ready(tickets: [
        tk('t1', enteredAt: _t0, inside: true),
      ]);
      final res = await offline(r, 'CODE-t1');
      expect(res.verdict, ScanVerdict.refused);
      r.server.scanResult = (rec) => {
            'scan_id': rec['scan_id'],
            'kind': 'entry',
            'verdict': 'admitted',
            'marked': false,
          };
      final notices = <SyncNotice>[];
      final sub = r.engine.notices.listen(notices.add);
      await r.engine.uploadOrg('o1');
      await Future<void>.delayed(Duration.zero);
      expect(notices, hasLength(1));
      expect(notices.single.phoneAdmitted, isFalse);
      expect(notices.single.serverAdmitted, isTrue);
      await sub.cancel();
      await r.close();
    });
  });

  group('10: uploads with no scan screen', () {
    test('at the start, on resume and when the link comes back', () async {
      final r = await Rig().ready(tickets: [tk('t1')]);
      Future<void> queueOne(String id) => r.engine.enqueue(
          'o1',
          's1',
          {
            'scan_id': id,
            'kind': 'entry',
            'session_ids': ['s1'],
            'code': 'X',
            'scanned_at': _t0.toIso8601String(),
          },
          verdict: 'refused');
      await queueOne('a');
      final u = OfflineUploader(
          engine: r.engine, client: r.client, observeLifecycle: false);
      u.start();
      await Future<void>.delayed(const Duration(milliseconds: 50));
      expect(await r.engine.unsynced('o1'), 0, reason: 'at the start');

      await queueOne('b');
      u.didChangeAppLifecycleState(AppLifecycleState.paused);
      u.didChangeAppLifecycleState(AppLifecycleState.resumed);
      await Future<void>.delayed(const Duration(milliseconds: 50));
      expect(await r.engine.unsynced('o1'), 0, reason: 'on resume');

      r.server.offline = true;
      await queueOne('c');
      try {
        await r.client.authed('GET', '/v1/scanner-app/sessions/s1');
      } catch (_) {}
      r.server.offline = false;
      await r.client.authed('GET', '/v1/scanner-app/sessions/s1');
      await Future<void>.delayed(const Duration(milliseconds: 50));
      expect(await r.engine.unsynced('o1'), 0, reason: 'link back');
      u.dispose();
      await r.close();
    });
  });
}
