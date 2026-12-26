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
import 'package:arenasoldout_macs/offline/crypto.dart';
import 'package:arenasoldout_macs/offline/engine.dart';
import 'package:arenasoldout_macs/offline/store.dart';
import 'package:arenasoldout_macs/security/organizer_pin.dart';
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
  int failInvalidations = 0;
  int invalidationCalls = 0;
  Future<void> Function(TokenState)? beforeWrite;
  final Map<String, String> invalidated = {};
  Set<String> selectionFence = {};

  @override
  Future<TokenState> read() async {
    if (failReads) throw const TokenStoreReadException('locked');
    return saved;
  }

  @override
  Future<void> write(TokenState state) async {
    writeCalls++;
    await beforeWrite?.call(state);
    if (failAllWrites) throw Exception('disk full');
    if (failWrites > 0) {
      failWrites--;
      throw Exception('disk busy');
    }
    saved = state;
  }

  @override
  Future<Map<String, String>> readInvalidatedPairings() async =>
      Map.of(invalidated);

  @override
  Future<void> invalidatePairing(String pairing, String org) async {
    invalidationCalls++;
    if (failInvalidations > 0) {
      failInvalidations--;
      throw StateError('invalidation store busy');
    }
    invalidated[pairing] = org;
  }

  @override
  Future<void> clearInvalidatedPairings() async => invalidated.clear();

  @override
  Future<Set<String>> readSelectionFence() async => Set.of(selectionFence);

  @override
  Future<void> writeSelectionFence(Set<String> pairings) async {
    if (failAllWrites) throw StateError('fence store busy');
    selectionFence = Set.of(pairings);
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

class GatedOrganizerPin extends OrganizerPin {
  GatedOrganizerPin() : super(MemoryOrganizerPinStore(), iterations: 2);

  final started = Completer<void>();
  final release = Completer<PinResult>();

  @override
  Future<PinResult> verify(String candidate) {
    started.complete();
    return release.future;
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
              Uri.parse('https://api.arenasoldout.com/scan/pair#abcd%202345')),
          'ABCD2345');
      expect(
          pairCodeFromUri(
              Uri.parse('https://api.arenasoldout.com/scan/pair#abcd-2345')),
          'ABCD2345');
      expect(
          pairCodeFromUri(
              Uri.parse('https://API.arenasoldout.com/scan/pair/#ABCD2345')),
          'ABCD2345');
      for (final bad in [
        'https://api.arenasoldout.com/scan/pair?code=OTHER#ABCD2345',
        'https://user@api.arenasoldout.com/scan/pair#ABCD2345',
        'https://api.arenasoldout.com/scan/pair#%FF',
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
    for (final (revoked, forget) in [
      ('o1', false),
      ('o2', false),
      ('o1', true),
      ('o2', true),
    ]) {
      final action = forget ? 'forgetting' : 'revoking';
      test('cold start rejects a late selection after $action $revoked',
          () async {
        final store = FakeStore(stateOf([
          tokens('o1').copyWith(me: meBody('o1', kind: 'pass')),
          tokens('o2'),
          tokens('o3'),
        ], 'o1'))
          ..failInvalidations = 3;
        final rig = Rig((_) => http.Response('', 204),
            store: store, storeTimeout: const Duration(milliseconds: 45));
        addTearDown(rig.client.close);
        await rig.client.init();
        final writing = Completer<void>();
        final release = Completer<void>();
        final repairing = Completer<void>();
        final repairRelease = Completer<void>();
        store.beforeWrite = (snapshot) async {
          if (!writing.isCompleted && snapshot.selected == 'o2') {
            writing.complete();
            await release.future;
          } else if (writing.isCompleted) {
            if (!repairing.isCompleted) repairing.complete();
            await repairRelease.future;
          }
        };
        final switching = rig.client
            .selectOrganization('o2', canSelect: () => true)
            .then<SelectionPublicationPending>(
                (_) => throw StateError('unresolved selection must be pending'),
                onError: (Object error) =>
                    error as SelectionPublicationPending);
        await writing.future;
        final pending = await switching;
        try {
          Future<void> remove() => forget
              ? rig.client.forget(revoked)
              : rig.client.deviceRevoked(revoked);
          await expectLater(remove(), throwsA(isA<LocalErasureException>()));
          expect(rig.client.isErasingOrganization(revoked), isTrue);
          await expectLater(rig.client.authed('GET', '/test', orgId: revoked),
              throwsA(isA<NotPairedException>()));
          expect(store.invalidated, isEmpty);
          if (!forget && revoked == 'o1') {
            final event = await rig.client.revoked.first
                .timeout(const Duration(seconds: 5));
            expect(event.orgId, revoked);
          } else {
            await remove();
          }
          expect(store.invalidationCalls, 4);
          expect(store.invalidated, {'p-$revoked': revoked});
          release.complete();
          await repairing.future;
          expect(store.saved.selected, 'o2',
              reason: 'late stale main snapshot');
          expect(store.saved.orgs, contains(revoked));
          final restarted = Rig((_) => http.Response('', 204), store: store);
          await restarted.client.init();
          expect(restarted.client.state.selected, isNull);
          expect(restarted.client.state.orgs, isNot(contains(revoked)));
          expect(restarted.client.state.orgs, contains('o3'));
        } finally {
          if (!release.isCompleted) release.complete();
          repairRelease.complete();
        }
        expect(await pending.completion, isFalse);
      });
    }

    for (final revoked in ['o1', 'o2']) {
      test(
          'failed revocation journal and late snapshot fence $revoked on restart',
          () async {
        final store = FakeStore(TokenState(orgs: {
          'o1': tokens('o1').copyWith(me: meBody('o1', kind: 'pass')),
          'o2': tokens('o2'),
          'o3': tokens('o3'),
        }, selected: 'o1', organizerPin: 'persisted-pin'))
          ..failInvalidations = 1000;
        final rig = Rig((_) => http.Response('', 204),
            store: store, storeTimeout: const Duration(milliseconds: 45));
        await rig.client.init();
        final writing = Completer<void>();
        final release = Completer<void>();
        store.beforeWrite = (snapshot) async {
          if (snapshot.selected == 'o2' && !writing.isCompleted) {
            expect(store.selectionFence, {'p-o1', 'p-o2', 'p-o3'});
            writing.complete();
            await release.future;
          }
        };
        final pending = rig.client
            .selectOrganization('o2', canSelect: () => true)
            .then<SelectionPublicationPending>(
                (_) => throw StateError('unresolved selection must be pending'),
                onError: (Object error) =>
                    error as SelectionPublicationPending);
        addTearDown(rig.client.close);
        await writing.future;
        await pending;
        await expectLater(rig.client.deviceRevoked(revoked),
            throwsA(isA<LocalErasureException>()));
        release.complete();
        await settle();
        expect(store.saved.selected, 'o2');
        expect(store.saved.orgs, contains(revoked));
        expect(store.invalidated, isEmpty);
        rig.client.close();

        var correctDevice = false;
        final restarted = Rig((request) {
          expect(request.method, 'GET');
          expect(request.url.path, '/v1/scanner-app/me');
          if (!correctDevice) return json(200, meBody('wrong'));
          return json(200, meBody('o3'));
        }, store: store);
        addTearDown(restarted.client.close);
        await restarted.client.init();
        expect(restarted.client.state.selected, isNull);
        expect(restarted.client.state.orgs.keys.toSet(), {'o1', 'o2', 'o3'});
        expect(restarted.client.cachedPin, 'persisted-pin');
        for (final org in ['o1', 'o2', 'o3']) {
          await expectLater(
              restarted.client.authed('POST', '/test', orgId: org),
              throwsA(isA<NotPairedException>()));
        }
        expect(restarted.calls, isEmpty);
        await expectLater(restarted.client.selectOrganization('o3'),
            throwsA(isA<LocalErasureException>()));
        expect(store.selectionFence, {'p-o1', 'p-o2', 'p-o3'});

        correctDevice = true;
        await restarted.client.selectOrganization('o3');
        expect(restarted.client.state.selected, 'o3');
        expect(restarted.client.state.current?.offlineCopyGeneration, 1);
        expect(store.selectionFence, {'p-o1', 'p-o2'});
        final recovered = Rig((_) => http.Response('', 204), store: store);
        addTearDown(recovered.client.close);
        await recovered.client.init();
        expect(recovered.client.state.selected, 'o3');
        expect(recovered.client.isErasingOrganization(revoked), isTrue);
      });
    }

    for (final staleTokens in [true, false]) {
      test('startup resumes journal cleanup with stale tokens: $staleTokens',
          () async {
        final store = FakeStore(TokenState(
            orgs: {
              if (staleTokens) 'o1': tokens('o1'),
              'o2': tokens('o2'),
            },
            selected: 'o2',
            selectionSourcePairing: staleTokens ? 'p-o1' : null,
            organizerPin: 'persisted-pin',
            deferredErasure: staleTokens ? {} : {'o1'}));
        store.invalidated['p-o1'] = 'o1';
        final rig = Rig((_) => http.Response('', 204), store: store);
        addTearDown(rig.client.close);
        await rig.client.init();
        final removed = Completer<void>();
        final release = Completer<void>();
        final files = MemoryOfflineFiles();
        final keys = MemoryOfflineKeyStore();
        final cache = MemorySessionsCacheStore();
        for (final org in ['o1', 'o2']) {
          await files.write('${offlineFilePrefix(org)}s1.sealed', [1, 2]);
          await files.write('${offlineFilePrefix(org)}s1.queue', [3, 4]);
          await keys.write(org, List.filled(32, 1));
          await cache.write(org, 'session data');
        }
        final engine = OfflineEngine(
            client: rig.client,
            store: OfflineStore(files: files, keys: keys),
            now: () => _now);
        addTearDown(engine.dispose);
        var cleanupCalls = 0;
        rig.client.addLocalEraser((org, {required strict}) async {
          expect(org, 'o1');
          expect(strict, isTrue);
          if (++cleanupCalls == 1 && !staleTokens) {
            throw StateError('offline storage momentarily locked');
          }
          removed.complete();
          await release.future;
        });
        final providers = ProviderContainer(overrides: [
          apiClientProvider.overrideWithValue(rig.client),
          offlineEngineProvider.overrideWithValue(engine),
          sessionsCacheStoreProvider.overrideWithValue(cache),
        ]);
        addTearDown(providers.dispose);
        providers.read(deviceRepositoryProvider);
        await removed.future.timeout(const Duration(seconds: 5));
        expect(rig.client.deferredErasure, {'o1'});
        release.complete();
        await settle();
        expect(store.saved.deferredErasure, isEmpty);
        expect(store.saved.orgs.keys, ['o2']);
        expect(store.saved.organizerPin, 'persisted-pin');
        // An erase nobody asked for keeps the records of scans (here a queue
        // file that does not open) apart, in the kept store of o1; the copy,
        // the key and the cached sessions of o1 go.
        expect(await keys.organizationIds(), {keptStoreId('o1'), 'o2'});
        expect(await cache.organizationIds(), {'o2'});
        final listed = await files.list();
        expect(listed.take(2), [
          '${offlineFilePrefix('o2')}s1.sealed',
          '${offlineFilePrefix('o2')}s1.queue',
        ]);
        expect(listed.skip(2).single,
            startsWith('${offlineQueueFileName(keptStoreId('o1'), 's1')}.'));
        expect(listed.skip(2).single, endsWith('.bad'));
      });
    }

    for (final failRenewalWrite in [false, true]) {
      test(
          'fenced recovery renews before /me and preserves scans '
          '(failed renewal write: $failRenewalWrite)', () async {
        final store = FakeStore(stateOf([
          tokens('o1', life: const Duration(minutes: -1)),
        ], 'o1'));
        final files = MemoryOfflineFiles();
        final keys = MemoryOfflineKeyStore();
        final old = Rig((_) => http.Response('', 204), store: store);
        await old.client.init();
        final oldPin = OrganizerPin(old.client, iterations: 2);
        await oldPin.set('123456');
        final oldEngine = OfflineEngine(
            client: old.client,
            store: OfflineStore(files: files, keys: keys),
            now: () => _now);
        await oldEngine.enqueue(
            'o1',
            's1',
            {
              'scan_id': 'queued-before-restart',
              'kind': 'entry',
              'scanned_at': _now.toIso8601String(),
            },
            verdict: 'refused');
        oldEngine.dispose();
        old.client.close();
        store.selectionFence = {'p-o1'};

        final called = <String>[];
        final restarted = Rig((request) {
          final bearer = request.headers['authorization'];
          if (request.url.path == ApiClient.refreshPath) {
            called.add('refresh');
            expect(jsonDecode(request.body), {'refresh_token': 'r1'});
            if (failRenewalWrite) store.failAllWrites = true;
            return refreshOk('a2', 'r2');
          }
          expect(request.url.path, '/v1/scanner-app/me');
          called.add('me $bearer');
          if (bearer == 'Bearer a1') {
            return apiError(401, 'auth.invalid_token');
          }
          expect(bearer, 'Bearer a2');
          expect(store.saved.orgs['o1']?.refreshToken, 'r2');
          expect(store.saved.orgs['o1']?.recoveryRefreshPending, isFalse);
          expect(store.saved.selected, isNull);
          expect(store.selectionFence, {'p-o1'});
          return json(200, meBody('o1'));
        }, store: store);
        addTearDown(restarted.client.close);
        await restarted.client.init();
        final pin = OrganizerPin(restarted.client, iterations: 2);
        expect(await pin.verify('123456'), PinResult.verified);
        await expectLater(
            restarted.client.selectOrganization('o1', canSelect: () => false),
            throwsA(isA<LocalErasureException>()));
        expect(called, isEmpty);
        final engine = OfflineEngine(
            client: restarted.client,
            store: OfflineStore(files: files, keys: keys),
            now: () => _now);
        addTearDown(engine.dispose);
        if (failRenewalWrite) {
          await expectLater(
              restarted.client.selectOrganization('o1', canSelect: () => true),
              throwsA(isA<LocalErasureException>()));
          expect(called, ['me Bearer a1', 'refresh']);
          expect(restarted.client.state.selected, isNull);
          expect(store.saved.orgs['o1']?.refreshToken, 'r1');
          expect(store.saved.orgs['o1']?.recoveryRefreshPending, isTrue);
          expect(store.selectionFence, {'p-o1'});
          expect(await keys.organizationIds(), {'o1'});
          expect(await files.list(), isNotEmpty);
          final recoveredAgain = Rig((_) => http.Response('', 204),
              store:
                  MemoryTokenStore(TokenState.fromJson(store.saved.toJson())));
          addTearDown(recoveredAgain.client.close);
          await recoveredAgain.client.init();
          await expectLater(recoveredAgain.client.selectOrganization('o1'),
              throwsA(isA<RecoveryRefreshUncertain>()));
          expect(recoveredAgain.calls, isEmpty);
          expect(await keys.organizationIds(), {'o1'});
          expect(await files.list(), isNotEmpty);
          store.failAllWrites = false;
        }
        await restarted.client.selectOrganization('o1', canSelect: () => true);
        expect(called, ['me Bearer a1', 'refresh', 'me Bearer a2']);
        expect(restarted.client.state.selected, 'o1');
        expect(store.saved.orgs['o1']?.refreshToken, 'r2');
        expect(store.selectionFence, isEmpty);
        await engine.open('o1', 's1');
        expect(engine.findQueued('o1', 'queued-before-restart'), isNotNull);
      });
    }

    test('a recovery retry shares a refresh after its foreground timeout',
        () async {
      final store = FakeStore(stateOf([
        tokens('o1', life: const Duration(minutes: -1)),
      ], 'o1'))
        ..selectionFence = {'p-o1'};
      final refreshStarted = Completer<void>();
      final refreshResponse = Completer<http.Response>();
      final called = <String>[];
      final rig = Rig((request) async {
        if (request.url.path == ApiClient.refreshPath) {
          called.add('refresh');
          expect(jsonDecode(request.body), {'refresh_token': 'r1'});
          expect(store.saved.orgs['o1']?.recoveryRefreshPending, isTrue);
          expect(refreshStarted.isCompleted, isFalse,
              reason: 'a duplicate old refresh can revoke the new token');
          refreshStarted.complete();
          return await refreshResponse.future;
        }
        expect(request.url.path, '/v1/scanner-app/me');
        final bearer = request.headers['authorization'];
        called.add('me $bearer');
        if (bearer == 'Bearer a1') {
          return apiError(401, 'auth.invalid_token');
        }
        expect(bearer, 'Bearer a2');
        expect(store.saved.orgs['o1']?.refreshToken, 'r2');
        expect(store.selectionFence, {'p-o1'});
        return json(200, meBody('o1'));
      }, store: store, timeout: const Duration(milliseconds: 150));
      addTearDown(rig.client.close);
      await rig.client.init();
      Future<void> select() =>
          rig.client.selectOrganization('o1', canSelect: () => true);

      final first =
          expectLater(select(), throwsA(isA<LocalErasureException>()));
      await refreshStarted.future;
      await first;
      expect(called, ['me Bearer a1', 'refresh']);
      expect(store.saved.orgs['o1']?.refreshToken, 'r1');
      expect(rig.client.state.selected, isNull);

      final second =
          expectLater(select(), throwsA(isA<LocalErasureException>()));
      await second;
      expect(called, ['me Bearer a1', 'refresh']);
      expect(rig.client.state.selected, isNull);
      final restarted = Rig((_) => http.Response('', 204),
          store: MemoryTokenStore(TokenState.fromJson(store.saved.toJson())));
      addTearDown(restarted.client.close);
      await restarted.client.init();
      expect(restarted.client.state.selected, isNull);
      expect(restarted.client.state.orgs, contains('o1'));
      await expectLater(restarted.client.selectOrganization('o1'),
          throwsA(isA<RecoveryRefreshUncertain>()));
      expect(restarted.calls, isEmpty,
          reason: 'cold recovery must neither retry nor revoke the device');

      refreshResponse.complete(refreshOk('a2', 'r2'));
      await settle();

      await select();
      expect(called, ['me Bearer a1', 'refresh', 'me Bearer a2']);
      expect(rig.client.state.selected, 'o1');
      expect(store.saved.orgs['o1']?.refreshToken, 'r2');
      expect(store.saved.orgs['o1']?.recoveryRefreshPending, isFalse);
      expect(store.selectionFence, isEmpty);
    });

    for (final revokeSource in [true, false]) {
      test('cancel an unsent recovery refresh durably (revoke: $revokeSource)',
          () async {
        final store = FakeStore(stateOf([
          tokens('o1').copyWith(me: meBody('o1', kind: 'pass')),
          tokens('o2', access: 'b1', refresh: 'rb1'),
        ], 'o1'))
          ..selectionFence = {'p-o2'};
        final markerStarted = Completer<void>();
        final releaseMarker = Completer<void>();
        store.beforeWrite = (snapshot) async {
          if (snapshot.orgs['o2']?.recoveryRefreshPending == true &&
              !markerStarted.isCompleted) {
            markerStarted.complete();
            await releaseMarker.future;
          }
        };
        final rig = Rig((request) {
          expect(request.method, 'GET');
          expect(request.url.path, '/v1/scanner-app/me');
          return apiError(401, 'auth.invalid_token');
        }, store: store);
        addTearDown(rig.client.close);
        await rig.client.init();
        var authorized = true;
        final switching = expectLater(
            rig.client.selectOrganization('o2', canSelect: () => authorized),
            throwsA(isA<LocalErasureException>()));
        await markerStarted.future;
        Future<void>? revoking;
        try {
          if (revokeSource) {
            final revoked = rig.client.revoked.first;
            revoking = rig.client.deviceRevoked('o1');
            expect((await revoked).orgId, 'o1');
          } else {
            authorized = false;
          }
          expect(store.saved.orgs['o2']?.recoveryRefreshPending, isFalse);
        } finally {
          releaseMarker.complete();
        }
        await switching;
        if (revoking != null) await revoking;
        expect(rig.count(ApiClient.refreshPath), 0);
        expect(store.saved.orgs.keys, revokeSource ? ['o2'] : ['o1', 'o2']);
        expect(store.saved.orgs['o2']?.recoveryRefreshPending, isFalse);
        expect(store.selectionFence, {'p-o2'});

        final restarted = Rig((request) {
          if (request.url.path == ApiClient.refreshPath) {
            expect(jsonDecode(request.body), {'refresh_token': 'rb1'});
            expect(store.saved.orgs['o2']?.recoveryRefreshPending, isTrue);
            return refreshOk('b2', 'rb2');
          }
          expect(request.url.path, '/v1/scanner-app/me');
          return request.headers['authorization'] == 'Bearer b2'
              ? json(200, meBody('o2'))
              : apiError(401, 'auth.invalid_token');
        }, store: store);
        addTearDown(restarted.client.close);
        await restarted.client.init();
        await restarted.client.selectOrganization('o2', canSelect: () => true);
        expect(restarted.count(ApiClient.refreshPath), 1);
        expect(restarted.client.state.selected, 'o2');
        expect(store.saved.orgs['o2']?.refreshToken, 'rb2');
        expect(store.saved.orgs['o2']?.recoveryRefreshPending, isFalse);
      });
    }

    test('an unwritable organizer-to-controller selection is never published',
        () async {
      final store = FakeStore(stateOf([
        tokens('o1'),
        tokens('o2').copyWith(me: meBody('o2', kind: 'pass')),
      ], 'o1'));
      final rig = Rig((_) => http.Response('', 204), store: store);
      await rig.client.init();
      final repository = ApiDeviceRepository(rig.client, platform: 'android');
      addTearDown(repository.dispose);
      expect(
          await OrganizerPin(rig.client, iterations: 2).set('123456'), isTrue);
      final writesBeforeSelection = store.writeCalls;
      store.failAllWrites = true;
      await expectLater(repository.selectOrganization('o2'),
          throwsA(isA<LocalErasureException>()));
      expect(repository.current?.role, DeviceRole.organizer);
      expect(rig.client.state.selected, 'o1');
      expect(store.saved.selected, 'o1');
      expect(store.writeCalls, writesBeforeSelection);
      expect(store.selectionFence, isEmpty);

      store.failAllWrites = false;
      final restarted = Rig((_) => http.Response('', 204),
          store: MemoryTokenStore(TokenState.fromJson(store.saved.toJson())));
      await restarted.client.init();
      expect(restarted.client.state.selected, 'o1');
      expect(await restarted.client.readPin(), isNotNull);
      await repository.selectOrganization('o2');
      expect(repository.current?.role, DeviceRole.controller);
      expect(store.saved.selected, 'o2');
      expect(store.selectionFence, isEmpty);
    });

    test('a timed-out PIN-verified switch stays pending through late storage',
        () async {
      final store = FakeStore(stateOf([
        tokens('o1').copyWith(me: meBody('o1', kind: 'pass')),
        tokens('o2'),
      ], 'o1'));
      final rawStarted = Completer<void>();
      final rawRelease = Completer<void>();
      final reconciling = Completer<void>();
      final reconcileRelease = Completer<void>();
      final rig = Rig((_) => http.Response('', 204),
          store: store, storeTimeout: const Duration(milliseconds: 35));
      await rig.client.init();
      final pin = OrganizerPin(rig.client, iterations: 2);
      await pin.set('123456');
      final repository = ApiDeviceRepository(rig.client, platform: 'android');
      final providers = ProviderContainer(overrides: [
        deviceRepositoryProvider.overrideWithValue(repository),
        organizerPinProvider.overrideWithValue(pin),
      ]);
      addTearDown(providers.dispose);
      addTearDown(repository.dispose);
      final controller = providers.read(deviceProvider.notifier);
      var authorized = false;
      store.beforeWrite = (snapshot) async {
        if (snapshot.selected != 'o2') return;
        if (!rawStarted.isCompleted) {
          expect(authorized, isTrue);
          rawStarted.complete();
          await rawRelease.future;
        } else if (!reconciling.isCompleted) {
          reconciling.complete();
          await reconcileRelease.future;
        }
      };
      final choosing = controller.selectOrganization('o2',
          confirmPin: () async {
        authorized = await pin.verify('123456') == PinResult.verified;
        return authorized;
      }).then<SelectionPublicationPending>(
          (_) => throw StateError('unresolved selection must be pending'),
          onError: (Object error) => error as SelectionPublicationPending);
      await rawStarted.future;
      final pending = await choosing;
      try {
        expect(providers.read(deviceProvider)?.role, DeviceRole.controller);
        expect(rig.client.state.selected, 'o1');
        expect(store.saved.selected, 'o1');
        await expectLater(rig.client.selectOrganization('o2'),
            throwsA(isA<LocalErasureException>()));
        rawRelease.complete();
        await reconciling.future;
        final restarted = Rig((_) => http.Response('', 204),
            store: MemoryTokenStore(TokenState.fromJson(store.saved.toJson())));
        await restarted.client.init();
        expect(restarted.client.state.selected, 'o2',
            reason: 'native storage accepted the authorized PIN grant');
        expect(providers.read(deviceProvider)?.role, DeviceRole.controller,
            reason: 'still pending in the running UI');
      } finally {
        if (!rawRelease.isCompleted) rawRelease.complete();
        reconcileRelease.complete();
      }
      expect(await pending.completion, isTrue);
      expect(providers.read(deviceProvider)?.role, DeviceRole.organizer);
      expect(store.saved.selected, 'o2');
    });

    test('replacement waits for a refresh that already sent its token',
        () async {
      final started = Completer<void>();
      final release = Completer<void>();
      final store = FakeStore(stateOf([
        tokens('o1'),
        tokens('o2', life: const Duration(minutes: 1)),
      ], 'o2'));
      final rig = Rig((request) async {
        if (request.url.path.endsWith('/refresh')) {
          started.complete();
          await release.future;
          return refreshOk('fresh-other', 'refresh-other');
        }
        return json(200, meBody('o2'));
      }, store: store);
      await rig.client.init();
      var erasing = false;
      rig.client.addLocalEraser((_, {required strict}) async {
        erasing = true;
        expect(store.saved.orgs['o2']?.refreshToken, 'refresh-other');
      });
      final refreshing = rig.client.authed('GET', '/v1/scanner-app/me');
      await started.future;
      final replacing = rig.client.addDevice(
          jsonDecode(pairOk('o1', access: 'replacement').body)
              as Map<String, dynamic>);
      try {
        await settle();
        expect(erasing, isFalse);
        expect(store.saved.deferredErasure, isEmpty);
      } finally {
        release.complete();
      }
      await refreshing;
      await replacing;
      expect(erasing, isTrue);
      expect(store.saved.orgs['o2']?.refreshToken, 'refresh-other');
    });

    test(
        'late publication preserves unrelated metadata and then allows renewal',
        () async {
      final store = FakeStore(stateOf([
        tokens('o1'),
        tokens('o2', life: const Duration(minutes: 1)),
        tokens('o3'),
      ], 'o3'));
      final writing = Completer<void>();
      final release = Completer<void>();
      store.beforeWrite = (snapshot) async {
        if (snapshot.orgs['o1']?.accessToken == 'replacement') {
          writing.complete();
          await release.future;
        }
      };
      final rig = Rig((request) {
        if (request.url.path.endsWith('/refresh')) {
          return refreshOk('fresh-other', 'refresh-other');
        }
        return json(200, meBody('o2'));
      }, store: store, storeTimeout: const Duration(milliseconds: 35));
      await rig.client.init();
      final response = jsonDecode(pairOk('o1', access: 'replacement').body)
          as Map<String, dynamic>;
      final replacing = rig.client
          .addDevice(response)
          .then<PairPublicationPending>(
              (_) => throw StateError('publication must remain pending'),
              onError: (Object error) => error as PairPublicationPending);
      await writing.future;
      final pending = await replacing;
      try {
        await rig.client.authed('GET', '/v1/scanner-app/me', orgId: 'o2');
        expect(rig.calls.last.headers['authorization'], 'Bearer a1');
        expect(rig.count(ApiClient.refreshPath), 0);
        await rig.client.updateMe('o2', meBody('o2', label: 'Fresh label'));
        expect(store.saved.selected, 'o3');
        expect(store.saved.orgs['o2']?.accessToken, 'a1');
      } finally {
        store.beforeWrite = null;
        release.complete();
      }
      await pending.completion;
      expect(store.saved.selected, 'o3');
      expect(store.saved.orgs['o2']?.me, meBody('o2', label: 'Fresh label'));
      expect(store.saved.orgs['o2']?.refreshToken, 'r1');
      await rig.client.selectOrganization('o2');
      await rig.client.authed('GET', '/v1/scanner-app/me', orgId: 'o2');
      expect(rig.count(ApiClient.refreshPath), 1);
      expect(rig.calls.last.headers['authorization'], 'Bearer fresh-other');
      expect(store.saved.selected, 'o2');
      expect(store.saved.current?.accessToken, 'fresh-other');
      expect(store.saved.current?.refreshToken, 'refresh-other');
      expect(store.saved.orgs['o1']?.accessToken, 'replacement');
      expect(store.saved.deferredErasure, isEmpty);
    });

    test('a replacement waits for the native token write before enabling scans',
        () async {
      final store = FakeStore(stateOf([tokens('o1')], 'o1'));
      final rig = Rig((_) => http.Response('', 204),
          store: store, storeTimeout: const Duration(milliseconds: 25));
      await rig.client.init();
      final started = Completer<void>();
      final release = Completer<void>();
      store.beforeWrite = (snapshot) async {
        if (snapshot.current?.accessToken != 'a2') return;
        started.complete();
        await release.future;
      };
      final response =
          jsonDecode(pairOk('o1', access: 'a2').body) as Map<String, dynamic>;
      final replacing = rig.client
          .addDevice(response)
          .then<PairPublicationPending>(
              (_) => throw StateError('publication must remain pending'),
              onError: (Object error) => error as PairPublicationPending);
      await started.future;
      final pending = await replacing;
      try {
        expect(store.saved.deferredErasure, {'o1'});
        final scans = ApiScanRepository(rig.client);
        await expectLater(scans.submit('s1', 'UNSENT'),
            throwsA(isA<ScanNotConfirmedException>()));
        scans.dispose();
        expect(rig.calls, isEmpty);
      } finally {
        store.beforeWrite = null;
        release.complete();
      }
      await pending.completion;
      expect(store.saved.orgs['o1']?.accessToken, 'a2');
      expect(store.saved.deferredErasure, isEmpty);
      expect(rig.client.state.orgs['o1']?.accessToken, 'a2');
      expect(rig.client.state.current, isNull);
    });

    test('a never settled replacement leaves other organizations usable',
        () async {
      final store = FakeStore(stateOf([
        tokens('o1'),
        tokens('o2', life: const Duration(minutes: 1)),
        tokens('o3').copyWith(me: meBody('o3', kind: 'pass')),
      ], 'o2'));
      final hung = Completer<void>();
      store.beforeWrite = (snapshot) async {
        if (snapshot.orgs['o1']?.accessToken == 'replacement') {
          await hung.future;
        }
      };
      var rejectBearer = false;
      final rig = Rig((request) {
        if (request.url.path.endsWith('/pair')) {
          return pairOk('o1', access: 'replacement');
        }
        if (rejectBearer) return apiError(401, 'auth.invalid_token');
        return json(200, meBody('o2'));
      }, store: store, storeTimeout: const Duration(milliseconds: 35));
      await rig.client.init();
      final engine = OfflineEngine(
          client: rig.client,
          store: OfflineStore(
              files: MemoryOfflineFiles(), keys: MemoryOfflineKeyStore()),
          now: () => _now);
      final device =
          ApiDeviceRepository(rig.client, platform: 'android', offline: engine);
      addTearDown(device.dispose);
      addTearDown(engine.dispose);
      await expectLater(
          device.pairConfirming('ABCD2345'),
          throwsA(isA<PairException>().having((error) => error.failure,
              'failure', PairFailure.storagePending)));
      expect(rig.client.publishingPairing, isFalse);
      expect(rig.client.hasPendingPairPublication, isTrue);
      expect(rig.client.isErasingOrganization('o1'), isTrue);
      expect(rig.client.state.orgs['o1'], isNull);
      expect(rig.calls.where((request) => request.method == 'DELETE'), isEmpty);
      await expectLater(device.selectOrganization('o3'),
          throwsA(isA<LocalErasureException>()));
      expect(rig.client.state.selected, 'o2');
      await engine.enqueue(
          'o2',
          's3',
          {
            'scan_id': 'other-scan',
            'kind': 'entry',
            'scanned_at': _now.toIso8601String(),
          },
          verdict: 'refused');
      expect(engine.findQueued('o2', 'other-scan'), isNotNull);
      await rig.client.authed('GET', '/v1/scanner-app/me', orgId: 'o2');
      expect(rig.calls.last.headers['authorization'], 'Bearer a1');
      expect(rig.count(ApiClient.refreshPath), 0);
      rejectBearer = true;
      await expectLater(rig.client.authed('GET', '/v1/scanner-app/me'),
          throwsA(isA<NetworkException>()));
      expect(rig.count(ApiClient.refreshPath), 0);
      expect(rig.client.state.current?.orgId, 'o2');
      final restarted = Rig((request) {
        if (request.url.path.endsWith('/refresh')) return refreshOk('a2', 'r2');
        return json(200, meBody('o2'));
      }, store: MemoryTokenStore(TokenState.fromJson(store.saved.toJson())));
      await restarted.client.init();
      expect(restarted.client.state.selected, 'o2');
      expect(restarted.client.state.current?.refreshToken, 'r1');
      await restarted.client.authed('GET', '/v1/scanner-app/me');
      expect(restarted.count(ApiClient.refreshPath), 1);
      expect(restarted.calls.last.headers['authorization'], 'Bearer a2');
      await expectLater(device.unpair(), throwsA(isA<LocalErasureException>()));
      expect(rig.client.phoneWipePending, isFalse);
      expect(engine.findQueued('o2', 'other-scan'), isNotNull);
    });

    test(
        'a failed replacement token write leaves the target unscannable after restart',
        () async {
      final store = FakeStore(stateOf([tokens('o1')], 'o1'));
      final rig = Rig((_) => http.Response('', 204), store: store);
      await rig.client.init();
      var erasures = 0;
      rig.client.addLocalEraser((org, {required strict}) async {
        expect(org, 'o1');
        expect(strict, isTrue);
        expect(store.saved.deferredErasure, {'o1'});
        erasures++;
        store.failAllWrites = true;
      });
      final response =
          jsonDecode(pairOk('o1', access: 'a2').body) as Map<String, dynamic>;
      await expectLater(rig.client.addDevice(response),
          throwsA(isA<LocalErasureException>()));
      expect(erasures, 1);
      expect(rig.client.state.current, isNull);
      expect(rig.client.deferredErasure, {'o1'});
      expect(store.saved.orgs['o1']?.accessToken, isNot('a2'));
      final scans = ApiScanRepository(rig.client);
      await expectLater(scans.submit('s1', 'UNSENT'),
          throwsA(isA<ScanNotConfirmedException>()));
      scans.dispose();
      expect(rig.calls, isEmpty);

      store.failAllWrites = false;
      final reloaded = Rig((_) => http.Response('', 204),
          store: MemoryTokenStore(TokenState.fromJson(store.saved.toJson())));
      await reloaded.client.init();
      expect(reloaded.client.state.current, isNull);
      expect(reloaded.client.deferredErasure, {'o1'});
      final restartedScans = ApiScanRepository(reloaded.client);
      await expectLater(restartedScans.submit('s1', 'UNSENT'),
          throwsA(isA<ScanNotConfirmedException>()));
      restartedScans.dispose();
      expect(reloaded.calls, isEmpty);

      await reloaded.client.addDevice(response);
      expect(reloaded.client.state.current?.accessToken, 'a2');
      expect((await reloaded.store.read()).deferredErasure, isEmpty);
      expect((await reloaded.store.read()).current?.accessToken, 'a2');
    });

    test('selection and PIN changes cannot interrupt an irreversible re-pair',
        () async {
      final rig = Rig((_) => http.Response('', 204),
          initial: stateOf([
            tokens('o1').copyWith(me: meBody('o1', kind: 'pass')),
            tokens('o2'),
          ], 'o1'));
      await rig.client.init();
      final pin = OrganizerPin(rig.client, iterations: 2);
      await pin.set('123456');
      final original = rig.client.state.current!.pairingId;
      final revision = pin.cachedRevision;
      final started = Completer<void>();
      final release = Completer<void>();
      var queueErased = false;
      rig.client.addLocalEraser((org, {required strict}) async {
        expect(org, 'o1');
        expect(strict, isTrue);
        started.complete();
        await release.future;
        queueErased = true;
      });

      final replacement = rig.client.addDevice(
          jsonDecode(pairOk('o1', access: 'new-access', kind: 'pass').body)
              as Map<String, dynamic>,
          canPublish: () =>
              rig.client.state.current?.pairingId == original &&
              pin.cachedRevision == revision);
      // Observe a regression failure immediately, while still releasing the
      // gate on any assertion failure.
      final published = expectLater(replacement, completes);
      await started.future;
      try {
        await expectLater(rig.client.selectOrganization('o2'),
            throwsA(isA<LocalErasureException>()));
        await expectLater(pin.set('654321', current: '123456'),
            throwsA(isA<LocalErasureException>()));
        await expectLater(rig.client.beginPhoneUnpair(const ['o1', 'o2']),
            throwsA(isA<LocalErasureException>()));
        expect(queueErased, isFalse);
      } finally {
        release.complete();
      }
      await published;
      expect(queueErased, isTrue);
      expect(rig.client.state.current?.accessToken, 'new-access');
      expect(rig.client.state.current?.pairingId, isNot(original));
      expect(pin.cachedRevision, revision);
      await rig.client.selectOrganization('o2');
      expect(rig.client.state.selected, 'o2');
    });

    test('malformed me cannot change the active pairing identity or role',
        () async {
      final me = meBody('o1', kind: 'pass');
      final rig = Rig((_) => http.Response('', 204),
          initial: stateOf([tokens('o1').copyWith(me: me)], 'o1'));
      await rig.client.init();
      for (final body in [
        {...me}..remove('kind'),
        {...me}..remove('device'),
        {
          ...me,
          'device': {'id': 'wrong'}
        },
        meBody('o1'),
      ]) {
        await expectLater(rig.client.updateMe('o1', body),
            throwsA(isA<BadResponseException>()));
        expect(rig.client.state.current?.me, me);
      }
    });

    test('PIN looks at the selected credential before the UI role updates',
        () async {
      final response = Completer<http.Response>();
      final rig = Rig((_) => response.future,
          initial: stateOf([
            tokens('o1'),
            tokens('o2').copyWith(me: meBody('o2', kind: 'pass')),
          ], 'o1'));
      await rig.client.init();
      final pin = OrganizerPin(rig.client, iterations: 2);
      await pin.set('123456');
      final repository = ApiDeviceRepository(rig.client, platform: 'android');
      final providers = ProviderContainer(overrides: [
        deviceRepositoryProvider.overrideWithValue(repository),
        organizerPinProvider.overrideWithValue(pin),
      ]);
      addTearDown(providers.dispose);
      addTearDown(repository.dispose);
      final controller = providers.read(deviceProvider.notifier);
      expect(providers.read(deviceProvider)?.role, DeviceRole.organizer);
      await rig.client.selectOrganization('o2');
      expect(providers.read(deviceProvider)?.role, DeviceRole.organizer);
      try {
        expect((await controller.pair('ABCD2345'))?.failure,
            PairFailure.pinRequired);
        expect(rig.count('/v1/scanner-app/pair'), 0);
      } finally {
        response.complete(json(200, meBody('o1')));
      }
    });

    test('a revoked selection cannot bypass PIN after restarting', () async {
      final stored = MemoryTokenStore(stateOf([
        tokens('o1').copyWith(me: meBody('o1', kind: 'pass')),
        tokens('o2'),
      ], 'o1'));
      final running = Rig((_) => http.Response('', 204), store: stored);
      await running.client.init();
      await OrganizerPin(running.client, iterations: 2).set('123456');
      await running.client.forget('o1');
      final restarted = Rig((_) => json(200, meBody('o2')),
          store: MemoryTokenStore(
              TokenState.fromJson((await stored.read()).toJson())));
      await restarted.client.init();
      final pin = OrganizerPin(restarted.client, iterations: 2);
      final repository =
          ApiDeviceRepository(restarted.client, platform: 'android');
      final providers = ProviderContainer(overrides: [
        deviceRepositoryProvider.overrideWithValue(repository),
        organizerPinProvider.overrideWithValue(pin),
      ]);
      addTearDown(providers.dispose);
      addTearDown(repository.dispose);
      final controller = providers.read(deviceProvider.notifier);
      expect(restarted.client.state.selected, isNull);
      expect(restarted.client.state.orgs.keys, ['o2']);
      await controller.selectOrganization('o2');
      expect(restarted.client.state.selected, isNull);
      await controller.selectOrganization('o2',
          confirmPin: () async =>
              await pin.verify('123456') == PinResult.verified);
      expect(restarted.client.state.selected, 'o2');
    });

    test('a changed PIN invalidates an already open transition prompt',
        () async {
      final rig = Rig((_) => json(200, meBody('o1', kind: 'pass')),
          initial: stateOf(
              [tokens('o1').copyWith(me: meBody('o1', kind: 'pass'))], 'o1'));
      await rig.client.init();
      final pin = OrganizerPin(rig.client, iterations: 2);
      await pin.set('123456');
      final repository = ApiDeviceRepository(rig.client, platform: 'android');
      final providers = ProviderContainer(overrides: [
        deviceRepositoryProvider.overrideWithValue(repository),
        organizerPinProvider.overrideWithValue(pin),
      ]);
      addTearDown(providers.dispose);
      addTearDown(repository.dispose);
      final controller = providers.read(deviceProvider.notifier);
      final result = await controller.pair('ABCD2345', confirmPin: () async {
        expect(await pin.verify('123456'), PinResult.verified);
        expect(await pin.set('654321', current: '123456'), isTrue);
        return true;
      });
      expect(result?.failure, PairFailure.pinRequired);
      expect(rig.count('/v1/scanner-app/pair'), 0);
    });

    test('a failed final wipe leaves the PIN in the durable recovery marker',
        () async {
      final store = GatedTokenDeletionStore(stateOf([tokens('o1')], 'o1'));
      final rig = Rig((_) => http.Response('', 204),
          store: store, storeTimeout: const Duration(milliseconds: 80));
      await rig.client.init();
      final pin = OrganizerPin(rig.client, iterations: 2);
      expect(await pin.set('123456'), isTrue);
      final digest = store.saved.organizerPin;
      final repo = ApiDeviceRepository(rig.client, platform: 'android');
      final wiping =
          expectLater(repo.unpair(), throwsA(isA<LocalErasureException>()));
      await store.deletionStarted.future;
      await wiping;
      final pending = TokenState.fromJson(store.saved.toJson());
      expect(pending.hasPendingWipe, isTrue);
      expect(pending.organizerPin, digest);
      store.releaseDeletion.complete();
      await store.deletionFinished.future;
      await repo.unpair();
      expect(store.saved.organizerPin, isNull);
      expect(await pin.isConfigured(), isFalse);
      repo.dispose();
    });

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
        'scanner_selection_fence_v1': '["old-pairing"]',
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
      bool pinConfigured = false,
      OrganizerPin? pinOverride,
      TokenStore? storage,
      Duration storeTimeout = const Duration(seconds: 5),
    }) async {
      final rig = Rig(h,
          initial: paired.isEmpty ? null : stateOf(paired, paired.first.orgId),
          store: storage,
          storeTimeout: storeTimeout);
      await rig.client.init();
      final pin =
          pinOverride ?? OrganizerPin(MemoryOrganizerPinStore(), iterations: 2);
      if (pinConfigured) await pin.set('123456');
      final c = await pumpApp(tester, source: DataSource.api, overrides: [
        apiClientProvider.overrideWithValue(rig.client),
        offlineEngineProvider.overrideWithValue(null),
        if (pinConfigured) organizerPinProvider.overrideWithValue(pin),
        if (links != null) incomingLinksProvider.overrideWithValue(links),
      ]);
      return (rig, c);
    }

    testWidgets('pending organization handoff cannot be dismissed with Back',
        (tester) async {
      final waiting = Completer<void>();
      final links = StreamController<Uri>();
      addTearDown(links.close);
      final store = FakeStore(stateOf([
        tokens('o1'),
        tokens('o2').copyWith(me: meBody('o2', kind: 'pass')),
      ], 'o1'));
      final (rig, container) = await pumpReal(
          tester, (_) => json(200, meBody('o1')),
          storage: store,
          links: links.stream,
          storeTimeout: const Duration(milliseconds: 35));
      store.beforeWrite = (snapshot) async {
        if (snapshot.selected == 'o2') await waiting.future;
      };
      await tester.tap(find.byKey(const ValueKey('org-switcher')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('org-o2')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));
      final pending =
          find.byKey(const ValueKey('organization-selection-pending'));
      expect(pending, findsOneWidget);
      expect(find.textContaining('Keep the phone with you'), findsOneWidget);
      expect(container.read(deviceProvider)?.role, DeviceRole.organizer);
      await tester.binding.handlePopRoute();
      await tester.pump();
      expect(pending, findsOneWidget);
      expect(rig.client.state.selected, 'o1');
      links.add(Uri.parse('https://api.arenasoldout.com/scan/pair#ABCD2345'));
      await tester.pump(const Duration(milliseconds: 250));
      expect(find.text('Connect another organization?'), findsNothing);
      expect(pending, findsOneWidget);

      await tester.pumpWidget(const SizedBox());
      waiting.complete();
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(store.saved.selected, 'o2');
    });

    testWidgets('ambiguous refresh explains how to recover without retrying',
        (tester) async {
      final (rig, _) = await pumpReal(tester, (_) => http.Response('', 204),
          paired: [tokens('o1').copyWith(recoveryRefreshPending: true)]);
      await tester.tap(find.byKey(const ValueKey('open-org-o1')));
      await tester.pumpAndSettle();
      expect(find.textContaining('Ask your organizer for a new pairing code'),
          findsOneWidget);
      expect(find.textContaining('Pending scans are still on this phone'),
          findsOneWidget);
      expect(rig.calls, isEmpty);
    });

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

    testWidgets('closed pass explains how to reconnect after queue cleanup',
        (tester) async {
      final (rig, c) = await pumpReal(
          tester, (_) => json(200, meBody('o1', kind: 'pass')),
          paired: [tokens('o1').copyWith(me: meBody('o1', kind: 'pass'))]);
      final repo = c.read(deviceRepositoryProvider) as ApiDeviceRepository;
      await rig.client.forget('o1');
      repo.orgWiped('o1');
      await tester.pumpAndSettle();
      expect(find.text('This pass is closed'), findsOneWidget);
      expect(find.textContaining('Your pass expired'), findsOneWidget);
      expect(tester.widget<FilledButton>(find.byType(FilledButton)).onPressed,
          isNull);
      await tester.enterText(find.byType(TextField).first, 'ABCD2345');
      await tester.pump();
      expect(tester.widget<FilledButton>(find.byType(FilledButton)).onPressed,
          isNotNull);
      expect(find.textContaining('8-character code', findRichText: true),
          findsWidgets);
      expect(find.textContaining('disconnected this phone'), findsNothing);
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

    testWidgets('a controller deep link cannot post before PIN verification',
        (tester) async {
      final links = StreamController<Uri>();
      addTearDown(links.close);
      final (rig, _) = await pumpReal(tester, (r) {
        if (r.url.path.endsWith('/pair')) return pairOk('o2');
        return json(200, meBody('o1', kind: 'pass'));
      },
          paired: [tokens('o1').copyWith(me: meBody('o1', kind: 'pass'))],
          links: links.stream,
          pinConfigured: true);
      links.add(Uri.parse('https://api.arenasoldout.com/scan/pair#ABCD2345'));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('another-org-confirm')));
      await tester.pumpAndSettle();
      expect(rig.count('/v1/scanner-app/pair'), 0);
      final field = find.byKey(const ValueKey('organizer-pin-current'));
      final confirm = find.byKey(const ValueKey('organizer-pin-submit'));
      await tester.enterText(field, '654321');
      await tester.tap(confirm);
      await tester.pumpAndSettle();
      expect(rig.count('/v1/scanner-app/pair'), 0);
      expect(find.text('The PIN could not be verified.'), findsOneWidget);

      await tester.enterText(field, '123456');
      await tester.tap(confirm);
      await tester.pumpAndSettle();
      expect(rig.count('/v1/scanner-app/pair'), 1);
      expect(rig.client.state.selected, 'o2');
    });

    testWidgets('a second deep link cannot borrow an in-flight PIN check',
        (tester) async {
      final links = StreamController<Uri>();
      addTearDown(links.close);
      final pin = GatedOrganizerPin();
      final (rig, _) = await pumpReal(tester, (r) {
        if (r.url.path.endsWith('/pair')) return pairOk('o2');
        return json(200, meBody('o1', kind: 'pass'));
      },
          paired: [tokens('o1').copyWith(me: meBody('o1', kind: 'pass'))],
          links: links.stream,
          pinConfigured: true,
          pinOverride: pin);
      links.add(Uri.parse('https://api.arenasoldout.com/scan/pair#ABCD2345'));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('another-org-confirm')));
      await tester.pumpAndSettle();
      await tester.enterText(
          find.byKey(const ValueKey('organizer-pin-current')), '123456');
      await tester.tap(find.byKey(const ValueKey('organizer-pin-submit')));
      await tester.pumpAndSettle();
      expect(pin.started.isCompleted, isTrue);
      links.add(Uri.parse('https://api.arenasoldout.com/scan/pair#WXYZ2345'));
      try {
        await tester.pumpAndSettle();
        expect(
            find.byKey(const ValueKey('organizer-pin-dialog')), findsOneWidget);
        expect(find.text('Connect another organization?'), findsNothing);
        expect(rig.count('/v1/scanner-app/pair'), 0);
      } finally {
        pin.release.complete(PinResult.verified);
      }
      await tester.pumpAndSettle();
      final request =
          rig.calls.singleWhere((r) => r.url.path.endsWith('/pair'));
      expect((jsonDecode(request.body) as Map)['code'], 'ABCD2345');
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
