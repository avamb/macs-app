/// A revoked device keeps the records of entries the server has not taken
/// (A.3 / G.7 and the owner's decisions of 06.12): the copy, the names and
/// the tokens go; the unsent and the not accepted records and the queue
/// files that do not open move into the organization's kept store (files
/// and a key of its own) until the person clears them (with the PIN when
/// one is set). A new pairing of the same organization never touches them.
library;

import 'dart:async';
import 'dart:convert';

import 'package:arenasoldout_macs/api/token_store.dart';
import 'package:arenasoldout_macs/data/api_repositories.dart';
import 'package:arenasoldout_macs/data/providers.dart';
import 'package:arenasoldout_macs/diagnostics/support_actions.dart';
import 'package:arenasoldout_macs/domain/models.dart';
import 'package:arenasoldout_macs/offline/crypto.dart';
import 'package:arenasoldout_macs/offline/store.dart';
import 'package:arenasoldout_macs/security/organizer_pin.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;

import 'helpers.dart';
import 'offline_review_test.dart' show offline;
import 'offline_test.dart' show FlakyFiles, Rig, tk;

final _t0 = DateTime.utc(2026, 12, 5, 17);
final _kid = keptStoreId('o1');
final _liveQueue = offlineQueueFileName('o1', 's1');
final _queue = offlineQueueFileName(_kid, 's1');
final _liveSetAside = '${offlineQueueFileName('o1', 's9')}.5.bad';
final _setAside = '${offlineQueueFileName(_kid, 's9')}.5.bad';

OrgTokens _tokens() => OrgTokens(
      orgId: 'o1',
      orgName: 'Org',
      accessToken: 'a',
      accessExpiresAt: _t0.add(const Duration(days: 3)),
      refreshToken: 'r',
      me: const {
        'device': {'id': 'd'},
        'organization': {'id': 'o1', 'name': 'Org'},
        'kind': 'pass',
        'pass': {'label': 'Door', 'state': 'active'},
      },
      pairingId: 'p',
    );

Map<String, dynamic> _pairAnswer() => {
      'access_token': 'a2',
      'access_expires_at': _t0.add(const Duration(days: 1)).toIso8601String(),
      'refresh_token': 'r2',
      'me': {
        'device': {'id': 'd2'},
        'organization': {'id': 'o1', 'name': 'Org'},
      },
    };

/// A phone with a named copy, one record the server refused, one record not
/// sent and one queue file set aside, whose device the server then revokes.
Future<Rig> _revoked({String? organizerPin}) async {
  final r = Rig(
      tokenStore: MemoryTokenStore(TokenState(
          orgs: {'o1': _tokens()},
          selected: 'o1',
          organizerPin: organizerPin)));
  r.server
    ..namesIncluded = true
    ..namesEraseAt = _t0.add(const Duration(hours: 2));
  await r.ready(tickets: [
    tk('t1', holder: 'Anna Novak'),
    tk('t2', holder: 'Boris Black'),
  ]);
  expect(r.copy.tickets['t1']!.holderName, 'Anna Novak');
  await offline(r, 'CODE-t1');
  r.server
    ..scansStatus = 400
    ..scansCode = 'scanner_app.something'
    ..scansFailTimes = 1;
  await r.engine.uploadOrg('o1');
  expect(await r.engine.notAccepted('o1'), 1);
  await offline(r, 'CODE-t2');
  expect(await r.engine.unsynced('o1'), 1);
  r.files.files[_liveSetAside] = [1, 2, 3];
  r.server.unauthorized = true;
  await r.engine.syncSession('o1', 's1');
  await r.engine.idle;
  return r;
}

Future<String> _openQueue(Rig r) => Sealer()
    .open(r.keys.keys[_kid]!, _kid, 's1', r.files.files[_queue]!, queue: true);

http.Response _pairResponse() => http.Response(jsonEncode(_pairAnswer()), 200,
    headers: {'content-type': 'application/json'});

Future<void> _settle() async {
  for (var i = 0; i < 20; i++) {
    await Future<void>.delayed(Duration.zero);
  }
}

class _LockedKeys extends MemoryOfflineKeyStore {
  bool locked = false;
  @override
  Future<List<int>?> read(String orgId) async {
    if (locked) throw StateError('keystore locked');
    return super.read(orgId);
  }
}

class _Share implements SupportActions {
  final shared = <({String text, String subject})>[];

  @override
  Future<bool> shareLog(
      {required String text, required String subject, Rect? origin}) async {
    shared.add((text: text, subject: subject));
    return true;
  }

  @override
  Future<bool> openMail(
          {required String to,
          required String subject,
          required String body}) async =>
      true;
}

void main() {
  group('a revocation keeps the records of entries', () {
    test(
        'after 401 the unsent and the not accepted records and the set-aside '
        'file move to the kept store; the copy, the names and the tokens go',
        () async {
      final r = await _revoked();
      addTearDown(r.close);
      expect(r.client.state.orgs, isEmpty, reason: 'tokens erased');
      expect(r.files.files.keys.toSet(), {_queue, _setAside},
          reason: 'nothing is left under the organization itself');
      expect(r.files.files.keys.where((n) => n.contains('.sealed')), isEmpty,
          reason: 'the copy and its leftovers are gone');
      expect(r.keys.keys.keys, [_kid], reason: 'the kept store has its key');

      final json = await _openQueue(r);
      expect(json, isNot(contains('Anna')));
      expect(json, isNot(contains('Boris')));
      final kept = jsonDecode(json) as Map;
      expect(kept['revoked'], isTrue);
      expect(kept['org_name'], 'Org');
      expect(kept['queue'], hasLength(1));
      expect(kept['rejected'], hasLength(1));
      expect(kept['overlay'], isEmpty);

      final list = await r.engine.keptAfterRevocation();
      expect(list, hasLength(1));
      expect(list.single.orgId, 'o1');
      expect(list.single.orgName, 'Org');
      expect(list.single.unsent, 1);
      expect(list.single.notAccepted, 1);
      expect(list.single.unreadable, 1, reason: 'the .bad file, apart');
      expect(list.single.records, 2);

      // nothing is written back by a later sync of the revoked device
      final before = {
        for (final e in r.files.files.entries) e.key: List.of(e.value)
      };
      await r.engine.syncSession('o1', 's1');
      await r.engine.uploadAll();
      await r.engine.idle;
      expect(r.files.files.keys.toSet(), before.keys.toSet());
      expect(r.files.files[_queue], before[_queue]);
    });

    test(
        'the PIN stays while records are kept and goes once they are cleared '
        'and no organization is left', () async {
      final r = await _revoked(organizerPin: 'stored-pin');
      addTearDown(r.close);
      await _settle();
      expect(r.client.state.orgs, isEmpty);
      expect(await r.client.readPin(), 'stored-pin');
      expect(await r.engine.clearKept('o1'), isTrue);
      await _settle();
      expect(await r.client.readPin(), isNull);
    });

    test('nothing to keep and no organization left: files, key and PIN go',
        () async {
      final r = Rig(
          tokenStore: MemoryTokenStore(TokenState(
              orgs: {'o1': _tokens()},
              selected: 'o1',
              organizerPin: 'stored-pin')));
      await r.ready(tickets: [tk('t1')]);
      addTearDown(r.close);
      r.server.unauthorized = true;
      await r.engine.syncSession('o1', 's1');
      await r.engine.idle;
      await _settle();
      expect(r.files.files, isEmpty);
      expect(r.keys.keys, isEmpty);
      expect(await r.engine.keptAfterRevocation(), isEmpty);
      expect(await r.client.readPin(), isNull,
          reason: 'nothing left to protect: a forgotten PIN is no dead end');
    });

    test('the kept list follows a revocation as soon as its erase ends',
        () async {
      final r = await Rig().ready(tickets: [tk('t1')]);
      addTearDown(r.close);
      var changed = 0;
      r.engine.onKeptChanged = () => changed++;
      await offline(r, 'CODE-t1');
      r.server.unauthorized = true;
      await r.engine.syncSession('o1', 's1');
      await r.engine.idle;
      expect(changed, greaterThan(0));
    });

    test(
        'a queue write cut by the revocation: what was written before is '
        'kept, the new record is neither shown as let in nor kept', () async {
      final r = await Rig().ready(tickets: [tk('t1'), tk('t2')]);
      addTearDown(r.close);
      await offline(r, 'CODE-t1');
      final reached = Completer<void>();
      final gate = Completer<void>();
      r.files.beforeWrite = (name) async {
        if (name.endsWith('.queue') && !reached.isCompleted) {
          reached.complete();
          await gate.future;
        }
      };
      r.server.offline = true;
      final scan = r.repo
          .submit('s1', 'CODE-t2')
          .then<Object?>((v) => v, onError: (Object e) => e);
      await reached.future;
      r.files.beforeWrite = null;
      r.server
        ..offline = false
        ..unauthorized = true;
      await r.engine.syncSession('o1', 's1');
      expect(r.client.state.orgs, isEmpty);
      gate.complete();
      final result = await scan;
      await r.engine.idle;
      expect(result is ScanResult && result.verdict == ScanVerdict.admitted,
          isFalse,
          reason: 'not on disk: never green');
      final kept = await r.engine.keptAfterRevocation();
      expect(kept.single.unsent, 1);
      final text = (await r.engine.exportKept('o1'))!;
      expect(text, contains('CODE-t1'));
      expect(text, isNot(contains('CODE-t2')));
      expect(r.files.files.keys, [_queue]);
    });

    test('an automatic erase that failed is tried again', () async {
      final r = await Rig().ready(tickets: [tk('t1')]);
      addTearDown(r.close);
      await offline(r, 'CODE-t1');
      r.files.failDelete = true;
      r.server.unauthorized = true;
      await r.engine.syncSession('o1', 's1');
      await _settle();
      expect(r.client.deferredErasure, {'o1'});
      expect(r.files.files.keys, contains(offlineFileName('o1', 's1')));
      r.files.failDelete = false;
      await Future<void>.delayed(const Duration(milliseconds: 1500));
      await r.engine.idle;
      await _settle();
      expect(r.client.deferredErasure, isEmpty);
      expect(r.files.files.keys, [_queue]);
      expect((await r.engine.keptAfterRevocation()).single.unsent, 1,
          reason: 'moved twice, kept once');
      expect(await r.engine.clearKept('o1'), isTrue);
      expect(r.files.files, isEmpty);
    });

    test(
        'the export has the time, the ticket or code, the kind, the '
        "phone's decision and the session, and never a name", () async {
      final r = await _revoked();
      addTearDown(r.close);
      final text = (await r.engine.exportKept('o1'))!;
      expect(text, isNot(contains('Anna')));
      expect(text, isNot(contains('Boris')));
      expect(text, contains('organization: Org (o1)'));
      expect(text, contains('unreadable files: 1'));
      final lines = text.split('\n');
      final header = lines.indexWhere((l) => l.startsWith('scanned_at;'));
      final rows = lines.sublist(header + 1);
      expect(rows, hasLength(2));
      final refused = rows.firstWhere((l) => l.contains('CODE-t1')).split(';');
      expect(refused[0], startsWith('2026-12-05T17:00'));
      expect(refused[1], 'entry');
      expect(refused[4], 'admitted');
      expect(refused[5], 's1');
      expect(refused[6], 'not_accepted:scanner_app.something');
      final unsent = rows.firstWhere((l) => l.contains('CODE-t2')).split(';');
      expect(unsent[6], 'unsent');
    });

    test(
        "a paired organization's own files are never shown as kept and "
        'never cleared with them', () async {
      final r = await Rig().ready(tickets: [tk('t1')]);
      addTearDown(r.close);
      await offline(r, 'CODE-t1');
      expect(await r.engine.keptAfterRevocation(), isEmpty);
      await r.engine.clearKept('o1');
      expect(r.files.files.keys, contains(_liveQueue));
      expect(await r.engine.unsynced('o1'), 1);
    });

    test('clearing removes the records and the key', () async {
      final r = await _revoked();
      addTearDown(r.close);
      expect(await r.engine.clearKept('o1'), isTrue);
      await r.engine.idle;
      expect(r.files.files, isEmpty);
      expect(r.keys.keys, isEmpty);
      expect(await r.engine.keptAfterRevocation(), isEmpty);
    });

    test(
        'pairing the same organization again asks nothing and takes nothing: '
        'the kept records stay apart', () async {
      final r = await _revoked();
      addTearDown(r.close);
      r.server
        ..unauthorized = false
        ..extra = (req) async =>
            req.url.path == '/v1/scanner-app/pair' ? _pairResponse() : null;
      final d =
          ApiDeviceRepository(r.client, platform: 'other', offline: r.engine);
      addTearDown(d.dispose);
      await d.pairConfirming('ABCDEFGH',
          confirmUnsent: (n) async => fail('asked about $n unsent'),
          confirmKept: (k) async => fail('asked about kept records'));
      await r.engine.idle;
      expect(r.client.state.orgs['o1']!.accessToken, 'a2');
      expect(r.files.files.keys.toSet(), containsAll({_queue, _setAside}));
      final kept = (await r.engine.keptAfterRevocation()).single;
      expect(kept.records, 2);
      expect(kept.unreadable, 1);

      // the new pairing scans and is revoked again: both are kept, once each
      await offline(r, 'CODE-t2');
      r.server.unauthorized = true;
      await r.engine.syncSession('o1', 's1');
      await r.engine.idle;
      final again = (await r.engine.keptAfterRevocation()).single;
      expect(again.unsent, 2);
      expect(again.notAccepted, 1);
    });

    test(
        'forgotten PIN: revoked in the bot, the same organization pairs '
        'again without the PIN, the kept records stay and go only with it',
        () async {
      final r = await Rig().ready(tickets: [tk('t1')]);
      addTearDown(r.close);
      final pin = OrganizerPin(r.client, iterations: 2);
      expect(await pin.set('123456'), isTrue);
      await offline(r, 'CODE-t1');
      final c = ProviderContainer(overrides: [
        apiClientProvider.overrideWithValue(r.client),
        offlineEngineProvider.overrideWithValue(r.engine),
        sessionsCacheStoreProvider
            .overrideWithValue(MemorySessionsCacheStore()),
        serverClockProvider.overrideWithValue(r.clock),
        dataSourceProvider.overrideWithValue(DataSource.api),
        demoModeProvider.overrideWithValue(false),
        organizerPinProvider.overrideWithValue(pin),
      ]);
      addTearDown(c.dispose);
      final ctl = c.read(deviceProvider.notifier);
      var asked = 0;
      Future<bool> forgot() async {
        asked++;
        return false; // the PIN is not known
      }

      // the controller pass cannot be left without the PIN
      expect(await ctl.authorizeUnpair(forgot), isNull);
      expect(asked, 1);

      // the organizer revokes the phone in the bot
      r.server.unauthorized = true;
      await r.engine.syncSession('o1', 's1');
      await r.engine.idle;
      await _settle();
      expect(r.client.state.orgs, isEmpty);
      expect(await pin.isConfigured(), isTrue, reason: 'records are kept');

      // the same organization pairs again: no PIN, nothing deleted
      r.server
        ..unauthorized = false
        ..extra = (req) async =>
            req.url.path == '/v1/scanner-app/pair' ? _pairResponse() : null;
      final error = await ctl.pair('ABCDEFGH',
          confirmUnsent: (n) async => fail('asked about $n unsent'),
          confirmKept: (k) async => fail('asked about kept records'),
          confirmPin: forgot);
      expect(error, isNull);
      expect(asked, 1, reason: 'no PIN asked');
      expect(r.client.state.orgs['o1']!.accessToken, 'a2');
      expect((await r.engine.keptAfterRevocation()).single.unsent, 1);

      // clearing them needs the PIN
      expect(await ctl.clearKeptAfterRevocation('o1', forgot), isFalse);
      expect(asked, 2);
      expect((await r.engine.keptAfterRevocation()).single.unsent, 1);
      expect(
          await ctl.clearKeptAfterRevocation('o1', () async => true), isTrue);
      expect(await r.engine.keptAfterRevocation(), isEmpty);
      expect(await pin.isConfigured(), isTrue,
          reason: 'an organization is paired again');
    });
  });

  group('the store', () {
    test('names are taken out of the kept records; the entries stay', () async {
      final files = MemoryOfflineFiles();
      final keys = MemoryOfflineKeyStore();
      final store = OfflineStore(files: files, keys: keys);
      final s = await store.state('o1', 's1');
      s.queue.add(QueuedScan(
        seq: 0,
        record: {
          'scan_id': 'x1',
          'kind': 'entry',
          'code': 'C1',
          'scanned_at': _t0.toIso8601String(),
          'holder_name': 'Anna Novak',
          'ticket': {'number': 'N1', 'name': 'Anna Novak'},
        },
        sessionId: 's1',
        phoneAdmitted: true,
        code: 'C1',
        ticketNumber: 'N1',
      ));
      s.addOwn(OwnEntry(scanId: 'x1', ticketId: 't1', at: _t0, code: 'C1'));
      expect(await store.persistQueue(s), isTrue);

      await store.eraseOrg('o1', strict: true, keepScans: true, orgName: 'Org');
      expect(files.files.keys, [_queue]);
      expect(keys.keys.keys, [_kid]);
      final json = await Sealer().open(
          keys.keys[_kid]!, _kid, 's1', files.files[_queue]!,
          queue: true);
      expect(json, isNot(contains('Anna')));
      final again = await store.state(_kid, 's1');
      expect(again.revoked, isTrue);
      expect(again.keptOrgName, 'Org');
      expect(again.queue.single.scanId, 'x1');
      expect(again.queue.single.record['ticket'], {'number': 'N1'});
      expect(again.overlay, isEmpty);
    });

    test('records a copy file of an older version carried are kept too',
        () async {
      final files = MemoryOfflineFiles();
      final keys = MemoryOfflineKeyStore();
      final key = Sealer().newKey();
      await keys.write('o1', key);
      await files.write(
          offlineFileName('o1', 's1'),
          await Sealer().seal(
              key,
              'o1',
              's1',
              jsonEncode({
                'v': 1,
                'queue': [
                  {
                    'seq': 0,
                    'record': {'scan_id': 'old', 'kind': 'entry'},
                    'session_id': 's1',
                    'phone_admitted': true,
                  }
                ],
              })));
      final store = OfflineStore(files: files, keys: keys);
      await store.eraseOrg('o1', strict: true, keepScans: true);
      expect(files.files.keys, [_queue]);
      expect((await store.state(_kid, 's1')).queue.single.scanId, 'old');
    });

    test('a queue that does not open is kept as it is, counted unreadable',
        () async {
      final files = MemoryOfflineFiles();
      final keys = MemoryOfflineKeyStore();
      await keys.write('o1', Sealer().newKey());
      files.files[_liveQueue] = [9, 9, 9];
      files.files[offlineFileName('o1', 's1')] = [1];
      final store = OfflineStore(files: files, keys: keys);
      await store.eraseOrg('o1', strict: true, keepScans: true);
      final kept = files.files.keys.single;
      expect(kept, startsWith('$_queue.'));
      expect(kept, endsWith('.bad'));
      expect(files.files[kept], [9, 9, 9]);
      expect(keys.keys.keys, [_kid]);
      expect(await store.setAsideQueues(_kid), 1);
    });

    test('a key that cannot be read: nothing of the records is deleted',
        () async {
      final files = MemoryOfflineFiles();
      final keys = _LockedKeys();
      await keys.write('o1', Sealer().newKey());
      files.files[_liveQueue] = [9, 9, 9];
      files.files[offlineFileName('o1', 's1')] = [1];
      final store = OfflineStore(files: files, keys: keys);
      keys.locked = true;
      await expectLater(store.eraseOrg('o1', strict: true, keepScans: true),
          throwsA(anything));
      expect(
          files.files.keys.toSet(), {_liveQueue, offlineFileName('o1', 's1')},
          reason: 'a copy of an older version may hold records too');
      expect(keys.keys.keys, ['o1']);
    });

    Future<OfflineStore> withQueued(
        MemoryOfflineFiles files, MemoryOfflineKeyStore keys) async {
      final store = OfflineStore(files: files, keys: keys);
      final s = await store.state('o1', 's1');
      s.queue.add(QueuedScan(
          seq: 0,
          record: {'scan_id': 'x1', 'kind': 'entry', 'code': 'C1'},
          sessionId: 's1',
          phoneAdmitted: true));
      expect(await store.persistQueue(s), isTrue);
      return store;
    }

    test(
        'kept files whose key the keystore does not give: the try fails and '
        'touches nothing; once the key reads again, the move goes through',
        () async {
      final files = MemoryOfflineFiles();
      final keys = MemoryOfflineKeyStore();
      final store = await withQueued(files, keys);
      final keptKey = Sealer().newKey();
      files.files[_queue] = await Sealer().seal(
          keptKey,
          _kid,
          's1',
          jsonEncode({
            'queue': [
              {
                'seq': 0,
                'record': {'scan_id': 'k0', 'kind': 'entry'},
                'session_id': 's1',
                'phone_admitted': true,
              }
            ],
          }),
          queue: true);
      final before = {
        for (final e in files.files.entries) e.key: List.of(e.value)
      };
      await expectLater(store.eraseOrg('o1', strict: true, keepScans: true),
          throwsA(anything));
      expect(files.files.keys.toSet(), before.keys.toSet());
      expect(files.files[_queue], before[_queue]);
      expect(files.files[_liveQueue], before[_liveQueue]);
      expect(keys.keys.keys, ['o1'], reason: 'no new key over the files');

      await keys.write(_kid, keptKey); // the keystore answers again
      await store.eraseOrg('o1', strict: true, keepScans: true);
      expect(files.files.keys, [_queue]);
      expect([for (final q in (await store.state(_kid, 's1')).queue) q.scanId],
          ['k0', 'x1']);
    });

    test(
        "an organization's files whose key the keystore does not give: "
        'nothing is set aside or deleted until the key reads again', () async {
      final files = MemoryOfflineFiles();
      final keys = MemoryOfflineKeyStore();
      final store = await withQueued(files, keys);
      final key = keys.keys.remove('o1')!;
      files.files[offlineFileName('o1', 's1')] = [1];
      final before = files.files.keys.toSet();
      await expectLater(store.eraseOrg('o1', strict: true, keepScans: true),
          throwsA(anything));
      expect(files.files.keys.toSet(), before);
      expect(keys.keys, isEmpty);

      await keys.write('o1', key);
      await store.eraseOrg('o1', strict: true, keepScans: true);
      expect(files.files.keys, [_queue]);
      expect((await store.state(_kid, 's1')).queue.single.scanId, 'x1');
    });

    test('a listing never deletes the key a move is writing files under',
        () async {
      final files = FlakyFiles();
      final keys = MemoryOfflineKeyStore();
      final store = await withQueued(files, keys);
      final reached = Completer<void>();
      final gate = Completer<void>();
      files.beforeWrite = (name) async {
        if (name.startsWith('kept_') && !reached.isCompleted) {
          reached.complete();
          await gate.future;
        }
      };
      final erase = store.eraseOrg('o1', strict: true, keepScans: true);
      await reached.future;
      expect(keys.keys.keys, contains(_kid), reason: 'the key comes first');
      final listing = store.keptStoreIds();
      await Future<void>.delayed(Duration.zero);
      gate.complete();
      await erase;
      await listing;
      expect(keys.keys.keys, [_kid]);
      expect(await store.keptStoreIds(), [_kid]);
      expect((await store.state(_kid, 's1')).queue.single.scanId, 'x1');
    });

    test('a kept file that does not open is set aside; the move goes on',
        () async {
      final files = MemoryOfflineFiles();
      final keys = MemoryOfflineKeyStore();
      final store = await withQueued(files, keys);
      await keys.write(_kid, Sealer().newKey());
      files.files[_queue] = [7, 7, 7];
      await store.eraseOrg('o1', strict: true, keepScans: true);
      expect(files.files.keys.where((n) => n.startsWith('o1')), isEmpty);
      expect((await store.state(_kid, 's1')).queue.single.scanId, 'x1');
      expect(await store.setAsideQueues(_kid), 1);
    });

    test('a retry moves an unreadable queue once, never a second copy',
        () async {
      final files = FlakyFiles();
      final keys = MemoryOfflineKeyStore();
      await keys.write('o1', Sealer().newKey());
      files.files[_liveQueue] = [9, 9, 9];
      files.files[offlineFileName('o1', 's1')] = [1];
      final store = OfflineStore(files: files, keys: keys);
      files.failDelete = true;
      await expectLater(store.eraseOrg('o1', strict: true, keepScans: true),
          throwsA(anything));
      files.failDelete = false;
      await store.eraseOrg('o1', strict: true, keepScans: true);
      final kept = files.files.keys.toList();
      expect(kept, hasLength(1));
      expect(kept.single, startsWith('$_queue.'));
      expect(files.files[kept.single], [9, 9, 9]);
      expect(keys.keys.keys, [_kid]);
    });

    test(
        'a failed move keeps a copy file of an older version that holds '
        'records, until they are moved', () async {
      final files = FlakyFiles();
      final keys = MemoryOfflineKeyStore();
      final key = Sealer().newKey();
      await keys.write('o1', key);
      final copy = offlineFileName('o1', 's1');
      await files.write(
          copy,
          await Sealer().seal(
              key,
              'o1',
              's1',
              jsonEncode({
                'queue': [
                  {
                    'seq': 0,
                    'record': {'scan_id': 'old', 'kind': 'entry'},
                    'session_id': 's1',
                    'phone_admitted': true,
                  }
                ],
              })));
      final store = OfflineStore(files: files, keys: keys);
      files.failQueueWrites = true;
      await expectLater(store.eraseOrg('o1', strict: true, keepScans: true),
          throwsA(anything));
      expect(files.files.keys, contains(copy));
      expect(keys.keys.keys, contains('o1'));
      files.failQueueWrites = false;
      await store.eraseOrg('o1', strict: true, keepScans: true);
      expect(files.files.keys, [_queue]);
      expect((await store.state(_kid, 's1')).queue.single.scanId, 'old');
    });

    test('a kept key with no file left is deleted; files count, not keys',
        () async {
      final files = MemoryOfflineFiles();
      final keys = MemoryOfflineKeyStore();
      final store = OfflineStore(files: files, keys: keys);
      await keys.write(_kid, Sealer().newKey());
      expect(await store.keptStoreIds(), isEmpty);
      expect(keys.keys, isEmpty);
      expect(await store.hasKeptFiles(), isFalse);
      files.files[_queue] = [1, 2, 3];
      expect(await store.keptStoreIds(), [_kid]);
      expect(await store.hasKeptFiles(), isTrue);
    });
  });

  group('the PIN follows the kept files', () {
    test(
        'kept files without a key keep the PIN and are shown unreadable; '
        'with no file left it goes', () async {
      final r = Rig(
          tokenStore: MemoryTokenStore(TokenState(organizerPin: 'stored-pin')));
      addTearDown(r.close);
      await r.client.init();
      r.files.files[_queue] = [1, 2, 3];
      await r.client.dropPinIfUnused();
      expect(await r.client.readPin(), 'stored-pin');
      final kept = (await r.engine.keptAfterRevocation()).single;
      expect(kept.orgId, 'o1');
      expect(kept.unreadable, 1);
      r.files.files.clear();
      await r.client.dropPinIfUnused();
      expect(await r.client.readPin(), isNull);
    });
  });

  group('clearing', () {
    test('only what was confirmed: a changed count deletes nothing', () async {
      final r = await _revoked();
      addTearDown(r.close);
      final shown = (await r.engine.keptAfterRevocation()).single;
      final before = r.files.files.keys.toSet();
      await expectLater(
          r.engine.clearKept('o1',
              expected: KeptAfterRevocation(
                  orgId: 'o1',
                  unsent: shown.unsent - 1,
                  notAccepted: shown.notAccepted,
                  unreadable: shown.unreadable)),
          throwsA(isA<KeptRecordsChanged>()
              .having((e) => e.now.unsent, 'now.unsent', shown.unsent)));
      expect(r.files.files.keys.toSet(), before);
      expect(await r.engine.clearKept('o1', expected: shown), isTrue);
      expect(r.files.files, isEmpty);
    });

    test('a file that does not go keeps the key of the kept store', () async {
      final r = await _revoked();
      addTearDown(r.close);
      r.files.failDelete = true;
      await expectLater(r.engine.clearKept('o1'), throwsA(anything));
      expect(r.keys.keys.keys, [_kid]);
      r.files.failDelete = false;
      expect(await r.engine.clearKept('o1'), isTrue);
      expect(r.keys.keys, isEmpty);
    });
  });

  test(
      'after a failed erase and a new pairing of the same organization, its '
      'next revocation tells the erase listeners again', () async {
    final r = await Rig().ready(tickets: [tk('t1')]);
    addTearDown(r.close);
    var failing = true;
    r.client.addScanKeepingEraser((org,
        {required strict, required keepScans, orgName}) async {
      if (keepScans && failing) throw StateError('storage locked');
    });
    final told = <String>[];
    r.client.addErasedListener(told.add);
    await r.client.deviceRevoked('o1');
    expect(told, ['o1']);
    expect(r.client.deferredErasure, contains('o1'));
    failing = false;
    await r.client.addDevice(_pairAnswer(), eraseUnboundData: true);
    expect(r.client.state.orgs['o1']!.accessToken, 'a2');
    final afterPairing = told.length;
    await r.client.deviceRevoked('o1');
    expect(told.length, afterPairing + 1);
    expect(told.last, 'o1');
  });

  test(
      'a failing erase of another organization is retried with growing '
      'pauses and never touches a scan of the organization in use', () async {
    final two = OrgTokens(
      orgId: 'o2',
      orgName: 'Two',
      accessToken: 'b',
      accessExpiresAt: _t0.add(const Duration(days: 3)),
      refreshToken: 'rb',
      me: const {
        'device': {'id': 'd2'},
        'organization': {'id': 'o2', 'name': 'Two'},
      },
      pairingId: 'p2',
    );
    final r = Rig(
        decisionTimeout: const Duration(seconds: 20),
        tokenStore: MemoryTokenStore(
            TokenState(orgs: {'o1': _tokens(), 'o2': two}, selected: 'o1')));
    await r.ready(tickets: [tk('t1')]);
    addTearDown(r.close);
    var tries = 0;
    r.client.addLocalEraser((org, {required strict}) async {
      if (org != 'o2') return;
      tries++;
      throw StateError('storage locked');
    });
    await r.client.deviceRevoked('o2');
    expect(r.client.deferredErasure, contains('o2'));
    expect(r.client.state.selected, 'o1');
    r.server.scanDelay = const Duration(milliseconds: 3500);
    final result = await r.repo.submit('s1', 'CODE-t1');
    expect(result.verdict, ScanVerdict.admitted);
    expect(result.decidedByPhone, isFalse, reason: 'the server answered');
    // tries at 0 s, 1 s and 3 s: the pause doubles (at most 5 minutes)
    expect(tries, inInclusiveRange(2, 3));
    expect(r.client.deferredErasure, contains('o2'));
  });

  group('the screens', () {
    Future<(Rig, _Share, OrganizerPin)> setUp(WidgetTester tester,
        {bool pin = true}) async {
      final r = (await tester.runAsync(_revoked))!;
      addTearDown(() {
        r.engine.dispose();
        r.repo.dispose();
        r.client.close();
      });
      final share = _Share();
      final organizerPin =
          OrganizerPin(MemoryOrganizerPinStore(), iterations: 2);
      if (pin) await organizerPin.set('123456');
      return (r, share, organizerPin);
    }

    testWidgets(
        'the pairing screen shows the count, the unreadable files apart and '
        'three buttons', (tester) async {
      final (r, share, pin) = await setUp(tester);
      await pumpApp(tester, overrides: [
        offlineEngineProvider.overrideWithValue(r.engine),
        organizerPinProvider.overrideWithValue(pin),
        supportActionsProvider.overrideWithValue(share),
      ]);
      expect(
          find.text('2 entry records did not reach the server '
              '(organization Org, phone revoked).'),
          findsOneWidget);
      expect(find.text('1 saved scan file cannot be read on this phone.'),
          findsOneWidget);
      expect(
          find.byKey(const ValueKey('kept-revoked-export-o1')), findsOneWidget);
      expect(find.byKey(const ValueKey('kept-revoked-log-o1')), findsOneWidget);
      expect(
          find.byKey(const ValueKey('kept-revoked-clear-o1')), findsOneWidget);
    });

    testWidgets('"Send export" shares the records without names',
        (tester) async {
      final (r, share, pin) = await setUp(tester);
      await pumpApp(tester, device: organizer, go: '/settings', overrides: [
        offlineEngineProvider.overrideWithValue(r.engine),
        organizerPinProvider.overrideWithValue(pin),
        supportActionsProvider.overrideWithValue(share),
      ]);
      final export = find.byKey(const ValueKey('kept-revoked-export-o1'));
      await tester.scrollUntilVisible(export, 100);
      await tester.tap(export);
      await tester.pumpAndSettle();
      expect(share.shared, hasLength(1));
      final text = share.shared.single.text;
      expect(text, contains('CODE-t1'));
      expect(text, contains('CODE-t2'));
      expect(text, isNot(contains('Anna')));
      expect(text, isNot(contains('Boris')));

      await tester.tap(find.byKey(const ValueKey('kept-revoked-log-o1')));
      await tester.pumpAndSettle();
      expect(share.shared, hasLength(2));
      expect(share.shared.last.subject, 'Arena MACS log');
    });

    testWidgets(
        '"Clear" deletes only after the confirmation with the count and the '
        'PIN', (tester) async {
      final (r, share, pin) = await setUp(tester);
      await pumpApp(tester, overrides: [
        offlineEngineProvider.overrideWithValue(r.engine),
        organizerPinProvider.overrideWithValue(pin),
        supportActionsProvider.overrideWithValue(share),
      ]);
      final clear = find.byKey(const ValueKey('kept-revoked-clear-o1'));

      // "Cancel" on the question: nothing is asked further, nothing deleted
      await tester.tap(clear);
      await tester.pumpAndSettle();
      expect(
          find.text('2 entry records will be deleted from this phone for '
              'good. Send the export first.\n\n'
              '1 saved scan file cannot be read on this phone.'),
          findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('kept-revoked-clear-cancel')));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('organizer-pin-dialog')), findsNothing);
      expect(r.files.files.keys.toSet(), {_queue, _setAside});

      // "Delete", then a wrong PIN and "Forgot PIN": still nothing deleted
      await tester.tap(clear);
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('kept-revoked-clear-yes')));
      await tester.pumpAndSettle();
      expect(
          find.byKey(const ValueKey('organizer-pin-dialog')), findsOneWidget);
      await tester.enterText(
          find.byKey(const ValueKey('organizer-pin-current')), '000000');
      await tester.tap(find.byKey(const ValueKey('organizer-pin-submit')));
      await tester.pumpAndSettle();
      expect(find.text('The PIN could not be verified.'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('organizer-pin-forgot')));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('organizer-pin-forgot-help')),
          findsOneWidget);
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
      expect(r.files.files.keys.toSet(), {_queue, _setAside});
      expect(find.text('The records were not deleted.'), findsOneWidget);

      // "Delete" and the right PIN: gone
      await tester.tap(clear);
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('kept-revoked-clear-yes')));
      await tester.pumpAndSettle();
      await tester.enterText(
          find.byKey(const ValueKey('organizer-pin-current')), '123456');
      await tester.tap(find.byKey(const ValueKey('organizer-pin-submit')));
      await tester.pumpAndSettle();
      await tester.pumpAndSettle();
      expect(r.files.files, isEmpty);
      expect(r.keys.keys, isEmpty);
      expect(clear, findsNothing);
    });

    testWidgets('no PIN set: "Clear" deletes after the confirmation',
        (tester) async {
      final (r, share, pin) = await setUp(tester, pin: false);
      await pumpApp(tester, overrides: [
        offlineEngineProvider.overrideWithValue(r.engine),
        organizerPinProvider.overrideWithValue(pin),
        supportActionsProvider.overrideWithValue(share),
      ]);
      await tester.tap(find.byKey(const ValueKey('kept-revoked-clear-o1')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('kept-revoked-clear-yes')));
      await tester.pumpAndSettle();
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('organizer-pin-dialog')), findsNothing);
      expect(r.files.files, isEmpty);
    });
  });
}
