import 'dart:async';
import 'dart:convert';

import 'package:arenasoldout_macs/api/api_client.dart';
import 'package:arenasoldout_macs/api/api_exception.dart';
import 'package:arenasoldout_macs/api/token_store.dart';
import 'package:arenasoldout_macs/data/api_repositories.dart';
import 'package:arenasoldout_macs/data/repositories.dart';
import 'package:arenasoldout_macs/domain/models.dart';
import 'package:arenasoldout_macs/offline/crypto.dart';
import 'package:arenasoldout_macs/offline/engine.dart';
import 'package:arenasoldout_macs/offline/store.dart';
import 'package:arenasoldout_macs/offline/uploader.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import 'offline_review_test.dart' show restart;
import 'offline_test.dart' show Rig, tk;

class _RejectPassMarker extends MemoryTokenStore {
  @override
  Future<void> write(TokenState state) {
    if (state.orgs.values.any((binding) => binding.passCloseRecorded)) {
      throw StateError('secure store cannot write the closure');
    }
    return super.write(state);
  }
}

void main() {
  test('a live clock sample expires without a wall-clock jump', () {
    final start = DateTime.utc(2026, 12, 5);
    var elapsed = Duration.zero;
    final clock =
        ServerClock(now: () => start.add(elapsed), elapsed: () => elapsed);
    clock.observe(start, receivedAt: start);
    elapsed = const Duration(hours: 12, seconds: 1);
    expect(clock.synced, isFalse);
    expect(clock.untrusted, isTrue);
  });

  test('a detected rollback cannot restore a previous clock sample', () async {
    final start = DateTime.utc(2026, 12, 5);
    final store = MemoryClockOffsetStore();
    var phone = start;
    var elapsed = Duration.zero;
    final clock =
        ServerClock(store: store, now: () => phone, elapsed: () => elapsed);
    clock.observe(start, receivedAt: start);
    await clock.idle;
    expect(store.sample, isNotNull);
    phone = start.add(const Duration(minutes: 5));
    elapsed = const Duration(hours: 1);
    expect(clock.synced, isFalse);
    await clock.idle;
    final restarted = ServerClock(store: store, now: () => phone);
    await restarted.restored;
    expect(restarted.synced, isFalse);
    restarted.observe(phone, receivedAt: phone);
    expect(restarted.synced, isTrue);
  });

  test('rolling back the wall clock cannot revive an expired copy', () async {
    late final Rig r;
    var elapsed = Duration.zero;
    final clock = ServerClock(now: () => r.phone, elapsed: () => elapsed);
    r = Rig(clock: clock);
    await r.ready(tickets: [tk('entered'), tk('unseen')]);
    r.server.offline = true;
    final first = await r.repo.submit('s1', 'CODE-entered');
    expect(first.verdict, ScanVerdict.admitted);

    elapsed = const Duration(hours: 13);
    r.phone = r.phone.subtract(const Duration(days: 1));
    final unknown = await r.repo.submit('s1', 'CODE-unseen');
    expect(unknown.verdict, ScanVerdict.needsDecision);
    final duplicate = await r.repo.submit('s1', 'CODE-entered');
    expect(duplicate.reason, RefusalReason.alreadyUsed);
    final original = r.engine.findQueued('o1', first.scanId!)!;
    expect(original.record['clock_synced'], isTrue);
    final later = r.engine.findQueued('o1', unknown.scanId!)!;
    expect(later.record['scanned_at'], r.phone.toIso8601String());
    expect(later.record['clock_synced'], isFalse);
    await r.close();
  });

  test('small rollback and a delayed sample cannot revive an expired copy',
      () async {
    late final Rig r;
    var elapsed = Duration.zero;
    final clock = ServerClock(now: () => r.phone, elapsed: () => elapsed);
    r = Rig(clock: clock);
    r.server.validFor = const Duration(minutes: 5);
    await r.ready(tickets: [tk('t1')]);
    final expired = r.copy.validUntil.add(const Duration(seconds: 1));
    r.phone = expired;
    elapsed = const Duration(minutes: 5, seconds: 1);
    expect(await r.engine.hasUsableCopy('o1', 's1'), isFalse);
    r.phone = r.phone.subtract(const Duration(seconds: 30));
    clock.observe(r.phone, receivedAt: r.phone);
    expect(clock.synced, isTrue);
    expect(await r.engine.hasUsableCopy('o1', 's1'), isFalse);
    r.server.offline = true;
    expect((await r.repo.submit('s1', 'CODE-t1')).verdict,
        ScanVerdict.needsDecision);
    await r.close();
  });

  test('startup erases orphan copy artifacts without erasing a queue',
      () async {
    final r = await Rig().ready(tickets: [tk('t1')]);
    r.server.offline = true;
    final scan = await r.repo.submit('s1', 'CODE-t1');
    await r.engine.idle;
    final name = offlineFileName('o1', 's1');
    final bytes = r.files.files.remove(name)!;
    final orphan = offlineFileName('o1', 'orphan');
    r.files.files['$name.tmp'] = bytes;
    r.files.files['$orphan.1.bad'] = bytes;
    final app = restart(r);
    await app.engine.start();
    await app.engine.idle;
    expect(r.files.files.keys, isNot(contains('$name.tmp')));
    expect(r.files.files.keys, isNot(contains('$orphan.1.bad')));
    expect(app.engine.findQueued('o1', scan.scanId!), isNotNull);
    app.engine.dispose();
    await r.close();
  });

  test('404 redacts the guest snapshot before deleting the copy', () async {
    final erased = <String>[];
    final r = Rig(onNamesErased: erased.add);
    r.server
      ..namesIncluded = true
      ..namesEraseAt = r.phone.add(const Duration(hours: 2));
    await r.ready(tickets: [tk('t1', holder: 'Old name')]);
    final deleting = Completer<void>();
    r.files.beforeDelete = () async {
      expect(erased, ['s1']);
      deleting.complete();
      r.files.beforeDelete = null;
    };
    r.server.changesErrors
        .add(r.server.error(404, 'scanner_app.session_not_found'));
    await r.engine.syncSession('o1', 's1');
    await deleting.future.timeout(const Duration(seconds: 2));
    expect(await r.engine.guestCopy('o1', 's1'), isNull);
    await r.close();
  });

  test('failed 404 deletion stays redacted after restart and retries all files',
      () async {
    final r = Rig();
    r.server
      ..namesIncluded = true
      ..namesEraseAt = r.phone.add(const Duration(hours: 2));
    await r.ready(tickets: [tk('t1', holder: 'Old name')]);
    r.server.offline = true;
    final scan = await r.repo.submit('s1', 'CODE-t1');
    await r.engine.idle;
    final copyFile = offlineFileName('o1', 's1');
    final queueFile = offlineQueueFileName('o1', 's1');
    r.files.files['$copyFile.tmp'] = r.files.files[copyFile]!;
    r.files.files['$copyFile.1.bad'] = r.files.files[copyFile]!;
    final queueBytes = [...r.files.files[queueFile]!];
    r.files.failDelete = true;
    r.server
      ..offline = false
      ..changesErrors.add(r.server.error(404, 'scanner_app.session_not_found'));
    await r.engine.syncSession('o1', 's1');
    expect(await r.engine.guestCopy('o1', 's1'), isNull);
    expect(r.files.files[copyFile], isNotNull);
    await r.engine.idle;
    r.engine.dispose();

    final app = restart(r);
    expect(await app.engine.guestCopy('o1', 's1'), isNull);
    expect(app.engine.findQueued('o1', scan.scanId!), isNotNull);
    r.files
      ..failDelete = false
      ..failList = true;
    await app.engine.guestCopy('o1', 's1');
    await app.engine.idle;
    expect(r.files.files['$copyFile.1.bad'], isNotNull);
    r.files.failList = false;
    expect(await app.engine.guestCopy('o1', 's1'), isNull);
    await app.engine.idle;
    expect(r.files.files.keys, [queueFile]);
    expect(r.files.files[queueFile], queueBytes);
    app.engine.dispose();
    await r.close();
  });

  test('a full sync in flight cannot restore names after pass close', () async {
    final r = await Rig().ready(tickets: [tk('t1')]);
    r.server.offline = true;
    final scan = await r.repo.submit('s1', 'CODE-t1');
    await r.engine.idle;
    r.copy.needsRefresh = true;
    final downloading = Completer<void>();
    final release = Completer<void>();
    r.server
      ..offline = false
      ..namesIncluded = true
      ..namesEraseAt = r.phone.add(const Duration(hours: 2))
      ..tickets = [tk('t1', holder: 'Old name')]
      ..scansFailTimes = 1
      ..extra = (req) async {
        if (req.url.path.endsWith('/changes')) {
          downloading.complete();
          await release.future;
        }
        return null;
      };
    final sync = r.engine.syncSession('o1', 's1');
    await downloading.future;
    await r.engine.closeOrg('o1');
    release.complete();
    await sync;
    expect(await r.engine.guestCopy('o1', 's1'), isNull);
    expect(r.copy.tickets['t1']!.holderName, isNull);
    expect(r.engine.findQueued('o1', scan.scanId!), isNotNull);
    await r.close();
  });

  test('copy is erased even when only the discard marker write fails',
      () async {
    final r = Rig();
    r.server
      ..namesIncluded = true
      ..namesEraseAt = r.phone.add(const Duration(hours: 2));
    await r.ready(tickets: [tk('t1', holder: 'Old name')]);
    r.files.beforeWrite = (name) async {
      if (name.endsWith('.discard')) throw StateError('marker cannot be made');
    };
    r.server.changesErrors
        .add(r.server.error(404, 'scanner_app.session_not_found'));
    await r.engine.syncSession('o1', 's1');
    await r.engine.idle;
    r.engine.dispose();
    final app = restart(r);
    expect(await app.engine.guestCopy('o1', 's1'), isNull);
    expect(r.files.files, isEmpty);
    app.engine.dispose();
    await r.close();
  });

  test('a gated close blocks copy reads and admission before reopen', () async {
    final signalled = Completer<void>();
    final callback = Completer<void>();
    final r = Rig(onPassClosed: (_) async {
      signalled.complete();
      await callback.future;
    });
    await r.ready(tickets: [tk('t1')]);
    r.copy.needsRefresh = true;
    final downloading = Completer<void>();
    final release = Completer<void>();
    r.server.extra = (req) async {
      if (req.url.path.endsWith('/me')) {
        return http.Response(jsonEncode(r.client.state.orgs['o1']!.me), 200);
      }
      if (req.url.path.endsWith('/changes')) {
        downloading.complete();
        await release.future;
      }
      return null;
    };
    final sync = r.engine.syncSession('o1', 's1');
    await downloading.future;
    final closed = r.engine.passClosed('o1');
    await signalled.future;
    expect(await r.engine.guestCopy('o1', 's1'), isNull);
    await expectLater(
        r.engine.decide('o1', 's1', {'scan_id': 'entry'}, 'CODE-t1',
            checkOnly: false),
        throwsA(isA<PassClosedException>()));
    await expectLater(
        r.engine.decideManual('o1', 's1', {'scan_id': 'manual'}, 't1'),
        throwsA(isA<PassClosedException>()));

    final device =
        ApiDeviceRepository(r.client, platform: 'other', offline: r.engine);
    addTearDown(device.dispose);
    await device.refresh();
    release.complete();
    await sync;
    callback.complete();
    await closed;
    expect(await r.engine.hasUsableCopy('o1', 's1'), isFalse,
        reason: 'flight before close rejected');
    r.server.extra = null;
    await r.engine.syncSession('o1', 's1');
    expect(r.copy.needsRefresh, isFalse);
    expect(await r.engine.hasUsableCopy('o1', 's1'), isTrue);
    await r.close();
  });

  test('a delayed close notification cannot close a replacement pairing',
      () async {
    final signalled = Completer<void>();
    final callback = Completer<void>();
    final r = Rig(onPassClosed: (_) async {
      signalled.complete();
      await callback.future;
    });
    await r.ready(tickets: [tk('t1')]);
    final closed = r.engine.passClosed('o1');
    await signalled.future;
    await r.client.addDevice({
      'access_token': 'a2',
      'access_expires_at':
          r.phone.add(const Duration(days: 1)).toIso8601String(),
      'refresh_token': 'r2',
      'me': {
        'device': {'id': 'd2'},
        'organization': {'id': 'o1', 'name': 'Org'},
      },
    });
    await r.engine.syncSession('o1', 's1');
    callback.complete();
    await closed;
    expect(r.client.state.orgs['o1']?.accessToken, 'a2');
    expect(await r.engine.hasUsableCopy('o1', 's1'), isTrue);
    await r.close();
  });

  test('a yellow card cannot be admitted after the pass closes', () async {
    final r = await Rig().ready(tickets: []);
    r.server.offline = true;
    final yellow = await r.repo.submit('s1', 'NEW');
    expect(yellow.verdict, ScanVerdict.needsDecision);
    r.engine.markPassClosed('o1');
    await expectLater(r.repo.decide('s1', 'NEW', admit: true),
        throwsA(isA<PassClosedException>()));
    final s = r.store.peek('o1', 's1')!;
    expect(s.queue.single.scanId, yellow.scanId);
    expect(s.overlay, isEmpty);
    await r.close();
  });

  test('a yellow override rechecks the fence after its storage preflight',
      () async {
    Completer<bool>? storage;
    final checked = Completer<void>();
    final r = Rig(storageCheck: () async {
      if (storage case final gate?) {
        checked.complete();
        return gate.future;
      }
      return true;
    });
    await r.ready(tickets: []);
    r.server.offline = true;
    final yellow = await r.repo.submit('s1', 'NEW');
    storage = Completer<bool>();
    final override = r.repo.decide('s1', 'NEW', admit: true);
    final rejected = expectLater(override, throwsA(isA<PassClosedException>()));
    await checked.future;
    r.engine.markPassClosed('o1');
    storage.complete(true);
    storage = null;
    await rejected;
    final s = r.store.peek('o1', 's1')!;
    expect(s.queue.single.scanId, yellow.scanId);
    expect(s.overlay, isEmpty);
    await r.close();
  });

  test('a closed pass with unreachable me stays closed after restart',
      () async {
    final tokens = MemoryTokenStore();
    late final ApiDeviceRepository device;
    final r = Rig(
        tokenStore: tokens, onPassClosed: (org) => device.passClosedSeen(org));
    await r.client.init();
    final me = {
      'device': {'id': 'd'},
      'organization': {'id': 'o1', 'name': 'Org'},
      'kind': 'pass',
      'pass': {'state': 'active', 'label': 'Entry'},
    };
    await r.client.addDevice({
      'access_token': 'a',
      'access_expires_at':
          r.phone.add(const Duration(days: 1)).toIso8601String(),
      'refresh_token': 'r',
      'me': me,
    });
    device =
        ApiDeviceRepository(r.client, platform: 'other', offline: r.engine);
    addTearDown(device.dispose);
    await r.ready(tickets: [tk('t1'), tk('t2')]);
    r.server.offline = true;
    final scan = await r.repo.submit('s1', 'CODE-t1');
    await r.engine.passClosed('o1');
    await r.engine.idle;
    r.engine.dispose();

    final restored = TokenState.fromJson((await tokens.read()).toJson());
    final restarted = ApiClient(
        baseUrl: 'https://api.test',
        http: MockClient(r.server.handle),
        store: MemoryTokenStore(restored),
        now: () => r.phone);
    await restarted.init();
    final engine = OfflineEngine(
        client: restarted,
        store: OfflineStore(files: r.files, keys: r.keys),
        clock: r.clock,
        now: () => r.phone);
    final restartedDevice =
        ApiDeviceRepository(restarted, platform: 'other', offline: engine);
    expect(restartedDevice.current?.passClosed, isTrue);
    expect(await engine.guestCopy('o1', 's1'), isNull);
    await expectLater(
        engine.decide('o1', 's1', {'scan_id': 'new'}, 'CODE-t2',
            checkOnly: false),
        throwsA(isA<PassClosedException>()));
    expect(await engine.unsynced('o1'), 1);
    expect(engine.findQueued('o1', scan.scanId!), isNotNull);
    restartedDevice.dispose();
    engine.dispose();
    restarted.close();
    await r.close();
  });

  test('partial or unrelated me cannot reopen an explicitly closed pass',
      () async {
    final r = await Rig().ready(tickets: [tk('t1')]);
    r.engine.markPassClosed('o1');
    final device =
        ApiDeviceRepository(r.client, platform: 'other', offline: r.engine);
    addTearDown(device.dispose);
    final baseMe = r.client.state.orgs['o1']!.me;
    for (final fields in [
      {
        'pass': {'label': 'Missing state'}
      },
      {
        'pass': {'state': 'unexpected'}
      },
      {'kind': 'organizer'},
      {
        'device': {'id': 'other'}
      },
    ]) {
      r.server.extra =
          (req) async => http.Response(jsonEncode({...baseMe, ...fields}), 200);
      await device.refresh();
      expect(await r.engine.guestCopy('o1', 's1'), isNull);
      expect(device.current?.passClosed, isTrue);
    }
    r.server.extra = (req) async => http.Response(jsonEncode(baseMe), 200);
    await device.refresh();
    expect(device.current?.passClosed, isFalse);
    await r.close();
  });

  test(
      'startup purges closed-pass copies if the process stopped after the marker',
      () async {
    final tokens = MemoryTokenStore();
    final r = Rig(tokenStore: tokens);
    await r.client.init();
    await r.client.addDevice({
      'access_token': 'a',
      'access_expires_at':
          r.phone.add(const Duration(days: 1)).toIso8601String(),
      'refresh_token': 'r',
      'me': {
        'device': {'id': 'd'},
        'organization': {'id': 'o1', 'name': 'Org'},
        'kind': 'pass',
        'pass': {'state': 'active', 'label': 'Entry'},
      },
    });
    r.server
      ..namesIncluded = true
      ..namesEraseAt = r.phone.add(const Duration(hours: 2));
    await r.ready(tickets: [tk('t1', holder: 'Old name')]);
    r.server.offline = true;
    final scan = await r.repo.submit('s1', 'CODE-t1');
    await r.engine.idle;
    final copyFile = offlineFileName('o1', 's1');
    final queueFile = offlineQueueFileName('o1', 's1');
    final oldCopy = [...r.files.files[copyFile]!];
    final oldQueue = [...r.files.files[queueFile]!];
    r.files.files['$copyFile.tmp'] = oldCopy;
    r.files.files['$copyFile.1.bad'] = oldCopy;
    expect(
        await r.client
            .recordPassClosure('o1', r.client.state.orgs['o1']!.pairingId),
        isTrue);
    r.engine.dispose();

    // The closed marker reached storage before the engine touched its files.
    final restored = TokenState.fromJson((await tokens.read()).toJson());
    final client = ApiClient(
        baseUrl: 'https://api.test',
        http: MockClient(r.server.handle),
        store: MemoryTokenStore(restored));
    await client.init();
    final engine = OfflineEngine(
        client: client,
        store: OfflineStore(files: r.files, keys: r.keys),
        clock: r.clock,
        now: () => r.phone);
    expect(r.files.files[copyFile], oldCopy);
    await engine.start();
    await engine.idle;
    expect(r.files.files.keys, [queueFile]);
    expect(r.files.files[queueFile], oldQueue);
    expect(engine.findQueued('o1', scan.scanId!), isNotNull);
    expect(await engine.guestCopy('o1', 's1'), isNull);
    engine.dispose();
    client.close();
    await r.close();
  });

  test('reopen durably invalidates an unloaded copy even when purge fails',
      () async {
    final tokens = MemoryTokenStore();
    final r = Rig(tokenStore: tokens);
    await r.client.init();
    final me = {
      'device': {'id': 'd'},
      'organization': {'id': 'o1', 'name': 'Org'},
      'kind': 'pass',
      'pass': {'state': 'active', 'label': 'Entry'},
    };
    await r.client.addDevice({
      'access_token': 'a',
      'access_expires_at':
          r.phone.add(const Duration(days: 1)).toIso8601String(),
      'refresh_token': 'r',
      'me': me,
    });
    await r.ready(tickets: [tk('t1'), tk('t2')]);
    r.server.offline = true;
    final scan = await r.repo.submit('s1', 'CODE-t1');
    r.engine.markPassClosed('o1');
    await r.engine.idle;
    r.engine.dispose();

    Future<({ApiClient client, OfflineEngine engine})> reopenApp(
        TokenStore store) async {
      final client = ApiClient(
          baseUrl: 'https://api.test',
          http: MockClient(r.server.handle),
          store: store,
          now: () => r.phone);
      await client.init();
      return (
        client: client,
        engine: OfflineEngine(
            client: client,
            store: OfflineStore(files: r.files, keys: r.keys),
            clock: r.clock,
            now: () => r.phone)
      );
    }

    final opening = await reopenApp(tokens);
    final device = ApiDeviceRepository(opening.client,
        platform: 'other', offline: opening.engine);
    r.server.offline = false;
    r.server.extra = (req) async => http.Response(jsonEncode(me), 200);
    r.files.failDelete = true;
    await device.refresh();
    expect(device.current?.passClosed, isFalse);
    expect(opening.engine.store.loadedAll(), isEmpty);
    expect(r.files.files[offlineFileName('o1', 's1')], isNotNull);
    device.dispose();
    opening.engine.dispose();
    opening.client.close();

    final restored = TokenState.fromJson((await tokens.read()).toJson());
    final restarted = await reopenApp(MemoryTokenStore(restored));
    r.server.offline = true;
    expect(await restarted.engine.guestCopy('o1', 's1'), isNull);
    final unknown = await restarted.engine
        .decide('o1', 's1', {'scan_id': 'new'}, 'CODE-t2', checkOnly: true);
    expect(unknown.verdict, ScanVerdict.needsDecision);
    expect(restarted.engine.findQueued('o1', scan.scanId!), isNotNull);
    await restarted.engine.idle;
    restarted.engine.dispose();
    restarted.client.close();
    await r.close();
  });

  test('a secure marker write failure retires copies while keeping the queue',
      () async {
    final tokens = _RejectPassMarker();
    final r = Rig(tokenStore: tokens);
    await r.client.init();
    await r.client.addDevice({
      'access_token': 'a',
      'access_expires_at':
          r.phone.add(const Duration(days: 1)).toIso8601String(),
      'refresh_token': 'r',
      'me': {
        'device': {'id': 'd'},
        'organization': {'id': 'o1', 'name': 'Org'},
        'kind': 'pass',
        'pass': {'state': 'active', 'label': 'Entry'},
      },
    });
    await r.ready(tickets: [tk('t1')]);
    r.server.offline = true;
    final scan = await r.repo.submit('s1', 'CODE-t1');
    await r.engine.passClosed('o1');
    await r.engine.idle;
    expect((await tokens.read()).orgs['o1']?.passCloseRecorded, isFalse);
    expect(r.files.files.keys, [offlineQueueFileName('o1', 's1')]);
    expect(r.engine.findQueued('o1', scan.scanId!), isNotNull);
    await r.close();
  });

  test('an unwritable server copy cannot retire the durable entry overlay',
      () async {
    final r = await Rig().ready(tickets: [tk('t1')]);
    r.server.offline = true;
    await r.repo.submit('s1', 'CODE-t1');
    r.server.offline = false;
    await r.engine.uploadOrg('o1');
    await r.engine.idle;
    expect(r.store.peek('o1', 's1')!.overlay, isNotEmpty);
    r.files.failCopyWrites = true;
    r.server.changes.add({
      'tickets': [tk('t1', enteredAt: r.phone)],
    });
    await r.engine.syncSession('o1', 's1');
    await r.engine.idle;
    r.engine.dispose();
    final app = restart(r);
    r.server.offline = true;
    final repeat = await app.repo.submit('s1', 'CODE-t1');
    expect(repeat.reason, RefusalReason.alreadyUsed);
    app.engine.dispose();
    await r.close();
  });

  test('malformed delta page keeps old cursor and disables offline admission',
      () async {
    final r = await Rig().ready(tickets: [tk('t1'), tk('t2')]);
    final cursor = r.copy.cursor;
    final validUntil = r.copy.validUntil;
    final offset = r.clock.offset;
    r.phone = r.phone.add(const Duration(minutes: 5));
    r.server.changes.addAll([
      {
        'cursor': 'next',
        'has_more': true,
        'tickets': [tk('t1', state: 'refunded')]
      },
      {
        'cursor': 'last',
        'tickets': [tk('t2', state: 'unsupported')]
      },
    ]);
    await r.engine.syncSession('o1', 's1');
    await r.engine.idle;
    expect(r.copy.cursor, cursor);
    expect(r.copy.validUntil, validUntil);
    expect(r.clock.offset, offset);
    expect(r.copy.tickets['t1']!.state, 'active');
    r.server.offline = true;
    final result = await r.repo.submit('s1', 'CODE-t2');
    expect(result.verdict, ScanVerdict.needsDecision);
    await r.close();
  });

  test('required nullable admission fields distinguish null from missing',
      () async {
    final r = Rig();
    r.server.session['doors_open_at'] = null;
    await r.ready(tickets: [tk('t1')]);
    final cursor = r.copy.cursor;
    r.server.changes.add({
      'session': {...r.server.session}..remove('doors_open_at')
    });
    await r.engine.syncSession('o1', 's1');
    expect(r.copy.cursor, cursor);
    expect(r.copy.needsRefresh, isTrue);

    r.server.changes.add({
      'tickets': [tk('t1')..remove('entered_at')]
    });
    await r.engine.syncSession('o1', 's1');
    expect(r.copy.cursor, cursor);
    expect(r.copy.needsRefresh, isTrue);

    await r.engine.syncSession('o1', 's1');
    expect(r.copy.cursor, isNot(cursor));
    expect(r.copy.needsRefresh, isFalse);
    expect(r.copy.session.doorsOpenAt, isNull);
    expect(r.copy.tickets['t1']!.enteredAt, isNull);
    await r.close();
  });

  test('a cursor must advance for changes, including the final page', () async {
    final r = await Rig().ready(tickets: [tk('t1')]);
    final cursor = r.copy.cursor;
    r.server.changes.add({
      'cursor': cursor,
      'tickets': [tk('t1', state: 'refunded')],
    });
    await r.engine.syncSession('o1', 's1');
    expect(r.copy.cursor, cursor);
    expect(r.copy.needsRefresh, isTrue);
    expect(r.copy.tickets['t1']!.state, 'active');
    await r.close();
  });

  test('an invalid names deadline scrubs names from unchanged tickets',
      () async {
    final r = Rig();
    r.server
      ..namesIncluded = true
      ..namesEraseAt = r.phone.add(const Duration(hours: 2));
    await r.ready(tickets: [tk('t1', holder: 'Old name')]);
    expect(r.copy.tickets['t1']!.holderName, 'Old name');
    r.server.changes.add({'names_erase_at': '2026-02-31T12:00:00Z'});
    await r.engine.syncSession('o1', 's1');
    await r.engine.idle;
    expect(r.copy.namesIncluded, isFalse);
    expect(r.copy.tickets['t1']!.holderName, isNull);
    expect(await r.engine.hasUsableCopy('o1', 's1'), isTrue);
    await r.close();
  });

  test('a server reply cannot extend the offline term past twelve hours',
      () async {
    final r = await Rig().ready(tickets: [tk('t1')]);
    final validUntil = r.copy.validUntil;
    r.server.validFor = const Duration(hours: 12, seconds: 1);
    await r.engine.syncSession('o1', 's1');
    expect(r.copy.validUntil, validUntil);
    expect(r.copy.needsRefresh, isTrue);
    await r.close();
  });

  test('a server reply cannot extend names past the session privacy limit',
      () async {
    final r = Rig();
    r.server
      ..namesIncluded = true
      ..namesEraseAt = DateTime.utc(2026, 12, 6);
    await r.ready(tickets: [tk('t1', holder: 'Old name')]);
    expect(r.copy.tickets['t1']!.holderName, 'Old name');
    r.server.namesEraseAt = DateTime.utc(2026, 12, 6, 0, 0, 1);
    await r.engine.syncSession('o1', 's1');
    await r.engine.idle;
    expect(r.copy.tickets['t1']!.holderName, isNull);
    expect(await r.engine.hasUsableCopy('o1', 's1'), isTrue);
    await r.close();
  });

  test('connection recovery immediately refreshes the open copy', () async {
    final r = await Rig().ready(tickets: [tk('t1')]);
    await r.engine.attach('o1', 's1');
    final refreshed = Completer<void>();
    r.server.extra = (req) async {
      if (req.url.path.endsWith('/changes') && !refreshed.isCompleted) {
        refreshed.complete();
      }
      return null;
    };
    final uploader = OfflineUploader(
        engine: r.engine, client: r.client, observeLifecycle: false)
      ..start();
    addTearDown(uploader.dispose);
    r.server.offline = true;
    await expectLater(
        r.client.authed('GET', '/v1/scanner-app/sessions/s1', orgId: 'o1'),
        throwsA(isA<NetworkException>()));
    r.server.offline = false;
    await r.client.authed('GET', '/v1/scanner-app/sessions/s1', orgId: 'o1');
    await refreshed.future.timeout(const Duration(seconds: 2));
    await r.engine.syncSession('o1', 's1');
    uploader.dispose();
    await r.close();
  });

  test('duplicate upload results stay queued, with their original payload',
      () async {
    final r = await Rig().ready(tickets: [tk('t1')]);
    r.server.offline = true;
    final scan = await r.repo.submit('s1', 'CODE-t1');
    final original = r.engine.findQueued('o1', scan.scanId!)!.record;
    r.server
      ..offline = false
      ..extra = (req) async {
        if (!req.url.path.endsWith('/scans')) return null;
        final answer = {
          'scan_id': scan.scanId,
          'kind': 'entry',
          'verdict': 'admitted',
          'marked': true
        };
        return http.Response(
            jsonEncode({
              'results': [answer, answer]
            }),
            200);
      };
    await r.engine.uploadOrg('o1');
    expect(r.engine.findQueued('o1', scan.scanId!)!.record, original);
    expect(await r.engine.notAccepted('o1'), 0);
    r.server.extra = null;
    await r.engine.uploadOrg('o1');
    expect(r.server.scanBatches.last.single, original);
    expect(r.engine.findQueued('o1', scan.scanId!), isNull);
    await r.close();
  });

  test('a marked upload without its ticket id stays queued', () async {
    final r = await Rig().ready(tickets: [tk('t1')]);
    r.server.offline = true;
    final scan = await r.repo.submit('s1', 'CODE-t1');
    final original = r.engine.findQueued('o1', scan.scanId!)!.record;
    r.server
      ..offline = false
      ..scanResult = (rec) => {
            'scan_id': rec['scan_id'],
            'verdict': 'admitted',
            'marked': true,
            'ticket': null,
          };
    await r.engine.uploadOrg('o1');
    expect(r.engine.findQueued('o1', scan.scanId!)!.record, original);
    r.server.extra = null;
    r.server.scanResult = null;
    await r.engine.uploadOrg('o1');
    expect(r.engine.findQueued('o1', scan.scanId!), isNull);
    await r.close();
  });

  test('a mismatched online result kind goes through the offline fallback',
      () async {
    final r = await Rig().ready(tickets: []);
    r.server.scanResult = (rec) => {
          'scan_id': rec['scan_id'],
          'kind': 'exit',
          'verdict': 'admitted',
          'marked': false,
        };
    final scan = await r.repo.submit('s1', 'UNKNOWN');
    expect(scan.verdict, ScanVerdict.needsDecision);
    expect(r.engine.findQueued('o1', scan.scanId!), isNotNull);
    await r.close();
  });

  test('refused with marked true records the entry and one discrepancy',
      () async {
    final r = await Rig().ready(tickets: [tk('t1')]);
    r.server.offline = true;
    final original = await r.repo.submit('s1', 'CODE-t1', checkOnly: true);
    expect(original.verdict, ScanVerdict.admitted);
    // A yellow local decision has no own entry, so the server fact must
    // create one even though the visible server verdict is refused.
    final scan = await r.repo.submit('s1', 'NEW');
    expect(scan.verdict, ScanVerdict.needsDecision);
    r.server
      ..offline = false
      ..scanResult = (rec) => {
            'scan_id': rec['scan_id'],
            'verdict': 'refused',
            'reason': 'already_used',
            'marked': true,
            'ticket': {'ticket_id': 't1'},
          };
    await r.engine.uploadOrg('o1');
    await r.engine.uploadOrg('o1');
    final notice = (await r.engine.log('o1')).single;
    expect(notice.scanId, scan.scanId);
    expect(notice.serverAdmitted, isFalse);
    r.server.offline = true;
    final repeat = await r.repo.submit('s1', 'NEW');
    expect(repeat.reason, RefusalReason.alreadyUsed);
    await r.close();
  });

  test(
      'old names are removed even if their sanitized replacement cannot be saved',
      () async {
    final r = Rig();
    r.server
      ..namesIncluded = true
      ..namesEraseAt = r.phone.add(const Duration(hours: 2));
    await r.ready(tickets: [tk('t1', holder: 'Old name')]);
    r.server.offline = true;
    final scan = await r.repo.submit('s1', 'CODE-t1');
    await r.engine.idle;
    r.files.failCopyWrites = true;
    r.phone = r.phone.add(const Duration(hours: 3));
    await r.engine.open('o1', 's1');
    await r.engine.idle;

    expect(r.files.files, isNot(contains(offlineFileName('o1', 's1'))));
    expect(r.files.files, contains(offlineQueueFileName('o1', 's1')));
    expect(r.engine.findQueued('o1', scan.scanId!), isNotNull);
    expect(r.keys.keys, contains('o1'));
    await r.close();
  });

  test('410 erases names from the fallback copy without touching scans',
      () async {
    final r = Rig();
    r.server
      ..namesIncluded = true
      ..namesEraseAt = r.phone.add(const Duration(hours: 2));
    await r.ready(tickets: [tk('t1', holder: 'Old name')]);
    r.server.offline = true;
    final scan = await r.repo.submit('s1', 'CODE-t1');
    await r.engine.idle;
    final copyFile = offlineFileName('o1', 's1');
    final oldBytes = r.files.files[copyFile]!;
    r.files.files['$copyFile.tmp'] = oldBytes;
    r.files.files['$copyFile.1.bad'] = oldBytes;
    r.server
      ..offline = false
      ..changesErrors.add(r.server.error(410, 'scanner_app.copy_stale'))
      ..copyErrors.add(r.server.error(503, 'unavailable'));
    await r.engine.syncSession('o1', 's1');
    await r.engine.idle;
    expect(r.copy.tickets['t1']!.holderName, isNull);
    expect(r.files.files.keys, isNot(contains('$copyFile.tmp')));
    expect(r.files.files.keys, isNot(contains('$copyFile.1.bad')));
    expect(r.engine.findQueued('o1', scan.scanId!), isNotNull);
    expect(await r.engine.hasUsableCopy('o1', 's1'), isTrue);
    await r.close();
  });
}
