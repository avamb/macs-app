import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:arenasoldout_macs/api/api_client.dart';
import 'package:arenasoldout_macs/api/api_exception.dart';
import 'package:arenasoldout_macs/api/scanner_models.dart';
import 'package:arenasoldout_macs/api/token_store.dart';
import 'package:arenasoldout_macs/data/api_repositories.dart';
import 'package:arenasoldout_macs/data/repositories.dart';
import 'package:arenasoldout_macs/domain/models.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

final _t0 = DateTime.utc(2026, 11, 28, 12);
final _uuid4 = RegExp(
    r'^[0-9a-f]{8}-[0-9a-f]{4}-4[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$');

OrgTokens _tokens(String org, {Map<String, dynamic>? me}) => OrgTokens(
      orgId: org,
      orgName: 'Org $org',
      accessToken: 'a-$org',
      accessExpiresAt: _t0.add(const Duration(hours: 1)),
      refreshToken: 'r-$org',
      me: me ??
          {
            'device': {'id': 'd'},
            'organization': {'id': org, 'name': 'Org $org'},
            'kind': 'pass',
            'pass': {'label': 'Door', 'state': 'active'},
          },
      pairingId: 'p-$org',
    );

http.Response _json(int status, Object body, {Map<String, String>? h}) =>
    http.Response(jsonEncode(body), status,
        headers: {'content-type': 'application/json', ...?h});

/// What the server puts in `results` for [scanId].
Map<String, dynamic> _result(
  String scanId, {
  String kind = 'entry',
  String verdict = 'admitted',
  String? reason,
  Map<String, dynamic>? extra,
}) =>
    {
      'scan_id': scanId,
      'kind': kind,
      'verdict': verdict,
      if (reason != null) 'reason': reason,
      'marked': verdict == 'admitted' && kind != 'check',
      'replayed': false,
      'conflict': false,
      'time_suspect': false,
      'ticket': {'ticket_id': 't-1'},
      'counters': {'session_id': 's1', 'tickets_total': 320, 'entered': 115},
      ...?extra,
    };

Map<String, dynamic> _ticket({String? holder, Map<String, dynamic>? extra}) => {
      'ticket_id': 't-1',
      'number': 'A-1001',
      'order_number': 'O-77',
      'session_id': 's1',
      'category': 'Balcony',
      'seat': 'Row 3, seat 5',
      'vip': true,
      'message': 'Check the ID',
      if (holder != null) 'holder_name': holder,
      'order_position': {'index': 2, 'total': 3},
      'order_not_entered': 2,
      ...?extra,
    };

class Rig {
  Rig(
    this.handler, {
    Duration? timeout,
    this.me,
    this.onClosed,
    this.more = const [],
  }) {
    client = ApiClient(
      baseUrl: 'https://api.test',
      http: MockClient((req) async {
        calls.add(req);
        return handler(req);
      }),
      store: MemoryTokenStore(TokenState(orgs: {
        'o1': _tokens('o1', me: me),
        for (final o in more) o: _tokens(o),
      }, selected: 'o1')),
      now: () => _t0,
      writeRetryDelay: Duration.zero,
      timeout: timeout ?? const Duration(seconds: 30),
      refreshBackoffBase: Duration.zero,
    );
    repo = ApiScanRepository(client,
        clock: serverClock,
        now: () => phone,
        onPassClosed: (org) async {
          closedCalls++;
          closedOrgs.add(org);
          await onClosed?.call(org);
        });
  }

  final FutureOr<http.Response> Function(http.Request) handler;
  final Map<String, dynamic>? me;
  final Future<void> Function(String? org)? onClosed;
  final List<String> more;
  final closedOrgs = <String?>[];
  final calls = <http.Request>[];
  late final serverClock =
      ServerClock(now: () => phone, elapsed: () => phone.difference(_t0));
  late final ApiClient client;
  late final ApiScanRepository repo;
  DateTime phone = _t0;
  int closedCalls = 0;

  List<http.Request> get scanCalls =>
      calls.where((c) => c.url.path == ApiScanRepository.scansPath).toList();

  /// The one record of the n-th scan request.
  Map<String, dynamic> record(int n) {
    final body = jsonDecode(scanCalls[n].body) as Map<String, dynamic>;
    final scans = body['scans'] as List;
    expect(scans, hasLength(1));
    return (scans.single as Map).cast<String, dynamic>();
  }
}

/// Answers every scan with [make] (given the record), at server time [at].
FutureOr<http.Response> Function(http.Request) answering(
  Map<String, dynamic> Function(Map<String, dynamic> rec) make, {
  DateTime? at,
}) =>
    (req) {
      final rec = ((jsonDecode(req.body) as Map)['scans'] as List).single
          as Map<String, dynamic>;
      return _json(200, {
        'server_time': (at ?? _t0).toUtc().toIso8601String(),
        'results': [make(rec)],
      });
    };

Future<Rig> _ready(Rig r) async {
  await r.client.init();
  return r;
}

void main() {
  group('unverified freeze status', () {
    const sid = '11111111-1111-4111-8111-111111111111';
    const round = '22222222-2222-4222-8222-222222222222';
    Map<String, dynamic> body() => {
          'round_id': round,
          'session_id': sid,
          'source_revision': 3,
          'target_enabled': true,
          'ack_eligible': false,
          'state': 'staged_unverified',
        };

    test('explicit read is bound and does not enable acknowledgement',
        () async {
      final r = await _ready(Rig((_) => _json(200, body())));
      expect(r.calls, isEmpty);
      final result = await r.repo.readUnverifiedFreezeStatus(sid);
      expect(result?.roundId, round);
      expect(result?.orgId, 'o1');
      expect(result?.pairingId, 'p-o1');
      expect(result?.deviceId, 'd');
      expect(result?.sessionId, sid);
      expect(result?.ackEligible, isFalse);
      expect(r.calls.single.headers['Authorization'], 'Bearer a-o1');
      expect(r.calls.single.method, 'GET');
      expect(r.calls.single.followRedirects, isFalse);
      expect(r.scanCalls, isEmpty);
    });

    test('old server 404 is no status', () async {
      final r = await _ready(Rig((_) => _json(404, {
            'error': {'code': 'not_found'}
          })));
      expect(await r.repo.readUnverifiedFreezeStatus(sid), isNull);
    });

    test('server failure remains unknown', () async {
      final r = await _ready(Rig((_) => _json(503, {
            'error': {'code': 'scanner_app.freeze_unavailable'}
          })));
      await expectLater(r.repo.readUnverifiedFreezeStatus(sid),
          throwsA(isA<ApiException>().having((e) => e.status, 'status', 503)));
    });

    test('network timeout remains unknown', () async {
      final release = Completer<void>();
      final r = await _ready(Rig((_) async {
        await release.future;
        return _json(200, body());
      }, timeout: const Duration(milliseconds: 25)));
      await expectLater(r.repo.readUnverifiedFreezeStatus(sid),
          throwsA(isA<NetworkException>()));
      release.complete();
    });

    test('redirect never forwards bearer to another origin', () async {
      final destination =
          await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      var destinationCalls = 0;
      destination.listen((request) async {
        destinationCalls++;
        request.response.statusCode = 200;
        await request.response.close();
      });
      final origin = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      origin.listen((request) async {
        request.response.statusCode = 302;
        request.response.headers.set(HttpHeaders.locationHeader,
            'http://127.0.0.1:${destination.port}/redirected');
        await request.response.close();
      });
      final client = ApiClient(
        baseUrl: 'http://127.0.0.1:${origin.port}',
        http: http.Client(),
        store: MemoryTokenStore(
            TokenState(orgs: {'o1': _tokens('o1')}, selected: 'o1')),
        now: () => _t0,
      );
      final repo = ApiScanRepository(client, now: () => _t0);
      addTearDown(() async {
        repo.dispose();
        client.close();
        await origin.close(force: true);
        await destination.close(force: true);
      });
      await client.init();
      await expectLater(repo.readUnverifiedFreezeStatus(sid),
          throwsA(isA<ApiException>().having((e) => e.status, 'status', 302)));
      await Future<void>.delayed(const Duration(milliseconds: 50));
      expect(destinationCalls, 0);
    });

    test('invalid or eligible response never becomes status', () async {
      final cases = [
        {...body(), 'ack_eligible': true},
        {...body(), 'ack_eligible': null},
        {...body(), 'session_id': round},
        {...body(), 'round_id': 'not-a-uuid'},
        {...body(), 'round_id': '00000000-0000-0000-0000-000000000000'},
        {...body(), 'source_revision': -1},
        {...body(), 'source_revision': 1.0},
        {...body(), 'state': 'ready'},
        {...body(), 'target_enabled': 'true'},
      ];
      for (final invalid in cases) {
        final r = await _ready(Rig((_) => _json(200, invalid)));
        await expectLater(r.repo.readUnverifiedFreezeStatus(sid),
            throwsA(isA<BadResponseException>()));
      }
    });

    test('organization change while request is in flight drops response',
        () async {
      final entered = Completer<void>();
      final release = Completer<void>();
      final r = await _ready(Rig((_) async {
        entered.complete();
        await release.future;
        return _json(200, body());
      }, more: ['o2']));
      final reading = r.repo.readUnverifiedFreezeStatus(sid);
      await entered.future;
      await r.client.selectOrganization('o2');
      release.complete();
      await expectLater(reading, throwsA(isA<ScanNotConfirmedException>()));
    });

    test('replacement pairing while request is in flight drops response',
        () async {
      final entered = Completer<void>();
      final release = Completer<void>();
      final r = await _ready(Rig((_) async {
        entered.complete();
        await release.future;
        return _json(200, body());
      }));
      final reading = r.repo.readUnverifiedFreezeStatus(sid);
      await entered.future;
      await r.client.addDevice({
        'access_token': 'a2',
        'access_expires_at': _t0.add(const Duration(days: 1)).toIso8601String(),
        'refresh_token': 'r2',
        'me': {
          'device': {'id': 'd2'},
          'organization': {'id': 'o1', 'name': 'Org'},
        },
      });
      release.complete();
      await expectLater(reading, throwsA(isA<ScanNotConfirmedException>()));
    });
  });

  group('request', () {
    test('body: kind entry, session_ids, code, v4 scan_id, time, clock flag',
        () async {
      final r = await _ready(Rig(answering(
          (rec) => _result(rec['scan_id'] as String),
          at: _t0.add(const Duration(minutes: 2)))));
      await r.repo.submit('s1', 'CODE-1');
      final rec = r.record(0);
      expect(r.scanCalls.single.method, 'POST');
      expect(r.scanCalls.single.headers['Authorization'], 'Bearer a-o1');
      expect(rec['kind'], 'entry');
      expect(rec['session_ids'], ['s1']);
      expect(rec['code'], 'CODE-1');
      expect(rec['scan_id'], matches(_uuid4));
      expect(rec['clock_synced'], false, reason: 'no answer seen yet');
      expect(rec['scanned_at'], _t0.toIso8601String());
      expect(rec.containsKey('offline'), isFalse);

      // the answer carried server_time = phone + 2 minutes
      r.phone = _t0.add(const Duration(seconds: 30));
      await r.repo.submit('s1', 'CODE-2');
      final second = r.record(1);
      expect(second['clock_synced'], true);
      expect(second['scanned_at'],
          _t0.add(const Duration(minutes: 2, seconds: 30)).toIso8601String());
      expect(second['scan_id'], isNot(rec['scan_id']));
    });

    test('check-only sends kind check', () async {
      final r = await _ready(Rig(answering(
          (rec) => _result(rec['scan_id'] as String, kind: 'check'))));
      final res = await r.repo.submit('s1', 'X', checkOnly: true);
      expect(r.record(0)['kind'], 'check');
      expect(res.verdict, ScanVerdict.admitted);
      expect(r.repo.lastAdmission('s1'), isNull,
          reason: 'a check marks nothing, so there is nothing to undo');
    });

    test('the sessions list teaches the same clock', () async {
      final r = await _ready(Rig((req) => _json(200, {
            'server_time':
                _t0.add(const Duration(minutes: 5)).toUtc().toIso8601String(),
            'sessions': <Object>[],
          })));
      expect(r.serverClock.synced, isFalse);
      final sessions = ApiSessionsRepository(
          r.client, MemorySessionsCacheStore(),
          now: () => _t0, clock: r.serverClock);
      await sessions.snapshot();
      expect(r.serverClock.synced, isTrue);
      expect(r.serverClock.offset, const Duration(minutes: 5));
    });
  });

  group('answers', () {
    final reasons = <String, RefusalReason>{
      'not_found': RefusalReason.unknown,
      'already_used': RefusalReason.alreadyUsed,
      'refunded': RefusalReason.refunded,
      'cancelled': RefusalReason.cancelled,
      'wrong_gate': RefusalReason.wrongGate,
      'doors_not_open': RefusalReason.gateNotOpen,
      'sample': RefusalReason.sample,
      'exit_disabled': RefusalReason.exitDisabled,
      'not_inside': RefusalReason.notInside,
      // undo / override refusals have their own reasons
      'undo_too_late': RefusalReason.undoTooLate,
      'override_not_allowed': RefusalReason.overrideNotAllowed,
    };
    for (final e in reasons.entries) {
      test('refusal ${e.key} is ${e.value}', () async {
        final r = await _ready(Rig(answering((rec) => _result(
            rec['scan_id'] as String,
            verdict: 'refused',
            reason: e.key))));
        final res = await r.repo.submit('s1', 'X');
        expect(res.verdict, ScanVerdict.refused);
        expect(res.reason, e.value);
      });
    }

    test('an unknown reason and unknown fields are a generic refusal',
        () async {
      final r = await _ready(Rig(answering((rec) => _result(
          rec['scan_id'] as String,
          verdict: 'refused',
          reason: 'something_from_the_future',
          extra: {'brand_new': 1, 'ticket': 5, 'counters': 'x'}))));
      final res = await r.repo.submit('s1', 'X');
      expect(res.verdict, ScanVerdict.refused);
      expect(res.reason, RefusalReason.other);
      expect(res.guest, isNull);
    });

    test('a refusal without any reason is generic too', () async {
      final r = await _ready(Rig(answering(
          (rec) => _result(rec['scan_id'] as String, verdict: 'refused'))));
      expect((await r.repo.submit('s1', 'X')).reason, RefusalReason.other);
    });

    test('an unknown verdict is neither green nor red', () async {
      final r = await _ready(Rig(answering(
          (rec) => _result(rec['scan_id'] as String, verdict: 'maybe'))));
      await expectLater(
          r.repo.submit('s1', 'X'), throwsA(isA<ScanNotConfirmedException>()));
    });

    test('an answer without results is not confirmed', () async {
      final r = await _ready(Rig((_) => _json(200, {'server_time': 'x'})));
      await expectLater(
          r.repo.submit('s1', 'X'), throwsA(isA<ScanNotConfirmedException>()));
    });

    test('a replayed admission is admitted and says so', () async {
      final r = await _ready(Rig(answering((rec) => _result(
          rec['scan_id'] as String,
          extra: {'replayed': true, 'conflict': true}))));
      final res = await r.repo.submit('s1', 'X');
      expect(res.verdict, ScanVerdict.admitted);
      expect(res.replayed, isTrue);
      expect(res.conflict, isTrue);
    });

    test('the card: names only when present, position, number, entry, gates',
        () async {
      final r = await _ready(Rig(answering((rec) => _result(
              rec['scan_id'] as String,
              verdict: 'refused',
              reason: 'wrong_gate',
              extra: {
                'ticket': _ticket(holder: 'Anna Novak'),
                'allowed_gates': ['North', 'VIP'],
                'opens_at': '2026-12-05T17:00:00Z',
                'first_entry': {
                  'at': '2026-12-05T18:42:00Z',
                  'gate': 'Side door',
                  'controller_name': 'Boris',
                },
              }))));
      final res = await r.repo.submit('s1', 'X');
      expect(res.guest?.name, 'Anna Novak');
      expect(res.guest?.category, 'Balcony');
      expect(res.guest?.seat, 'Row 3, seat 5');
      expect(res.isVip, isTrue);
      expect(res.message, 'Check the ID');
      expect(res.ticketNumber, 'A-1001');
      expect(res.ticketInOrder, 2);
      expect(res.ticketsInOrder, 3);
      expect(res.gate, 'North, VIP');
      expect(res.opensAt, DateTime.utc(2026, 12, 5, 17));
      expect(res.enteredAt, DateTime.utc(2026, 12, 5, 18, 42));
      expect(res.enteredGate, 'Side door');
      expect(res.enteredBy, 'Boris');
      expect(res.scanId, matches(_uuid4));
    });

    test('no holder_name: the guest has no name', () async {
      final r = await _ready(
          Rig(answering((rec) => _result(rec['scan_id'] as String, extra: {
                'ticket': _ticket(extra: {'seat': null})
              }))));
      final res = await r.repo.submit('s1', 'X');
      expect(res.guest?.name, '');
      expect(res.guest?.seat, isNull);
    });
  });

  group('one read, one scan_id', () {
    test(
        'after a failure the same code sends the same scan_id; another code a new one',
        () async {
      var fail = true;
      final r = await _ready(Rig((req) {
        if (fail) throw TimeoutException('slow');
        return answering((rec) => _result(rec['scan_id'] as String))(req);
      }));
      await expectLater(r.repo.submit('s1', 'AAA'),
          throwsA(isA<ScanNotConfirmedException>()));
      fail = false;
      r.phone = _t0.add(const Duration(minutes: 9));
      await r.repo.submit('s1', 'AAA');
      expect(r.record(1)['scan_id'], r.record(0)['scan_id']);
      expect(r.record(1)['scanned_at'], r.record(0)['scanned_at'],
          reason: 'the record is re-sent as it was');

      // answered: the next read of the same code is a new scan
      await r.repo.submit('s1', 'AAA');
      expect(r.record(2)['scan_id'], isNot(r.record(0)['scan_id']));
    });

    test('a different code gets a new scan_id', () async {
      var fail = true;
      final r = await _ready(Rig((req) {
        if (fail) throw TimeoutException('slow');
        return answering((rec) => _result(rec['scan_id'] as String))(req);
      }));
      await expectLater(r.repo.submit('s1', 'AAA'),
          throwsA(isA<ScanNotConfirmedException>()));
      fail = false;
      await r.repo.submit('s1', 'BBB');
      expect(r.record(1)['scan_id'], isNot(r.record(0)['scan_id']));
    });

    test('the same code in another session or mode is another scan', () async {
      var fail = true;
      final r = await _ready(Rig((req) {
        if (fail) throw TimeoutException('slow');
        return answering((rec) => _result(rec['scan_id'] as String,
            kind: rec['kind'] as String))(req);
      }));
      await expectLater(r.repo.submit('s1', 'AAA'),
          throwsA(isA<ScanNotConfirmedException>()));
      fail = false;
      await r.repo.submit('s2', 'AAA');
      await r.repo.submit('s1', 'AAA', checkOnly: true);
      expect(r.record(1)['scan_id'], isNot(r.record(0)['scan_id']));
      expect(r.record(2)['scan_id'], isNot(r.record(0)['scan_id']));
    });

    test('after 10 minutes a failed scan is forgotten', () async {
      var fail = true;
      final r = await _ready(Rig((req) {
        if (fail) throw TimeoutException('slow');
        return answering((rec) => _result(rec['scan_id'] as String))(req);
      }));
      await expectLater(r.repo.submit('s1', 'AAA'),
          throwsA(isA<ScanNotConfirmedException>()));
      fail = false;
      r.phone = _t0.add(const Duration(minutes: 10, seconds: 1));
      await r.repo.submit('s1', 'AAA');
      expect(r.record(1)['scan_id'], isNot(r.record(0)['scan_id']));
    });
  });

  group('no answer is not a verdict', () {
    for (final status in [500, 503, 429]) {
      test('HTTP $status is "not confirmed"', () async {
        final r = await _ready(Rig((_) => _json(status, {
              'error': {'code': 'x', 'message': 'y'}
            }, h: {
              'retry-after': '3'
            })));
        await expectLater(r.repo.submit('s1', 'X'),
            throwsA(isA<ScanNotConfirmedException>()));
      });
    }

    test('a body that is not JSON is "not confirmed"', () async {
      final r = await _ready(Rig((_) => http.Response('<html>', 200)));
      await expectLater(
          r.repo.submit('s1', 'X'), throwsA(isA<ScanNotConfirmedException>()));
    });

    test('a 400 is not hidden: it is the app\'s own bug', () async {
      final r = await _ready(Rig((_) => _json(400, {
            'error': {'code': 'scanner_app.invalid_batch', 'message': 'x'}
          })));
      await expectLater(r.repo.submit('s1', 'X'), throwsA(isA<ApiException>()));
    });

    test('403 pass_closed: PassClosedException and `me` is read again',
        () async {
      final r = await _ready(Rig((_) => _json(403, {
            'error': {'code': kPassClosed, 'message': 'closed'}
          })));
      await expectLater(
          r.repo.submit('s1', 'X'), throwsA(isA<PassClosedException>()));
      expect(r.closedCalls, 1);
    });

    test('a pass_closed refusal of a question is the closed pass too',
        () async {
      final r = await _ready(Rig(answering((rec) => _result(
          rec['scan_id'] as String,
          verdict: 'refused',
          reason: 'pass_closed'))));
      await expectLater(
          r.repo.submit('s1', 'X'), throwsA(isA<PassClosedException>()));
      expect(r.closedCalls, 1);
    });

    test('403 pass_closed on the device chain closes the pass, erases nothing',
        () async {
      late final ApiDeviceRepository dev;
      final r = Rig((req) {
        if (req.url.path.endsWith('/scanner-app/me')) {
          return _json(200, {
            'device': {'id': 'd'},
            'organization': {'id': 'o1', 'name': 'Org o1'},
            'kind': 'pass',
            'pass': {
              'label': 'Door',
              'state': 'closed',
            },
          });
        }
        return _json(403, {
          'error': {'code': kPassClosed, 'message': 'closed'}
        });
      }, onClosed: (org) => dev.passClosedSeen(org));
      await r.client.init();
      dev = ApiDeviceRepository(r.client, platform: 'other');
      expect(dev.current?.passClosed, isFalse);
      await expectLater(
          r.repo.submit('s1', 'X'), throwsA(isA<PassClosedException>()));
      expect(dev.current?.passClosed, isTrue);
      expect(r.client.state.orgs.containsKey('o1'), isTrue);
      dev.dispose();
    });
  });

  group('undo and override', () {
    test('undo targets the last admitted entry and clears it', () async {
      final r = await _ready(Rig(answering((rec) => _result(
          rec['scan_id'] as String,
          kind: rec['kind'] as String,
          extra: rec['kind'] == 'entry' ? {'ticket': _ticket()} : null))));
      await r.repo.submit('s1', 'CODE');
      final last = r.repo.lastAdmission('s1');
      expect(last?.label, 'A-1001', reason: 'the ticket number, not the code');
      expect(r.repo.lastAdmission('s2'), isNull);

      await r.repo.undoLast('s1', last!.scanId);
      final undo = r.record(1);
      expect(undo['kind'], 'undo');
      expect(undo['target_scan_id'], r.record(0)['scan_id']);
      expect(undo['session_ids'], ['s1']);
      expect(undo['scan_id'], matches(_uuid4));
      expect(undo.containsKey('code'), isFalse);
      expect(r.repo.lastAdmission('s1'), isNull);
    });

    test('the strip label falls back to the code', () async {
      final r = await _ready(
          Rig(answering((rec) => _result(rec['scan_id'] as String))));
      await r.repo.submit('s1', 'CODE-9');
      expect(r.repo.lastAdmission('s1')?.label, 'CODE-9');
    });

    test('the strip lasts 15 minutes', () async {
      final r = await _ready(
          Rig(answering((rec) => _result(rec['scan_id'] as String))));
      await r.repo.submit('s1', 'C');
      r.phone = _t0.add(const Duration(minutes: 14, seconds: 59));
      expect(r.repo.lastAdmission('s1'), isNotNull);
      r.phone = _t0.add(const Duration(minutes: 15));
      expect(r.repo.lastAdmission('s1'), isNull);
    });

    test('a refused entry is nothing to undo', () async {
      final r = await _ready(Rig(answering((rec) => _result(
          rec['scan_id'] as String,
          verdict: 'refused',
          reason: 'already_used'))));
      await r.repo.submit('s1', 'C');
      expect(r.repo.lastAdmission('s1'), isNull);
      await expectLater(
          r.repo.undoLast('s1', 'whatever'),
          throwsA(isA<UndoRefusedException>()
              .having((e) => e.refusal, 'refusal', UndoRefusal.nothingToUndo)));
      expect(r.scanCalls, hasLength(1), reason: 'no request for nothing');
    });

    for (final e in {
      'undo_too_late': UndoRefusal.tooLate,
      'undo_not_yours': UndoRefusal.notYours,
      'nothing_to_undo': UndoRefusal.nothingToUndo,
      'who_knows': UndoRefusal.other,
    }.entries) {
      test('undo answered ${e.key}', () async {
        final r = await _ready(Rig(answering((rec) => rec['kind'] == 'entry'
            ? _result(rec['scan_id'] as String)
            : _result(rec['scan_id'] as String,
                kind: 'undo', verdict: 'refused', reason: e.key))));
        await r.repo.submit('s1', 'C');
        await expectLater(
            r.repo.undoLast('s1', r.repo.lastAdmission('s1')!.scanId),
            throwsA(isA<UndoRefusedException>()
                .having((x) => x.refusal, 'refusal', e.value)));
        // a real refusal ends the offer, an unknown one keeps it
        expect(
            r.repo.lastAdmission('s1') == null, e.value != UndoRefusal.other);
      });
    }

    test('undo with no answer keeps the offer and the same scan_id', () async {
      var fail = false;
      final r = await _ready(Rig((req) {
        final rec = ((jsonDecode(req.body) as Map)['scans'] as List).single
            as Map<String, dynamic>;
        if (rec['kind'] == 'undo' && fail) throw TimeoutException('slow');
        return answering((x) =>
            _result(x['scan_id'] as String, kind: x['kind'] as String))(req);
      }));
      await r.repo.submit('s1', 'C');
      fail = true;
      final id = r.repo.lastAdmission('s1')!.scanId;
      await expectLater(
          r.repo.undoLast('s1', id), throwsA(isA<ScanNotConfirmedException>()));
      expect(r.repo.lastAdmission('s1'), isNotNull);
      fail = false;
      await r.repo.undoLast('s1', id);
      expect(r.record(2)['scan_id'], r.record(1)['scan_id']);
    });

    test('override: target_scan_id and decision', () async {
      final r = await _ready(Rig(answering((rec) => _result(
          rec['scan_id'] as String,
          kind: rec['kind'] as String,
          verdict: rec['kind'] == 'entry' ? 'refused' : 'admitted',
          reason: rec['kind'] == 'entry' ? 'not_found' : null))));
      await r.repo.submit('s1', 'C');
      await r.repo.decide('s1', 'C', admit: true);
      final o = r.record(1);
      expect(o['kind'], 'override');
      expect(o['target_scan_id'], r.record(0)['scan_id']);
      expect(o['decision'], 'admit');
      expect(o['session_ids'], ['s1']);
      await r.repo.decide('s1', 'C', admit: false);
      expect(r.record(2)['decision'], 'deny');
    });

    test('override_not_allowed is its own exception', () async {
      final r = await _ready(Rig(answering((rec) => _result(
          rec['scan_id'] as String,
          kind: rec['kind'] as String,
          verdict: 'refused',
          reason:
              rec['kind'] == 'entry' ? 'not_found' : 'override_not_allowed'))));
      await r.repo.submit('s1', 'C');
      await expectLater(r.repo.decide('s1', 'C', admit: true),
          throwsA(isA<OverrideNotAllowedException>()));
    });
  });

  group('status', () {
    test('counters come from the latest scan answer, no request', () async {
      final r = await _ready(
          Rig(answering((rec) => _result(rec['scan_id'] as String, extra: {
                'counters': {
                  'session_id': 's1',
                  'tickets_total': 50,
                  'entered': 7,
                }
              }))));
      await r.repo.submit('s1', 'C');
      final st = await r.repo.status('s1');
      expect(st.entered, 7);
      expect(st.total, 50);
      expect(st.connection, LinkState.online);
      expect(st.unsynced, 0);
      expect(r.calls.where((c) => c.method == 'GET'), isEmpty);
    });

    test('with no scan yet the session is read', () async {
      final r = await _ready(Rig((req) => _json(200, {
            'session_id': 's1',
            'title': 'Show',
            'venue_timezone': 'Europe/Prague',
            'start_at': '2026-12-05T19:00:00Z',
            'end_at': '2026-12-05T22:00:00Z',
            'status': 'scheduled',
            'counters': {'tickets_total': 320, 'entered': 114},
            'server_time': '2026-11-28T18:00:00Z',
          })));
      final st = await r.repo.status('s1');
      expect(r.calls.single.url.path, '/v1/scanner-app/sessions/s1');
      expect(st.entered, 114);
      expect(st.total, 320);
      expect(st.connection, LinkState.online);
    });

    test('connection follows the latest request', () async {
      var down = true;
      final r = await _ready(Rig((req) {
        if (down) throw TimeoutException('x');
        return answering((rec) => _result(rec['scan_id'] as String))(req);
      }));
      await expectLater(
          r.repo.submit('s1', 'C'), throwsA(isA<ScanNotConfirmedException>()));
      r.phone = _t0.add(const Duration(minutes: 1));
      final off = await r.repo.status('s1');
      expect(off.connection, LinkState.offline);
      expect(off.offlineSince, _t0);
      down = false;
      await r.repo.submit('s1', 'C');
      final on = await r.repo.status('s1');
      expect(on.connection, LinkState.online);
      expect(on.offlineSince, isNull);
    });
  });

  group('the closed pass in `me`', () {
    test('pass.state closed, closed_at and upload_until are read', () {
      final me = ScannerMe.fromJson({
        'device': {'id': 'd', 'label': 'Door phone'},
        'organization': {'id': 'o1', 'name': 'Org'},
        'kind': 'pass',
        'pass': {
          'label': 'Door',
          'state': 'closed',
          'closed_at': '2026-12-06T02:00:00Z',
          'upload_until': '2026-12-07T02:00:00Z',
        },
      });
      expect(me.passClosed, isTrue);
      expect(me.passClosedAt, DateTime.utc(2026, 12, 6, 2));
      expect(me.uploadUntil, DateTime.utc(2026, 12, 7, 2));
      expect(me.toDeviceInfo().passClosed, isTrue);
    });

    test('active, absent or odd state is not closed', () {
      for (final pass in <Object?>[
        {'label': 'x', 'state': 'active'},
        {'label': 'x'},
        {'label': 'x', 'state': 7, 'closed_at': 'nonsense'},
        null,
      ]) {
        final me = ScannerMe.fromJson({
          'organization': {'id': 'o1'},
          'kind': pass == null ? 'organizer' : 'pass',
          'pass': pass,
        });
        expect(me.toDeviceInfo().passClosed, isFalse);
      }
    });
  });

  group('review fixes', () {
    http.Response sessionBody(int entered, {int total = 320}) => _json(200, {
          'session_id': 's1',
          'title': 'Show',
          'venue_timezone': 'Europe/Prague',
          'start_at': '2026-12-05T19:00:00Z',
          'end_at': '2026-12-05T22:00:00Z',
          'status': 'scheduled',
          'counters': {'tickets_total': total, 'entered': entered},
          'server_time': '2026-11-28T18:00:00Z',
        });

    Map<String, dynamic> pairBody(String org) => {
          'me': {
            'device': {'id': 'd2'},
            'organization': {'id': org, 'name': 'Org $org'},
            'kind': 'pass',
            'pass': {'label': 'Door', 'state': 'active'},
          },
          'access_token': 'a2-$org',
          'access_expires_at':
              _t0.add(const Duration(hours: 1)).toIso8601String(),
          'refresh_token': 'r2-$org',
        };

    Map<String, dynamic> meBody(String org, String state) => {
          'device': {'id': 'd'},
          'organization': {'id': org, 'name': 'Org $org'},
          'kind': 'pass',
          'pass': {'label': 'Door', 'state': state},
        };

    // (1) undo hits exactly what was confirmed
    test('undo with the id of an older entry sends nothing', () async {
      final r = await _ready(Rig(answering((rec) =>
          _result(rec['scan_id'] as String, kind: rec['kind'] as String))));
      await r.repo.submit('s1', 'A');
      final a = r.repo.lastAdmission('s1')!.scanId;
      await r.repo.submit('s1', 'B');
      final b = r.repo.lastAdmission('s1')!.scanId;
      expect(a, isNot(b));
      await expectLater(
          r.repo.undoLast('s1', a),
          throwsA(isA<UndoRefusedException>()
              .having((e) => e.refusal, 'refusal', UndoRefusal.nothingToUndo)));
      expect(r.scanCalls, hasLength(2), reason: 'nothing was sent');
      expect(r.repo.lastAdmission('s1')?.scanId, b, reason: 'B stays');
      await r.repo.undoLast('s1', b);
      expect(r.record(2)['target_scan_id'], b);
    });

    // (2) re-pairing drops everything remembered
    test(
        're-pairing the same organization forgets pending ids, last entry, '
        'counters and the sessions cache', () async {
      var fail = false;
      final r = await _ready(Rig((req) {
        if (req.method == 'GET') return sessionBody(3);
        if (fail) throw TimeoutException('slow');
        return answering((rec) => _result(rec['scan_id'] as String,
            kind: rec['kind'] as String))(req);
      }));
      final cache = MemorySessionsCacheStore()..data['o1'] = 'old list';
      final sessions = ApiSessionsRepository(r.client, cache);
      await r.repo.submit('s1', 'ZZZ');
      expect(r.repo.lastAdmission('s1'), isNotNull);
      fail = true;
      await expectLater(r.repo.submit('s1', 'AAA'),
          throwsA(isA<ScanNotConfirmedException>()));

      await r.client.addDevice(pairBody('o1'));
      await Future<void>.delayed(Duration.zero);
      expect(r.repo.lastAdmission('s1'), isNull, reason: 'no undo strip');
      expect(cache.data, isEmpty, reason: 'sessions cache is gone');
      final before = r.calls.where((c) => c.method == 'GET').length;
      await r.repo.status('s1');
      expect(r.calls.where((c) => c.method == 'GET').length, before + 1,
          reason: 'counters were dropped, the session is read again');

      fail = false;
      await r.repo.submit('s1', 'AAA');
      expect(r.record(2)['scan_id'], isNot(r.record(1)['scan_id']),
          reason: 'a retry of the same code is a new scan');
      sessions.dispose();
    });

    test('pass_closed after an organization switch marks the original one',
        () async {
      late final Rig r;
      late final ApiDeviceRepository dev;
      r = Rig((req) async {
        if (req.url.path.endsWith('/scanner-app/me')) {
          final org =
              req.headers['Authorization']!.endsWith('o1') ? 'o1' : 'o2';
          return _json(200, meBody(org, org == 'o1' ? 'closed' : 'active'));
        }
        // the person switches while the request is in flight
        await r.client.selectOrganization('o2');
        return _json(403, {
          'error': {'code': kPassClosed, 'message': 'closed'}
        });
      }, more: ['o2'], onClosed: (org) => dev.passClosedSeen(org));
      await r.client.init();
      dev = ApiDeviceRepository(r.client, platform: 'other');
      await expectLater(
          r.repo.submit('s1', 'X'), throwsA(isA<PassClosedException>()));
      expect(r.closedOrgs, ['o1']);
      expect(dev.current?.passClosed, isFalse, reason: 'o2 is in use');
      await dev.selectOrganization('o1');
      expect(dev.current?.passClosed, isTrue);
      dev.dispose();
    });

    // (3) the closed state clears when me says so
    test('me active after closed: the device is open again', () async {
      var state = 'closed';
      final r = Rig((req) => _json(200, meBody('o1', state)),
          me: meBody('o1', 'closed'));
      await r.client.init();
      final dev = ApiDeviceRepository(r.client, platform: 'other');
      expect(dev.current?.passClosed, isTrue);
      state = 'active';
      await dev.refresh();
      expect(dev.current?.passClosed, isFalse);
      // a 403 seen while me already says active does not stick
      await dev.passClosedSeen('o1');
      expect(dev.current?.passClosed, isFalse);
      state = 'closed';
      await dev.refresh();
      expect(dev.current?.passClosed, isTrue);
      dev.dispose();
    });

    // (4) counters: newer of the scan answer and the re-read
    test('the newer of a scan answer and a re-read wins', () async {
      var entered = 9;
      Completer<void>? hold;
      final r = await _ready(Rig((req) async {
        if (req.method == 'GET') {
          final value = entered;
          if (hold != null) await hold.future;
          return sessionBody(value);
        }
        return answering((rec) => _result(rec['scan_id'] as String, extra: {
              'counters': {
                'session_id': 's1',
                'tickets_total': 320,
                'entered': 12,
              }
            }))(req);
      }));
      await r.repo.submit('s1', 'C');
      expect((await r.repo.status('s1')).entered, 12);
      await r.repo.refreshCounters('s1');
      expect((await r.repo.status('s1')).entered, 9,
          reason: 'the later re-read is newer');
      // a re-read that began before a scan answer must not overwrite it
      hold = Completer<void>();
      final reread = r.repo.refreshCounters('s1');
      await Future<void>.delayed(Duration.zero);
      await r.repo.submit('s1', 'D');
      hold.complete();
      await reread;
      expect((await r.repo.status('s1')).entered, 12);
    });

    // (5) no result entry for the sent scan_id
    test('no entry with the sent scan_id is not confirmed, never the first',
        () async {
      final r = await _ready(Rig((_) => _json(200, {
            'server_time': _t0.toIso8601String(),
            'results': [_result('someone-elses-scan')],
          })));
      await expectLater(
          r.repo.submit('s1', 'X'), throwsA(isA<ScanNotConfirmedException>()));
      expect(r.repo.lastAdmission('s1'), isNull);
    });

    test('ScanAnswer.fromBody picks its own entry among several', () {
      final a = ScanAnswer.fromBody({
        'results': [
          _result('other'),
          _result('mine', verdict: 'refused', reason: 'not_found'),
        ],
      }, 'mine');
      expect(a.admitted, isFalse);
      expect(a.reason, 'not_found');
      expect(
          () => ScanAnswer.fromBody({
                'results': [_result('other')]
              }, 'mine'),
          throwsFormatException);
    });

    test('exit disagreement is optional, typed, and never inferred from text',
        () {
      Map<String, dynamic> body(Object? value, {bool include = true}) => {
            'results': [
              {
                'scan_id': 'exit',
                'kind': 'exit',
                'verdict': 'refused',
                'marked': true,
                'ticket': {'ticket_id': 't1'},
                if (include) 'decision_mismatch': value,
              },
            ],
          };
      expect(
          ScanAnswer.fromBody(body(true), 'exit', kind: 'exit')
              .decisionMismatch,
          isTrue);
      expect(
          ScanAnswer.fromBody(body(null, include: false), 'exit', kind: 'exit')
              .decisionMismatch,
          isFalse);
      expect(() => ScanAnswer.fromBody(body('true'), 'exit', kind: 'exit'),
          throwsFormatException);
      expect(
          () => ScanAnswer.fromBody({
                'results': [
                  {
                    'scan_id': 'exit',
                    'kind': 'exit',
                    'verdict': 'admitted',
                    'marked': true,
                  }
                ]
              }, 'exit', kind: 'exit'),
          throwsFormatException);
    });

    // (6) names
    test('holder_name sent: the guest has it', () async {
      final r = await _ready(Rig(answering((rec) => _result(
          rec['scan_id'] as String,
          extra: {'ticket': _ticket(holder: '  Anna Novak ')}))));
      expect((await r.repo.submit('s1', 'X')).guest?.name, 'Anna Novak');
    });

    // (7) undo
    test('undo success is the verdict admitted', () async {
      final r = await _ready(Rig(answering((rec) =>
          _result(rec['scan_id'] as String, kind: rec['kind'] as String))));
      await r.repo.submit('s1', 'C');
      await r.repo.undoLast('s1', r.repo.lastAdmission('s1')!.scanId);
      expect(r.repo.lastAdmission('s1'), isNull);
    });

    test('undo refused without a reason is the generic refusal', () async {
      final r = await _ready(Rig(answering((rec) => rec['kind'] == 'entry'
          ? _result(rec['scan_id'] as String)
          : _result(rec['scan_id'] as String,
              kind: 'undo', verdict: 'refused'))));
      await r.repo.submit('s1', 'C');
      await expectLater(
          r.repo.undoLast('s1', r.repo.lastAdmission('s1')!.scanId),
          throwsA(isA<UndoRefusedException>()
              .having((e) => e.refusal, 'refusal', UndoRefusal.other)));
    });
  });

  group('spec 69 follow-ups', () {
    Map<String, dynamic> session(Map<String, dynamic> extra) => {
          'session_id': 's1',
          'title': 'Show',
          'start_at': '2026-12-05T19:00:00Z',
          'end_at': '2026-12-05T22:00:00Z',
          'status': 'scheduled',
          'counters': {'tickets_total': 3, 'entered': 1},
          ...extra,
        };

    test('pass.show_guest_names decides the name; organizer always sees it',
        () {
      ScannerMe me(String kind, Object? flag) => ScannerMe.fromJson({
            'organization': {'id': 'o1'},
            'kind': kind,
            'pass': kind == 'pass'
                ? {'label': 'x', 'show_guest_names': flag}
                : null,
          });
      expect(me('pass', true).toDeviceInfo().canSeeGuestNames, isTrue);
      expect(me('pass', false).toDeviceInfo().canSeeGuestNames, isFalse);
      expect(me('pass', null).toDeviceInfo().canSeeGuestNames, isFalse);
      expect(me('organizer', null).toDeviceInfo().canSeeGuestNames, isTrue);
      // the guest list is built from the copy: a pass with names may open it
      expect(me('pass', true).toDeviceInfo().guestListAllowed, isTrue);
      expect(me('pass', false).toDeviceInfo().guestListAllowed, isFalse);
      expect(me('organizer', null).toDeviceInfo().guestListAllowed, isFalse);
    });

    test('null venue_timezone and venue_name parse; zone is the phone zone',
        () {
      final s =
          parseSession(session({'venue_timezone': null, 'venue_name': null}));
      expect(s.venueTimezone, '');
      expect(s.venue, '');
      final list = parseSessionsList({
        'server_time': '2026-11-28T18:00:00Z',
        'sessions': [
          session({}),
          session({'venue_timezone': 'Europe/Prague'})
        ],
      }, receivedAt: DateTime.utc(2026));
      expect(list.sessions.length, 2);
      expect(list.sessions.last.venueTimezone, 'Europe/Prague');
    });

    test('exit_enabled is read (absent means off)', () {
      expect(
          parseSession(session({'exit_enabled': false})).exitEnabled, isFalse);
      expect(parseSession(session({'exit_enabled': true})).exitEnabled, isTrue);
      expect(parseSession(session({})).exitEnabled, isFalse);
    });

    test('a bare offline exit capability never enables the unfinished protocol',
        () {
      for (final value in [null, false, true, 'true', 1]) {
        final item = parseSession(session({'offline_exit_v1': value}));
        expect(item.offlineExitV1, isFalse, reason: 'wire value $value');
      }
      expect(parseSession(session({})).offlineExitV1, isFalse);
    });

    test('absent venue_timezone key parses to an empty zone', () {
      final raw = session({});
      expect(raw.containsKey('venue_timezone'), isFalse);
      expect(parseSession(raw).venueTimezone, '');
    });

    test('time_suspect and order_not_entered reach the result', () {
      final a = ScanAnswer.fromBody({
        'results': [
          {
            'scan_id': 'x',
            'verdict': 'admitted',
            'time_suspect': true,
            'ticket': {
              'ticket_id': 't',
              'order_position': {'index': 2, 'total': 3},
              'order_not_entered': 1,
            },
          }
        ]
      }, 'x');
      final r = a.toResult(code: 'c');
      expect(r.timeSuspect, isTrue);
      expect(r.orderNotEntered, 1);
      expect(r.ticketInOrder, 2);
      final plain = ScanAnswer.fromBody({
        'results': [
          {'scan_id': 'x', 'verdict': 'admitted'}
        ]
      }, 'x')
          .toResult(code: 'c');
      expect(plain.timeSuspect, isFalse);
      expect(plain.orderNotEntered, isNull);
    });

    test('the four undo/override refusals have their own reasons', () {
      expect(ScanAnswer.reasonOf('undo_too_late'), RefusalReason.undoTooLate);
      expect(ScanAnswer.reasonOf('undo_not_yours'), RefusalReason.undoNotYours);
      expect(
          ScanAnswer.reasonOf('nothing_to_undo'), RefusalReason.nothingToUndo);
      expect(ScanAnswer.reasonOf('override_not_allowed'),
          RefusalReason.overrideNotAllowed);
    });
  });
}
