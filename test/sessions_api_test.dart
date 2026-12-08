import 'dart:async';
import 'dart:convert';

import 'package:arenasoldout_macs/api/api_client.dart';
import 'package:arenasoldout_macs/api/api_exception.dart';
import 'package:arenasoldout_macs/api/scanner_models.dart';
import 'package:arenasoldout_macs/api/token_store.dart';
import 'package:arenasoldout_macs/data/api_repositories.dart';
import 'package:arenasoldout_macs/data/providers.dart';
import 'package:arenasoldout_macs/data/repositories.dart';
import 'package:arenasoldout_macs/domain/models.dart';
import 'package:arenasoldout_macs/features/sessions/sessions_screen.dart';
import 'package:arenasoldout_macs/l10n/app_localizations.dart';
import 'package:arenasoldout_macs/util/venue_time.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

final _t0 = DateTime.utc(2026, 11, 28, 12);

Map<String, dynamic> sessionJson(String id,
        {String start = '2026-12-05T19:00:00Z',
        String? doors = '2026-12-05T18:00:00Z',
        String status = 'scheduled',
        String tz = 'Europe/Prague'}) =>
    {
      'session_id': id,
      'event_id': 'e-$id',
      'title': 'Show $id',
      'venue_name': 'Hall',
      'venue_timezone': tz,
      'start_at': start,
      'end_at': '2026-12-05T22:00:00Z',
      'doors_open_at': doors,
      'status': status,
      'control_only': false,
      'counters': {'tickets_total': 320, 'entered': 114},
      'something_new': 1,
    };

Map<String, dynamic> listJson(List<Map<String, dynamic>> s,
        {bool hasMore = false}) =>
    {
      'server_time': '2026-11-28T18:00:00Z',
      'has_more': hasMore,
      'sessions': s,
    };

http.Response jsonRes(int status, Object body, {Map<String, String>? h}) =>
    http.Response(jsonEncode(body), status,
        headers: {'content-type': 'application/json', ...?h});

OrgTokens tokensOf(String org) => OrgTokens(
      orgId: org,
      orgName: 'Org $org',
      accessToken: 'a-$org',
      accessExpiresAt: _t0.add(const Duration(hours: 1)),
      refreshToken: 'r-$org',
      me: {
        'device': {'id': 'd'},
        'organization': {'id': org, 'name': 'Org $org'},
      },
      pairingId: 'p-$org',
    );

/// A cache whose write can be held back, to end an erase while a list is
/// being written.
class GatedCacheStore extends MemorySessionsCacheStore {
  bool holdNextRead = false;
  bool holdNextWrite = false;
  final readStarted = Completer<void>();
  final releaseRead = Completer<void>();
  final writeStarted = Completer<void>();
  final release = Completer<void>();

  @override
  Future<String?> read(String orgId) async {
    final old = await super.read(orgId);
    if (holdNextRead) {
      holdNextRead = false;
      readStarted.complete();
      await releaseRead.future;
    }
    return old;
  }

  @override
  Future<void> write(String orgId, String value) async {
    if (holdNextWrite) {
      holdNextWrite = false;
      writeStarted.complete();
      await release.future;
    }
    return super.write(orgId, value);
  }
}

class GatedCacheDeletionStore extends MemorySessionsCacheStore {
  final deletionStarted = Completer<void>();
  final releaseDeletion = Completer<void>();
  bool failDeletion = true;

  @override
  Future<void> delete(String orgId) async {
    if (!deletionStarted.isCompleted) deletionStarted.complete();
    await releaseDeletion.future;
    if (failDeletion) throw StateError('protected cache');
    await super.delete(orgId);
  }
}

/// Answer of the code exchange for [org], as `addDevice` reads it.
Map<String, dynamic> pairResponseOf(String org) => {
      'me': {
        'device': {'id': 'd'},
        'organization': {'id': org, 'name': 'Org $org'},
      },
      'access_token': 'a-$org',
      'access_expires_at': _t0.add(const Duration(hours: 1)).toIso8601String(),
      'refresh_token': 'r-$org',
    };

class Rig {
  Rig(this.handler,
      {List<String> orgs = const ['o1'], MemorySessionsCacheStore? store})
      : cache = store ?? MemorySessionsCacheStore() {
    final st = TokenState(
        orgs: {for (final o in orgs) o: tokensOf(o)}, selected: orgs.first);
    client = ApiClient(
      baseUrl: 'https://api.test',
      http: MockClient((req) async {
        calls.add(req);
        return handler(req);
      }),
      store: MemoryTokenStore(st),
      now: () => _t0,
      writeRetryDelay: Duration.zero,
      refreshBackoffBase: Duration.zero,
    );
    repo = ApiSessionsRepository(client, cache, now: () => clock);
  }
  final FutureOr<http.Response> Function(http.Request) handler;
  final calls = <http.Request>[];
  final MemorySessionsCacheStore cache;
  late final ApiClient client;
  late final ApiSessionsRepository repo;
  DateTime clock = _t0;
}

Future<void> settle() async {
  for (var i = 0; i < 20; i++) {
    await Future<void>.delayed(Duration.zero);
  }
}

/// Lets the mock HTTP answers and the providers run, in widget tests.
Future<void> flushAsync(WidgetTester tester) async {
  for (var i = 0; i < 3; i++) {
    await tester.runAsync(() => Future<void>.delayed(Duration.zero));
    await tester.pump();
  }
}

/// "me" for the device refresh, the session list for everything else.
FutureOr<http.Response> meOrSessions(http.Request req) =>
    req.url.path.endsWith('/scanner-app/me')
        ? jsonRes(200, tokensOf('o1').me)
        : jsonRes(200, listJson([sessionJson('s1')]));

void main() {
  test('parses a list: null doors_open_at, unknown fields, has_more', () async {
    final r = Rig((_) => jsonRes(
        200,
        listJson([
          sessionJson('s1'),
          sessionJson('s2', doors: null, status: 'cancelled'),
        ], hasMore: true),
        h: {'etag': '"v1"'}));
    await r.client.init();
    final snap = await r.repo.snapshot();
    expect(snap.sessions.length, 2);
    expect(snap.hasMore, isTrue);
    expect(snap.fromCache, isFalse);
    final a = snap.sessions[0];
    expect(a.name, 'Show s1');
    expect(a.venue, 'Hall');
    expect(a.venueTimezone, 'Europe/Prague');
    expect(a.doorsOpenAt, DateTime.utc(2026, 12, 5, 18));
    expect(a.endsAt, DateTime.utc(2026, 12, 5, 22));
    expect(a.entered, 114);
    expect(a.total, 320);
    expect(a.isCancelled, isFalse);
    expect(snap.sessions[1].doorsOpenAt, isNull);
    expect(snap.sessions[1].isCancelled, isTrue);
    expect(r.calls.single.headers['If-None-Match'], isNull);
    expect(r.calls.single.url.path, '/v1/scanner-app/sessions');
  });

  test('a missing required field is a BadResponseException', () async {
    final bad = sessionJson('s1')..remove('title');
    final r = Rig((_) => jsonRes(200, listJson([bad])));
    await r.client.init();
    await expectLater(r.repo.snapshot(), throwsA(isA<BadResponseException>()));
    expect(r.cache.data, isEmpty);

    final r2 =
        Rig((_) => jsonRes(200, {'server_time': '2026-11-28T18:00:00Z'}));
    await r2.client.init();
    await expectLater(r2.repo.snapshot(), throwsA(isA<BadResponseException>()));
  });

  test('304 keeps the list and sends If-None-Match', () async {
    var n = 0;
    final r = Rig((req) {
      n++;
      if (n == 1) {
        return jsonRes(200, listJson([sessionJson('s1')]), h: {'etag': '"v1"'});
      }
      return http.Response('', 304);
    });
    await r.client.init();
    await r.repo.snapshot();
    r.clock = _t0.add(const Duration(minutes: 5));
    final snap = await r.repo.snapshot();
    expect(r.calls[1].headers['If-None-Match'], '"v1"');
    expect(snap.sessions.single.id, 's1');
    expect(snap.fromCache, isFalse);
    expect(snap.receivedAt, r.clock);
  });

  test('network error and 5xx show the cached list with its time', () async {
    var mode = 'ok';
    final r = Rig((req) {
      if (mode == 'net') throw http.ClientException('offline');
      if (mode == '5xx')
        return jsonRes(503, {
          'error': {'code': 'x'}
        });
      return jsonRes(200, listJson([sessionJson('s1')]), h: {'etag': '"v1"'});
    });
    await r.client.init();
    await r.repo.snapshot();
    mode = 'net';
    r.clock = _t0.add(const Duration(hours: 1));
    var snap = await r.repo.snapshot();
    expect(snap.fromCache, isTrue);
    expect(snap.receivedAt, _t0);
    expect(snap.sessions.single.id, 's1');
    mode = '5xx';
    snap = await r.repo.snapshot();
    expect(snap.fromCache, isTrue);
    expect(snap.receivedAt, _t0);
  });

  test('network error without a cached list is an error', () async {
    final r = Rig((_) => throw http.ClientException('offline'));
    await r.client.init();
    await expectLater(r.repo.snapshot(), throwsA(isA<NetworkException>()));
  });

  test('the cache is kept per organization', () async {
    final r = Rig((_) => jsonRes(200, listJson([sessionJson('s1')])),
        orgs: ['o1', 'o2']);
    await r.client.init();
    await r.repo.snapshot();
    await r.client.selectOrganization('o2');
    await r.repo.snapshot();
    expect(r.cache.data.keys.toSet(), {'o1', 'o2'});
    await r.client.forget('o1');
    await settle();
    expect(r.cache.data.keys.toSet(), {'o2'});
  });

  test('the cache is erased on unpair', () async {
    final r = Rig((req) => req.method == 'DELETE'
        ? http.Response('', 204)
        : jsonRes(200, listJson([sessionJson('s1')])));
    await r.client.init();
    await r.repo.snapshot();
    expect(r.cache.data.containsKey('o1'), isTrue);
    await r.client.unpair('o1');
    expect(r.cache.data, isEmpty);
  });

  test('a delayed cache read cannot send a GET or fall back after re-pair',
      () async {
    final store = GatedCacheStore();
    var networkOffline = false;
    final r = Rig((_) {
      if (networkOffline) throw http.ClientException('offline');
      return jsonRes(200, listJson([sessionJson('private-old-session')]));
    }, store: store);
    await r.client.init();
    await r.repo.snapshot();
    store.holdNextRead = true;
    networkOffline = true;
    final reading =
        expectLater(r.repo.snapshot(), throwsA(isA<NotPairedException>()));
    await store.readStarted.future;

    await r.client.addDevice(pairResponseOf('o1'));
    store.releaseRead.complete();
    await reading;
    expect(r.calls, hasLength(1));
    expect(store.data, isEmpty);
  });

  test('unpair waits for a cache write that was already in progress', () async {
    final store = GatedCacheStore()..holdNextWrite = true;
    final r = Rig(
        (req) => req.method == 'DELETE'
            ? http.Response('', 204)
            : jsonRes(200, listJson([sessionJson('s1')])),
        store: store);
    await r.client.init();
    final pending =
        expectLater(r.repo.snapshot(), throwsA(isA<NotPairedException>()));
    await store.writeStarted.future;

    var done = false;
    final wiping = r.client.unpair('o1').then((_) => done = true);
    await settle();
    expect(done, isFalse);

    store.release.complete();
    await pending;
    await wiping;
    expect(store.data, isEmpty);
  });

  test('the cache is erased on revocation', () async {
    var revoked = false;
    final r = Rig((req) {
      if (revoked) {
        return jsonRes(401, {
          'error': {'code': kDeviceRevokedCode, 'message': 'x'}
        });
      }
      return jsonRes(200, listJson([sessionJson('s1')]));
    });
    await r.client.init();
    await r.repo.snapshot();
    expect(r.cache.data.containsKey('o1'), isTrue);
    revoked = true;
    await expectLater(
        r.repo.snapshot(), throwsA(isA<DeviceRevokedException>()));
    await settle();
    expect(r.cache.data, isEmpty);
  });

  test('an erase and re-pair during a write leaves no copy of the old list',
      () async {
    final store = GatedCacheStore()..holdNextWrite = true;
    final r =
        Rig((_) => jsonRes(200, listJson([sessionJson('s1')])), store: store);
    await r.client.init();
    final pending =
        expectLater(r.repo.snapshot(), throwsA(isA<NotPairedException>()));
    await store.writeStarted.future; // the old answer is being written
    await r.client.forget('o1'); // erased while the write is in flight
    final repairing = r.client.addDevice(pairResponseOf('o1'));
    await settle();
    expect(r.client.state.current, isNull);
    store.release.complete();
    await pending;
    await repairing;
    await settle();
    expect(store.data.containsKey('o1'), isFalse);
  });

  test('a replacement cannot see an older pairing cache before erasure',
      () async {
    final store = GatedCacheDeletionStore();
    var networkOffline = false;
    final r = Rig((_) {
      if (networkOffline) throw http.ClientException('offline');
      return jsonRes(200, listJson([sessionJson('private-old-session')]));
    }, store: store);
    await r.client.init();
    await r.repo.snapshot();
    final previous = r.client.state.current!.pairingId;
    networkOffline = true;
    final repairing = expectLater(r.client.addDevice(pairResponseOf('o1')),
        throwsA(isA<LocalErasureException>()));
    await store.deletionStarted.future;

    expect(r.client.state.current!.pairingId, previous);
    await expectLater(r.repo.snapshot(), throwsA(isA<NotPairedException>()));
    store.releaseDeletion.complete();
    await repairing;
    expect(r.client.state.current!.pairingId, previous);

    store.failDeletion = false;
    await r.client.addDevice(pairResponseOf('o1'));
    expect(r.client.state.current!.pairingId, isNot(previous));
    await expectLater(r.repo.snapshot(), throwsA(isA<NetworkException>()));
    expect(store.data, isEmpty);
  });

  test('a list read after an erase is kept again', () async {
    final r = Rig((_) => jsonRes(200, listJson([sessionJson('s1')])));
    await r.client.init();
    await r.repo.snapshot();
    await r.client.forget('o1');
    await r.client.addDevice(pairResponseOf('o1'));
    await settle();
    await r.repo.snapshot();
    expect(r.cache.data.containsKey('o1'), isTrue);
  });

  testWidgets('no refresh while paused; one request on resume', (tester) async {
    final r = Rig(meOrSessions);
    await tester.runAsync(() => r.client.init());
    final container = ProviderContainer(overrides: [
      apiClientProvider.overrideWithValue(r.client),
      sessionsRepositoryProvider.overrideWithValue(r.repo),
      sessionsCacheStoreProvider.overrideWithValue(r.cache),
    ]);
    addTearDown(container.dispose);
    await tester.pumpWidget(UncontrolledProviderScope(
      container: container,
      child: const MaterialApp(
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: SessionsScreen(),
      ),
    ));
    await flushAsync(tester);
    int sessionCalls() => r.calls
        .where((q) => q.url.path == ApiSessionsRepository.listPath)
        .length;
    final base = sessionCalls();
    expect(base, greaterThanOrEqualTo(1));

    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
    await tester.pump();
    await tester.pump(kSessionsRefreshEvery * 3);
    expect(sessionCalls(), base, reason: 'no refresh in the background');

    // the platform comes back through hidden and inactive, as Flutter requires
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    await tester.pump();
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await flushAsync(tester);
    expect(sessionCalls(), base + 1, reason: 'one request on return');
  });

  test('after the organization in use changes, the list is read for it',
      () async {
    final r = Rig(meOrSessions, orgs: ['o1', 'o2']);
    await r.client.init();
    final container = ProviderContainer(overrides: [
      apiClientProvider.overrideWithValue(r.client),
      sessionsRepositoryProvider.overrideWithValue(r.repo),
      sessionsCacheStoreProvider.overrideWithValue(r.cache),
    ]);
    addTearDown(container.dispose);
    container.listen(sessionsSnapshotProvider, (_, __) {});
    await container.read(sessionsSnapshotProvider.future);
    String lastListAuth() => r.calls
        .lastWhere((q) => q.url.path == ApiSessionsRepository.listPath)
        .headers['Authorization']!;
    expect(lastListAuth(), 'Bearer a-o1');

    await container.read(deviceProvider.notifier).selectOrganization('o2');
    await container.read(sessionsSnapshotProvider.future);
    expect(lastListAuth(), 'Bearer a-o2');
  });

  test('byId: the session, and 404 session_not_found is null', () async {
    final r = Rig((req) {
      if (req.url.path.endsWith('/s1')) {
        return jsonRes(200, {
          ...sessionJson('s1'),
          'server_time': '2026-11-28T18:00:00Z',
        });
      }
      return jsonRes(404, {
        'error': {'code': kSessionNotFound, 'message': 'x'}
      });
    });
    await r.client.init();
    final s = await r.repo.byId('s1');
    expect(s?.id, 's1');
    expect(await r.repo.byId('nope'), isNull);
  });

  test('summary is still not available', () async {
    final r = Rig((_) => http.Response('', 500));
    await expectLater(
        r.repo.summary('s1'), throwsA(isA<NotAvailableYetException>()));
  });

  group('venue timezone', () {
    test('session grouping uses trusted server time across midnight', () {
      var wall = DateTime.utc(2026, 12, 4, 23, 55);
      final clock = ServerClock(now: () => wall, elapsed: () => Duration.zero);
      final container = ProviderContainer(overrides: [
        clockProvider.overrideWithValue(() => wall),
        serverClockProvider.overrideWithValue(clock),
      ]);
      addTearDown(container.dispose);
      final now = container.read(sessionsClockProvider);
      expect(now(), wall);
      clock.observe(DateTime.utc(2026, 12, 5, 0, 5), receivedAt: wall);
      expect(now(), DateTime.utc(2026, 12, 5, 0, 5));

      wall = DateTime.utc(2026, 12, 4, 23);
      expect(now(), wall);
    });

    EventSession at(String start, String tz) =>
        parseSession(sessionJson('s', start: start, tz: tz));

    test('23:30 Prague is that evening whatever the phone clock says', () {
      // 2026-12-05 23:30 in Prague (UTC+1) = 22:30Z
      final s = at('2026-12-05T22:30:00Z', 'Europe/Prague');
      // 23:50 Prague = 22:50Z: today in Prague
      final nowInVenue = DateTime.utc(2026, 12, 5, 22, 50);
      expect(bucketOf(s, nowInVenue), SessionBucket.today);
      // 01:10 Dec 6 in Prague = 00:10Z Dec 6: the day is over there
      final later = DateTime.utc(2026, 12, 6, 0, 10);
      expect(bucketOf(s, later), SessionBucket.past);
      // a phone set to UTC would see Dec 5 vs Dec 6 as well, but one set to
      // New York still sees Dec 5 (19:10): the venue's answer must differ
      expect(venueDay(later, 'America/New_York'),
          venueDay(s.startsAt, 'America/New_York'));
      expect(venueDay(later, 'Europe/Prague'),
          isNot(venueDay(s.startsAt, 'Europe/Prague')));
    });

    test('00:30 Prague on the 6th is upcoming at 21:00 Prague on the 5th', () {
      final s = at('2026-12-05T23:30:00Z', 'Europe/Prague'); // 00:30 Dec 6
      final now = DateTime.utc(2026, 12, 5, 20); // 21:00 Dec 5 Prague
      expect(bucketOf(s, now), SessionBucket.upcoming);
      // by the UTC calendar both are Dec 5 ("today"): not what the venue says
      expect(venueDay(s.startsAt, 'UTC'), venueDay(now, 'UTC'));
    });

    group('a session running past midnight', () {
      // 22:00 Dec 5 to 02:00 Dec 6 in Prague (UTC+1)
      EventSession overnight() {
        final j = sessionJson('n',
            start: '2026-12-05T21:00:00Z', tz: 'Europe/Prague');
        j['end_at'] = '2026-12-06T01:00:00Z';
        return parseSession(j);
      }

      test('00:30 Prague on the 6th is still today', () {
        // 00:30 Dec 6 Prague = 23:30Z Dec 5
        expect(bucketOf(overnight(), DateTime.utc(2026, 12, 5, 23, 30)),
            SessionBucket.today);
      });

      test('03:00 Prague on the 6th (the end day) is still today', () {
        // 03:00 Dec 6 Prague = 02:00Z Dec 6
        expect(bucketOf(overnight(), DateTime.utc(2026, 12, 6, 2)),
            SessionBucket.today);
      });

      test('00:30 Prague on the 7th is past', () {
        // 00:30 Dec 7 Prague = 23:30Z Dec 6
        expect(bucketOf(overnight(), DateTime.utc(2026, 12, 6, 23, 30)),
            SessionBucket.past);
      });

      test('no endsAt and started yesterday is past', () {
        final s = EventSession(
          id: 'y',
          name: 'Y',
          venue: 'Hall',
          startsAt: DateTime.utc(2026, 12, 5, 21),
          entered: 0,
          total: 0,
          venueTimezone: 'Europe/Prague',
        );
        expect(s.endsAt, isNull);
        expect(bucketOf(s, DateTime.utc(2026, 12, 6, 12)), SessionBucket.past);
      });

      test('starts tomorrow is upcoming', () {
        final s = parseSession(sessionJson('t',
            start: '2026-12-06T21:00:00Z', tz: 'Europe/Prague'));
        expect(
            bucketOf(s, DateTime.utc(2026, 12, 5, 12)), SessionBucket.upcoming);
      });
    });

    test('shown time is the venue wall clock', () {
      final w = venueWall(DateTime.utc(2026, 12, 5, 22, 30), 'Europe/Prague');
      expect([w.day, w.hour, w.minute], [5, 23, 30]);
      final ny =
          venueWall(DateTime.utc(2026, 12, 5, 22, 30), 'America/New_York');
      expect([ny.day, ny.hour, ny.minute], [5, 17, 30]);
    });

    test('an unknown zone falls back to the phone, never throws', () {
      final t = DateTime.utc(2026, 12, 5, 22, 30);
      expect(venueWall(t, 'Mars/Olympus'), t.toLocal());
      expect(venueWall(t, ''), t.toLocal());
    });
  });
}
