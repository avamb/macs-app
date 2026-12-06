import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:arenasoldout_macs/api/api_client.dart';
import 'package:arenasoldout_macs/api/token_store.dart';
import 'package:arenasoldout_macs/data/api_repositories.dart';
import 'package:arenasoldout_macs/data/repositories.dart';
import 'package:arenasoldout_macs/domain/models.dart';
import 'package:arenasoldout_macs/offline/copy.dart';
import 'package:arenasoldout_macs/offline/crypto.dart';
import 'package:arenasoldout_macs/offline/engine.dart';
import 'package:arenasoldout_macs/offline/matcher.dart';
import 'package:arenasoldout_macs/offline/store.dart';
import 'package:arenasoldout_macs/offline/sync.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

final _t0 = DateTime.utc(2026, 12, 5, 17);

Map<String, dynamic> code(String c,
        {String source = 'barcode', bool revoked = false}) =>
    {'code': c, 'source': source, 'revoked': revoked};

Map<String, dynamic> tk(
  String id, {
  List<Map<String, dynamic>>? codes,
  String state = 'active',
  DateTime? enteredAt,
  bool inside = false,
  Map<String, dynamic>? firstEntry,
  String? holder,
  String? tier = 'tier-1',
}) =>
    {
      'ticket_id': id,
      'number': 'N-$id',
      'order_number': 'O-$id',
      'tier_id': tier,
      'seat': 'Row 1, seat 2',
      'vip': false,
      'message': null,
      'state': state,
      'entered_at': enteredAt?.toIso8601String(),
      'inside': inside,
      'first_entry': firstEntry,
      if (holder != null) 'holder_name': holder,
      'codes': codes ?? [code('CODE-$id')],
    };

class FakeServer {
  FakeServer(this.now);
  final DateTime Function() now;

  List<Map<String, dynamic>> tickets = [];
  List<String> samples = [];
  Map<String, dynamic> session = {
    'start_at': '2026-12-05T19:00:00Z',
    'end_at': '2026-12-05T22:00:00Z',
    'doors_open_at': null,
    'status': 'scheduled',
    'exit_enabled': false,
  };
  Duration validFor = const Duration(hours: 12);
  DateTime? namesEraseAt;
  bool namesIncluded = false;
  int pageSize = 2;

  /// Queued answers of the changes route (fields besides the common ones);
  /// when empty the route answers "nothing changed".
  final List<Object> changes = [];
  int _cursor = 1;

  /// Every request there is no connection for.
  bool offline = false;

  /// Status of the next copy / changes answer (instead of data).
  final List<http.Response> changesErrors = [];
  final List<http.Response> copyErrors = [];
  Completer<void>? copyGate;
  int? scansStatus;
  String scansCode = 'scanner_app.scan_failed';
  int scansFailTimes = 0;
  Duration scanDelay = Duration.zero;
  Map<String, dynamic> Function(Map<String, dynamic> rec)? scanResult;
  bool unauthorized = false;

  final requests = <http.Request>[];
  final scanBatches = <List<Map<String, dynamic>>>[];

  List<http.Request> where(String suffix) =>
      requests.where((r) => r.url.path.endsWith(suffix)).toList();

  Map<String, dynamic> _common(String cursor, {bool? hasMore}) => {
        'server_time': now().toUtc().toIso8601String(),
        'session_id': 's1',
        'cursor': cursor,
        if (hasMore != null) 'has_more': hasMore,
        'valid_until': now().add(validFor).toUtc().toIso8601String(),
        'names_erase_at': namesEraseAt?.toUtc().toIso8601String(),
        'names_included': namesIncluded,
        'session': session,
        'categories': [
          {'tier_id': 'tier-1', 'name': 'Stalls'}
        ],
      };

  http.Response _json(int status, Object body, {bool gz = false}) {
    final raw = utf8.encode(jsonEncode(body));
    if (!gz) {
      return http.Response.bytes(raw, status,
          headers: {'content-type': 'application/json'});
    }
    return http.Response.bytes(gzip.encode(raw), status, headers: {
      'content-type': 'application/json',
      'content-encoding': 'gzip',
    });
  }

  http.Response error(int status, String code, {Map<String, String>? h}) =>
      http.Response(
          jsonEncode({
            'error': {'code': code, 'message': ''}
          }),
          status,
          headers: {'content-type': 'application/json', ...?h});

  /// Answers a request before the routes below when it returns non-null.
  Future<http.Response?> Function(http.Request req)? extra;

  Map<String, dynamic> _defaultScanResult(Map<String, dynamic> rec) {
    final offline = rec['offline'];
    final refused = offline is Map && offline['verdict'] == 'refused';
    return {
      'scan_id': rec['scan_id'],
      'kind': rec['kind'],
      'verdict': refused ? 'refused' : 'admitted',
      if (refused) 'reason': offline['reason'],
      'marked': !refused && rec['kind'] != 'check',
      'replayed': false,
      'conflict': false,
      'ticket': {'ticket_id': rec['ticket_id'] ?? 't1'},
      'counters': {'session_id': 's1', 'tickets_total': 9, 'entered': 3},
    };
  }

  Future<http.Response> handle(http.Request req) async {
    requests.add(req);
    if (offline) throw http.ClientException('no connection');
    final x = await extra?.call(req);
    if (x != null) return x;
    if (unauthorized) return error(401, 'scanner_app.device_revoked');
    final path = req.url.path;
    if (path.endsWith('/copy')) {
      final gate = copyGate;
      if (gate != null) await gate.future;
      if (copyErrors.isNotEmpty) return copyErrors.removeAt(0);
      final start = int.tryParse(req.url.queryParameters['page_token'] ?? '0')!;
      final end = min(start + pageSize, tickets.length);
      final more = end < tickets.length;
      return _json(
          200,
          {
            ..._common('c$_cursor'),
            'next_page_token': more ? '$end' : null,
            'samples': start == 0 ? samples : [],
            'tickets': tickets.sublist(start, end),
          },
          gz: true);
    }
    if (path.endsWith('/changes')) {
      if (changesErrors.isNotEmpty) return changesErrors.removeAt(0);
      _cursor++;
      final next = changes.isEmpty ? null : changes.removeAt(0);
      final extra = (next as Map<String, dynamic>?) ?? const {};
      return _json(
          200,
          {
            ..._common((extra['cursor'] as String?) ?? 'c$_cursor',
                hasMore: false),
            'tickets': [],
            'removed_ticket_ids': [],
            'samples': null,
            ...extra,
          },
          gz: true);
    }
    if (path == '/v1/scanner-app/scans') {
      if (scanDelay > Duration.zero) await Future<void>.delayed(scanDelay);
      final recs = ((jsonDecode(req.body) as Map)['scans'] as List)
          .cast<Map<String, dynamic>>();
      scanBatches.add(recs);
      if (scansFailTimes > 0) {
        scansFailTimes--;
        return error(scansStatus ?? 500, scansCode);
      }
      return _json(200, {
        'server_time': now().toUtc().toIso8601String(),
        'results': [
          for (final r in recs)
            if (scanResult case final custom?)
              {
                'kind': r['kind'],
                'marked': false,
                'ticket': {'ticket_id': r['ticket_id'] ?? 't1'},
                ...custom(r),
              }
            else
              _defaultScanResult(r),
        ],
      });
    }
    if (path == '/v1/scanner-app/sessions/s1') {
      return _json(200, {
        'session_id': 's1',
        'title': 'Show',
        'start_at': '2026-12-05T19:00:00Z',
        'end_at': '2026-12-05T22:00:00Z',
        'venue_timezone': 'Europe/Prague',
        'status': 'scheduled',
        'counters': {'entered': 3, 'tickets_total': 9},
      });
    }
    if (path == '/v1/scanner-app/device') return http.Response('', 204);
    return error(404, 'not_found');
  }
}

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

/// Memory files with controllable reads and write failures.
class FlakyFiles extends MemoryOfflineFiles {
  bool failCopyWrites = false;
  bool failQueueWrites = false;
  bool failQueueRenames = false;
  bool failList = false;
  bool failDelete = false;
  Future<void> Function()? beforeList;
  Future<void> Function()? beforeDelete;
  Future<void> Function(String name)? beforeWrite;

  @override
  Future<List<String>> list() async {
    final before = beforeList;
    if (before != null) await before();
    if (failList) throw const FileSystemException('directory unavailable');
    return super.list();
  }

  @override
  Future<void> rename(String from, String to) async {
    if (failQueueRenames && from.endsWith('.queue')) {
      throw const FileSystemException('queue cannot be moved aside');
    }
    return super.rename(from, to);
  }

  @override
  Future<void> delete(String name) async {
    final before = beforeDelete;
    if (before != null) await before();
    if (failDelete) throw const FileSystemException('file cannot be deleted');
    return super.delete(name);
  }

  @override
  Future<void> write(String name, List<int> bytes) async {
    final before = beforeWrite;
    if (before != null) await before(name);
    if (name.endsWith('.queue') ? failQueueWrites : failCopyWrites) {
      throw const FileSystemException('disk full');
    }
    return super.write(name, bytes);
  }
}

class Rig {
  Rig({
    Duration decisionTimeout = const Duration(milliseconds: 800),
    Duration discardRetryDelay = const Duration(minutes: 1),
    int pageLimit = 2,
    this.closedCalls,
    TokenStore? tokenStore,
    Future<bool> Function()? storageCheck,
    ServerClock? clock,
    void Function(String sessionId)? onNamesErased,
    Future<void> Function(String?)? onPassClosed,
  }) {
    this.clock = clock ??
        ServerClock(now: () => phone, elapsed: () => phone.difference(_t0));
    server = FakeServer(() => phone);
    client = ApiClient(
      baseUrl: 'https://api.test',
      http: MockClient((req) => server.handle(req)),
      store: tokenStore ??
          MemoryTokenStore(TokenState(orgs: {'o1': _tokens()}, selected: 'o1')),
      now: () => phone,
      writeRetryDelay: Duration.zero,
      refreshBackoffBase: Duration.zero,
    );
    store = OfflineStore(
        files: files, keys: keys, sealer: Sealer(random: Random(7)));
    engine = OfflineEngine(
      client: client,
      store: store,
      clock: this.clock,
      now: () => phone,
      downloader: CopyDownloader(client, pageLimit: pageLimit),
      discardRetryDelay: discardRetryDelay,
      storageCheck: storageCheck,
      onPassClosed: (org) async {
        closedCalls?.add(org);
        await onPassClosed?.call(org);
      },
      onNamesErased: onNamesErased,
    );
    repo = ApiScanRepository(client,
        clock: this.clock,
        now: () => phone,
        offline: engine,
        decisionTimeout: decisionTimeout);
  }

  final List<String?>? closedCalls;
  DateTime phone = _t0;
  final files = FlakyFiles();
  final keys = MemoryOfflineKeyStore();
  late final ServerClock clock;
  late final FakeServer server;
  late final ApiClient client;
  late final OfflineStore store;
  late final OfflineEngine engine;
  late final ApiScanRepository repo;

  Future<Rig> ready({List<Map<String, dynamic>>? tickets}) async {
    await client.init();
    if (tickets != null) server.tickets = tickets;
    await engine.syncSession('o1', 's1');
    await engine.idle;
    return this;
  }

  SessionCopy get copy => store.peek('o1', 's1')!.copy!;

  Future<void> close() async {
    await engine.idle;
    engine.dispose();
    repo.dispose();
    client.close();
  }
}

void main() {
  test('a bare offline exit capability cannot enable the unfinished protocol',
      () {
    expect(CopySessionInfo.fromJson({'exit_enabled': true}).offlineExitV1,
        isFalse);
    expect(
        CopySessionInfo.fromJson(
            {'exit_enabled': true, 'offline_exit_v1': 'true'}).offlineExitV1,
        isFalse);
    final unverified = CopySessionInfo.fromJson(
        {'exit_enabled': true, 'offline_exit_v1': true});
    expect(unverified.offlineExitV1, isFalse);
    expect(
        CopySessionInfo.fromJson(unverified.toJson()).offlineExitV1, isFalse);
  });

  group('matching (G.4)', () {
    CopyIndex build(List<(String, String, CodeSource, bool)> codes) {
      final i = CopyIndex();
      for (final c in codes) {
        i.addCode(CodeHit(c.$1, c.$2, c.$3, c.$4));
      }
      return i;
    }

    // The rule is the server's resolveCode (scan_record.go): the second
    // EAN-13 form is built from the READ string only, sources in the order
    // barcode, qr, human, number, a revoked code is not ranked down.
    test('stored codes are not trimmed: " 123" does not match read "123"', () {
      final i = build([
        (' a', ' 123', CodeSource.barcode, false),
        ('b', '456', CodeSource.barcode, false),
      ]);
      expect(i.find('123'), isNull);
      expect(i.find(' 123'), isNull, reason: 'the read string is trimmed');
      expect(i.find('456')?.ticketId, 'b');
    });

    test('EAN-13: the read string and its second form, never stored forms', () {
      final i = build([
        ('a', '123456789012', CodeSource.barcode, false), // 12 digits
        ('b', '0987654321098', CodeSource.barcode, false), // 13, leading 0
        ('c', '00555555555555', CodeSource.barcode, false), // 14, leading 0
      ]);
      expect(i.find('123456789012')?.ticketId, 'a');
      expect(i.find('0123456789012')?.ticketId, 'a', reason: '13 -> 12 digits');
      expect(i.find('0987654321098')?.ticketId, 'b');
      expect(i.find('987654321098')?.ticketId, 'b', reason: '12 -> "0" + 12');
      expect(i.find('00555555555555')?.ticketId, 'c');
      expect(i.find('0555555555555'), isNull,
          reason: 'its forms are 0555555555555 and 555555555555 only');
      expect(i.find('999999999999'), isNull);
    });

    test(
        'human code: spaces, hyphens, case, I and L as 1, O as 0, exactly '
        '8 Crockford characters', () {
      final i = build([('a', 'A0B1C2D3', CodeSource.human, false)]);
      expect(i.find('aob lc2d3')?.ticketId, 'a');
      expect(i.find('A-0-B-1-C-2-D-3')?.ticketId, 'a');
      expect(i.find('AIB1C2D'), isNull);
      expect(normalizeHuman(' k7-h0 il '), isNull, reason: '6 characters');
      expect(normalizeHuman(' k7-h0 il 99'), 'K7H01199');
    });

    test('same code on two tickets: barcode, qr, human, number', () {
      var i = build([
        ('num', 'K7H01199', CodeSource.number, false),
        ('hum', 'K7H01199', CodeSource.human, false),
        ('qr', 'K7H01199', CodeSource.qr, false),
        ('bar', 'K7H01199', CodeSource.barcode, false),
      ]);
      expect(i.find('K7H01199')?.ticketId, 'bar');
      i = build([
        ('num', 'K7H01199', CodeSource.number, false),
        ('hum', 'K7H01199', CodeSource.human, false),
        ('qr', 'K7H01199', CodeSource.qr, false),
      ]);
      expect(i.find('K7H01199')?.ticketId, 'qr');
      i = build([
        ('num', 'K7H01199', CodeSource.number, false),
        ('hum', 'K7H01199', CodeSource.human, false),
      ]);
      expect(i.find('K7H01199')?.ticketId, 'hum');
      i = build([('num', 'K7H01199', CodeSource.number, false)]);
      expect(i.find('K7H01199')?.ticketId, 'num');
    });

    test('a revoked code is found like any other (it answers cancelled)', () {
      final i = build([
        ('old', 'X1', CodeSource.barcode, true),
        ('new', 'X1', CodeSource.number, false),
      ]);
      expect(i.find('X1')?.ticketId, 'old');
      expect(i.find('X1')?.revoked, isTrue);
    });
    test('removing a ticket removes its codes', () {
      final i = build([('a', 'X1', CodeSource.barcode, false)]);
      i.removeTicket('a');
      expect(i.find('X1'), isNull);
    });
  });

  group('copy download (G.3, G.5)', () {
    test('pages, then changes by cursor; replace, removed, samples; gzip',
        () async {
      final r = Rig();
      r.server
        ..tickets = [
          for (var i = 1; i <= 5; i++)
            tk('t$i',
                codes: [code('2000000000$i'), code('H$i', source: 'human')])
        ]
        ..samples = ['SAMPLE-1']
        ..changes.addAll([
          {
            'cursor': 'c-2',
            'has_more': true,
            'tickets': [
              tk('t1', codes: [code('NEW-1')], state: 'cancelled')
            ],
            'removed_ticket_ids': ['t2'],
            'samples': ['SAMPLE-2'],
          },
          {'cursor': 'c-3', 'has_more': false},
        ]);
      await r.ready();

      final copyReqs = r.server.where('/copy');
      expect(copyReqs, hasLength(3), reason: '5 tickets, 2 per page');
      expect(
          copyReqs[0].url.queryParameters.containsKey('page_token'), isFalse);
      expect(copyReqs[1].url.queryParameters['page_token'], '2');
      expect(copyReqs[2].url.queryParameters['page_token'], '4');
      final ch = r.server.where('/changes');
      expect(ch, hasLength(2));
      expect(ch[0].url.queryParameters['after'], isNotEmpty);
      expect(ch[1].url.queryParameters['after'], 'c-2');
      for (final q in [...copyReqs, ...ch]) {
        expect(q.headers['Accept-Encoding'], 'gzip');
        expect(q.headers['Authorization'], 'Bearer a');
      }

      final c = r.copy;
      expect(c.tickets.keys, unorderedEquals(['t1', 't3', 't4', 't5']));
      expect(c.tickets['t1']!.state, 'cancelled');
      expect(c.index.find('20000000001'), isNull, reason: 'old code gone');
      expect(c.index.find('H1'), isNull);
      expect(c.index.find('NEW-1')?.ticketId, 't1');
      expect(c.index.find('20000000002'), isNull, reason: 'removed ticket');
      expect(c.index.find('20000000003')?.ticketId, 't3');
      expect(c.index.isSample('SAMPLE-2'), isTrue);
      expect(c.index.isSample('SAMPLE-1'), isFalse);
      expect(c.cursor, 'c-3');
      expect(c.categories, {'tier-1': 'Stalls'});
      expect(r.clock.synced, isTrue);
      await r.close();
    });

    test('a later sync asks only for changes after the cursor', () async {
      final r = await Rig().ready(tickets: [tk('t1')]);
      final copies = r.server.where('/copy').length;
      r.server.changes.add({
        'cursor': 'c-9',
        'tickets': [
          tk('t7', codes: [code('SEVEN')])
        ],
      });
      await r.engine.syncSession('o1', 's1');
      expect(r.server.where('/copy'), hasLength(copies));
      expect(r.copy.index.find('SEVEN')?.ticketId, 't7');
      expect(r.copy.cursor, 'c-9');
      await r.close();
    });

    test(
        '400 invalid_cursor: downloads again; the old copy answers until the '
        'new one is ready, and the phone\'s own entry survives', () async {
      final r = await Rig().ready(tickets: [tk('t1'), tk('t2')]);
      r.server
        ..tickets = [tk('t1'), tk('t3')]
        ..changesErrors.add(r.server.error(400, kInvalidCursor))
        ..copyGate = Completer<void>();
      final f = r.engine.syncSession('o1', 's1');
      await Future<void>.delayed(const Duration(milliseconds: 30));
      // the old copy still decides, and marks t1
      final res1 = await _offlineSubmit(r, 'CODE-t1');
      expect(res1.verdict, ScanVerdict.admitted);
      r.server.copyGate!.complete();
      await f;
      expect(r.copy.tickets.keys, unorderedEquals(['t1', 't3']));
      expect(r.store.peek('o1', 's1')!.effectiveTicket('t1')!.inside, isTrue,
          reason: 'the queued entry still counts over the new copy');
      await r.close();
    });

    test('410 copy_stale, then a failing download: the old copy stays',
        () async {
      final r = await Rig().ready(tickets: [tk('t1')]);
      r.server
        ..changesErrors.add(r.server.error(410, kCopyStale))
        ..copyErrors.add(r.server.error(500, 'x'));
      await r.engine.syncSession('o1', 's1');
      expect(r.copy.tickets.keys, ['t1']);
      expect((await r.engine.hasUsableCopy('o1', 's1')), isTrue);
      await r.close();
    });

    test('a new copy whose valid_until already passed does not take over',
        () async {
      final r = await Rig().ready(tickets: [tk('t1')]);
      r.server
        ..tickets = [tk('t9')]
        ..validFor = const Duration(seconds: -5)
        ..changesErrors.add(r.server.error(410, kCopyStale));
      await r.engine.syncSession('o1', 's1');
      expect(r.copy.tickets.keys, ['t1']);
      await r.close();
    });

    test('429 waits Retry-After, then asks again', () async {
      final r = await Rig().ready(tickets: [tk('t1')]);
      r.server.changesErrors.add(r.server.error(
          429, 'scanner_app.too_many_downloads',
          h: {'retry-after': '30'}));
      await r.engine.syncSession('o1', 's1');
      final n = r.server.requests.length;
      await r.engine.syncSession('o1', 's1');
      expect(r.server.requests.length, n, reason: 'held');
      r.phone = r.phone.add(const Duration(seconds: 31));
      await r.engine.syncSession('o1', 's1');
      expect(r.server.requests.length, n + 1);
      await r.close();
    });

    test('404 session_not_found erases that copy, the queue stays', () async {
      final r = await Rig().ready(tickets: [tk('t1')]);
      r.server.offline = true;
      await r.repo.submit('s1', 'CODE-t1');
      r.server
        ..offline = false
        ..changesErrors
            .add(r.server.error(404, 'scanner_app.session_not_found'));
      await r.engine.syncSession('o1', 's1');
      final s = r.store.peek('o1', 's1')!;
      expect(s.copy, isNull);
      expect(s.queue, hasLength(1));
      await r.close();
    });
  });

  group('offline decisions (V.4)', () {
    Future<Rig> rig(List<Map<String, dynamic>> tickets,
        {List<String> samples = const [],
        Map<String, dynamic>? session}) async {
      final r = Rig();
      r.server.samples = [...samples];
      if (session != null) r.server.session = session;
      await r.ready(tickets: tickets);
      r.server.offline = true;
      return r;
    }

    test(
        'green: marks the copy at once and queues the SAME scan_id with the '
        'offline block', () async {
      final r = await rig([
        tk('t1', codes: [code('2000000000011')], holder: null),
      ]);
      final res = await r.repo.submit('s1', '2000000000011');
      expect(res.verdict, ScanVerdict.admitted);
      expect(res.decidedByPhone, isTrue);
      expect(res.guest?.category, 'Stalls');
      expect(res.ticketNumber, 'N-t1');

      // the question that went out first carried the same scan_id
      final asked = (jsonDecode(r.server.where('/scans').single.body)
          as Map)['scans'] as List;
      final id = (asked.single as Map)['scan_id'] as String;
      expect(res.scanId, id);
      final q = r.engine.findQueued('o1', id)!;
      expect(q.record['kind'], 'entry');
      expect(q.record['session_ids'], ['s1']);
      expect(q.record['code'], '2000000000011');
      expect(q.record['offline'], {'verdict': 'admitted'});
      expect(q.record['scanned_at'], _t0.toIso8601String());
      expect(r.store.peek('o1', 's1')!.effectiveTicket('t1')!.inside, isTrue);
      expect((await r.repo.status('s1')).unsynced, 1);

      // the same code again: already used, with the first entry
      final again = await r.repo.submit('s1', '2000000000011');
      expect(again.verdict, ScanVerdict.refused);
      expect(again.reason, RefusalReason.alreadyUsed);
      expect(again.enteredAt, _t0);
      expect(r.engine.findQueued('o1', again.scanId!)!.record['offline'],
          {'verdict': 'refused', 'reason': 'already_used'});
      expect((await r.repo.status('s1')).unsynced, 2);
      await r.close();
    });

    test(
        'red reasons: already used (first entry), refunded, cancelled, '
        'revoked code, sample', () async {
      final r = await rig([
        tk('used',
            firstEntry: {
              'at': '2026-12-05T18:42:00Z',
              'gate': 'Gate B',
              'controller_name': 'Anna'
            },
            enteredAt: DateTime.utc(2026, 12, 5, 18, 42),
            inside: true),
        tk('ref', state: 'refunded'),
        tk('can', state: 'cancelled'),
        tk('re', codes: [
          code('OLD', revoked: true),
          code('NEW', source: 'qr'),
        ]),
      ], samples: [
        'SAMPLE-9'
      ]);
      final used = await r.repo.submit('s1', 'CODE-used');
      expect(used.reason, RefusalReason.alreadyUsed);
      expect(used.enteredAt, DateTime.utc(2026, 12, 5, 18, 42));
      expect(used.enteredGate, 'Gate B');
      expect(used.enteredBy, 'Anna');
      expect((await r.repo.submit('s1', 'CODE-ref')).reason,
          RefusalReason.refunded);
      expect((await r.repo.submit('s1', 'CODE-can')).reason,
          RefusalReason.cancelled);
      expect(
          (await r.repo.submit('s1', 'OLD')).reason, RefusalReason.cancelled);
      expect((await r.repo.submit('s1', 'NEW')).verdict, ScanVerdict.admitted);
      final sample = await r.repo.submit('s1', 'SAMPLE-9');
      expect(sample.verdict, ScanVerdict.refused);
      expect(sample.reason, RefusalReason.sample);
      for (final res in [used, sample]) {
        expect(res.decidedByPhone, isTrue);
        expect(r.engine.findQueued('o1', res.scanId!), isNotNull);
      }
      await r.close();
    });

    test('doors not open yet: refused with the opening time', () async {
      final r = await rig([
        tk('t1')
      ], session: {
        'start_at': '2026-12-05T19:00:00Z',
        'end_at': '2026-12-05T22:00:00Z',
        'doors_open_at': '2026-12-05T18:00:00Z',
        'status': 'scheduled',
        'exit_enabled': false,
      });
      final res = await r.repo.submit('s1', 'CODE-t1');
      expect(res.reason, RefusalReason.gateNotOpen);
      expect(res.opensAt, DateTime.utc(2026, 12, 5, 18));
      expect(r.copy.tickets['t1']!.inside, isFalse);
      r.phone = DateTime.utc(2026, 12, 5, 18, 1);
      expect(
          (await r.repo.submit('s1', 'CODE-t1')).verdict, ScanVerdict.admitted);
      await r.close();
    });

    test('not in the copy: yellow; the decision goes behind it in the queue',
        () async {
      final r = await rig([tk('t1')]);
      final y = await r.repo.submit('s1', 'NOPE');
      expect(y.verdict, ScanVerdict.needsDecision);
      expect(y.decidedByPhone, isTrue);
      expect(r.engine.findQueued('o1', y.scanId!)!.record['offline'],
          {'verdict': 'needs_decision', 'reason': 'not_found'});
      r.phone = r.phone.add(const Duration(seconds: 5));
      await r.repo.decide('s1', 'NOPE', admit: true);
      final queue = r.store.peek('o1', 's1')!.queue;
      expect(queue, hasLength(2));
      expect(queue[1].record['kind'], 'override');
      expect(queue[1].record['target_scan_id'], y.scanId);
      expect(queue[1].record['decision'], 'admit');
      expect(queue[1].record['offline'], {'verdict': 'admitted'});

      // upload: the entry first, the decision behind it
      r.server.offline = false;
      await r.engine.uploadOrg('o1');
      final sent = r.server.scanBatches.single;
      expect([for (final s in sent) s['kind']], ['entry', 'override']);
      expect((await r.repo.status('s1')).unsynced, 0);
      await r.close();
    });

    test('a copy past valid_until: every code is yellow', () async {
      final r = await rig([tk('t1')]);
      r.phone = r.phone.add(const Duration(hours: 12, minutes: 1));
      final res = await r.repo.submit('s1', 'CODE-t1');
      expect(res.verdict, ScanVerdict.needsDecision);
      expect(r.engine.findQueued('o1', res.scanId!)!.record['offline'],
          {'verdict': 'needs_decision', 'reason': 'copy_expired'});
      await r.close();
    });

    test('check only: judged, nothing marked or queued', () async {
      final r = await rig([tk('t1')]);
      final res = await r.repo.submit('s1', 'CODE-t1', checkOnly: true);
      expect(res.verdict, ScanVerdict.admitted);
      expect(r.copy.tickets['t1']!.inside, isFalse);
      expect(r.store.peek('o1', 's1')!.queue, isEmpty);
      await r.close();
    });

    test(
        'undo made offline is queued behind its entry and takes the mark '
        'out of the copy', () async {
      final r = await rig([tk('t1')]);
      final res = await r.repo.submit('s1', 'CODE-t1');
      r.phone = r.phone.add(const Duration(minutes: 1));
      await r.repo.undoLast('s1', res.scanId!);
      final q = r.store.peek('o1', 's1')!.queue;
      expect([for (final x in q) x.kind], ['entry', 'undo']);
      expect(q[1].record['target_scan_id'], res.scanId);
      expect(r.copy.tickets['t1']!.inside, isFalse);
      // the server may still refuse the undo: red until it accepts it
      expect((await r.repo.submit('s1', 'CODE-t1')).reason,
          RefusalReason.alreadyUsed);
      r.server.offline = false;
      await r.engine.uploadOrg('o1');
      r.server.offline = true;
      expect(
          (await r.repo.submit('s1', 'CODE-t1')).verdict, ScanVerdict.admitted);
      await r.close();
    });

    test('no copy at all: yellow, never a silent green', () async {
      final r = Rig();
      await r.client.init();
      r.server.offline = true;
      final res = await r.repo.submit('s1', 'ANY');
      expect(res.verdict, ScanVerdict.needsDecision);
      await r.close();
    });

    test(
        'a server that is slow: the phone decides after the timeout and the '
        'late, different answer becomes a notice', () async {
      final r = Rig(decisionTimeout: const Duration(milliseconds: 40));
      await r.ready(tickets: [tk('t1')]);
      r.server
        ..scanDelay = const Duration(milliseconds: 300)
        ..scanResult = (rec) => {
              'scan_id': rec['scan_id'],
              'kind': 'entry',
              'verdict': 'refused',
              'reason': 'already_used',
              'marked': false,
              'replayed': false,
              'conflict': false,
              'ticket': {'ticket_id': 't1', 'number': 'N-t1'},
            };
      final notices = <SyncNotice>[];
      final sub = r.repo.notices.listen(notices.add);
      final res = await r.repo.submit('s1', 'CODE-t1');
      expect(res.verdict, ScanVerdict.admitted);
      expect(res.decidedByPhone, isTrue);
      await Future<void>.delayed(const Duration(milliseconds: 500));
      expect(notices, hasLength(1));
      expect(notices.single.phoneAdmitted, isTrue);
      expect(notices.single.serverAdmitted, isFalse);
      expect(notices.single.serverReason, 'already_used');
      expect(notices.single.ticketNumber, 'N-t1');
      expect(r.store.peek('o1', 's1')!.queue, isEmpty,
          reason: 'its result came back');
      expect((await r.repo.noticeLog()).single.scanId, res.scanId);
      await sub.cancel();
      await r.close();
    });

    test('an answer in time is the server\'s: no marker, nothing queued',
        () async {
      final r = Rig();
      await r.ready(tickets: [tk('t1')]);
      final res = await r.repo.submit('s1', 'CODE-t1');
      expect(res.decidedByPhone, isFalse);
      expect(r.store.peek('o1', 's1')!.queue, isEmpty);
      await r.close();
    });
  });

  group('queue (V.2)', () {
    test('discard retry timer cannot delete data of a replacement pairing',
        () async {
      final r = await Rig(discardRetryDelay: const Duration(milliseconds: 60))
          .ready(tickets: [tk('t1')]);
      final oldState = r.store.peek('o1', 's1')!;
      oldState.copy!.bindingGeneration = 123;
      r.files.failDelete = true;
      r.engine.passReopened(
          'o1', r.client.state.orgs['o1']!.pairingId, r.engine.copyEpoch('o1'));
      await r.engine.idle;
      expect(oldState.discardRetry?.isActive, isTrue);
      r.files.failDelete = false;
      final deleting = Completer<void>();
      final release = Completer<void>();
      r.files.beforeDelete = () async {
        if (!deleting.isCompleted) deleting.complete();
        await release.future;
      };
      final replacing = r.client.addDevice({
        'access_token': 'a2',
        'access_expires_at': _t0.add(const Duration(days: 1)).toIso8601String(),
        'refresh_token': 'r2',
        'me': {
          'device': {'id': 'd2'},
          'organization': {'id': 'o1', 'name': 'Org'},
        },
      });
      await deleting.future;
      expect(oldState.discardRetry?.isActive ?? false, isFalse);
      await Future<void>.delayed(const Duration(milliseconds: 100));
      r.files.beforeDelete = null;
      release.complete();
      await replacing;
      await r.engine.enqueue(
          'o1',
          's1',
          {
            'scan_id': 'new-pair-scan',
            'kind': 'check',
            'scanned_at': _t0.toIso8601String(),
          },
          verdict: 'refused');
      await Future<void>.delayed(const Duration(milliseconds: 100));
      final restarted = OfflineStore(files: r.files, keys: r.keys);
      expect((await restarted.state('o1', 's1')).queue.single.scanId,
          'new-pair-scan');
      await r.close();
    });
    test('reopen discard during pause retains queued facts after restart',
        () async {
      final r = await Rig().ready(tickets: [tk('t1')]);
      r.server.offline = true;
      await r.repo.submit('s1', 'CODE-t1');
      final state = r.store.peek('o1', 's1')!;
      expect(state.queue, isNotEmpty);
      await r.engine.pauseQueueWrites();
      state.copy!.bindingGeneration = 123;
      r.engine.passReopened(
          'o1', r.client.state.orgs['o1']!.pairingId, r.engine.copyEpoch('o1'));
      await r.engine.idle;
      final restarted = OfflineStore(files: r.files, keys: r.keys);
      expect((await restarted.state('o1', 's1')).queue, hasLength(1));
      r.engine.resumeQueueWrites();
      await r.close();
    });
    test('pass-close marker is deferred during destructive pause', () async {
      final r = await Rig().ready(tickets: [tk('t1')]);
      await r.engine.pauseQueueWrites();
      r.engine.markPassClosed('o1');
      expect(r.client.state.orgs['o1']!.passCloseRecorded, isFalse);
      r.engine.resumeQueueWrites();
      await r.engine.idle;
      expect(r.client.state.orgs['o1']!.passCloseRecorded, isTrue);
      await r.close();
    });
    test('close requested during destructive pause resumes afterwards',
        () async {
      final r = await Rig().ready(tickets: [tk('t1')]);
      await r.engine.pauseQueueWrites();
      await r.engine.closeOrg('o1');
      expect(r.client.state.orgs, contains('o1'));
      r.engine.resumeQueueWrites();
      await r.engine.closeOrg('o1');
      expect(r.client.state.orgs, isNot(contains('o1')));
      await r.close();
    });
    test('destructive pause waits for an in-flight close', () async {
      final r = await Rig().ready(tickets: [tk('t1')]);
      r.server.offline = true;
      await r.repo.submit('s1', 'CODE-t1');
      r.server.offline = false;
      final started = Completer<void>();
      final release = Completer<void>();
      r.server.extra = (request) async {
        if (request.url.path == '/v1/scanner-app/scans') {
          if (!started.isCompleted) started.complete();
          await release.future;
        }
        return null;
      };
      final closing = r.engine.closeOrg('o1');
      await started.future;
      var drained = false;
      final pause = r.engine.pauseQueueWrites().then((_) => drained = true);
      await Future<void>.delayed(const Duration(milliseconds: 30));
      expect(drained, isFalse);
      release.complete();
      await closing;
      await pause;
      r.engine.resumeQueueWrites();
      await r.close();
    });
    test('confirmed legacy unpair can remove an unreadable queue', () async {
      final r = Rig();
      await r.client.init();
      await r.keys.write('o1', Sealer().newKey());
      r.files.files[offlineQueueFileName('o1', 's1')] = [1, 2, 3];
      r.files.failQueueRenames = true;
      expect((await r.store.state('o1', 's1')).unreadable, isTrue);
      final device =
          ApiDeviceRepository(r.client, platform: 'other', offline: r.engine);
      final warning = await device.uploadBeforeUnpair();
      expect(warning.kept.unreadable, greaterThan(0));
      await device.unpair(); // the existing warning has been confirmed
      expect(r.client.state.orgs, isNot(contains('o1')));
      device.dispose();
      await r.close();
    });
    test('destructive pause waits for in-flight copy page', () async {
      final r = await Rig().ready(tickets: [tk('t1')]);
      final started = Completer<void>();
      final release = Completer<void>();
      r.store.peek('o1', 's1')!.copy = null;
      r.server.extra = (request) async {
        if (request.url.path.endsWith('/copy')) {
          if (!started.isCompleted) started.complete();
          await release.future;
        }
        return null;
      };
      final sync = r.engine.syncSession('o1', 's1');
      await started.future;
      var drained = false;
      final pause = r.engine.pauseQueueWrites().then((_) => drained = true);
      await Future<void>.delayed(const Duration(milliseconds: 30));
      expect(drained, isFalse);
      release.complete();
      await sync;
      await pause;
      expect(drained, isTrue);
      r.engine.resumeQueueWrites();
      await r.close();
    });
    test('destructive pause fails when queue cannot be persisted', () async {
      final r = await Rig().ready(tickets: [tk('t1')]);
      final state = r.store.peek('o1', 's1')!;
      state.stagedIntents.add({
        'pairing_id': 'p',
        'record': {'scan_id': 'unwritten', 'kind': 'entry'},
      });
      r.files.failQueueWrites = true;
      await expectLater(r.engine.pauseQueueWrites(),
          throwsA(isA<ScanNotConfirmedException>()));
      r.engine.resumeQueueWrites();
      r.files.failQueueWrites = false;
      await r.close();
    });
    test('destructive pause waits for late online scan after phone timeout',
        () async {
      final r = await Rig(decisionTimeout: const Duration(milliseconds: 25))
          .ready(tickets: [tk('t1')]);
      final started = Completer<void>();
      final release = Completer<void>();
      r.server.extra = (request) async {
        if (request.url.path == '/v1/scanner-app/scans') {
          if (!started.isCompleted) started.complete();
          await release.future;
        }
        return null;
      };
      final scan = r.repo.submit('s1', 'CODE-t1', checkOnly: true);
      await started.future;
      await scan;
      var drained = false;
      final pause = r.engine.pauseQueueWrites().then((_) => drained = true);
      await Future<void>.delayed(const Duration(milliseconds: 30));
      expect(drained, isFalse);
      release.complete();
      await pause;
      expect(drained, isTrue);
      r.engine.resumeQueueWrites();
      await r.close();
    });
    test('merging ambiguous staged intents retains both payloads', () {
      final disk = SessionState('o1', 's1')
        ..stagedIntents.add({
          'pairing_id': 'p1',
          'record': {'scan_id': 'same', 'kind': 'entry'}
        });
      final memory = SessionState('o1', 's1')
        ..stagedIntents.add({
          'pairing_id': 'p2',
          'record': {'scan_id': 'same', 'kind': 'check'}
        });
      disk.absorb(memory);
      expect(disk.stagedIntents, hasLength(2));
      expect(disk.isEmpty, isFalse);
    });
    test('unpair fences new scans before its storage preflight', () async {
      final r = await Rig().ready(tickets: [tk('t1')]);
      final entered = Completer<void>();
      final release = Completer<void>();
      r.files.beforeList = () async {
        if (!entered.isCompleted) entered.complete();
        await release.future;
      };
      final leaving = r.client.unpair('o1');
      await entered.future;
      expect(r.client.isErasingOrganization('o1'), isTrue);
      await expectLater(r.repo.submit('s1', 'CODE-t1'),
          throwsA(isA<ScanNotConfirmedException>()));
      r.files.beforeList = null;
      release.complete();
      await leaving;
      await r.close();
    });
    for (final operation in ['revoke', 'phone wipe']) {
      test('$operation fences new scans before storage preflight', () async {
        final r = await Rig().ready(tickets: [tk('t1')]);
        final entered = Completer<void>();
        final release = Completer<void>();
        r.files.beforeList = () async {
          if (!entered.isCompleted) entered.complete();
          await release.future;
        };
        final leaving = operation == 'revoke'
            ? r.client.deviceRevoked('o1')
            : r.client.beginPhoneUnpair(['o1']);
        await entered.future;
        expect(r.client.isErasingOrganization('o1'), isTrue);
        await expectLater(r.repo.submit('s1', 'CODE-t1'),
            throwsA(isA<ScanNotConfirmedException>()));
        r.files.beforeList = null;
        release.complete();
        await leaving;
        await r.close();
      });
    }
    test('unpair waits for a queue write already in progress', () async {
      final r = await Rig().ready(tickets: [tk('t1')]);
      final entered = Completer<void>();
      final release = Completer<void>();
      r.files.beforeWrite = (name) async {
        if (!name.endsWith('.queue')) return;
        if (!entered.isCompleted) entered.complete();
        await release.future;
      };
      final writing = r.engine.enqueue(
          'o1',
          's1',
          {
            'scan_id': 'race-scan',
            'kind': 'check',
            'scanned_at': _t0.toIso8601String(),
          },
          verdict: 'refused');
      await entered.future;
      final leaving = r.client.unpair('o1');
      await Future<void>.delayed(Duration.zero);
      expect(r.client.isErasingOrganization('o1'), isTrue);
      r.files.beforeWrite = null;
      release.complete();
      await expectLater(writing, throwsA(isA<ScanNotConfirmedException>()));
      await expectLater(leaving, throwsA(isA<LocalErasureException>()));
      expect(r.client.state.orgs.containsKey('o1'), isTrue);
      final restarted = OfflineStore(files: r.files, keys: r.keys);
      expect((await restarted.state('o1', 's1')).queue, hasLength(1));
      await r.close();
    });
    test('staged intent blocks scans and unpair with capability disabled',
        () async {
      final r = await Rig().ready(tickets: [tk('t1')]);
      final state = r.store.peek('o1', 's1')!;
      state.stagedIntents.add({
        'pairing_id': 'p',
        'record': {'scan_id': 'scan-1', 'kind': 'entry'},
      });
      expect(await r.store.persistQueue(state), isTrue);
      expect(r.engine.intentProtocolEnabled, isFalse);
      await expectLater(r.repo.submit('s1', 'CODE-t1'),
          throwsA(isA<ScanNotConfirmedException>()));
      await expectLater(r.client.beginPhoneUnpair(['o1']),
          throwsA(isA<LocalErasureException>()));
      await expectLater(
          r.client.unpair('o1'), throwsA(isA<LocalErasureException>()));
      await expectLater(
          r.client.deviceRevoked('o1'), throwsA(isA<LocalErasureException>()));
      expect(r.client.phoneWipePending, isFalse);
      expect(r.client.state.orgs.containsKey('o1'), isTrue);
      await r.close();
    });
    test('staged intent is counted and blocks pass close', () async {
      final r = await Rig().ready(tickets: [tk('t1')]);
      final state = r.store.peek('o1', 's1')!;
      state.stagedIntents.add({
        'pairing_id': 'p',
        'record': {'scan_id': 'scan-1', 'kind': 'entry'},
      });
      expect(await r.store.persistQueue(state), isTrue);
      expect(await r.engine.unsynced('o1'), 1);
      expect((await r.engine.inspectBeforeErasing('o1')).scans.unsent, 1);
      await r.engine.closeOrg('o1');
      expect(r.client.state.orgs.containsKey('o1'), isTrue);
      expect(state.stagedIntents, hasLength(1));
      await r.close();
    });
    test('staged intent survives restart and failed replacement', () async {
      final files = FlakyFiles();
      final keys = MemoryOfflineKeyStore();
      final first = OfflineStore(files: files, keys: keys);
      final state = await first.state('o1', 's1');
      state.stagedIntents.add({
        'pairing_id': 'p',
        'record': {'scan_id': 'scan-1', 'kind': 'entry'},
      });
      expect(await first.persistQueue(state), isTrue);
      final restarted = OfflineStore(files: files, keys: keys);
      final loaded = await restarted.state('o1', 's1');
      expect(loaded.stagedIntents.single['pairing_id'], 'p');
      expect(
          (loaded.stagedIntents.single['record'] as Map)['scan_id'], 'scan-1');
      files.failQueueWrites = true;
      loaded.stagedIntents.add({
        'pairing_id': 'p',
        'record': {'scan_id': 'scan-2', 'kind': 'entry'},
      });
      expect(await restarted.persistQueue(loaded), isFalse);
      final again = OfflineStore(files: files, keys: keys);
      expect((await again.state('o1', 's1')).stagedIntents, hasLength(1));
    });
    test('only durably viewed exit notices can be pruned', () async {
      final r = await Rig().ready(tickets: [tk('t1')]);
      final state = r.store.peek('o1', 's1')!;
      SyncNotice n(int i) => SyncNotice(
          scanId: 'n$i',
          at: _t0,
          code: 'C$i',
          sessionId: 's1',
          kind: 'exit',
          phoneAdmitted: true,
          serverAdmitted: false);
      for (var i = 0; i < SessionState.maxLog; i++) {
        state.addNotice(n(i));
      }
      expect(await r.store.persistQueue(state), isTrue);
      r.files.failQueueWrites = true;
      expect(
          await r.engine
              .acknowledgeExitNotice('o1', 's1', 'n0', identityMismatch: false),
          isFalse);
      state.addNotice(n(200));
      expect(state.log, hasLength(SessionState.maxLog + 1));
      expect(state.log.any((x) => x.scanId == 'n0'), isTrue);
      r.files.failQueueWrites = false;
      expect(
          await r.engine
              .acknowledgeExitNotice('o1', 's1', 'n0', identityMismatch: false),
          isTrue);
      state.addNotice(n(201));
      expect(state.log.any((x) => x.scanId == 'n0'), isFalse);
      expect(state.log.any((x) => x.scanId == 'n200'), isTrue);
      expect(state.log.any((x) => x.scanId == 'n201'), isTrue);
      await r.close();
    });

    test('background notice from another organization is not streamed',
        () async {
      final other = OrgTokens(
          orgId: 'o2',
          orgName: 'Other',
          accessToken: 'a2',
          accessExpiresAt: _t0.add(const Duration(days: 3)),
          refreshToken: 'r2',
          pairingId: 'p2',
          me: const {
            'device': {'id': 'd2'},
            'organization': {'id': 'o2', 'name': 'Other'},
            'kind': 'pass',
            'pass': {'label': 'Door', 'state': 'active'},
          });
      final r = await Rig(
              tokenStore: MemoryTokenStore(TokenState(
                  orgs: {'o1': _tokens(), 'o2': other}, selected: 'o1')))
          .ready(tickets: [tk('t1')]);
      await r.engine.enqueue(
          'o1',
          's1',
          {
            'scan_id': 'foreign-notice',
            'kind': 'exit',
            'session_ids': ['s1'],
            'code': 'CODE-t1',
            'scanned_at': _t0.toIso8601String(),
            'clock_synced': true,
          },
          verdict: 'admitted');
      await r.client.selectOrganization('o2', canSelect: () => true);
      final seen = <SyncNotice>[];
      final subscription = r.repo.notices.listen(seen.add);
      r.server.extra = (req) async {
        if (req.url.path != '/v1/scanner-app/scans-exit-v1') return null;
        return http.Response(
            jsonEncode({
              'server_time': _t0.toIso8601String(),
              'results': [
                {
                  'scan_id': 'foreign-notice',
                  'kind': 'exit',
                  'verdict': 'refused',
                  'reason': 'not_inside',
                  'marked': true,
                  'decision_mismatch': true,
                  'ticket': {'ticket_id': 't1'},
                }
              ],
            }),
            200,
            headers: {'content-type': 'application/json'});
      };
      await r.engine.uploadOrg('o1');
      await Future<void>.delayed(Duration.zero);
      expect(seen, isEmpty);
      expect((await r.engine.log('o1')).single.scanId, 'foreign-notice');
      expect(
          await r.repo.acknowledgeExitNotice('s1', 'foreign-notice',
              identityMismatch: false),
          isFalse);
      expect((await r.engine.log('o1')).single.viewed, isFalse);
      await r.client.selectOrganization('o1', canSelect: () => true);
      expect(
          await r.repo.acknowledgeExitNotice('s1', 'foreign-notice',
              identityMismatch: false),
          isTrue);
      expect((await r.engine.log('o1')).single.viewed, isTrue);
      await subscription.cancel();
      await r.close();
    });

    test('an unresolved exit fact remains available for review after restart',
        () async {
      final r = await Rig().ready(tickets: [tk('t1')]);
      await r.engine.enqueue(
          'o1',
          's1',
          {
            'scan_id': 'exit-unresolved',
            'kind': 'exit',
            'session_ids': ['s1'],
            'code': 'CODE-t1',
            'scanned_at': _t0.toIso8601String(),
            'clock_synced': true,
          },
          verdict: 'admitted');
      r.server.extra = (req) async {
        if (req.url.path != '/v1/scanner-app/scans-exit-v1') return null;
        return http.Response(
            jsonEncode({
              'server_time': _t0.toIso8601String(),
              'results': [
                {
                  'scan_id': 'exit-unresolved',
                  'kind': 'exit',
                  'verdict': 'refused',
                  'reason': 'not_found',
                  'marked': false,
                  'decision_mismatch': true,
                }
              ],
            }),
            200,
            headers: {'content-type': 'application/json'});
      };
      await r.engine.uploadOrg('o1');
      await r.engine.idle;
      await r.store.flush();
      final reopened = OfflineStore(
          files: r.files, keys: r.keys, sealer: Sealer(random: Random(1)));
      final state = await reopened.state('o1', 's1');
      expect(state.queue, isEmpty);
      expect(state.rejected, hasLength(1));
      expect(state.rejected.single.scanId, 'exit-unresolved');
      expect(state.rejected.single.record['kind'], 'exit');
      expect(state.rejected.single.reason, 'not_found');
      await r.close();
    });

    test('exit disagreement is kept with its direction after restart',
        () async {
      final r = await Rig().ready(tickets: [tk('t1')]);
      await r.engine.enqueue(
          'o1',
          's1',
          {
            'scan_id': 'exit-notice',
            'kind': 'exit',
            'session_ids': ['s1'],
            'code': 'CODE-t1',
            'scanned_at': _t0.toIso8601String(),
            'clock_synced': true,
          },
          verdict: 'admitted',
          admitsTicketId: 't1');
      r.server.extra = (req) async {
        if (req.url.path != '/v1/scanner-app/scans-exit-v1') return null;
        return http.Response(
            jsonEncode({
              'server_time': _t0.toIso8601String(),
              'results': [
                {
                  'scan_id': 'exit-notice',
                  'kind': 'exit',
                  'verdict': 'refused',
                  'reason': 'not_inside',
                  'marked': true,
                  'decision_mismatch': true,
                  'ticket': {'ticket_id': 't1'},
                }
              ],
            }),
            200,
            headers: {'content-type': 'application/json'});
      };
      await r.engine.uploadOrg('o1');
      await r.engine.idle;
      await r.store.flush();
      final reopened = OfflineStore(
          files: r.files, keys: r.keys, sealer: Sealer(random: Random(1)));
      final state = await reopened.state('o1', 's1');
      expect(state.queue, isEmpty);
      expect(state.log, hasLength(1));
      expect(state.log.single.kind, 'exit');
      expect(state.log.single.phoneAdmitted, isTrue);
      expect(state.log.single.serverAdmitted, isFalse);
      r.files.failQueueWrites = true;
      expect(
          await r.engine.acknowledgeExitNotice('o1', 's1', 'exit-notice',
              identityMismatch: false),
          isFalse);
      expect(r.store.peek('o1', 's1')!.log.single.viewed, isFalse);
      r.files.failQueueWrites = false;
      expect(
          await r.engine.acknowledgeExitNotice('o1', 's1', 'exit-notice',
              identityMismatch: false),
          isTrue);
      final again = OfflineStore(
          files: r.files, keys: r.keys, sealer: Sealer(random: Random(2)));
      expect((await again.state('o1', 's1')).log.single.viewed, isTrue);
      await r.close();
    });

    test('versioned exit stays queued on older server and preserves order',
        () async {
      final r = await Rig().ready(tickets: [tk('t1')]);
      Future<void> put(String id, String kind, int seconds) => r.engine.enqueue(
          'o1',
          's1',
          {
            'scan_id': id,
            'kind': kind,
            'session_ids': ['s1'],
            'code': 'CODE-t1',
            'scanned_at': _t0.add(Duration(seconds: seconds)).toIso8601String(),
            'clock_synced': true,
          },
          verdict: 'admitted');
      await put('exit-id', 'exit', 1);
      await put('entry-id', 'entry', 2);
      await r.engine.uploadOrg('o1');
      expect(await r.engine.unsynced('o1'), 2);
      expect(r.server.where('/scans'), isEmpty);
      expect(r.server.where('/scans-exit-v1'), hasLength(1));

      r.server.extra = (req) async =>
          req.url.path == '/v1/scanner-app/scans-exit-v1'
              ? r.server.error(409, 'scanner_app.scan_identity_mismatch')
              : null;
      await r.engine.uploadOrg('o1');
      expect(await r.engine.unsynced('o1'), 2);
      expect(r.server.where('/scans'), isEmpty);
      await r.store.flush();
      final reopened = OfflineStore(
          files: r.files, keys: r.keys, sealer: Sealer(random: Random(1)));
      final afterConflict = await reopened.state('o1', 's1');
      expect(afterConflict.queue, hasLength(2));
      expect(afterConflict.log.where((n) => n.identityMismatch), hasLength(1));

      r.server.extra = (req) async {
        if (req.url.path != '/v1/scanner-app/scans-exit-v1') return null;
        final records = (jsonDecode(req.body) as Map)['scans'] as List;
        return http.Response(
            jsonEncode({
              'server_time': _t0.toIso8601String(),
              'results': [
                for (final record in records)
                  {
                    'scan_id': record['scan_id'],
                    'kind': record['kind'],
                    'verdict': 'admitted',
                    'marked': true,
                    'ticket': {'ticket_id': 't1'},
                  }
              ],
            }),
            200,
            headers: {'content-type': 'application/json'});
      };
      await r.engine.uploadOrg('o1');
      expect(await r.engine.unsynced('o1'), 0);
      final exits = r.server.where('/scans-exit-v1');
      expect(exits, hasLength(3));
      expect(jsonDecode(exits.first.body), jsonDecode(exits.last.body));
      expect(r.server.where('/scans'), hasLength(1));
      await r.close();
    });

    Future<void> fill(Rig r, int n) async {
      // newest first, so the order on the wire proves the sort by scanned_at
      for (var i = n - 1; i >= 0; i--) {
        await r.engine.enqueue(
            'o1',
            's1',
            {
              'scan_id': 'id-${i.toString().padLeft(3, '0')}',
              'kind': 'entry',
              'session_ids': ['s1'],
              'code': 'C$i',
              'scanned_at':
                  _t0.add(Duration(seconds: i)).toUtc().toIso8601String(),
              'clock_synced': true,
            },
            verdict: 'admitted');
      }
    }

    test('150 records = 2 requests of 100 and 50, in scanned_at order',
        () async {
      final r = await Rig().ready(tickets: [tk('t1')]);
      await fill(r, 150);
      expect(await r.engine.unsynced('o1'), 150);
      await r.engine.uploadOrg('o1');
      final b = r.server.scanBatches;
      expect(b, hasLength(2));
      expect(b[0], hasLength(100));
      expect(b[1], hasLength(50));
      final ids = [for (final x in b) ...x.map((e) => e['scan_id'])];
      expect(ids,
          [for (var i = 0; i < 150; i++) 'id-${i.toString().padLeft(3, '0')}']);
      expect(b[0].first['offline'], {'verdict': 'admitted'});
      expect(await r.engine.unsynced('o1'), 0);
      await r.close();
    });

    test(
        'a batch with no answer is sent again whole; nothing leaves the '
        'queue before its result', () async {
      final r = await Rig().ready(tickets: [tk('t1')]);
      await fill(r, 150);
      r.server.scansFailTimes = 1;
      await r.engine.uploadOrg('o1');
      expect(r.server.scanBatches, hasLength(1));
      expect(await r.engine.unsynced('o1'), 150);

      r.server.offline = true;
      await r.engine.uploadOrg('o1');
      expect(await r.engine.unsynced('o1'), 150);
      r.server.offline = false;

      await r.engine.uploadOrg('o1');
      final b = r.server.scanBatches;
      expect(b, hasLength(3));
      expect([
        for (final x in b[1]) x['scan_id']
      ], [
        for (final x in b[0]) x['scan_id']
      ], reason: 'the same 100, in the same order');
      expect(b[2], hasLength(50));
      expect(await r.engine.unsynced('o1'), 0);
      await r.close();
    });

    test('a record without a result stays queued', () async {
      final r = await Rig().ready(tickets: [tk('t1')]);
      await fill(r, 3);
      r.server.scanResult = (rec) => rec['scan_id'] == 'id-001'
          ? <String, dynamic>{'scan_id': 'zzz', 'verdict': 'admitted'}
          : {
              'scan_id': rec['scan_id'],
              'kind': 'entry',
              'verdict': 'admitted',
            };
      await r.engine.uploadOrg('o1');
      expect([for (final q in r.store.peek('o1', 's1')!.queue) q.scanId],
          ['id-001']);
      await r.close();
    });

    test(
        'the server disagrees: refused after the phone admitted, or a '
        'conflict, becomes a notice and a log line', () async {
      final r = await Rig().ready(tickets: [tk('t1'), tk('t2'), tk('t3')]);
      r.server.offline = true;
      final a = await r.repo.submit('s1', 'CODE-t1');
      final b = await r.repo.submit('s1', 'CODE-t2');
      final c = await r.repo.submit('s1', 'CODE-t3');
      r.server
        ..offline = false
        ..scanResult = (rec) {
          final id = rec['scan_id'];
          if (id == a.scanId) {
            return {
              'scan_id': id,
              'kind': 'entry',
              'verdict': 'refused',
              'reason': 'already_used',
            };
          }
          if (id == b.scanId) {
            return {
              'scan_id': id,
              'kind': 'entry',
              'verdict': 'admitted',
              'conflict': true,
            };
          }
          return {'scan_id': id, 'kind': 'entry', 'verdict': 'admitted'};
        };
      final notices = <SyncNotice>[];
      final sub = r.engine.notices.listen(notices.add);
      await r.engine.uploadOrg('o1');
      await Future<void>.delayed(Duration.zero);
      expect([for (final n in notices) n.scanId], [a.scanId, b.scanId]);
      expect(notices[0].serverAdmitted, isFalse);
      expect(notices[0].conflict, isFalse);
      expect(notices[1].conflict, isTrue);
      expect(c.verdict, ScanVerdict.admitted);
      expect((await r.repo.noticeLog()), hasLength(2));
      await sub.cancel();
      await r.close();
    });
  });

  group('erase and pass closed', () {
    test(
        'closed pass retains unviewed exit notice until durable acknowledgement',
        () async {
      final r = await Rig().ready(tickets: [tk('t1')]);
      await r.engine.enqueue(
          'o1',
          's1',
          {
            'scan_id': 'exit-closed',
            'kind': 'exit',
            'session_ids': ['s1'],
            'code': 'CODE-t1',
            'scanned_at': _t0.toIso8601String(),
            'clock_synced': true,
          },
          verdict: 'admitted');
      r.server.extra = (req) async {
        if (req.url.path != '/v1/scanner-app/scans-exit-v1') return null;
        return http.Response(
            jsonEncode({
              'server_time': _t0.toIso8601String(),
              'results': [
                {
                  'scan_id': 'exit-closed',
                  'kind': 'exit',
                  'verdict': 'refused',
                  'reason': 'not_inside',
                  'marked': true,
                  'decision_mismatch': true,
                  'ticket': {'ticket_id': 't1'},
                }
              ],
            }),
            200,
            headers: {'content-type': 'application/json'});
      };
      await r.engine.closeOrg('o1');
      await r.engine.idle;
      expect(r.client.state.orgs, contains('o1'));
      final reopened = OfflineStore(
          files: r.files, keys: r.keys, sealer: Sealer(random: Random(1)));
      expect((await reopened.state('o1', 's1')).log.single.viewed, isFalse);
      expect(
          await r.engine.acknowledgeExitNotice('o1', 's1', 'exit-closed',
              identityMismatch: false),
          isTrue);
      await r.engine.closeOrg('o1');
      await r.engine.idle;
      expect(r.client.state.orgs, isNot(contains('o1')));
      await r.close();
    });

    for (final storageCheck in [1, 2]) {
      test('a scan waiting on storage check $storageCheck cannot cross re-pair',
          () async {
        var checksBeforeGate = 0;
        final arrived = Completer<void>();
        final release = Completer<void>();
        final r = await Rig(storageCheck: () async {
          if (checksBeforeGate > 0 && --checksBeforeGate == 0) {
            arrived.complete();
            await release.future;
          }
          return true;
        }).ready(tickets: [tk('t1')]);
        checksBeforeGate = storageCheck;
        final scan = expectLater(r.repo.submit('s1', 'CODE-t1'),
            throwsA(isA<ScanNotConfirmedException>()));
        await arrived.future;
        await r.client.addDevice({
          'access_token': 'a2',
          'access_expires_at':
              _t0.add(const Duration(days: 1)).toIso8601String(),
          'refresh_token': 'r2',
          'me': {
            'device': {'id': 'd2'},
            'organization': {'id': 'o1', 'name': 'Org'},
          },
        });
        release.complete();
        await scan;
        expect(r.server.where('/scans'), isEmpty);
        expect(r.files.files, isEmpty);
        expect(r.keys.keys, isEmpty);
        await r.close();
      });
    }

    test('a queue write in flight changes the confirmed unpair warning',
        () async {
      final r = await Rig().ready(tickets: [tk('t1')]);
      r.server.offline = true;
      final device =
          ApiDeviceRepository(r.client, platform: 'android', offline: r.engine);
      expect((await device.uploadBeforeUnpair()).unsent, 0);
      final writing = Completer<void>();
      final allowWrite = Completer<void>();
      r.files.beforeWrite = (name) async {
        if (!name.endsWith('.queue')) return;
        if (!writing.isCompleted) writing.complete();
        await allowWrite.future;
      };
      Future<void> scan(String id) => r.engine.enqueue(
          'o1',
          's1',
          {
            'scan_id': id,
            'scanned_at': r.phone.toIso8601String(),
            'code': 'CODE-t1',
          },
          verdict: 'admitted',
          admitsCode: 'CODE-t1');

      final alreadyWriting = scan('late-scan');
      await writing.future;
      final wipe = expectLater(
          device.unpair(),
          throwsA(isA<UnpairScansChanged>()
              .having((error) => error.scans.unsent, 'updated scan count', 1)));
      await expectLater(
          scan('blocked-scan'), throwsA(isA<ScanNotConfirmedException>()));
      allowWrite.complete();
      await alreadyWriting;
      await wipe;
      expect(await r.engine.unsynced('o1'), 1);
      expect(r.client.phoneWipePending, isFalse);

      await device.unpair(); // the updated warning was confirmed
      expect(r.files.files, isEmpty);
      device.dispose();
      await r.close();
    });

    test('a file-only wipe is resumed after restart with an empty org list',
        () async {
      final tokens = MemoryTokenStore();
      final before = Rig(tokenStore: tokens);
      await before.client.init();
      before.files.files['unknown__s1.sealed'] = [1, 2, 3];
      before.files.failDelete = true;
      final device = ApiDeviceRepository(before.client,
          platform: 'android', offline: before.engine);
      final warning = await device.uploadBeforeUnpair();
      expect(warning.kept.unknown, isTrue);
      await expectLater(device.unpair(), throwsA(isA<LocalErasureException>()));
      final marker = TokenState.fromJson((await tokens.read()).toJson());
      expect(marker.pendingErasure, isEmpty);
      expect(marker.hasPendingWipe, isTrue);

      final after = Rig(tokenStore: tokens);
      after.files.files.addAll(before.files.files);
      await after.client.init();
      final restarted = ApiDeviceRepository(after.client,
          platform: 'android', offline: after.engine);
      expect(restarted.hasPendingUnpair, isTrue);
      await restarted.unpair();
      expect(after.files.files, isEmpty);
      expect((await tokens.read()).hasPendingWipe, isFalse);

      restarted.dispose();
      device.dispose();
      await before.close();
      await after.close();
    });

    test('full unpair warns about orphan queues and removes scanner files only',
        () async {
      final r = await Rig().ready(tickets: [tk('t1')]);
      final orphan = await r.store.state('orphan-org', 's1');
      orphan.rejected.add(RejectedScan(
          record: {'scan_id': 'old', 'scanned_at': r.phone.toIso8601String()},
          reason: 'scanner_app.invalid_batch',
          at: r.phone));
      expect(await r.store.persistQueue(orphan), isTrue);
      r.files.files['no-key__s1.queue.123.bad'] = [1, 2, 3];
      r.files.files['unrelated.txt'] = [4, 5, 6];
      final cache = MemorySessionsCacheStore()
        ..data['stale-cache-org'] = 'old sessions';
      final sessions = ApiSessionsRepository(r.client, cache);
      final device = ApiDeviceRepository(r.client,
          platform: 'android', offline: r.engine, sessionsCache: cache);

      final warning = await device.uploadBeforeUnpair();
      expect(warning.kept.notAccepted, 1);
      expect(warning.kept.unknown, isTrue);
      expect(r.files.files.keys, contains('no-key__s1.queue.123.bad'));
      await device.unpair();

      expect(r.files.files, {
        'unrelated.txt': [4, 5, 6]
      });
      expect(r.keys.keys, isEmpty);
      expect(cache.data, isEmpty);
      sessions.dispose();
      device.dispose();
      await r.close();
    });

    test('a scan during a blocked wipe cannot recreate the queue or key',
        () async {
      final r = await Rig().ready(tickets: [tk('t1')]);
      final enteredDelete = Completer<void>();
      final allowDelete = Completer<void>();
      r.files.beforeDelete = () async {
        if (!enteredDelete.isCompleted) enteredDelete.complete();
        await allowDelete.future;
      };
      final device = ApiDeviceRepository(r.client, platform: 'android');

      final wiping = device.unpair();
      await enteredDelete.future;
      final scan = expectLater(
          r.engine.enqueue(
              'o1',
              's1',
              {
                'scan_id': 'during-wipe',
                'scanned_at': r.phone.toIso8601String(),
                'code': 'CODE-t1',
              },
              verdict: 'admitted',
              admitsCode: 'CODE-t1'),
          throwsA(isA<ScanNotConfirmedException>()));
      await Future<void>.delayed(Duration.zero);
      allowDelete.complete();
      await wiping;
      await scan;
      await r.engine.idle;

      expect(r.files.files, isEmpty);
      expect(r.keys.keys, isEmpty);
      device.dispose();
      await r.close();
    });

    test('unpair: the files and the key of the organization are gone',
        () async {
      final r = await Rig().ready(tickets: [tk('t1')]);
      expect(r.files.files, isNotEmpty);
      expect(r.keys.keys.containsKey('o1'), isTrue);
      await r.client.unpair('o1');
      expect(r.files.files, isEmpty);
      expect(r.keys.keys, isEmpty);
      await r.close();
    });

    test('an unpair with an undeletable copy reports a retryable failure',
        () async {
      final r = await Rig().ready(tickets: [tk('t1')]);
      r.files.failDelete = true;
      await expectLater(
          r.client.unpair('o1'), throwsA(isA<LocalErasureException>()));
      expect(r.files.files, isNotEmpty);
      expect(r.client.state.orgs, contains('o1'));

      r.files.failDelete = false;
      await r.client.unpair('o1');
      expect(r.files.files, isEmpty);
      expect(r.keys.keys, isEmpty);
      expect(r.client.state.orgs, isEmpty);
      await r.close();
    });

    test(
        'revocation (401): the files and the key are gone, nothing is '
        'written back', () async {
      final r = await Rig().ready(tickets: [tk('t1')]);
      r.server.unauthorized = true;
      await r.engine.syncSession('o1', 's1');
      await r.engine.idle;
      expect(r.files.files, isEmpty);
      expect(r.keys.keys, isEmpty);
      await r.engine.syncSession('o1', 's1');
      await r.engine.idle;
      expect(r.files.files, isEmpty);
      await r.close();
    });

    test('pairing the organization again erases the old device\'s data',
        () async {
      final r = await Rig().ready(tickets: [tk('t1')]);
      await r.client.addDevice({
        'access_token': 'a2',
        'access_expires_at': _t0.add(const Duration(days: 1)).toIso8601String(),
        'refresh_token': 'r2',
        'me': {
          'device': {'id': 'd2'},
          'organization': {'id': 'o1', 'name': 'Org'},
        },
      });
      await r.engine.idle;
      expect(r.files.files, isEmpty);
      expect(r.keys.keys, isEmpty);
      await r.close();
    });

    test('403 pass_closed: the queue is uploaded first, then the copy goes',
        () async {
      final closed = <String?>[];
      final r = Rig(closedCalls: closed);
      await r.ready(tickets: [tk('t1'), tk('t2')]);
      r.server.offline = true;
      await r.repo.submit('s1', 'CODE-t1');
      await r.repo.submit('s1', 'CODE-t2');
      r.server
        ..offline = false
        ..changesErrors.add(r.server.error(403, 'scanner_app.pass_closed'));
      final before = r.server.requests.length;
      await r.engine.syncSession('o1', 's1');
      await r.engine.idle;
      final after = r.server.requests.sublist(before).map((q) => q.url.path);
      expect(after.toList(), [
        '/v1/scanner-app/sessions/s1/changes',
        '/v1/scanner-app/scans',
      ]);
      expect(r.server.scanBatches.last, hasLength(2));
      expect(closed, ['o1']);
      expect(r.store.peek('o1', 's1'), isNull, reason: 'copy and file gone');
      expect(r.files.files, isEmpty);
      await r.close();
    });

    test('403 pass_closed with an upload that fails: the copy stays', () async {
      final r = await Rig().ready(tickets: [tk('t1')]);
      r.server.offline = true;
      await r.repo.submit('s1', 'CODE-t1');
      r.server
        ..offline = false
        ..scansFailTimes = 1
        ..changesErrors.add(r.server.error(403, 'scanner_app.pass_closed'));
      await r.engine.syncSession('o1', 's1');
      final s = r.store.peek('o1', 's1')!;
      expect(s.copy, isNotNull);
      expect(s.queue, hasLength(1));
      await r.close();
    });
  });

  group('names (G.6)', () {
    test(
        'erased at names_erase_at on the next open, offline, in memory and '
        'in the file', () async {
      final r = Rig();
      r.server
        ..namesIncluded = true
        ..namesEraseAt = _t0.add(const Duration(hours: 2));
      await r.ready(tickets: [
        tk('t1', holder: 'Jane Doe'),
        tk('t2', holder: 'John Roe'),
      ]);
      expect(r.copy.tickets['t1']!.holderName, 'Jane Doe');
      expect(r.copy.namesIncluded, isTrue);
      r.server.offline = true;
      r.phone = _t0.add(const Duration(hours: 2, minutes: 1));
      await r.engine.open('o1', 's1');
      expect(r.copy.tickets.values.map((t) => t.holderName), [null, null]);
      expect(r.copy.namesIncluded, isFalse);
      await r.engine.idle;

      // the file on disk has no names either
      final again = OfflineStore(
          files: r.files, keys: r.keys, sealer: Sealer(random: Random(1)));
      final s = await again.state('o1', 's1');
      expect(s.copy!.tickets.values.map((t) => t.holderName), [null, null]);
      expect(utf8.decode(r.files.files.values.single, allowMalformed: true),
          isNot(contains('Jane')));
      await r.close();
    });

    test('erased by the timer while the screen stays open', () async {
      final now = DateTime.now().toUtc();
      final r = Rig();
      r.phone = now;
      r.server
        ..namesIncluded = true
        ..namesEraseAt = now.add(const Duration(milliseconds: 150));
      await r.client.init();
      r.server.tickets = [tk('t1', holder: 'Jane Doe')];
      // real time passes for the timer: the engine reads the wall clock
      final e = OfflineEngine(
          client: r.client,
          store: r.store,
          clock: ServerClock(),
          downloader: CopyDownloader(r.client));
      await e.syncSession('o1', 's1');
      expect(r.copy.tickets['t1']!.holderName, 'Jane Doe');
      await Future<void>.delayed(const Duration(milliseconds: 400));
      expect(r.copy.tickets['t1']!.holderName, isNull);
      expect(r.copy.namesIncluded, isFalse);
      await e.idle;
      e.dispose();
      await r.close();
    });

    test('a copy without names_included drops any name it carries', () async {
      final r = Rig();
      r.server.namesIncluded = false;
      await r.ready(tickets: [tk('t1', holder: 'Leaked')]);
      expect(r.copy.tickets['t1']!.holderName, isNull);
      await r.close();
    });
  });

  group('durable queue', () {
    /// A new engine over the same files and key: the app after a crash.
    OfflineEngine restart(Rig r) => OfflineEngine(
        client: r.client,
        store: OfflineStore(files: r.files, keys: r.keys),
        clock: r.clock,
        now: () => r.phone,
        downloader: CopyDownloader(r.client));

    test(
        'a queued scan survives a crash before the copy was written, and '
        'goes up later', () async {
      final r = await Rig().ready(tickets: [tk('t1')]);
      r.server.offline = true;
      r.files.failCopyWrites = true; // the copy never reaches the disk
      final res = await r.repo.submit('s1', 'CODE-t1');
      expect(res.verdict, ScanVerdict.admitted);
      // no idle, no flush: the phone dies here
      final e2 = restart(r);
      expect(await e2.unsynced('o1'), 1);
      r.server.offline = false;
      await e2.uploadOrg('o1');
      expect(r.server.scanBatches.last.single['scan_id'], res.scanId);
      expect(await e2.unsynced('o1'), 0);
      await e2.idle;
      e2.dispose();
      await r.close();
    });

    test('a damaged copy file does not take the queue with it', () async {
      final r = await Rig().ready(tickets: [tk('t1')]);
      r.server.offline = true;
      final res = await r.repo.submit('s1', 'CODE-t1');
      await r.engine.idle;
      final copyName = offlineFileName('o1', 's1');
      final bad = List<int>.of(r.files.files[copyName]!);
      bad[bad.length ~/ 2] ^= 0x01;
      r.files.files[copyName] = bad;
      expect(r.files.files.keys, contains(offlineQueueFileName('o1', 's1')));
      final e2 = restart(r);
      final s = await e2.open('o1', 's1');
      expect(s.copy, isNull);
      expect(s.queue.single.scanId, res.scanId);
      r.server.offline = false;
      await e2.uploadOrg('o1');
      expect(r.server.scanBatches.last.single['scan_id'], res.scanId);
      await e2.idle;
      e2.dispose();
      await r.close();
    });

    test('the queue file is sealed on its own and empty queue leaves no file',
        () async {
      final r = await Rig().ready(tickets: [tk('t1')]);
      expect(r.files.files.keys, [offlineFileName('o1', 's1')]);
      r.server.offline = true;
      await r.repo.submit('s1', 'CODE-t1');
      final q = r.files.files[offlineQueueFileName('o1', 's1')]!;
      expect(latin1.decode(q), isNot(contains('scan_id')));
      r.server.offline = false;
      await r.engine.uploadOrg('o1');
      // the own entry stays (in the queue file) until the server's data shows
      // it; then nothing is left to keep there
      r.server.changes.add({
        'tickets': [tk('t1', enteredAt: _t0, inside: true)],
      });
      await r.engine.syncSession('o1', 's1');
      await r.engine.idle;
      expect(r.files.files.keys, [offlineFileName('o1', 's1')]);
      await r.close();
    });

    // An ADMITTING scan is never green without the disk (offline_review3,
    // P1-1); a yellow or red one keeps this behaviour.
    test(
        'a queue write that fails still shows a non-admitting result, with '
        'a notice', () async {
      final r = await Rig().ready(tickets: [tk('t1')]);
      r.server.offline = true;
      r.files.failQueueWrites = true;
      final notices = <SyncNotice>[];
      final sub = r.engine.notices.listen(notices.add);
      final res = await r.repo.submit('s1', 'NOPE');
      expect(res.verdict, ScanVerdict.needsDecision);
      await Future<void>.delayed(Duration.zero);
      expect(notices.single.saveFailed, isTrue);
      expect(r.engine.findQueued('o1', res.scanId!), isNotNull,
          reason: 'still held in memory');
      // the disk comes back: the next flush writes it
      r.files.failQueueWrites = false;
      await r.store.flush();
      final e2 = restart(r);
      expect(await e2.unsynced('o1'), 1);
      await sub.cancel();
      e2.dispose();
      await r.close();
    });

    test('a cancelled session: red for every code, offline', () async {
      final r = Rig();
      r.server.session = {...r.server.session, 'status': 'cancelled'};
      await r.ready(tickets: [tk('t1')]);
      r.server.offline = true;
      final known = await r.repo.submit('s1', 'CODE-t1');
      expect(known.verdict, ScanVerdict.refused);
      expect(known.reason, RefusalReason.cancelled);
      final unknown = await r.repo.submit('s1', 'NOPE');
      expect(unknown.verdict, ScanVerdict.refused);
      expect(unknown.reason, RefusalReason.cancelled);
      expect(r.copy.tickets['t1']!.inside, isFalse);
      expect(r.engine.findQueued('o1', known.scanId!)!.record['offline'],
          {'verdict': 'refused', 'reason': 'cancelled'});
      await r.close();
    });
  });

  group('disconnect with a queue', () {
    ApiDeviceRepository device(Rig r) => ApiDeviceRepository(r.client,
        platform: 'android',
        offline: r.engine,
        unpairUploadTimeout: const Duration(seconds: 2));

    test('the queue goes up first; nothing left means no question', () async {
      final r = await Rig().ready(tickets: [tk('t1')]);
      r.server.offline = true;
      await r.repo.submit('s1', 'CODE-t1');
      r.server.offline = false;
      final d = device(r);
      expect((await d.uploadBeforeUnpair()).unsent, 0);
      expect(r.server.scanBatches, hasLength(greaterThan(0)));
      expect(r.files.files, isNotEmpty, reason: 'nothing erased yet');
      await r.close();
    });

    test('records left: counted, nothing erased until unpair is confirmed',
        () async {
      final r = await Rig().ready(tickets: [tk('t1'), tk('t2')]);
      r.server.offline = true;
      await r.repo.submit('s1', 'CODE-t1');
      await r.repo.submit('s1', 'CODE-t2');
      final d = device(r);
      expect((await d.uploadBeforeUnpair()).unsent, 2);
      await r.engine.idle;
      expect(r.files.files, isNotEmpty);
      expect(r.keys.keys, isNotEmpty);
      await d.unpair(); // the person confirmed the loss
      await r.engine.idle;
      expect(r.files.files, isEmpty);
      expect(r.keys.keys, isEmpty);
      await r.close();
    });

    test('a concurrent startup listing cannot hide an unsent scan', () async {
      final r = await Rig().ready(tickets: [tk('t1')]);
      addTearDown(r.close);
      r.server.offline = true;
      await r.repo.submit('s1', 'CODE-t1');
      await r.engine.idle;
      final restarted = OfflineEngine(
        client: r.client,
        store: OfflineStore(files: r.files, keys: r.keys),
        clock: r.clock,
        now: () => r.phone,
      );
      addTearDown(restarted.dispose);
      final device =
          ApiDeviceRepository(r.client, platform: 'other', offline: restarted);
      addTearDown(device.dispose);
      final started = Completer<void>();
      final release = Completer<void>();
      r.files.beforeList = () async {
        r.files.beforeList = null;
        started.complete();
        await release.future;
      };
      final startup = restarted.start();
      try {
        await started.future;
        final scans = await device.uploadBeforeUnpair();
        expect(scans.unsent, 1);
        expect(scans.kept.any, isFalse);
        expect(r.client.state.orgs, contains('o1'));
        expect(r.files.files, contains(offlineQueueFileName('o1', 's1')));
      } finally {
        release.complete();
        await startup;
      }
    });

    test('a revocation erases at once and asks nothing', () async {
      final r = await Rig().ready(tickets: [tk('t1')]);
      r.server.offline = true;
      await r.repo.submit('s1', 'CODE-t1');
      r.server
        ..offline = false
        ..unauthorized = true;
      final d = device(r);
      expect((await d.uploadBeforeUnpair()).unsent, 0);
      await r.engine.idle;
      expect(r.files.files, isEmpty);
      expect(r.keys.keys, isEmpty);
      await r.close();
    });
  });

  group('files', () {
    test('an unfinished queue file is never treated as an empty queue',
        () async {
      final r = Rig();
      addTearDown(r.close);
      await r.client.init();
      final temporary = '${offlineQueueFileName('o1', 's1')}.tmp';
      final otherOrg = '${offlineQueueFileName('o2', 's1')}.tmp';
      r.files.files[temporary] = [1, 2, 3];
      r.files.files[otherOrg] = [4, 5, 6];

      final scans = await r.engine.scansBeforeErasing('o1');
      expect(scans.kept.unreadable, 1);
      expect(await r.store.queueFilesOnDisk('o1'), 1);
      expect(r.files.files[temporary], [1, 2, 3]);
      expect(r.files.files[otherOrg], [4, 5, 6]);
    });

    test('a destructive check refuses a failed listing even after warm cache',
        () async {
      final r = await Rig().ready(tickets: [tk('t1')]);
      r.server.offline = true;
      await r.repo.submit('s1', 'CODE-t1');
      await r.engine.idle;
      await r.store.allOf('o1');
      r.files.failList = true;

      await expectLater(r.engine.scansBeforeErasing('o1'),
          throwsA(isA<FileSystemException>()));
      final device =
          ApiDeviceRepository(r.client, platform: 'other', offline: r.engine);
      expect((await device.uploadBeforeUnpair()).kept.unknown, isTrue,
          reason:
              'the confirmation must not mistake an unreadable disk for empty');
      expect(r.client.state.orgs, contains('o1'));
      expect(r.files.files, contains(offlineQueueFileName('o1', 's1')));
      r.files.failList = false;
      expect((await device.uploadBeforeUnpair()).unsent, 1);
      device.dispose();
      await r.close();
    });

    test('destructive counts include each quarantined queue once', () async {
      final r = Rig();
      addTearDown(r.close);
      await r.client.init();
      await r.keys.write('o1', Sealer().newKey());
      final active = offlineQueueFileName('o1', 's1');
      final quarantined = '$active.old.bad';
      r.files.files
        ..[active] = [1, 2, 3]
        ..[quarantined] = [4, 5, 6]
        ..['${offlineFileName('o1', 's1')}.old.bad'] = [7]
        ..['${offlineQueueFileName('o2', 's1')}.old.bad'] = [8];

      final scans = await r.engine.scansBeforeErasing('o1');
      expect(scans.unsent, 0);
      expect(scans.kept.unreadable, 2);
      expect(r.files.files, isNot(contains(active)));
      expect(r.files.files, contains(quarantined));
      expect((await r.engine.scansBeforeErasing('o1')).kept.unreadable, 2);
    });

    test('the file is encrypted: not JSON, no ticket data in it', () async {
      final r = await Rig().ready(tickets: [
        tk('t1', codes: [code('SECRET-CODE-12345')], holder: null)
      ]);
      final bytes = r.files.files.values.single;
      final text = latin1.decode(bytes);
      expect(text, isNot(contains('SECRET-CODE')));
      expect(text, isNot(contains('ticket_id')));
      expect(() => jsonDecode(utf8.decode(bytes, allowMalformed: true)),
          throwsFormatException);
      expect(r.keys.keys['o1'], hasLength(32));
      await r.close();
    });

    test(
        'opens again with the key; a changed byte, a wrong key or another '
        'name are refused: no copy', () async {
      final r = await Rig().ready(tickets: [tk('t1')]);
      final name = r.files.files.keys.single;
      final bytes = r.files.files[name]!;

      Future<SessionState> load(MemoryOfflineFiles f, MemoryOfflineKeyStore k,
              [String org = 'o1', String session = 's1']) =>
          OfflineStore(files: f, keys: k).state(org, session);

      final ok = await load(r.files, r.keys);
      expect(ok.copy!.tickets.keys, ['t1']);

      for (final i in [0, 6, bytes.length ~/ 2, bytes.length - 1]) {
        final bad = List<int>.of(bytes);
        bad[i] = bad[i] ^ 0x01;
        final f = MemoryOfflineFiles()..files[name] = bad;
        final s = await load(f, r.keys);
        expect(s.copy, isNull, reason: 'byte $i changed');
        expect(s.queue, isEmpty);
      }
      final truncated = MemoryOfflineFiles()
        ..files[name] = bytes.sublist(0, bytes.length - 3);
      expect((await load(truncated, r.keys)).copy, isNull);

      final otherKey = MemoryOfflineKeyStore()..keys['o1'] = List.filled(32, 9);
      expect((await load(r.files, otherKey)).copy, isNull);

      final moved = MemoryOfflineFiles()
        ..files[offlineFileName('o1', 's2')] = bytes;
      expect((await load(moved, r.keys, 'o1', 's2')).copy, isNull,
          reason: 'bound to its organization and session');
      await r.close();
    });

    test('the queue survives a restart of the app', () async {
      final r = await Rig().ready(tickets: [tk('t1')]);
      r.server.offline = true;
      final res = await r.repo.submit('s1', 'CODE-t1');
      await r.engine.idle;
      final s =
          await OfflineStore(files: r.files, keys: r.keys).state('o1', 's1');
      expect(s.queue.single.scanId, res.scanId);
      expect(s.effectiveTicket('t1')!.inside, isTrue);
      await r.close();
    });

    test('files on disk are written atomically and listed without leftovers',
        () async {
      final dir = await Directory.systemTemp.createTemp('offline_files_');
      addTearDown(() => dir.delete(recursive: true));
      final f = DirOfflineFiles(() async => dir);
      await f.write('a__b.sealed', [1, 2, 3]);
      await f.write('a__b.sealed', [4, 5]);
      expect(await f.read('a__b.sealed'), [4, 5]);
      expect(await f.list(), ['a__b.sealed']);
      expect(dir.listSync().whereType<File>().map((e) => e.path),
          everyElement(isNot(endsWith('.tmp'))));
      await f.delete('a__b.sealed');
      expect(await f.read('a__b.sealed'), isNull);
      expect(await f.list(), isEmpty);
    });
  });
}

/// A scan made while the phone has no connection.
Future<ScanResult> _offlineSubmit(Rig r, String code) async {
  final was = r.server.offline;
  r.server.offline = true;
  try {
    return await r.repo.submit('s1', code);
  } finally {
    r.server.offline = was;
  }
}
