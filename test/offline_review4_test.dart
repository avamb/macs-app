// Fourth review of the offline engine (round 4 of C13: P1-A, P2-A..D,
// P3-1, P3-4, P3-5). Each test fails without the fix it names.
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:arenasoldout_macs/data/api_repositories.dart';
import 'package:arenasoldout_macs/data/repositories.dart';
import 'package:arenasoldout_macs/domain/models.dart';
import 'package:arenasoldout_macs/offline/crypto.dart';
import 'package:arenasoldout_macs/offline/engine.dart';
import 'package:arenasoldout_macs/offline/store.dart';
import 'package:arenasoldout_macs/offline/sync.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;

import 'offline_review_test.dart' show offline, restart;
import 'offline_test.dart' show Rig, tk;

final _t0 = DateTime.utc(2026, 12, 5, 17);

Future<void> _queueRefused(OfflineEngine e, String id) => e.enqueue(
    'o1',
    's1',
    {
      'scan_id': id,
      'kind': 'entry',
      'session_ids': ['s1'],
      'code': 'C-$id',
      'scanned_at': _t0.toIso8601String(),
    },
    verdict: 'refused',
    reason: 'already_used');

/// Two records the server refused ('a', 'b'), kept as not accepted.
Future<Rig> _withRefused(List<String> ids) async {
  final r = await Rig().ready(tickets: [tk('t1')]);
  for (final id in ids) {
    await _queueRefused(r.engine, id);
  }
  r.server
    ..scansStatus = 400
    ..scansCode = 'scanner_app.something'
    ..scansFailTimes = 1;
  await r.engine.uploadOrg('o1');
  expect(await r.engine.notAccepted('o1'), ids.length);
  return r;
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

void main() {
  group('P1-A: an admit or an undo that is not on disk is not done', () {
    test(
        'admit on a yellow: throws, nothing is kept, the same code is '
        'yellow again (also after a restart)', () async {
      final r = await Rig().ready(tickets: [tk('t1')]);
      final y = await offline(r, 'NOPE');
      expect(y.verdict, ScanVerdict.needsDecision);
      expect(await r.engine.unsynced('o1'), 1);
      r.server.offline = true;
      r.files.failQueueWrites = true;
      await expectLater(r.repo.decide('s1', 'NOPE', admit: true),
          throwsA(isA<EntryNotRecordedException>()));
      expect(await r.engine.unsynced('o1'), 1, reason: 'only the yellow');
      expect(await r.engine.hasUnsentOwnEntry('o1', 's1', 'NOPE'), isFalse);
      r.files.failQueueWrites = false;
      await r.engine.idle;
      expect((await offline(r, 'NOPE')).verdict, ScanVerdict.needsDecision,
          reason: 'nobody was let in by that code');
      final app = restart(r);
      expect(await app.engine.unsynced('o1'), 2, reason: 'two yellows');
      expect(await app.engine.hasUnsentOwnEntry('o1', 's1', 'NOPE'), isFalse);
      app.engine.dispose();
      await r.close();
    });

    test(
        'undo of a queued entry: throws, the entry is not marked undone and '
        'still counts', () async {
      final r = await Rig().ready(tickets: [tk('t1')]);
      final entry = await offline(r, 'CODE-t1');
      expect(entry.verdict, ScanVerdict.admitted);
      r.server.offline = true;
      r.files.failQueueWrites = true;
      await expectLater(r.repo.undoLast('s1', entry.scanId!),
          throwsA(isA<EntryNotRecordedException>()));
      final q = r.engine.findQueued('o1', entry.scanId!)!;
      expect(q.undone, isFalse);
      final s = r.store.peek('o1', 's1')!;
      expect(s.queue, hasLength(1));
      expect(s.overlay.single.undoScanId, isNull,
          reason: 'no pending undo marker in memory only');
      expect(r.repo.lastAdmission('s1'), isNotNull,
          reason: 'the strip stays: the undo can be tried again');
      r.files.failQueueWrites = false;
      expect((await r.repo.submit('s1', 'CODE-t1')).reason,
          RefusalReason.alreadyUsed);
      await r.close();
    });
  });

  group('P2-A: a late server answer to a rolled-back scan still counts', () {
    test(
        'the server let the person in after the phone said "not recorded": '
        'a notice, and the ticket is inside offline', () async {
      final r = Rig(decisionTimeout: const Duration(milliseconds: 40));
      await r.ready(tickets: [tk('t1')]);
      r.server
        ..scanDelay = const Duration(milliseconds: 300)
        ..scanResult = (rec) => {
              'scan_id': rec['scan_id'],
              'kind': rec['kind'],
              'verdict': 'admitted',
              'marked': true,
              'ticket': {'ticket_id': 't1', 'number': 'N-t1'},
            };
      final notices = <SyncNotice>[];
      final sub = r.engine.notices.listen(notices.add);
      r.files.failQueueWrites = true;
      final res = await r.repo.submit('s1', 'CODE-t1');
      expect(res.reason, RefusalReason.notRecorded);
      r.files.failQueueWrites = false;
      await Future<void>.delayed(const Duration(milliseconds: 500));
      final late = notices.where((n) => n.scanId == res.scanId).toList();
      expect(late, hasLength(1));
      expect(late.single.phoneAdmitted, isFalse);
      expect(late.single.serverAdmitted, isTrue);
      r.server.scanDelay = Duration.zero;
      expect((await offline(r, 'CODE-t1')).reason, RefusalReason.alreadyUsed,
          reason: 'the server entry joined the overlay');
      await sub.cancel();
      await r.close();
    });
  });

  group('P2-B: pairing the same organization again', () {
    test('a concurrent listing cannot bypass the pending-scan confirmation',
        () async {
      final r = await Rig().ready(tickets: [tk('t1')]);
      addTearDown(r.close);
      await offline(r, 'CODE-t1');
      await r.engine.idle;
      final app = restart(r);
      addTearDown(app.engine.dispose);
      addTearDown(app.repo.dispose);
      final d =
          ApiDeviceRepository(r.client, platform: 'other', offline: app.engine);
      addTearDown(d.dispose);
      r.server.extra = (req) async => req.url.path == '/v1/scanner-app/pair'
          ? http.Response(jsonEncode(_pairAnswer()), 200,
              headers: {'content-type': 'application/json'})
          : null;

      final started = Completer<void>();
      final release = Completer<void>();
      r.files.beforeList = () async {
        r.files.beforeList = null;
        started.complete();
        await release.future;
      };
      final startup = app.engine.start();
      try {
        await started.future;
        final asked = <int>[];
        await expectLater(
          d.pairConfirming('ABCDEFGH', confirmUnsent: (n) async {
            asked.add(n);
            return false;
          }),
          throwsA(isA<PairException>()
              .having((e) => e.failure, 'failure', PairFailure.unsentKept)),
        );
        expect(asked, [1]);
        expect(r.client.state.orgs['o1']!.accessToken, 'a');
        expect(r.files.files, contains(offlineQueueFileName('o1', 's1')));
      } finally {
        release.complete();
        await startup;
      }
    });

    test(
        'records the server did not accept are counted and asked about; '
        '"no" keeps them', () async {
      final r = await _withRefused(['a']);
      r.server.extra = (req) async => req.url.path == '/v1/scanner-app/pair'
          ? http.Response(jsonEncode(_pairAnswer()), 200,
              headers: {'content-type': 'application/json'})
          : null;
      final d =
          ApiDeviceRepository(r.client, platform: 'other', offline: r.engine);
      final asked = <KeptScans>[];
      await expectLater(
          d.pairConfirming('ABCDEFGH', confirmKept: (k) async {
            asked.add(k);
            return false;
          }),
          throwsA(isA<PairException>()
              .having((e) => e.failure, 'failure', PairFailure.unsentKept)));
      expect(asked.single.notAccepted, 1);
      expect(await r.engine.notAccepted('o1'), 1, reason: 'kept');
      expect(r.client.state.orgs['o1']!.accessToken, 'a', reason: 'old device');

      await d.pairConfirming('ABCDEFGH', confirmKept: (k) async => true);
      await r.engine.idle;
      expect(r.client.state.orgs['o1']!.accessToken, 'a2');
      expect(await r.engine.notAccepted('o1'), 0);
      d.dispose();
      await r.close();
    });
  });

  group('a closed pass requires a complete queue check', () {
    test('a listing error keeps the pass until a retry can upload the queue',
        () async {
      final r = await Rig().ready(tickets: [tk('t1')]);
      addTearDown(r.close);
      await offline(r, 'CODE-t1');
      await r.engine.idle;
      final app = restart(r);
      addTearDown(app.engine.dispose);
      addTearDown(app.repo.dispose);
      final wiped = <String>[];
      app.engine.onWiped = wiped.add;

      r.files.failList = true;
      await app.engine.closeOrg('o1');
      await app.engine.idle;
      expect(wiped, isEmpty);
      expect(r.client.state.orgs, contains('o1'));
      expect(r.keys.keys, contains('o1'));
      expect(r.files.files, contains(offlineQueueFileName('o1', 's1')));

      r.files.failList = false;
      await app.engine.closeOrg('o1');
      await app.engine.idle;
      expect(r.server.scanBatches.single, hasLength(1));
      expect(wiped, ['o1']);
      expect(r.client.state.orgs, isNot(contains('o1')));
      expect(r.keys.keys, isEmpty);
      expect(r.files.files, isEmpty);
    });

    test('a concurrent startup still leaves the pending queue and pass intact',
        () async {
      final r = await Rig().ready(tickets: [tk('t1')]);
      addTearDown(r.close);
      await offline(r, 'CODE-t1');
      await r.engine.idle;
      final app = restart(r);
      addTearDown(app.engine.dispose);
      addTearDown(app.repo.dispose);
      final wiped = <String>[];
      app.engine.onWiped = wiped.add;
      r.server.offline = true;
      final started = Completer<void>();
      final release = Completer<void>();
      r.files.beforeList = () async {
        r.files.beforeList = null;
        started.complete();
        await release.future;
      };
      final startup = app.engine.start();
      try {
        await started.future;
        await app.engine.closeOrg('o1');
        await app.engine.idle;
        expect(wiped, isEmpty);
        expect(r.client.state.orgs, contains('o1'));
        expect(r.keys.keys, contains('o1'));
        expect(r.files.files, contains(offlineQueueFileName('o1', 's1')));
      } finally {
        release.complete();
        await startup;
      }
    });

    test('a corrupt queue keeps the pass before and after quarantine',
        () async {
      final r = Rig();
      addTearDown(r.close);
      await r.client.init();
      await r.keys.write('o1', Sealer().newKey());
      final queueName = offlineQueueFileName('o1', 's1');
      r.files.files[queueName] = [1, 2, 3];

      r.files.failQueueRenames = true;
      await r.engine.closeOrg('o1');
      await r.engine.idle;
      expect(r.client.state.orgs, contains('o1'));
      expect(r.keys.keys, contains('o1'));
      expect(r.files.files.keys.single, queueName);

      r.files.failQueueRenames = false;
      await r.engine.closeOrg('o1');
      await r.engine.idle;
      expect(r.client.state.orgs, contains('o1'));
      expect(r.keys.keys, contains('o1'));
      expect(r.files.files.keys.single, startsWith('$queueName.'));
      expect(r.files.files.keys.single, endsWith('.bad'));
      expect(await r.engine.setAsideQueues('o1'), 1);
    });
  });

  group('P2-C: only the records shown are deleted', () {
    test(
        'one refused after the screen was read stays, and keeps a closed '
        'pass connected', () async {
      final r = await _withRefused(['a', 'b']);
      await r.engine.clearNotAccepted('o1', scanIds: ['a'], closePass: true);
      await r.engine.idle;
      final left = await r.engine.notAcceptedList('o1');
      expect(left.single.scanId, 'b');
      expect(r.client.state.orgs.containsKey('o1'), isTrue);
      await r.close();
    });
  });

  group('P2-D: offline mode off with queue files of an earlier run', () {
    Future<({Directory dir, DirOfflineFiles files})> offFiles(
        {bool leftover = true}) async {
      final dir = await Directory.systemTemp.createTemp('offline_off_');
      addTearDown(() => dir.delete(recursive: true));
      if (leftover) {
        File('${dir.path}${Platform.pathSeparator}'
                '${offlineQueueFileName('o1', 's1')}')
            .writeAsBytesSync([1, 2, 3]);
      }
      return (
        dir: dir,
        files: DirOfflineFiles(() async => dir, onCreated: (_) async => false)
      );
    }

    ({OfflineEngine e, ApiScanRepository repo, ApiDeviceRepository dev}) build(
        Rig r, DirOfflineFiles files) {
      final clock = ServerClock();
      final e = OfflineEngine(
        client: r.client,
        store: OfflineStore(files: files, keys: MemoryOfflineKeyStore()),
        clock: clock,
        now: () => r.phone,
        downloader: CopyDownloader(r.client),
        storageCheck: files.prepare,
      );
      return (
        e: e,
        repo: ApiScanRepository(r.client,
            clock: clock, now: () => r.phone, offline: e),
        dev: ApiDeviceRepository(r.client, platform: 'other', offline: e),
      );
    }

    test(
        'the closed pass keeps its tokens; status, disconnect and re-pair '
        'count the files as not readable', () async {
      final (:dir, :files) = await offFiles();
      final r = Rig();
      await r.client.init();
      final x = build(r, files);
      expect(await x.e.usable, isFalse);
      await x.e.closeOrg('o1');
      expect(r.client.state.orgs.containsKey('o1'), isTrue);
      expect(dir.listSync(), hasLength(1), reason: 'the file stays');
      expect((await x.repo.status('s1')).unreadable, 1);
      final kept = (await x.dev.uploadBeforeUnpair()).kept;
      expect(kept.unreadable, 1);
      expect(kept.any, isTrue);
      x.e.dispose();
      x.repo.dispose();
      x.dev.dispose();
      await r.close();
    });

    test('without such files the closed pass lets go as before', () async {
      final (dir: _, :files) = await offFiles(leftover: false);
      final r = Rig();
      await r.client.init();
      final x = build(r, files);
      await x.e.closeOrg('o1');
      expect(r.client.state.orgs.containsKey('o1'), isFalse);
      x.e.dispose();
      x.repo.dispose();
      x.dev.dispose();
      await r.close();
    });
  });

  group('P3-1: an erased organization has nothing on disk', () {
    test('persistQueue of a state erased meanwhile is "not saved"', () async {
      final store = OfflineStore(
          files: MemoryOfflineFiles(), keys: MemoryOfflineKeyStore());
      final s = await store.state('o1', 's1');
      s.queue.add(QueuedScan(
          seq: 0,
          record: {'scan_id': 'x', 'kind': 'entry'},
          sessionId: 's1',
          phoneAdmitted: true));
      await store.eraseOrg('o1');
      expect(await store.persistQueue(s), isFalse);
    });
  });

  group('P3-4 / P3-5: the backup mark of the directory', () {
    test('a directory made again is marked again; a failed mark refuses it',
        () async {
      final base = await Directory.systemTemp.createTemp('offline_mark_');
      addTearDown(() => base.delete(recursive: true));
      final dir = Directory('${base.path}${Platform.pathSeparator}d');
      final answers = [true, false];
      var calls = 0;
      final files = DirOfflineFiles(() async => dir, onCreated: (_) async {
        calls++;
        return answers.removeAt(0);
      });
      await files.write('a', [1]);
      expect(calls, 1);
      dir.deleteSync(recursive: true);
      await expectLater(
          files.write('b', [2]), throwsA(isA<OfflineStorageRefused>()));
      expect(calls, 2, reason: 'marked again');
      expect(dir.listSync(), isEmpty);
    });

    test('an error of the check is not cached: the next use asks again',
        () async {
      final dir = await Directory.systemTemp.createTemp('offline_err_');
      addTearDown(() => dir.delete(recursive: true));
      var fail = true;
      final files = DirOfflineFiles(() async => dir, onCreated: (_) async {
        if (fail) throw const FileSystemException('busy');
        return true;
      });
      final r = Rig();
      await r.client.init();
      final e = OfflineEngine(
          client: r.client,
          store: OfflineStore(files: files, keys: MemoryOfflineKeyStore()),
          storageCheck: files.prepare);
      expect(await e.usable, isFalse);
      fail = false;
      expect(await e.usable, isTrue);
      e.dispose();
      await r.close();
    });
  });
}
