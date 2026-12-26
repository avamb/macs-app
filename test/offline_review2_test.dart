// Second review of the offline engine (items A-J). Each test fails without
// the fix it names.
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:arenasoldout_macs/data/api_repositories.dart';
import 'package:arenasoldout_macs/domain/models.dart';
import 'package:arenasoldout_macs/offline/crypto.dart';
import 'package:arenasoldout_macs/offline/engine.dart';
import 'package:arenasoldout_macs/offline/store.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;

import 'offline_review_test.dart' show offline, restart, statefulScans;
import 'offline_test.dart' show Rig, tk;

final _t0 = DateTime.utc(2026, 12, 5, 17);

/// A kept clock offset whose read waits for [gate].
class GatedClockStore implements ClockOffsetStore {
  GatedClockStore(this.sample);
  final ClockSample? sample;
  final gate = Completer<void>();
  @override
  Future<ClockSample?> read() async {
    await gate.future;
    return sample;
  }

  @override
  Future<void> write(ClockSample s) async {}
}

Map<String, dynamic> _pairAnswer() => {
      'access_token': 'a2',
      'access_expires_at': _t0.add(const Duration(days: 1)).toIso8601String(),
      'refresh_token': 'r2',
      'me': {
        'device': {'id': 'd2'},
        'organization': {'id': 'o1', 'name': 'Org'},
      },
    };

Future<void> _queueOne(OfflineEngine e, String id) => e.enqueue(
    'o1',
    's1',
    {
      'scan_id': id,
      'kind': 'entry',
      'session_ids': ['s1'],
      'code': 'C-$id',
      'scanned_at': _t0.toIso8601String(),
    },
    verdict: 'refused');

void main() {
  for (final status in [403, 404]) {
    test('temporary response $status retains original IDs', () async {
      final r = await Rig().ready(tickets: [tk('t1')]);
      addTearDown(r.close);
      await _queueOne(r.engine, 'a');
      await _queueOne(r.engine, 'b');
      r.server
        ..alternateBody = '<html>Unavailable</html>'
        ..scansStatus = status
        ..scansFailTimes = 1;
      await r.engine.uploadOrg('o1');
      expect(await r.engine.unsynced('o1'), 2);
      expect(await r.engine.notAccepted('o1'), 0);
      await r.engine.uploadOrg('o1');
      expect(r.server.scanBatches.last.map((v) => v['scan_id']), ['a', 'b']);
    });
  }
  test('queue upgrade preserves definitive responses', () {
    final state = SessionState('o1', 's1');
    state.applyQueueJson({
      'rejected': [
        for (final reason in ['unknown', 'scanner_app.pass_closed'])
          RejectedScan(
                  record: {'scan_id': reason, 'kind': 'entry'},
                  reason: reason,
                  at: _t0)
              .toJson()
      ]
    });
    expect(state.queue.single.scanId, 'unknown');
    expect(state.rejected.single.reason, 'scanner_app.pass_closed');
  });

  group('A: an undo waits for the server', () {
    test(
        'offline undo, then the server refuses it: the ticket stays red '
        'offline the whole time, and a notice says so', () async {
      final r = await Rig().ready(tickets: [tk('t1')]);
      r.server.scanResult = (rec) => rec['kind'] == 'undo'
          ? {
              'scan_id': rec['scan_id'],
              'kind': 'undo',
              'verdict': 'refused',
              'reason': 'undo_too_late',
            }
          : {
              'scan_id': rec['scan_id'],
              'kind': rec['kind'],
              'verdict': 'admitted',
              'marked': true,
              'ticket': {'ticket_id': 't1', 'number': 'N-t1'},
            };
      final entry = await offline(r, 'CODE-t1');
      await r.engine.uploadOrg('o1'); // the entry is on the server
      r.server.offline = true;
      await r.repo.undoLast('s1', entry.scanId!);
      expect((await r.repo.submit('s1', 'CODE-t1')).reason,
          RefusalReason.alreadyUsed,
          reason: 'the undo is not accepted yet');
      final notices = <SyncNotice>[];
      final sub = r.engine.notices.listen(notices.add);
      r.server.offline = false;
      await r.engine.uploadOrg('o1');
      await Future<void>.delayed(Duration.zero);
      expect(notices.where((n) => n.undoRefused), hasLength(1));
      expect((await offline(r, 'CODE-t1')).reason, RefusalReason.alreadyUsed);
      expect(r.copy.tickets['t1']!.enteredAt, isNull,
          reason: 'the copy holds only what the server sent');
      await sub.cancel();
      await r.close();
    });

    test('an accepted online undo lets the ticket in again offline', () async {
      final r = await Rig().ready(tickets: [tk('t1')]);
      statefulScans(r);
      final a = await r.repo.submit('s1', 'CODE-t1');
      expect(a.verdict, ScanVerdict.admitted);
      await r.repo.undoLast('s1', a.scanId!);
      expect((await offline(r, 'CODE-t1')).verdict, ScanVerdict.admitted);
      await r.close();
    });
  });

  group('B: a yellow the controller let in', () {
    test(
        'the same code again offline is red; online the queue goes up '
        'before the question', () async {
      final r = await Rig().ready(tickets: [tk('t1')]);
      final y = await offline(r, 'NOPE');
      expect(y.verdict, ScanVerdict.needsDecision);
      r.server.offline = true;
      await r.repo.decide('s1', 'NOPE', admit: true);
      final again = await r.repo.submit('s1', 'NOPE');
      expect(again.verdict, ScanVerdict.refused);
      expect(again.reason, RefusalReason.alreadyUsed);
      r.server.offline = false;
      statefulScans(r);
      await r.repo.submit('s1', 'NOPE');
      final batches = r.server.scanBatches;
      final question =
          batches.indexWhere((b) => b.any((x) => !x.containsKey('offline')));
      final override =
          batches.indexWhere((b) => b.any((x) => x['kind'] == 'override'));
      expect(override, greaterThanOrEqualTo(0));
      expect(question == -1 || override < question, isTrue,
          reason: 'never a question before the admit went up');
      await r.close();
    });
  });

  group('C: a yellow the server let in later', () {
    test('a notice that the server admitted', () async {
      final r = Rig(decisionTimeout: const Duration(milliseconds: 40));
      await r.ready(tickets: [tk('t1')]);
      r.server
        ..scanDelay = const Duration(milliseconds: 300)
        ..scanResult = (rec) => {
              'scan_id': rec['scan_id'],
              'kind': 'entry',
              'verdict': 'admitted',
              'marked': true,
              'ticket': {'ticket_id': 'tx', 'number': 'N-x'},
            };
      final notices = <SyncNotice>[];
      final sub = r.engine.notices.listen(notices.add);
      final y = await r.repo.submit('s1', 'NOPE');
      expect(y.verdict, ScanVerdict.needsDecision);
      await Future<void>.delayed(const Duration(milliseconds: 500));
      expect(notices, hasLength(1));
      expect(notices.single.scanId, y.scanId);
      expect(notices.single.phoneAdmitted, isFalse);
      expect(notices.single.serverAdmitted, isTrue);
      r.server.scanDelay = Duration.zero;
      expect((await offline(r, 'NOPE')).reason, RefusalReason.alreadyUsed,
          reason: 'the server let this code in for this phone');
      await sub.cancel();
      await r.close();
    });
  });

  group('D: the clock after a restart', () {
    test('a kept offset counts only when recent and not from the future',
        () async {
      final now = _t0;
      Future<bool> syncedWith(Duration age) async {
        final store = MemoryClockOffsetStore()
          ..sample = ClockSample(const Duration(hours: 1), now.subtract(age));
        final c = ServerClock(store: store, now: () => now);
        await c.restore();
        return c.synced;
      }

      expect(await syncedWith(const Duration(hours: 1)), isTrue);
      expect(await syncedWith(const Duration(hours: 13)), isFalse,
          reason: 'older than a copy lives');
      expect(await syncedWith(const Duration(minutes: -10)), isFalse,
          reason: 'measured in the future: the clock went back');
    });

    test('a wall clock moved against the time that passed drops the offset',
        () {
      var now = _t0;
      var elapsed = Duration.zero;
      final c = ServerClock(now: () => now, elapsed: () => elapsed);
      c.observe(_t0.add(const Duration(hours: 1)), receivedAt: _t0);
      now = now.add(const Duration(minutes: 30));
      elapsed += const Duration(minutes: 30);
      expect(c.synced, isTrue);
      now = now.add(const Duration(hours: 3)); // set by hand
      elapsed += const Duration(seconds: 5);
      expect(c.synced, isFalse);
    });

    test('the start-up cleanup waits for the kept offset', () async {
      final r = Rig();
      r.server
        ..namesIncluded = true
        ..namesEraseAt = _t0.add(const Duration(hours: 2));
      await r.ready(tickets: [tk('t1', holder: 'Jane Doe')]);
      await r.engine.idle;
      r.phone = _t0.add(const Duration(hours: 1));
      // the server is 2 h ahead of this phone: names are due on its clock
      final kept =
          GatedClockStore(ClockSample(const Duration(hours: 2), r.phone));
      final app =
          restart(r, clock: ServerClock(store: kept, now: () => r.phone));
      final started = app.engine.start();
      await Future<void>.delayed(const Duration(milliseconds: 20));
      kept.gate.complete();
      await started;
      await app.engine.idle;
      final s =
          await OfflineStore(files: r.files, keys: r.keys).state('o1', 's1');
      expect(s.copy!.tickets['t1']!.holderName, isNull);
      app.engine.dispose();
      await r.close();
    });
  });

  group('E: never a new key over sealed files', () {
    test(
        'the keystore answers "no key" while files exist: yellow, the files '
        'stay where they are, no key is made', () async {
      final r = await Rig().ready(tickets: [tk('t1')]);
      await offline(r, 'CODE-t1');
      await r.engine.idle;
      final before = Map.of(r.files.files);
      final empty = MemoryOfflineKeyStore();
      final app = restart(r, keys: empty);
      final res = await offline(r, 'CODE-t1', repo: app.repo);
      expect(res.verdict, ScanVerdict.needsDecision);
      await app.engine.idle;
      expect(empty.keys, isEmpty, reason: 'no new key over the old files');
      expect(r.files.files.keys, unorderedEquals(before.keys));
      for (final e in before.entries) {
        expect(r.files.files[e.key], e.value);
      }
      app.engine.dispose();
      await r.close();
    });

    test('a queue file set aside is counted for the screen', () async {
      final r = await Rig().ready(tickets: [tk('t1')]);
      await offline(r, 'CODE-t1');
      await r.engine.idle;
      final qn = offlineQueueFileName('o1', 's1');
      final bad = List<int>.of(r.files.files[qn]!);
      bad[bad.length ~/ 2] ^= 1;
      r.files.files[qn] = bad;
      final app = restart(r);
      expect((await app.repo.status('s1')).setAside, 1);
      app.engine.dispose();
      await r.close();
    });
  });

  group('G: leftovers go too', () {
    test(
        'at names_erase_at the copy\'s .tmp and set-aside copies are '
        'deleted; a set-aside queue file stays', () async {
      final r = Rig();
      r.server
        ..namesIncluded = true
        ..namesEraseAt = _t0.add(const Duration(hours: 2));
      await r.ready(tickets: [tk('t1', holder: 'Jane Doe')]);
      await r.engine.idle;
      final cn = offlineFileName('o1', 's1');
      final qn = offlineQueueFileName('o1', 's1');
      r.files.files['$cn.tmp'] = [1, 2, 3];
      r.files.files['$cn.17.bad'] = [4, 5, 6];
      r.files.files['$qn.18.bad'] = [7, 8, 9];
      r.phone = _t0.add(const Duration(hours: 3));
      await r.engine.open('o1', 's1');
      await r.engine.idle;
      await Future<void>.delayed(const Duration(milliseconds: 10));
      expect(r.files.files.containsKey('$cn.tmp'), isFalse);
      expect(r.files.files.containsKey('$cn.17.bad'), isFalse);
      expect(r.files.files.containsKey('$qn.18.bad'), isTrue);
      await r.close();
    });

    test('an erase deletes .tmp leftovers on disk', () async {
      final dir = await Directory.systemTemp.createTemp('offline_erase_');
      addTearDown(() => dir.delete(recursive: true));
      final files = DirOfflineFiles(() async => dir);
      final store = OfflineStore(files: files, keys: MemoryOfflineKeyStore());
      await files.write('o1__s1.queue', [1]);
      File('${dir.path}${Platform.pathSeparator}o1__s1.sealed.tmp')
          .writeAsBytesSync([2]);
      await store.eraseOrg('o1');
      expect(dir.listSync(), isEmpty);
    });
  });

  group('H: a closed pass with nothing left to upload', () {
    test('the tokens go, and with them the notices and not-accepted list',
        () async {
      final r = await Rig().ready(tickets: [tk('t1')]);
      await offline(r, 'CODE-t1');
      final wiped = <String>[];
      r.engine.onWiped = wiped.add;
      r.server.changesErrors
          .add(r.server.error(403, 'scanner_app.pass_closed'));
      await r.engine.syncSession('o1', 's1');
      await r.engine.idle;
      expect(r.server.scanBatches.last, hasLength(1), reason: 'uploaded first');
      expect(r.client.state.orgs.containsKey('o1'), isFalse);
      expect(wiped, ['o1']);
      expect(r.files.files, isEmpty);
      expect(r.keys.keys, isEmpty);
      await r.close();
    });

    test('a queue that could not go up keeps the tokens', () async {
      final r = await Rig().ready(tickets: [tk('t1')]);
      await offline(r, 'CODE-t1');
      r.server
        ..scansFailTimes = 10
        ..changesErrors.add(r.server.error(403, 'scanner_app.pass_closed'));
      await r.engine.syncSession('o1', 's1');
      expect(r.client.state.orgs.containsKey('o1'), isTrue);
      await r.close();
    });
  });

  group('I: refusals of a whole batch', () {
    for (final status in [403, 404, 400]) {
      test('$status on a batch of two: both set aside, never sent again',
          () async {
        final r = await Rig().ready(tickets: [tk('t1')]);
        await _queueOne(r.engine, 'a');
        await _queueOne(r.engine, 'b');
        r.server
          ..scansStatus = status
          ..scansCode = 'scanner_app.something'
          ..scansFailTimes = 1;
        await r.engine.uploadOrg('o1');
        expect(await r.engine.unsynced('o1'), 0);
        expect(await r.engine.notAccepted('o1'), 2);
        final sent = r.server.scanBatches.length;
        await r.engine.uploadOrg('o1');
        expect(r.server.scanBatches.length, sent);
        await r.close();
      });
    }
  });

  group('J: an erase clears the upload hold', () {
    test('a 429 of the old device does not hold the new one back', () async {
      final r = await Rig().ready(tickets: [tk('t1')]);
      await _queueOne(r.engine, 'a');
      r.server
        ..scansStatus = 429
        ..scansFailTimes = 1;
      await r.engine.uploadOrg('o1');
      expect(await r.engine.unsynced('o1'), 1, reason: 'held for 60 s');
      r.server.extra = (req) async => req.url.path == '/v1/scanner-app/pair'
          ? http.Response(jsonEncode(_pairAnswer()), 200,
              headers: {'content-type': 'application/json'})
          : null;
      await r.client.addDevice(_pairAnswer());
      await r.engine.idle;
      await _queueOne(r.engine, 'b');
      final sent = r.server.scanBatches.length;
      await r.engine.uploadOrg('o1');
      expect(r.server.scanBatches.length, sent + 1);
      expect(await r.engine.unsynced('o1'), 0);
      await r.close();
    });
  });
}
