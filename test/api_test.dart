import 'dart:async';
import 'dart:convert';

import 'package:arenasoldout_macs/api/api_client.dart';
import 'package:arenasoldout_macs/api/api_exception.dart';
import 'package:arenasoldout_macs/api/pair_code.dart';
import 'package:arenasoldout_macs/api/token_store.dart';
import 'package:arenasoldout_macs/data/api_repositories.dart';
import 'package:arenasoldout_macs/data/providers.dart';
import 'package:arenasoldout_macs/data/repositories.dart';
import 'package:arenasoldout_macs/domain/models.dart';
import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import 'helpers.dart';

final _now = DateTime.utc(2026, 11, 28, 12);

Map<String, dynamic> meBody(String org,
        {String kind = 'organizer', String label = 'Pixel'}) =>
    {
      'device': {'id': 'd-$org', 'label': label, 'platform': 'android'},
      'organization': {'id': org, 'name': 'Org $org'},
      'kind': kind,
      'permissions': ['scan.perform'],
      if (kind == 'pass')
        'pass': {
          'id': 'p1',
          'label': 'Door',
          'kind': 'scanner',
          'valid_from': '2026-11-28T10:00:00Z',
          'valid_until': '2026-11-29T10:00:00Z',
          'sessions': [],
        },
    };

http.Response json(int status, Object body, {Map<String, String>? headers}) =>
    http.Response(jsonEncode(body), status, headers: {
      'content-type': 'application/json',
      ...?headers,
    });

http.Response apiError(int status, String code, {Map<String, String>? h}) =>
    json(
        status,
        {
          'error': {'code': code, 'message': 'x'}
        },
        headers: h);

http.Response pairOk(String org,
        {String access = 'a1',
        String refresh = 'r1',
        Duration life = const Duration(hours: 1),
        String kind = 'organizer'}) =>
    json(201, {
      'access_token': access,
      'access_expires_at': _now.add(life).toIso8601String(),
      'refresh_token': refresh,
      'me': meBody(org, kind: kind),
    });

class Clock {
  DateTime t = _now;
  DateTime call() => t;
}

class Rig {
  Rig(this.handler,
      {TokenState? initial,
      TokenStore? store,
      http.Client? httpClient,
      Duration timeout = const Duration(seconds: 15),
      Duration storeTimeout = const Duration(seconds: 5),
      Duration unpairTimeout = const Duration(seconds: 10)}) {
    this.store = store ?? MemoryTokenStore(initial);
    client = ApiClient(
      baseUrl: 'https://api.test',
      http: httpClient ??
          MockClient((req) async {
            calls.add(req);
            return handler(req);
          }),
      store: this.store,
      now: clock.call,
      timeout: timeout,
      storeTimeout: storeTimeout,
      unpairTimeout: unpairTimeout,
      writeRetryDelay: Duration.zero,
    );
  }

  final FutureOr<http.Response> Function(http.Request) handler;
  final List<http.Request> calls = [];
  final clock = Clock();
  late final TokenStore store;
  late final ApiClient client;

  int count(String path) => calls.where((r) => r.url.path == path).length;
}

/// A store whose writes and reads can be made to fail.
class FakeStore implements TokenStore {
  FakeStore([TokenState? initial]) : saved = initial ?? const TokenState();
  TokenState saved;
  int failWrites = 0;
  bool failAllWrites = false;
  bool failReads = false;
  int writeCalls = 0;

  @override
  Future<TokenState> read() async {
    if (failReads) throw const TokenStoreReadException('locked');
    return saved;
  }

  @override
  Future<void> write(TokenState state) async {
    writeCalls++;
    if (failAllWrites) throw Exception('disk full');
    if (failWrites > 0) {
      failWrites--;
      throw Exception('disk busy');
    }
    saved = state;
  }
}

class GatedTokenDeletionStore extends FakeStore {
  GatedTokenDeletionStore(super.initial);

  final deletionStarted = Completer<void>();
  final releaseDeletion = Completer<void>();
  final deletionFinished = Completer<void>();
  int deletionAttempts = 0;

  @override
  Future<void> write(TokenState state) async {
    final deletesTokens = state.orgs.isEmpty &&
        !state.hasPendingWipe &&
        state.deferredErasure.isEmpty;
    if (deletesTokens && ++deletionAttempts == 1) {
      deletionStarted.complete();
      await releaseDeletion.future;
      await super.write(state);
      deletionFinished.complete();
      return;
    }
    await super.write(state);
  }
}

class GatedTokenWriteStore extends FakeStore {
  GatedTokenWriteStore(super.initial);

  final started = Completer<void>();
  final release = Completer<void>();
  final snapshots = <TokenState>[];

  @override
  Future<void> write(TokenState state) async {
    snapshots.add(state);
    if (snapshots.length == 1) {
      started.complete();
      await release.future;
    }
    await super.write(state);
  }
}

http.Response refreshOk(String access, String refresh) => json(200, {
      'access_token': access,
      'access_expires_at': _now.add(const Duration(hours: 1)).toIso8601String(),
      'refresh_token': refresh,
    });

/// An answer whose headers arrive and whose body never does.
http.Client stalledClient(List<http.BaseRequest> calls) =>
    MockClient.streaming((req, _) async {
      calls.add(req);
      return http.StreamedResponse(StreamController<List<int>>().stream, 200);
    });

Future<void> settle() async {
  for (var i = 0; i < 20; i++) {
    await Future<void>.delayed(Duration.zero);
  }
}

OrgTokens tokens(String org,
        {String access = 'a1',
        String refresh = 'r1',
        Duration life = const Duration(hours: 1)}) =>
    OrgTokens(
      orgId: org,
      orgName: 'Org $org',
      accessToken: access,
      accessExpiresAt: _now.add(life),
      refreshToken: refresh,
      me: meBody(org),
      pairingId: 'p-$org',
    );

TokenState stateOf(List<OrgTokens> t, String selected) =>
    TokenState(orgs: {for (final x in t) x.orgId: x}, selected: selected);

Future<Rig> rigWith(
    FutureOr<http.Response> Function(http.Request) h, List<OrgTokens> t,
    {FakeStore? store}) async {
  final initial = stateOf(t, t.first.orgId);
  store?.saved = initial;
  final r = Rig(h, initial: initial, store: store);
  await r.client.init();
  return r;
}

void main() {
  group('pair code', () {
    test('is normalized', () {
      expect(normalizePairCode('abcd2345'), 'ABCD2345');
      expect(normalizePairCode(' abcd - 2345 '), 'ABCD2345');
      expect(normalizePairCode('ABCD-2345'), 'ABCD2345');
      expect(parsePairInput(' abcd-2345 '), 'ABCD2345');
      expect(parsePairInput('https://api.arenasoldout.com/scan/pair#abcd2345'),
          'ABCD2345');
      expect(parsePairInput('   '), isNull);
    });

    // item 5: exactly 8 characters of the A.1 alphabet
    test('a wrong length or a look-alike character is refused locally', () {
      expect(isValidPairCode('ABCD2345'), isTrue);
      expect(parsePairInput('ABCD234'), isNull); // 7
      expect(parsePairInput('ABCD23456'), isNull); // 9
      for (final bad in [
        'ABCD2340',
        'ABCD234O',
        'ABCD2341',
        'ABCD234I',
        'ABCD234L'
      ]) {
        expect(parsePairInput(bad), isNull, reason: bad);
      }
      expect(parsePairInput('ORG00001'), isNull);
      expect(parsePairInput('ABCD_345'), isNull);
    });

    // item 5: https + the API host + /scan/pair + code after #
    test('a link is read only from https, the API host and the pairing path',
        () {
      expect(
          pairCodeFromUri(
              Uri.parse('https://api.arenasoldout.com/scan/pair#abcd-2345')),
          'ABCD2345');
      expect(
          pairCodeFromUri(
              Uri.parse('https://API.arenasoldout.com/scan/pair/#ABCD2345')),
          'ABCD2345');
      for (final bad in [
        'https://api.arenasoldout.com/other#ABCD2345',
        'https://api.arenasoldout.com/scan/pair',
        'https://api.arenasoldout.com/x/scan/pair#ABCD2345',
        'https://evil.example/scan/pair#ABCD2345',
        'https://api.arenasoldout.com.evil.example/scan/pair#ABCD2345',
        'http://api.arenasoldout.com/scan/pair#ABCD2345',
        'arenasoldout://arenasoldout.com/scan/pair#ABCD2345',
        'arenasoldout://api.arenasoldout.com/scan/pair#ABCD2345',
        'https://api.arenasoldout.com/scan/pair?code=ABCD2345',
        'https://api.arenasoldout.com/scan/pair#ABCD234',
      ]) {
        expect(pairCodeFromUri(Uri.parse(bad)), isNull, reason: bad);
        expect(parsePairInput(bad), isNull, reason: bad);
      }
      expect(
          pairCodeFromUri(Uri.parse('https://api.test/scan/pair#ABCD2345'),
              host: 'api.test'),
          'ABCD2345');
    });
  });

  group('pairing', () {
    late Rig rig;
    late ApiDeviceRepository repo;

    Future<void> setUpWith(
        FutureOr<http.Response> Function(http.Request) h) async {
      rig = Rig(h);
      await rig.client.init();
      repo = ApiDeviceRepository(rig.client, platform: 'android');
    }

    test('success stores the tokens and builds the organizer device', () async {
      await setUpWith((r) => pairOk('o1'));
      final info = await repo.pair('abcd-2345');
      expect(info!.role, DeviceRole.organizer);
      expect(info.canSeeGuestNames, isTrue);
      final req = rig.calls.single;
      expect(req.url.toString(), 'https://api.test/v1/scanner-app/pair');
      expect(req.headers['X-Client-Channel'], 'scanner_app');
      expect(req.headers.containsKey('Authorization'), isFalse);
      final body = jsonDecode(req.body) as Map;
      expect(body['code'], 'ABCD2345');
      expect(body['platform'], 'android');
      expect(body.containsKey('controller_name'), isFalse);
      expect(rig.client.state.selected, 'o1');
      expect((await rig.store.read()).orgs['o1']!.accessToken, 'a1');
    });

    test('a pass is a controller without guest names and sends the name',
        () async {
      await setUpWith((r) => pairOk('o1', kind: 'pass'));
      final info = await repo.pair('ABCD2345', controllerName: ' Eva ');
      expect(info!.role, DeviceRole.controller);
      expect(info.canSeeGuestNames, isFalse);
      expect(
          (jsonDecode(rig.calls.single.body) as Map)['controller_name'], 'Eva');
    });

    test('an empty code never reaches the server', () async {
      await setUpWith((r) => pairOk('o1'));
      expect(await repo.pair('  - '), isNull);
      expect(rig.calls, isEmpty);
    });

    test('the three refusals are three different failures', () async {
      await setUpWith((r) => apiError(404, kCodeNotFound));
      await expectLater(
          repo.pair('ABCD2345'),
          throwsA(isA<PairException>()
              .having((e) => e.failure, 'failure', PairFailure.codeNotFound)));

      await setUpWith((r) => apiError(409, kPassFull));
      await expectLater(
          repo.pair('ABCD2345'),
          throwsA(isA<PairException>()
              .having((e) => e.failure, 'failure', PairFailure.passFull)));

      await setUpWith(
          (r) => apiError(429, kTooManyAttempts, h: {'retry-after': '42'}));
      await expectLater(
          repo.pair('ABCD2345'),
          throwsA(isA<PairException>()
              .having((e) => e.failure, 'failure', PairFailure.tooManyAttempts)
              .having((e) => e.retryAfter, 'retryAfter',
                  const Duration(seconds: 42))));
      expect(rig.client.state.orgs, isEmpty);
    });

    test('no connection is its own failure and stores nothing', () async {
      await setUpWith((r) => throw http.ClientException('offline'));
      await expectLater(
          repo.pair('ABCD2345'),
          throwsA(isA<PairException>()
              .having((e) => e.failure, 'failure', PairFailure.network)));
      expect(rig.client.state.orgs, isEmpty);
    });

    // item 5
    test('a code of the wrong length never reaches the server', () async {
      await setUpWith((r) => pairOk('o1'));
      expect(await repo.pair('ABCD234'), isNull);
      expect(await repo.pair('ABCD-23450'), isNull);
      expect(
          await repo.pair('https://evil.example/scan/pair#ABCD2345'), isNull);
      expect(rig.calls, isEmpty);
    });

    // item 6
    test('a broken answer is a bad response and stores nothing', () async {
      final ok = jsonDecode(pairOk('o1').body) as Map<String, dynamic>;
      final broken = <Object>[
        {...ok}..remove('refresh_token'),
        {...ok, 'access_token': 42},
        {...ok, 'access_token': null},
        {...ok, 'access_expires_at': 'tomorrow'},
        {...ok}..remove('me'),
        {
          ...ok,
          'me': {'organization': 'o1'}
        },
        {
          ...ok,
          'me': {
            'organization': {'name': 'no id'}
          }
        },
        [ok],
      ];
      for (final body in broken) {
        await setUpWith((r) => json(201, body));
        await expectLater(
            repo.pair('ABCD2345'),
            throwsA(isA<PairException>()
                .having((e) => e.failure, 'failure', PairFailure.badResponse)),
            reason: '$body');
        expect(rig.client.state.orgs, isEmpty);
        expect((await rig.store.read()).orgs, isEmpty);
      }
      await setUpWith((r) => http.Response('<html>proxy</html>', 201));
      await expectLater(
          repo.pair('ABCD2345'),
          throwsA(isA<PairException>()
              .having((e) => e.failure, 'failure', PairFailure.badResponse)));
    });

    // item 6: a stored entry can never hold the string "null"
    test('a stored entry with a null token is refused, not read as "null"', () {
      final j = tokens('o1').toJson()..['refresh_token'] = null;
      expect(() => OrgTokens.fromJson(j), throwsFormatException);
    });
  });

  group('refresh_expires_at', () {
    test('pair answer: stored and survives a write/read of the store',
        () async {
      final body = jsonDecode(pairOk('o1').body) as Map<String, dynamic>;
      body['refresh_expires_at'] = '2027-02-01T10:00:00Z';
      final rig = Rig((r) => json(201, body));
      await rig.client.init();
      await ApiDeviceRepository(rig.client, platform: 'android')
          .pair('ABCD2345');
      final saved = (await rig.store.read()).orgs['o1']!;
      expect(saved.refreshExpiresAt, DateTime.utc(2027, 2, 1, 10));
      final again = OrgTokens.fromJson(
          jsonDecode(jsonEncode(saved.toJson())) as Map<String, dynamic>);
      expect(again.refreshExpiresAt, DateTime.utc(2027, 2, 1, 10));
    });

    test('refresh answer replaces it; an entry without it still loads',
        () async {
      final rig = await rigWith((r) {
        if (r.url.path.endsWith('/refresh')) {
          return json(200, {
            'access_token': 'a2',
            'access_expires_at':
                _now.add(const Duration(hours: 1)).toIso8601String(),
            'refresh_token': 'r2',
            'refresh_expires_at': '2027-03-01T00:00:00Z',
          });
        }
        return json(200, meBody('o1'));
      }, [tokens('o1', life: const Duration(minutes: 4))]);
      expect(tokens('o1').refreshExpiresAt, isNull);
      await rig.client.authed('GET', '/v1/scanner-app/me');
      expect((await rig.store.read()).orgs['o1']!.refreshExpiresAt,
          DateTime.utc(2027, 3, 1));
    });
  });

  group('tokens', () {
    test('are renewed ahead of time, 5 minutes before the end', () async {
      final rig = await rigWith((r) {
        if (r.url.path.endsWith('/refresh')) {
          return json(200, {
            'access_token': 'a2',
            'access_expires_at':
                _now.add(const Duration(hours: 1)).toIso8601String(),
            'refresh_token': 'r2',
          });
        }
        return json(200, meBody('o1'));
      }, [tokens('o1', life: const Duration(minutes: 4))]);

      await rig.client.authed('GET', '/v1/scanner-app/me');
      expect(rig.calls.map((c) => c.url.path),
          ['/v1/scanner-app/token/refresh', '/v1/scanner-app/me']);
      expect(rig.calls.last.headers['Authorization'], 'Bearer a2');
      expect(rig.calls.first.headers.containsKey('Authorization'), isFalse);
      expect((jsonDecode(rig.calls.first.body) as Map)['refresh_token'], 'r1');
      final saved = (await rig.store.read()).orgs['o1']!;
      expect(saved.refreshToken, 'r2');
    });

    test('a fresh token is not renewed', () async {
      final rig = await rigWith((r) => json(200, meBody('o1')),
          [tokens('o1', life: const Duration(minutes: 6))]);
      await rig.client.authed('GET', '/v1/scanner-app/me');
      expect(rig.count('/v1/scanner-app/token/refresh'), 0);
    });

    test('one retry after a 401, with the renewed token', () async {
      var meCalls = 0;
      final rig = await rigWith((r) {
        if (r.url.path.endsWith('/refresh')) {
          return json(200, {
            'access_token': 'a2',
            'access_expires_at':
                _now.add(const Duration(hours: 1)).toIso8601String(),
            'refresh_token': 'r2',
          });
        }
        meCalls++;
        return r.headers['Authorization'] == 'Bearer a2'
            ? json(200, meBody('o1'))
            : apiError(401, 'auth.unauthorized');
      }, [tokens('o1')]);

      final me = await rig.client.authed('GET', '/v1/scanner-app/me');
      expect(me['kind'], 'organizer');
      expect(meCalls, 2);
      expect(rig.count('/v1/scanner-app/token/refresh'), 1);
    });

    test('a second 401 after renewing is a revocation', () async {
      final rig = await rigWith((r) {
        if (r.url.path.endsWith('/refresh')) {
          return json(200, {
            'access_token': 'a2',
            'access_expires_at':
                _now.add(const Duration(hours: 1)).toIso8601String(),
            'refresh_token': 'r2',
          });
        }
        return apiError(401, 'auth.unauthorized');
      }, [tokens('o1')]);
      final revoked = <String>[];
      rig.client.revoked.listen((e) => revoked.add(e.orgId));

      await expectLater(rig.client.authed('GET', '/v1/scanner-app/me'),
          throwsA(isA<DeviceRevokedException>()));
      await Future<void>.delayed(Duration.zero);
      expect(revoked, ['o1']);
      expect(rig.client.state.orgs, isEmpty);
      expect((await rig.store.read()).orgs, isEmpty);
    });

    test('two simultaneous requests wait for ONE refresh', () async {
      final gate = Completer<void>();
      final rig = await rigWith((r) async {
        if (r.url.path.endsWith('/refresh')) {
          await gate.future;
          return json(200, {
            'access_token': 'a2',
            'access_expires_at':
                _now.add(const Duration(hours: 1)).toIso8601String(),
            'refresh_token': 'r2',
          });
        }
        return json(200, meBody('o1'));
      }, [tokens('o1', life: const Duration(minutes: 1))]);

      final f1 = rig.client.authed('GET', '/v1/scanner-app/me');
      final f2 = rig.client.authed('GET', '/v1/scanner-app/me');
      await Future<void>.delayed(const Duration(milliseconds: 10));
      gate.complete();
      await Future.wait([f1, f2]);

      expect(rig.count('/v1/scanner-app/token/refresh'), 1);
      expect(rig.count('/v1/scanner-app/me'), 2);
      expect(
          rig.calls
              .where((c) => c.url.path.endsWith('/me'))
              .every((c) => c.headers['Authorization'] == 'Bearer a2'),
          isTrue);
    });

    test('a revoked device erases this organization only', () async {
      final rig = await rigWith((r) {
        if (r.url.path.endsWith('/refresh')) {
          return apiError(401, kDeviceRevokedCode);
        }
        return json(200, meBody('o1'));
      }, [
        tokens('o1', life: const Duration(minutes: 1)),
        tokens('o2', access: 'b1', refresh: 'rb1'),
      ]);
      final revoked = <String>[];
      rig.client.revoked.listen((e) => revoked.add(e.orgId));

      await expectLater(rig.client.authed('GET', '/v1/scanner-app/me'),
          throwsA(isA<DeviceRevokedException>()));
      await Future<void>.delayed(Duration.zero);

      expect(revoked, ['o1']);
      expect(rig.client.state.orgs.keys, ['o2']);
      // item 4: never moved to the other organization by itself
      expect(rig.client.state.selected, isNull);
      expect((await rig.store.read()).orgs['o2']!.refreshToken, 'rb1');
    });

    test(
        'device_revoked on an ordinary call erases the tokens once the '
        'renewal is refused too', () async {
      final rig = await rigWith(
          (r) => apiError(401, kDeviceRevokedCode), [tokens('o1')]);
      await expectLater(rig.client.authed('GET', '/v1/scanner-app/me'),
          throwsA(isA<DeviceRevokedException>()));
      expect(rig.client.state.orgs, isEmpty);
      expect(rig.count('/v1/scanner-app/token/refresh'), 1);
    });

    test('a network error or a 5xx erases nothing', () async {
      var mode = 'net';
      final rig = await rigWith((r) {
        if (mode == 'net') throw http.ClientException('offline');
        return apiError(503, 'unavailable');
      }, [tokens('o1', life: const Duration(minutes: 1))]);

      // the refresh itself cannot get through
      await expectLater(rig.client.authed('GET', '/v1/scanner-app/me'),
          throwsA(isA<NetworkException>()));
      expect(rig.client.state.orgs.keys, ['o1']);

      mode = '5xx';
      await expectLater(rig.client.authed('GET', '/v1/scanner-app/me'),
          throwsA(isA<ApiException>().having((e) => e.status, 'status', 503)));
      expect(rig.client.state.orgs.keys, ['o1']);
      expect((await rig.store.read()).orgs['o1']!.refreshToken, 'r1');
    });

    test('an error envelope becomes a typed exception with Retry-After',
        () async {
      final rig = await rigWith(
          (r) => apiError(429, 'rate.limited', h: {'retry-after': '7'}),
          [tokens('o1')]);
      await expectLater(
          rig.client.authed('GET', '/v1/scanner-app/me'),
          throwsA(isA<ApiException>()
              .having((e) => e.code, 'code', 'rate.limited')
              .having((e) => e.status, 'status', 429)
              .having((e) => e.retryAfter, 'retryAfter',
                  const Duration(seconds: 7))));
    });

    test('two organizations live side by side on one phone', () async {
      final rig = Rig((r) {
        if (r.url.path.endsWith('/pair')) {
          final code = (jsonDecode(r.body) as Map)['code'];
          return code == 'AAAAAAAA'
              ? pairOk('o1', access: 'a1')
              : pairOk('o2', access: 'b1');
        }
        final bearer = r.headers['Authorization']!;
        return json(200, meBody(bearer == 'Bearer a1' ? 'o1' : 'o2'));
      });
      await rig.client.init();
      final repo = ApiDeviceRepository(rig.client, platform: 'android');
      await repo.pair('AAAAAAAA');
      await repo.pair('BBBBBBBB');

      expect(rig.client.state.orgs.keys.toSet(), {'o1', 'o2'});
      expect(rig.client.state.selected, 'o2');
      final other =
          await rig.client.authed('GET', '/v1/scanner-app/me', orgId: 'o1');
      expect((other['organization'] as Map)['id'], 'o1');

      await rig.client.selectOrganization('o1');
      final mine = await rig.client.authed('GET', '/v1/scanner-app/me');
      expect((mine['organization'] as Map)['id'], 'o1');
      // a restart keeps both sets
      final again = ApiClient(
          baseUrl: 'x',
          http: MockClient((r) async => json(200, {})),
          store: rig.store);
      await again.init();
      expect(again.state.orgs.keys.toSet(), {'o1', 'o2'});
      expect(again.state.selected, 'o1');
    });
  });

  // ---- item 1 ------------------------------------------------------------
  group('storage writes', () {
    test('a timed-out native write cannot overtake the pass-close marker',
        () async {
      final store = GatedTokenWriteStore(stateOf([tokens('o1')], 'o1'));
      final rig = Rig((_) => http.Response('', 204),
          store: store, storeTimeout: const Duration(milliseconds: 100));
      await rig.client.init();
      final oldWrite = rig.client.updateMe('o1', meBody('o1', label: 'Before'));
      await store.started.future;
      final closing = rig.client
          .recordPassClosure('o1', rig.client.state.orgs['o1']!.pairingId);
      try {
        await Future<void>.delayed(const Duration(milliseconds: 135));
        expect(store.snapshots, hasLength(1));
      } finally {
        store.release.complete();
      }
      await oldWrite;
      expect(await closing, isTrue);
      expect(store.saved.orgs['o1']!.passCloseRecorded, isTrue);
    });

    test('a write that fails once is retried and does not poison later writes',
        () async {
      final store = FakeStore()..failWrites = 1;
      final rig = Rig((r) => pairOk('o1'), store: store);
      await rig.client.init();
      final repo = ApiDeviceRepository(rig.client, platform: 'android');
      await repo.pair('ABCD2345');
      expect(store.writeCalls, 2);
      expect(store.saved.orgs['o1']!.accessToken, 'a1');
      store.failWrites = 1;
      await rig.client.updateMe('o1', meBody('o1', label: 'Door 2'));
      expect(store.writeCalls, 4);
      expect((store.saved.orgs['o1']!.me['device'] as Map)['label'], 'Door 2');
      // and once more, with no failure at all
      await rig.client.selectOrganization('o1');
      expect(store.writeCalls, 5);
    });

    test('the new pair is on disk before the waiting request uses it',
        () async {
      final store = FakeStore();
      String? onDiskWhenUsed;
      final rig = await rigWith((r) {
        if (r.url.path.endsWith('/refresh')) return refreshOk('a2', 'r2');
        onDiskWhenUsed = store.saved.orgs['o1']!.refreshToken;
        return json(200, meBody('o1'));
      }, [tokens('o1', life: const Duration(minutes: 1))], store: store);
      await rig.client.authed('GET', '/v1/scanner-app/me');
      expect(onDiskWhenUsed, 'r2');
    });

    test(
        'a write that keeps failing keeps the pair working from memory and '
        'is written on the next occasion', () async {
      final store = FakeStore();
      final rig = await rigWith((r) {
        if (r.url.path.endsWith('/refresh')) return refreshOk('a2', 'r2');
        return json(200, meBody('o1'));
      }, [tokens('o1', life: const Duration(minutes: 1))], store: store);
      store.failAllWrites = true;
      // the request does not fail because the disk does
      await rig.client.authed('GET', '/v1/scanner-app/me');
      expect(rig.calls.last.headers['Authorization'], 'Bearer a2');
      expect(store.writeCalls, 3);
      expect(store.saved.orgs['o1']!.refreshToken, 'r1');
      expect(rig.client.hasUnsavedChanges, isTrue);
      // the next request uses the pair from memory, no second renewal
      await rig.client.authed('GET', '/v1/scanner-app/me');
      await settle();
      expect(rig.count('/v1/scanner-app/token/refresh'), 1);
      expect(rig.calls.last.headers['Authorization'], 'Bearer a2');

      store.failAllWrites = false;
      await rig.client.authed('GET', '/v1/scanner-app/me');
      await settle();
      expect(store.saved.orgs['o1']!.refreshToken, 'r2');
      expect(rig.client.hasUnsavedChanges, isFalse);
    });
  });

  // ---- item 2 ------------------------------------------------------------
  group('deadlines', () {
    test('a body that never arrives ends in a network error', () async {
      final calls = <http.BaseRequest>[];
      final rig = Rig((r) => json(200, {}),
          initial: stateOf([tokens('o1')], 'o1'),
          httpClient: stalledClient(calls),
          timeout: const Duration(milliseconds: 50));
      await rig.client.init();
      await expectLater(
          rig.client
              .authed('GET', '/v1/scanner-app/me')
              .timeout(const Duration(seconds: 5)),
          throwsA(isA<NetworkException>()));
      expect(calls, hasLength(1));
    });

    test(
        'requests waiting for a renewal that never answers do not hang, and '
        'the renewal is not repeated at once', () async {
      final calls = <http.BaseRequest>[];
      final rig = Rig((r) => json(200, {}),
          initial:
              stateOf([tokens('o1', life: const Duration(minutes: -1))], 'o1'),
          httpClient: stalledClient(calls),
          timeout: const Duration(milliseconds: 50));
      await rig.client.init();
      final f1 = rig.client.authed('GET', '/v1/scanner-app/me');
      final f2 = rig.client.authed('GET', '/v1/scanner-app/me');
      for (final f in [f1, f2]) {
        await expectLater(f.timeout(const Duration(seconds: 5)),
            throwsA(isA<NetworkException>()));
      }
      expect(calls.map((c) => c.url.path), ['/v1/scanner-app/token/refresh']);
      // right after the timeout: a pause, not a new renewal
      await expectLater(rig.client.authed('GET', '/v1/scanner-app/me'),
          throwsA(isA<NetworkException>()));
      expect(calls, hasLength(1));
      expect(rig.client.state.orgs['o1']!.refreshToken, 'r1');
    });

    test('unpair is bounded in time and erases the data anyway', () async {
      final calls = <http.BaseRequest>[];
      final rig = Rig((r) => json(200, {}),
          initial: stateOf([tokens('o1')], 'o1'),
          httpClient: stalledClient(calls),
          timeout: const Duration(seconds: 2),
          unpairTimeout: const Duration(milliseconds: 50));
      await rig.client.init();
      final repo = ApiDeviceRepository(rig.client, platform: 'android');
      final changes = <DeviceChange>[];
      repo.changes.listen(changes.add);
      final sw = Stopwatch()..start();
      await repo.unpair().timeout(const Duration(seconds: 1));
      expect(sw.elapsed, lessThan(const Duration(seconds: 1)));
      expect(calls.single.method, 'DELETE');
      expect(repo.current, isNull);
      expect((await rig.store.read()).orgs, isEmpty);
      expect(changes.where((c) => c.revoked), isEmpty);
    });
  });

  // ---- item 3 ------------------------------------------------------------
  group('a failed renewal while the token still works', () {
    for (final mode in ['network', '5xx', '429', 'broken answer']) {
      test('$mode: the request goes with the old token, no error', () async {
        final rig = await rigWith((r) {
          if (r.url.path.endsWith('/refresh')) {
            switch (mode) {
              case 'network':
                throw http.ClientException('offline');
              case '5xx':
                return apiError(503, 'unavailable');
              case '429':
                return apiError(429, 'rate.limited', h: {'retry-after': '1'});
            }
            return json(200, {'access_token': 'a2'});
          }
          return json(200, meBody('o1'));
        }, [tokens('o1', life: const Duration(minutes: 4))]);
        final me = await rig.client.authed('GET', '/v1/scanner-app/me');
        expect(me['kind'], 'organizer');
        expect(rig.count('/v1/scanner-app/token/refresh'), 1);
        expect(rig.calls.last.headers['Authorization'], 'Bearer a1');
        expect(rig.client.state.orgs['o1']!.refreshToken, 'r1');
        expect(rig.client.state.orgs['o1']!.accessToken, 'a1');
      });
    }

    test('an expired token and a failed renewal is an error', () async {
      final rig = await rigWith((r) => throw http.ClientException('offline'),
          [tokens('o1', life: const Duration(minutes: -1))]);
      await expectLater(rig.client.authed('GET', '/v1/scanner-app/me'),
          throwsA(isA<NetworkException>()));
      expect(rig.count('/v1/scanner-app/me'), 0);
      expect(rig.client.state.orgs.keys, ['o1']);
    });

    test(
        'after a failure the next renewal waits, longer each time, and may '
        'repeat the old refresh token (A.3)', () async {
      var fail = true;
      final rig = await rigWith((r) {
        if (r.url.path.endsWith('/refresh')) {
          if (fail) throw http.ClientException('offline');
          return refreshOk('a2', 'r2');
        }
        return json(200, meBody('o1'));
      }, [tokens('o1', life: const Duration(minutes: 4))]);
      Future<void> call() => rig.client.authed('GET', '/v1/scanner-app/me');
      int refreshes() => rig.count('/v1/scanner-app/token/refresh');

      await call();
      expect(refreshes(), 1);
      await call(); // inside the 2 s pause
      expect(refreshes(), 1);
      rig.clock.t = rig.clock.t.add(const Duration(seconds: 3));
      await call();
      expect(refreshes(), 2);
      rig.clock.t = rig.clock.t.add(const Duration(seconds: 3)); // pause 4 s
      await call();
      expect(refreshes(), 2);
      rig.clock.t = rig.clock.t.add(const Duration(seconds: 2));
      fail = false;
      await call();
      expect(refreshes(), 3);
      final bodies = rig.calls
          .where((c) => c.url.path.endsWith('/refresh'))
          .map((c) => (jsonDecode(c.body) as Map)['refresh_token']);
      expect(bodies, ['r1', 'r1', 'r1']);
      expect(rig.client.state.orgs['o1']!.refreshToken, 'r2');
      expect(rig.calls.last.headers['Authorization'], 'Bearer a2');
    });

    test('Retry-After of a 429 makes the pause longer', () async {
      final rig = await rigWith((r) {
        if (r.url.path.endsWith('/refresh')) {
          return apiError(429, 'rate.limited', h: {'retry-after': '30'});
        }
        return json(200, meBody('o1'));
      }, [tokens('o1', life: const Duration(minutes: 4))]);
      await rig.client.authed('GET', '/v1/scanner-app/me');
      rig.clock.t = rig.clock.t.add(const Duration(seconds: 20));
      await rig.client.authed('GET', '/v1/scanner-app/me');
      expect(rig.count('/v1/scanner-app/token/refresh'), 1);
      rig.clock.t = rig.clock.t.add(const Duration(seconds: 11));
      await rig.client.authed('GET', '/v1/scanner-app/me');
      expect(rig.count('/v1/scanner-app/token/refresh'), 2);
    });
  });

  // ---- item 4 ------------------------------------------------------------
  group('revocation', () {
    test('only a 401 revokes: device_revoked with another status does not',
        () async {
      final rig = await rigWith(
          (r) => apiError(403, kDeviceRevokedCode), [tokens('o1')]);
      await expectLater(rig.client.authed('GET', '/v1/scanner-app/me'),
          throwsA(isA<ApiException>().having((e) => e.status, 'status', 403)));
      expect(rig.client.state.orgs.keys, ['o1']);
      expect(rig.count('/v1/scanner-app/token/refresh'), 0);
    });

    test('any 401 on renewal revokes, whatever its code', () async {
      final rig = await rigWith((r) => apiError(401, 'auth.unauthorized'),
          [tokens('o1', life: const Duration(minutes: 1))]);
      await expectLater(rig.client.authed('GET', '/v1/scanner-app/me'),
          throwsA(isA<DeviceRevokedException>()));
      expect(rig.client.state.orgs, isEmpty);
      expect(rig.count('/v1/scanner-app/me'), 0);
    });

    test('revoking the organization in use selects none and names it',
        () async {
      final rig = await rigWith((r) {
        if (r.url.path.endsWith('/refresh')) {
          return apiError(401, kDeviceRevokedCode);
        }
        return apiError(401, 'auth.unauthorized');
      }, [tokens('o1'), tokens('o2', access: 'b1', refresh: 'rb1')]);
      final repo = ApiDeviceRepository(rig.client, platform: 'android');
      final changes = <DeviceChange>[];
      repo.changes.listen(changes.add);
      await repo.refresh();
      await settle();
      expect(repo.current, isNull);
      expect(rig.client.state.selected, isNull);
      expect(changes.single.revoked, isTrue);
      expect(changes.single.revokedOrgName, 'Org o1');
      expect(repo.pairedOrganizations.map((o) => o.id), ['o2']);
      // the other one is opened only by an explicit choice
      final info = await repo.selectOrganization('o2');
      expect(info, isNotNull);
      expect(rig.client.state.selected, 'o2');
    });

    test('revoking another organization leaves the current screen alone',
        () async {
      final rig = await rigWith((r) {
        if (r.url.path.endsWith('/refresh')) {
          return apiError(401, kDeviceRevokedCode);
        }
        return r.headers['Authorization'] == 'Bearer a1'
            ? json(200, meBody('o1'))
            : apiError(401, 'auth.unauthorized');
      }, [tokens('o1'), tokens('o2', access: 'b1', refresh: 'rb1')]);
      final repo = ApiDeviceRepository(rig.client, platform: 'android');
      final changes = <DeviceChange>[];
      repo.changes.listen(changes.add);
      final before = repo.current;
      await expectLater(
          rig.client.authed('GET', '/v1/scanner-app/me', orgId: 'o2'),
          throwsA(isA<DeviceRevokedException>()));
      await settle();
      expect(changes, isEmpty);
      expect(repo.current, same(before));
      expect(rig.client.state.selected, 'o1');
      expect(rig.client.state.orgs.keys, ['o1']);
      expect((await rig.store.read()).orgs.keys, ['o1']);
    });

    test('disconnecting by the person is never reported as a revocation',
        () async {
      final rig = await rigWith((r) => apiError(401, kDeviceRevokedCode),
          [tokens('o1'), tokens('o2', access: 'b1')]);
      final repo = ApiDeviceRepository(rig.client, platform: 'android');
      final events = <RevokedEvent>[];
      rig.client.revoked.listen(events.add);
      final changes = <DeviceChange>[];
      repo.changes.listen(changes.add);
      await repo.unpair();
      await settle();
      expect(events, isEmpty);
      expect(changes, isEmpty);
      expect(repo.current, isNull);
      // "Delete data and unpair" covers every organization on the phone
      expect(rig.client.state.orgs.keys, isEmpty);
      expect(rig.client.state.selected, isNull);
    });
  });

  // ---- item 7 ------------------------------------------------------------
  group('stored state', () {
    test('a broken entry is skipped and the others survive', () {
      final st = TokenState.fromJson({
        'selected': 'o2',
        'orgs': [
          {'org_id': 'o1', 'access_token': 'a'},
          tokens('o2').toJson(),
          'garbage',
          {...tokens('o3').toJson(), 'access_expires_at': 7},
        ],
      });
      expect(st.orgs.keys, ['o2']);
      expect(st.selected, 'o2');
    });

    test('the secure store reads organizations one by one', () async {
      FlutterSecureStorage.setMockInitialValues({
        'scanner_tokens_v1': jsonEncode({
          'selected': 'o1',
          'orgs': [
            {'org_id': 'o1', 'me': 'x'},
            tokens('o2').toJson(),
          ],
        }),
      });
      final st = await SecureTokenStore().read();
      expect(st.orgs.keys, ['o2']);
      expect(st.selected, isNull);
    });

    test('pairing waits for readable storage before exchanging the code',
        () async {
      final store = FakeStore(stateOf([tokens('o1')], 'o1'))..failReads = true;
      final rig = Rig((r) => pairOk('o2', access: 'b1'), store: store);
      await rig.client.init();
      expect(rig.client.storageReadable, isFalse);
      final repo = ApiDeviceRepository(rig.client, platform: 'android');
      await expectLater(repo.pair('ABCD2345'), throwsA(isA<PairException>()));
      expect(rig.calls, isEmpty);
      expect(store.writeCalls, 0);
      expect(store.saved.orgs.keys, ['o1']);

      store.failReads = false;
      expect(await repo.pair('ABCD2345'), isNotNull);
      expect(rig.client.storageReadable, isTrue);
      expect(store.saved.orgs.keys.toSet(), {'o1', 'o2'});
      expect(store.saved.selected, 'o2');
      expect(store.saved.orgs['o1']!.refreshToken, 'r1');
    });

    test('unlocking storage may reveal a pending wipe before pairing',
        () async {
      final store = FakeStore(const TokenState(pendingErasure: {'o1'}))
        ..failReads = true;
      final rig = Rig((_) => pairOk('o2'), store: store);
      await rig.client.init();
      final repo = ApiDeviceRepository(rig.client, platform: 'android');

      await expectLater(repo.pair('ABCD2345'), throwsA(isA<PairException>()));
      store.failReads = false;
      await expectLater(repo.pair('ABCD2345'), throwsA(isA<PairException>()));
      expect(repo.hasPendingUnpair, isTrue);
      expect(rig.calls, isEmpty);
    });
  });

  // ---- item 8 ------------------------------------------------------------
  group('races', () {
    test('a scan POST with a late 401 cannot retry on a replacement binding',
        () async {
      final oldAnswer = Completer<http.Response>();
      final scanStarted = Completer<void>();
      final sent = <String?>[];
      final rig = await rigWith((request) {
        if (request.url.path.endsWith('/scans')) {
          sent.add(request.headers['Authorization']);
          if (sent.length > 1) return json(200, {});
          scanStarted.complete();
          return oldAnswer.future;
        }
        return pairOk('o1', access: 'a9', refresh: 'r9');
      }, [tokens('o1')]);
      final pending = expectLater(
          rig.client.authed('POST', '/v1/scanner-app/scans', body: {
            'scans': [
              <String, String>{'scan_id': 'old-scan'}
            ],
          }),
          throwsA(isA<NotPairedException>()));
      await scanStarted.future;
      await ApiDeviceRepository(rig.client, platform: 'android')
          .pair('ABCD2345');
      oldAnswer.complete(apiError(401, kDeviceRevokedCode));
      await pending;

      expect(sent, ['Bearer a1']);
      expect(rig.client.state.current?.accessToken, 'a9');
      expect(rig.count(ApiClient.refreshPath), 0);
    });

    test(
        'a renewal that ends after forget and a new pairing does not '
        'overwrite the new tokens', () async {
      final gate = Completer<void>();
      final rig = await rigWith((r) async {
        if (r.url.path.endsWith('/refresh')) {
          await gate.future;
          return refreshOk('a2', 'r2');
        }
        if (r.url.path.endsWith('/pair')) {
          return pairOk('o1', access: 'a9', refresh: 'r9');
        }
        return json(200, meBody('o1'));
      }, [tokens('o1', life: const Duration(minutes: 1))]);
      final repo = ApiDeviceRepository(rig.client, platform: 'android');
      final inFlight = expectLater(
          rig.client.authed('GET', '/v1/scanner-app/me'),
          throwsA(isA<NotPairedException>()));
      await settle();
      await rig.client.forget('o1');
      await repo.pair('ABCD2345');
      gate.complete();
      await inFlight;
      final t = rig.client.state.orgs['o1']!;
      expect(t.accessToken, 'a9');
      expect(t.refreshToken, 'r9');
      expect((await rig.store.read()).orgs['o1']!.refreshToken, 'r9');
      expect(rig.count('/v1/scanner-app/me'), 0);
    });

    test('a renewal keeps a me stored while it was in flight', () async {
      final gate = Completer<void>();
      final rig = await rigWith((r) async {
        if (r.url.path.endsWith('/refresh')) {
          await gate.future;
          return refreshOk('a2', 'r2');
        }
        return json(200, meBody('o1'));
      }, [tokens('o1', life: const Duration(minutes: 1))]);
      final inFlight = rig.client.authed('GET', '/v1/scanner-app/me');
      await settle();
      await rig.client.updateMe('o1', meBody('o1', label: 'Door 7'));
      gate.complete();
      await inFlight;
      final t = rig.client.state.orgs['o1']!;
      expect(t.accessToken, 'a2');
      expect((t.me['device'] as Map)['label'], 'Door 7');
      expect(OrgTokens.fromJson(t.toJson()).pairingId, t.pairingId);
    });

    test('close with a request in flight does not throw', () async {
      final gate = Completer<void>();
      final rig = await rigWith((r) async {
        await gate.future;
        return apiError(401, kDeviceRevokedCode);
      }, [tokens('o1', life: const Duration(minutes: 1))]);
      final inFlight = rig.client.authed('GET', '/v1/scanner-app/me');
      await settle();
      expect(rig.client.close, returnsNormally);
      expect(rig.client.close, returnsNormally);
      gate.complete();
      await expectLater(inFlight, throwsA(isA<DeviceRevokedException>()));
      await expectLater(rig.client.authed('GET', '/v1/scanner-app/me'),
          throwsA(anyOf(isA<NetworkException>(), isA<NotPairedException>())));
    });
  });

  group('device repository', () {
    test('provisional revocation is bounded and ignores a late 401', () async {
      final response = Completer<http.Response>();
      final rig = Rig((_) => response.future,
          initial: stateOf([tokens('o1')], 'o1'),
          unpairTimeout: const Duration(milliseconds: 25));
      await rig.client.init();
      final oldBinding = rig.client.state.current!;

      await rig.client.revokeProvisionalPair({
        'access_token': 'abandoned-access',
        'refresh_token': 'abandoned-refresh',
      }, [
        oldBinding
      ]).timeout(const Duration(milliseconds: 500));
      expect(rig.calls.single.method, 'DELETE');
      expect(
          rig.calls.single.headers['Authorization'], 'Bearer abandoned-access');
      response.complete(apiError(401, kDeviceRevokedCode));
      await settle();
      expect(rig.calls, hasLength(1));
      expect(rig.client.state.current, same(oldBinding));
    });

    test('a late unpair response cannot retry with the new pairing tokens',
        () async {
      final deleteStarted = Completer<void>();
      final oldDelete = Completer<http.Response>();
      final bearers = <String?>[];
      final rig = Rig((request) {
        if (request.method == 'DELETE') {
          bearers.add(request.headers['Authorization']);
          if (bearers.length > 1) return http.Response('', 204);
          deleteStarted.complete();
          return oldDelete.future;
        }
        if (request.url.path == ApiClient.refreshPath) {
          return refreshOk('unexpected-renewed-access', 'unused');
        }
        return pairOk('o1', access: 'new-access');
      },
          initial: stateOf([tokens('o1')], 'o1'),
          unpairTimeout: const Duration(milliseconds: 25));
      await rig.client.init();
      final repo = ApiDeviceRepository(rig.client, platform: 'android');

      final wiping = repo.unpair();
      await deleteStarted.future;
      await wiping;
      await repo.pair('ABCD2345');
      oldDelete.complete(apiError(401, kDeviceRevokedCode));
      await settle();

      expect(bearers, ['Bearer a1']);
      expect(rig.client.state.current?.accessToken, 'new-access');
      expect(rig.count(ApiClient.refreshPath), 0);
    });

    test('a cache-only wipe leaves unrelated secure storage entries alone',
        () async {
      FlutterSecureStorage.setMockInitialValues({
        'scanner_sessions_v1_old-org': 'old sessions',
        'scanner_theme_mode_v1': 'dark',
        'unrelated_storage_key': 'keep',
      });
      final rig = Rig((_) => http.Response('', 204), store: SecureTokenStore());
      await rig.client.init();
      final repo = ApiDeviceRepository(rig.client,
          platform: 'ios', sessionsCache: SecureSessionsCacheStore());

      await repo.unpair();

      expect(await SecureTokenStore.defaultStorage.readAll(), {
        'scanner_theme_mode_v1': 'dark',
        'unrelated_storage_key': 'keep',
      });
      expect(rig.calls, isEmpty);
    });

    test('a failed automatic cleanup remains discoverable after restart',
        () async {
      final store = FakeStore(stateOf([tokens('o1'), tokens('o2')], 'o1'));
      final rig = Rig((_) => http.Response('', 204), store: store);
      await rig.client.init();
      rig.client.addLocalEraser((_, {required strict}) async {
        throw StateError('protected file');
      });
      await rig.client.deviceRevoked('o1');
      expect(store.saved.orgs.keys, ['o2']);
      expect(store.saved.deferredErasure, {'o1'});

      final restarted = Rig((_) => http.Response('', 204), store: store);
      await restarted.client.init();
      expect(restarted.client.deferredErasure, {'o1'});
      expect(restarted.client.state.orgs.keys, ['o2']);
    });

    test('an authenticated request does not flush a pending wipe marker',
        () async {
      final store = FakeStore(stateOf([tokens('o1')], 'o1'))
        ..failAllWrites = true;
      final rig = Rig((_) => http.Response('', 204), store: store);
      await rig.client.init();
      final repo = ApiDeviceRepository(rig.client, platform: 'android');
      await expectLater(repo.unpair(), throwsA(isA<LocalErasureException>()));

      final previousWrites = store.writeCalls;
      store.failAllWrites = false;
      await expectLater(rig.client.authed('GET', '/v1/scanner-app/me'),
          throwsA(isA<NotPairedException>()));
      await settle();
      expect(store.writeCalls, previousWrites);
      expect(rig.calls, isEmpty);
      expect(store.saved.orgs, contains('o1'));
    });

    test(
        'a timed-out secure delete must settle before pairing can write tokens',
        () async {
      final store = GatedTokenDeletionStore(stateOf([tokens('o1')], 'o1'));
      final rig = Rig(
          (r) => r.method == 'DELETE' ? http.Response('', 204) : pairOk('o2'),
          store: store,
          storeTimeout: const Duration(milliseconds: 40));
      await rig.client.init();
      final repo = ApiDeviceRepository(rig.client, platform: 'android');

      final firstWipe =
          expectLater(repo.unpair(), throwsA(isA<LocalErasureException>()));
      await store.deletionStarted.future;
      await firstWipe;
      expect(repo.hasPendingUnpair, isTrue);
      expect(store.deletionAttempts, 1);

      await expectLater(repo.unpair(), throwsA(isA<LocalErasureException>()));
      await expectLater(repo.pair('ABCD2345'), throwsA(isA<PairException>()));
      expect(store.deletionAttempts, 1);

      store.releaseDeletion.complete();
      await store.deletionFinished.future;
      await repo.unpair();
      await repo.pair('ABCD2345');

      final restarted = Rig((_) => http.Response('', 204), store: store);
      await restarted.client.init();
      expect(restarted.client.state.selected, 'o2');
      expect(restarted.client.state.orgs.keys, ['o2']);
      expect(restarted.client.pendingErasure, isEmpty);
    });

    test('unpair waits for registered local erasers before clearing tokens',
        () async {
      final rig = await rigWith((r) => http.Response('', 204), [tokens('o1')]);
      final repo = ApiDeviceRepository(rig.client, platform: 'android');
      final started = Completer<void>();
      final released = Completer<void>();
      rig.client.addLocalEraser((org, {required strict}) async {
        expect(org, 'o1');
        expect(strict, isTrue);
        started.complete();
        await released.future;
      });

      final wiping = repo.unpair();
      await started.future;
      expect(repo.current, isNotNull);
      expect((await rig.store.read()).orgs, isEmpty);
      expect((await rig.store.read()).pendingErasure, {'o1'});
      released.complete();
      await wiping;
      expect(repo.current, isNull);
      expect((await rig.store.read()).orgs, isEmpty);
    });

    test('a restarted client resumes a partial wipe without restoring tokens',
        () async {
      final store = FakeStore(stateOf([tokens('o1'), tokens('o2')], 'o1'));
      final first = Rig((_) => http.Response('', 204), store: store);
      await first.client.init();
      final beforeRestart =
          ApiDeviceRepository(first.client, platform: 'android');
      first.client.addLocalEraser((org, {required strict}) async {
        if (org == 'o2') throw StateError('protected file');
      });
      await expectLater(
          beforeRestart.unpair(), throwsA(isA<LocalErasureException>()));
      expect(store.saved.orgs, isEmpty);
      expect(store.saved.pendingErasure, {'o1', 'o2'});

      final restarted = Rig((_) => http.Response('', 204), store: store);
      await restarted.client.init();
      final afterRestart =
          ApiDeviceRepository(restarted.client, platform: 'android');
      expect(afterRestart.current, isNull);
      expect(afterRestart.hasPendingUnpair, isTrue);
      expect(restarted.client.state.orgs, isEmpty);
      await expectLater(
          afterRestart.pair('ABCD2345'), throwsA(isA<PairException>()));

      final wiped = <String>[];
      restarted.client.addLocalEraser((org, {required strict}) async {
        expect(strict, isTrue);
        wiped.add(org);
      });
      await afterRestart.unpair();
      expect(wiped.toSet(), {'o1', 'o2'});
      expect(afterRestart.hasPendingUnpair, isFalse);
      expect(restarted.calls, isEmpty);
      expect(store.saved.orgs, isEmpty);
      expect(store.saved.pendingErasure, isEmpty);
    });

    test('unpair retries the secure token deletion after a write failure',
        () async {
      final store = FakeStore(stateOf([tokens('o1')], 'o1'))
        ..failAllWrites = true;
      final rig = Rig((_) => http.Response('', 204), store: store);
      await rig.client.init();
      final repo = ApiDeviceRepository(rig.client, platform: 'android');

      await expectLater(repo.unpair(), throwsA(isA<LocalErasureException>()));
      expect(repo.current, isNotNull);
      expect(store.saved.orgs, contains('o1'));

      store.failAllWrites = false;
      await repo.unpair();
      expect(repo.current, isNull);
      expect(store.saved.orgs, isEmpty);
    });

    test('unpair asks the server and erases the data', () async {
      final rig = await rigWith((r) => http.Response('', 204), [tokens('o1')]);
      final repo = ApiDeviceRepository(rig.client, platform: 'android');
      expect(repo.current, isNotNull);
      await repo.unpair();
      expect(rig.calls.single.method, 'DELETE');
      expect(rig.calls.single.url.path, '/v1/scanner-app/device');
      expect(repo.current, isNull);
      expect((await rig.store.read()).orgs, isEmpty);
    });

    test('unpair erases the data even when the request did not get through',
        () async {
      final rig = await rigWith(
          (r) => throw http.ClientException('offline'), [tokens('o1')]);
      final repo = ApiDeviceRepository(rig.client, platform: 'android');
      await repo.unpair();
      expect(repo.current, isNull);
      expect((await rig.store.read()).orgs, isEmpty);
    });

    test('refresh keeps the cached device when offline', () async {
      final rig = await rigWith(
          (r) => throw http.ClientException('offline'), [tokens('o1')]);
      final repo = ApiDeviceRepository(rig.client, platform: 'android');
      await repo.refresh();
      expect(repo.current, isNotNull);
    });

    test('a revocation reaches the UI as a change', () async {
      final rig = await rigWith(
          (r) => apiError(401, kDeviceRevokedCode), [tokens('o1')]);
      final repo = ApiDeviceRepository(rig.client, platform: 'android');
      final changes = <DeviceChange>[];
      repo.changes.listen(changes.add);
      await repo.refresh();
      await Future<void>.delayed(Duration.zero);
      expect(repo.current, isNull);
      expect(changes.single.revoked, isTrue);
    });
  });

  group('the app on the real data source', () {
    testWidgets('a pending wipe opens a retry screen before pairing',
        (tester) async {
      final store = MemoryTokenStore(const TokenState(pendingErasure: {'o1'}));
      final rig = Rig((_) => http.Response('', 204), store: store);
      await rig.client.init();
      var erasureFails = true;
      rig.client.addLocalEraser((org, {required strict}) async {
        if (erasureFails) throw StateError('protected file');
      });
      await pumpApp(tester, source: DataSource.api, overrides: [
        apiClientProvider.overrideWithValue(rig.client),
        offlineEngineProvider.overrideWithValue(null),
      ]);

      expect(find.text('Connect this phone'), findsNothing);
      expect(find.text('Retry'), findsOneWidget);
      expect((await store.read()).pendingErasure, {'o1'});

      erasureFails = false;
      await tester.tap(find.text('Retry'));
      await tester.pumpAndSettle();
      expect(find.text('Connect this phone'), findsOneWidget);
      expect((await store.read()).pendingErasure, isEmpty);
      expect(rig.calls, isEmpty);
    });

    Future<(Rig, ProviderContainer)> pumpReal(
      WidgetTester tester,
      FutureOr<http.Response> Function(http.Request) h, {
      List<OrgTokens> paired = const [],
      Stream<Uri>? links,
    }) async {
      final rig = Rig(h,
          initial: paired.isEmpty ? null : stateOf(paired, paired.first.orgId));
      await rig.client.init();
      final c = await pumpApp(tester, source: DataSource.api, overrides: [
        apiClientProvider.overrideWithValue(rig.client),
        offlineEngineProvider.overrideWithValue(null),
        if (links != null) incomingLinksProvider.overrideWithValue(links),
      ]);
      return (rig, c);
    }

    testWidgets('the demo code ORG00001 is refused without a request',
        (tester) async {
      final (rig, _) =
          await pumpReal(tester, (r) => apiError(404, kCodeNotFound));
      await tester.enterText(find.byType(TextField).first, 'ORG00001');
      await tester.tap(find.byType(FilledButton));
      await tester.pumpAndSettle();
      // 0 and O are not in the alphabet: refused here, nothing was sent
      expect(rig.calls, isEmpty);
      expect(find.text('This link or code is not valid.'), findsOneWidget);
      expect(find.byType(NavigationBar), findsNothing);
    });

    // item 6
    testWidgets('a broken answer shows its sentence and unlocks the button',
        (tester) async {
      final (_, c) = await pumpReal(
          tester, (r) => json(201, {'access_token': 5, 'me': 'x'}));
      await tester.enterText(find.byType(TextField).first, 'ABCD2345');
      await tester.tap(find.byType(FilledButton));
      await tester.pumpAndSettle();
      expect(find.textContaining('cannot read'), findsOneWidget);
      expect(tester.widget<FilledButton>(find.byType(FilledButton)).onPressed,
          isNotNull);
      expect(c.read(deviceProvider), isNull);
    });

    // item 4
    testWidgets(
        'revoking the organization in use shows why and offers the '
        'other one, which opens only when chosen', (tester) async {
      final (rig, c) = await pumpReal(tester, (r) {
        if (r.url.path.endsWith('/refresh')) {
          return apiError(401, kDeviceRevokedCode);
        }
        return r.headers['Authorization'] == 'Bearer b1'
            ? json(200, meBody('o2'))
            : apiError(401, 'auth.unauthorized');
      }, paired: [tokens('o1'), tokens('o2', access: 'b1', refresh: 'rb1')]);
      expect(c.read(deviceProvider), isNull);
      expect(find.text('Connect this phone'), findsOneWidget);
      expect(find.textContaining('Org o1 disconnected this phone'),
          findsOneWidget);
      expect(find.text('Open Org o2'), findsOneWidget);
      expect(rig.client.state.selected, isNull);
      await tester.tap(find.text('Open Org o2'));
      await tester.pumpAndSettle();
      expect(c.read(deviceProvider), isNotNull);
      expect(rig.client.state.selected, 'o2');
      expect(find.byType(NavigationBar), findsOneWidget);
    });

    // item 4
    testWidgets('the person disconnecting is not told the phone was revoked',
        (tester) async {
      final (_, c) = await pumpReal(tester, (r) {
        if (r.method == 'DELETE') return apiError(401, kDeviceRevokedCode);
        if (r.url.path.endsWith('/refresh')) {
          return apiError(401, kDeviceRevokedCode);
        }
        return json(200, meBody('o1'));
      }, paired: [tokens('o1')]);
      await c.read(deviceProvider.notifier).unpair();
      await tester.pumpAndSettle();
      expect(find.text('Connect this phone'), findsOneWidget);
      expect(find.textContaining('disconnected'), findsNothing);
      expect(c.read(revokedNoticeProvider), isNull);
    });

    // item 5
    testWidgets('a link of another host or scheme is ignored', (tester) async {
      final links = StreamController<Uri>();
      addTearDown(links.close);
      final (rig, c) =
          await pumpReal(tester, (r) => pairOk('o1'), links: links.stream);
      links
        ..add(Uri.parse('arenasoldout://arenasoldout.com/scan/pair#ABCD2345'))
        ..add(Uri.parse('https://evil.example/scan/pair#ABCD2345'))
        ..add(Uri.parse('http://api.arenasoldout.com/scan/pair#ABCD2345'))
        ..add(Uri.parse('https://api.arenasoldout.com/scan/pair#ABCD234'));
      await tester.pumpAndSettle();
      expect(rig.calls, isEmpty);
      expect(c.read(deviceProvider), isNull);
      expect(
          tester
              .widget<TextField>(find.byType(TextField).first)
              .controller!
              .text,
          isEmpty);
    });

    // item 5
    testWidgets('the same link works again after a failure', (tester) async {
      var fail = true;
      final links = StreamController<Uri>();
      addTearDown(links.close);
      final (rig, c) = await pumpReal(
          tester, (r) => fail ? apiError(503, 'unavailable') : pairOk('o1'),
          links: links.stream);
      final link = Uri.parse('https://api.arenasoldout.com/scan/pair#ABCD2345');
      links.add(link);
      await tester.pumpAndSettle();
      expect(c.read(deviceProvider), isNull);
      expect(find.textContaining('Could not reach the server'), findsOneWidget);
      fail = false;
      links.add(link);
      await tester.pumpAndSettle();
      expect(rig.count('/v1/scanner-app/pair'), 2);
      expect(c.read(deviceProvider), isNotNull);
    });

    // item 5
    testWidgets('on a paired phone a link asks first and sends the name',
        (tester) async {
      final links = StreamController<Uri>();
      addTearDown(links.close);
      final (rig, c) = await pumpReal(tester, (r) {
        if (r.url.path.endsWith('/pair')) {
          return pairOk('o2', access: 'b1', kind: 'pass');
        }
        return json(200, meBody('o1'));
      }, paired: [tokens('o1')], links: links.stream);
      final link = Uri.parse('https://api.arenasoldout.com/scan/pair#ABCD2345');

      // cancelled: nothing is exchanged
      links.add(link);
      await tester.pumpAndSettle();
      expect(find.text('Connect another organization?'), findsOneWidget);
      expect(rig.count('/v1/scanner-app/pair'), 0);
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
      expect(rig.count('/v1/scanner-app/pair'), 0);
      expect(rig.client.state.selected, 'o1');

      // confirmed with a name
      links.add(link);
      await tester.pumpAndSettle();
      await tester.enterText(
          find.byKey(const ValueKey('another-org-name')), 'Eva');
      await tester.tap(find.byKey(const ValueKey('another-org-confirm')));
      await tester.pumpAndSettle();
      final body = jsonDecode(
          rig.calls.lastWhere((r) => r.url.path.endsWith('/pair')).body) as Map;
      expect(body['code'], 'ABCD2345');
      expect(body['controller_name'], 'Eva');
      expect(rig.client.state.orgs.keys.toSet(), {'o1', 'o2'});
      expect(rig.client.state.selected, 'o2');
      expect(c.read(deviceProvider)!.role, DeviceRole.controller);

      // delivered once more after the success: not exchanged twice
      links.add(link);
      await tester.pumpAndSettle();
      expect(find.text('Connect another organization?'), findsNothing);
      expect(rig.count('/v1/scanner-app/pair'), 1);
    });

    testWidgets('each refusal has its own sentence', (tester) async {
      var next = apiError(409, kPassFull);
      final (_, _) = await pumpReal(tester, (r) => next);
      Future<void> tryCode() async {
        await tester.enterText(find.byType(TextField).first, 'ABCD2345');
        await tester.tap(find.byType(FilledButton));
        await tester.pumpAndSettle();
      }

      await tryCode();
      expect(find.textContaining('already in use'), findsOneWidget);
      next = apiError(429, kTooManyAttempts, h: {'retry-after': '30'});
      await tryCode();
      expect(
          find.text('Too many attempts. Try again in 30 s.'), findsOneWidget);
    });

    testWidgets('a pasted link pairs and the name goes along', (tester) async {
      final (rig, c) =
          await pumpReal(tester, (r) => pairOk('o1', kind: 'pass'));
      await tester.enterText(find.byType(TextField).first,
          'https://api.arenasoldout.com/scan/pair#abcd-2345');
      await tester.enterText(find.byType(TextField).last, 'Eva');
      await tester.tap(find.byType(FilledButton));
      await tester.pumpAndSettle();
      final body = jsonDecode(rig.calls.first.body) as Map;
      expect(body['code'], 'ABCD2345');
      expect(body['controller_name'], 'Eva');
      expect(c.read(deviceProvider)!.role, DeviceRole.controller);
      expect(find.byType(NavigationBar), findsOneWidget);
    });

    testWidgets('an opened app link fills the code and pairs by itself',
        (tester) async {
      final links = StreamController<Uri>();
      addTearDown(links.close);
      final (rig, c) =
          await pumpReal(tester, (r) => pairOk('o1'), links: links.stream);
      links.add(Uri.parse('https://api.arenasoldout.com/scan/pair#abcd2345'));
      await tester.pumpAndSettle();
      expect((jsonDecode(rig.calls.first.body) as Map)['code'], 'ABCD2345');
      expect(c.read(deviceProvider), isNotNull);
    });

    testWidgets('a stored session opens at once and asks who I am',
        (tester) async {
      final (rig, c) = await pumpReal(tester, (r) => json(200, meBody('o1')),
          paired: [tokens('o1')]);
      expect(c.read(deviceProvider), isNotNull);
      expect(find.byType(NavigationBar), findsOneWidget);
      expect(rig.calls.map((r) => r.url.path),
          containsAll(['/v1/scanner-app/me', '/v1/scanner-app/sessions']));
    });

    testWidgets('a revoked device lands on pairing with the reason',
        (tester) async {
      final (_, c) = await pumpReal(
          tester, (r) => apiError(401, kDeviceRevokedCode),
          paired: [tokens('o1')]);
      expect(c.read(deviceProvider), isNull);
      expect(find.text('Connect this phone'), findsOneWidget);
      expect(find.textContaining('Org o1 disconnected this phone'),
          findsOneWidget);
    });

    testWidgets('no connection at start keeps the phone paired',
        (tester) async {
      final (_, c) = await pumpReal(
          tester, (r) => throw http.ClientException('offline'),
          paired: [tokens('o1')]);
      expect(c.read(deviceProvider), isNotNull);
      expect(find.byType(NavigationBar), findsOneWidget);
    });
  });
}
