// Third review of the offline engine (C13: P1-1, P1-2, P2-1, P2-2). Each
// test fails without the fix it names.
import 'dart:io';

import 'package:arenasoldout_macs/data/api_repositories.dart';
import 'package:arenasoldout_macs/data/repositories.dart';
import 'package:arenasoldout_macs/domain/models.dart';
import 'package:arenasoldout_macs/offline/crypto.dart';
import 'package:arenasoldout_macs/offline/engine.dart';
import 'package:arenasoldout_macs/offline/store.dart';
import 'package:arenasoldout_macs/offline/sync.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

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

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('P1-1: no green before the entry is on disk', () {
    test(
        'the queue file cannot be written: the admitting scan is not green, '
        'and nothing of it is left in memory or after a restart', () async {
      final r = await Rig().ready(tickets: [tk('t1')]);
      r.files.failQueueWrites = true;
      final res = await offline(r, 'CODE-t1');
      expect(res.verdict, isNot(ScanVerdict.admitted));
      expect(res.verdict, ScanVerdict.refused);
      expect(res.reason, RefusalReason.notRecorded);
      expect(res.decidedByPhone, isTrue);
      expect(await r.engine.unsynced('o1'), 0);
      expect(r.store.peek('o1', 's1')!.overlay, isEmpty,
          reason: 'the entry was taken back out');
      expect(r.repo.lastAdmission('s1'), isNull, reason: 'nothing to undo');

      // The storage works again: the next write must not bring it back.
      r.files.failQueueWrites = false;
      await r.engine.idle;
      expect(
          r.files.files.containsKey(offlineQueueFileName('o1', 's1')), isFalse);
      final app = restart(r);
      expect(await app.engine.unsynced('o1'), 0);
      expect((await offline(r, 'CODE-t1', repo: app.repo)).verdict,
          ScanVerdict.admitted,
          reason: 'nobody went in on the failed scan');
      app.engine.dispose();
      await r.close();
    });

    test(
        'a yellow while the disk fails keeps the current behaviour: kept in '
        'memory and a notice', () async {
      final r = await Rig().ready(tickets: [tk('t1')]);
      final notices = <SyncNotice>[];
      final sub = r.engine.notices.listen(notices.add);
      r.files.failQueueWrites = true;
      final y = await offline(r, 'NOPE');
      expect(y.verdict, ScanVerdict.needsDecision);
      expect(await r.engine.unsynced('o1'), 1);
      await Future<void>.delayed(Duration.zero);
      expect(notices.single.saveFailed, isTrue);
      r.files.failQueueWrites = false;
      await sub.cancel();
      await r.close();
    });
  });

  group('P1-2: a closed pass keeps the records the server did not accept', () {
    test(
        'the tokens, files and key stay until the person deletes them; '
        'then the close finishes', () async {
      final r = await Rig().ready(tickets: [tk('t1')]);
      await _queueRefused(r.engine, 'a');
      final wiped = <String>[];
      r.engine.onWiped = wiped.add;
      r.server
        ..scansStatus = 400
        ..scansCode = 'scanner_app.something'
        ..scansFailTimes = 1
        ..changesErrors.add(r.server.error(403, 'scanner_app.pass_closed'));
      await r.engine.syncSession('o1', 's1');
      await r.engine.idle;
      expect(r.client.state.orgs.containsKey('o1'), isTrue,
          reason: 'client.forget is never called while records wait');
      expect(wiped, isEmpty);
      expect(r.keys.keys, isNotEmpty);
      expect(await r.engine.notAccepted('o1'), 1);
      final list = await r.engine.notAcceptedList('o1');
      expect(list.single.scanId, 'a');
      expect(list.single.reason, 'scanner_app.something');
      expect(list.single.phoneVerdict, PhoneVerdict.refused);
      expect(list.single.at, _t0);

      // a second close (the next 403) still keeps them
      await r.engine.closeOrg('o1');
      expect(r.client.state.orgs.containsKey('o1'), isTrue);

      // they survive a restart too
      final app = restart(r);
      expect(await app.engine.notAccepted('o1'), 1);
      app.engine.dispose();

      // the person deletes them: now the closed pass lets go
      await r.repo.clearNotAccepted(['a'], passClosed: true);
      await r.engine.idle;
      expect(r.client.state.orgs.containsKey('o1'), isFalse);
      expect(wiped, ['o1']);
      expect(r.files.files, isEmpty);
      expect(r.keys.keys, isEmpty);
      await r.close();
    });

    test('on an open pass, deleting them erases nothing else', () async {
      final r = await Rig().ready(tickets: [tk('t1')]);
      await _queueRefused(r.engine, 'a');
      r.server
        ..scansStatus = 400
        ..scansCode = 'scanner_app.something'
        ..scansFailTimes = 1;
      await r.engine.uploadOrg('o1');
      expect((await r.repo.notAcceptedScans()).single.scanId, 'a');
      await r.repo.clearNotAccepted(['a'], passClosed: false);
      await r.engine.idle;
      expect(await r.engine.notAccepted('o1'), 0);
      expect(r.client.state.orgs.containsKey('o1'), isTrue);
      expect(r.files.files.keys, contains(offlineFileName('o1', 's1')),
          reason: 'the copy stays');
      await r.close();
    });
  });

  group('P2-1: names follow the clock state', () {
    test(
        'server time recovers: names are erased at once, in memory '
        'and on disk', () async {
      var wall = _t0;
      var elapsed = Duration.zero;
      final r = Rig();
      r.server
        ..namesIncluded = true
        ..namesEraseAt = _t0.add(const Duration(hours: 2));
      await r.client.init();
      r.server.tickets = [tk('t1', holder: 'Jane Doe')];
      final c = ServerClock(now: () => wall, elapsed: () => elapsed);
      final e = OfflineEngine(
          client: r.client,
          store: r.store,
          clock: c,
          now: () => r.phone,
          downloader: CopyDownloader(r.client));
      await e.syncSession('o1', 's1');
      expect(r.copy.tickets['t1']!.holderName, 'Jane Doe');
      // set back by hand: the planned 2 h would now run against a wrong clock
      wall = wall.add(const Duration(minutes: 5));
      elapsed += const Duration(seconds: 5);
      expect(c.synced, isFalse); // whoever reads the clock next notices
      expect(r.copy.tickets['t1']!.holderName, isNull);
      expect(r.copy.namesIncluded, isFalse);
      await e.idle;
      final s =
          await OfflineStore(files: r.files, keys: r.keys).state('o1', 's1');
      expect(s.copy!.tickets['t1']!.holderName, isNull);
      r.phone = wall;
      c.observe(wall, receivedAt: wall);
      await e.syncSession('o1', 's1');
      expect(r.copy.tickets['t1']!.holderName, 'Jane Doe');
      e.dispose();
      await r.close();
    });

    test(
        'the wall clock moves by hand: names are erased at once, in memory '
        'and on disk', () async {
      var wall = _t0;
      var elapsed = Duration.zero;
      final r = Rig();
      r.server
        ..namesIncluded = true
        ..namesEraseAt = _t0.add(const Duration(hours: 2));
      await r.client.init();
      r.server.tickets = [tk('t1', holder: 'Jane Doe')];
      final c = ServerClock(now: () => wall, elapsed: () => elapsed);
      final e = OfflineEngine(
          client: r.client,
          store: r.store,
          clock: c,
          now: () => r.phone,
          downloader: CopyDownloader(r.client));
      await e.syncSession('o1', 's1');
      expect(r.copy.tickets['t1']!.holderName, 'Jane Doe');
      // set back by hand: the planned 2 h would now run against a wrong clock
      wall = wall.subtract(const Duration(hours: 3));
      elapsed += const Duration(seconds: 5);
      expect(c.synced, isFalse); // whoever reads the clock next notices
      expect(r.copy.tickets['t1']!.holderName, isNull);
      expect(r.copy.namesIncluded, isFalse);
      await e.idle;
      final s =
          await OfflineStore(files: r.files, keys: r.keys).state('o1', 's1');
      expect(s.copy!.tickets['t1']!.holderName, isNull);
      e.dispose();
      await r.close();
    });

    test(
        'a kept offset too old to trust: names go at the start, before '
        'their time by the phone', () async {
      final r = Rig();
      r.server
        ..namesIncluded = true
        ..namesEraseAt = _t0.add(const Duration(hours: 2));
      await r.ready(tickets: [tk('t1', holder: 'Jane Doe')]);
      await r.engine.idle;
      r.phone = _t0.add(const Duration(hours: 1));
      final kept = MemoryClockOffsetStore()
        ..sample = ClockSample(
            Duration.zero, r.phone.subtract(const Duration(hours: 13)));
      final app =
          restart(r, clock: ServerClock(store: kept, now: () => r.phone));
      await app.engine.start();
      await app.engine.idle;
      final s =
          await OfflineStore(files: r.files, keys: r.keys).state('o1', 's1');
      expect(s.copy!.tickets['t1']!.holderName, isNull);
      app.engine.dispose();
      await r.close();
    });

    test('a new offset re-plans the names timer', () async {
      final r = Rig();
      r.server
        ..namesIncluded = true
        ..namesEraseAt = _t0.add(const Duration(hours: 2));
      await r.client.init();
      r.server.tickets = [tk('t1', holder: 'Jane Doe')];
      final c = ServerClock();
      final e = OfflineEngine(
          client: r.client,
          store: r.store,
          clock: c,
          now: () => r.phone,
          downloader: CopyDownloader(r.client));
      await e.syncSession('o1', 's1');
      expect(r.copy.tickets['t1']!.holderName, 'Jane Doe');
      // The server's clock turns out to be almost 2 h ahead: the names are
      // due in 100 ms, not in 2 h.
      c.observe(
          _t0
              .add(const Duration(hours: 2))
              .subtract(const Duration(milliseconds: 100)),
          receivedAt: r.phone);
      r.phone = r.phone.add(const Duration(milliseconds: 400)); // time passes
      await Future<void>.delayed(const Duration(milliseconds: 400));
      expect(r.copy.tickets['t1']!.holderName, isNull);
      await e.idle;
      e.dispose();
      await r.close();
    });
  });

  group('P2-2: iOS without the backup exclusion keeps no offline copy', () {
    const channel = MethodChannel('arenasoldout/backup');
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

    Future<({Directory dir, DirOfflineFiles files})> iosFiles(
        Future<Object?> Function(MethodCall)? handler) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
      addTearDown(() => debugDefaultTargetPlatformOverride = null);
      messenger.setMockMethodCallHandler(channel, handler);
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
      final dir = await Directory.systemTemp.createTemp('offline_ios_');
      addTearDown(() => dir.delete(recursive: true));
      return (
        dir: dir,
        files: DirOfflineFiles(() async => dir, onCreated: excludeFromBackup)
      );
    }

    final failures = <String, Future<Object?> Function(MethodCall)?>{
      'no channel (MissingPluginException)': null,
      'PlatformException': (_) async => throw PlatformException(code: 'backup'),
      'answer false': (_) async => false,
      'answer null (old native code)': (_) async => null,
    };
    for (final f in failures.entries) {
      test(
          '${f.key}: nothing written, online scanning works, the status '
          'says offline mode is off', () async {
        final (:dir, :files) = await iosFiles(f.value);
        final r = Rig();
        await r.client.init();
        r.server.tickets = [tk('t1')];
        final clock = ServerClock();
        final e = OfflineEngine(
          client: r.client,
          store: OfflineStore(files: files, keys: MemoryOfflineKeyStore()),
          clock: clock,
          now: () => r.phone,
          downloader: CopyDownloader(r.client),
          storageCheck: files.prepare,
        );
        final repo = ApiScanRepository(r.client,
            clock: clock, now: () => r.phone, offline: e);
        await e.syncSession('o1', 's1');
        await e.attach('o1', 's1');
        expect(r.server.where('/copy'), isEmpty, reason: 'no copy fetched');
        expect(await e.hasUsableCopy('o1', 's1'), isFalse);

        expect(
            (await repo.submit('s1', 'CODE-t1')).verdict, ScanVerdict.admitted,
            reason: 'online scanning keeps working');
        r.server.offline = true;
        await expectLater(repo.submit('s1', 'CODE-t2'),
            throwsA(isA<ScanNotConfirmedException>()),
            reason: 'the phone decides nothing by itself');
        r.server.offline = false;

        final st = await repo.status('s1');
        expect(st.offlineOff, isTrue);
        await e.idle;
        expect(dir.listSync(), isEmpty, reason: 'no copy, no queue, no key');
        await expectLater(
            files.write('x', [1]), throwsA(isA<OfflineStorageRefused>()));
        e.dispose();
        repo.dispose();
        await r.close();
      });
    }

    test('the mark confirmed: the copy is kept as before', () async {
      final (:dir, :files) = await iosFiles((_) async => true);
      final r = Rig();
      await r.client.init();
      r.server.tickets = [tk('t1')];
      final e = OfflineEngine(
        client: r.client,
        store: OfflineStore(files: files, keys: MemoryOfflineKeyStore()),
        clock: ServerClock(),
        now: () => r.phone,
        downloader: CopyDownloader(r.client),
        storageCheck: files.prepare,
      );
      await e.syncSession('o1', 's1');
      await e.idle;
      expect(await e.hasUsableCopy('o1', 's1'), isTrue);
      expect(dir.listSync().map((x) => x.uri.pathSegments.last),
          contains(offlineFileName('o1', 's1')));
      e.dispose();
      await r.close();
    });
  });
}
