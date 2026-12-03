import 'dart:async';
import 'dart:convert';

import 'package:arenasoldout_macs/api/scanner_socket.dart';
import 'package:flutter/widgets.dart' show AppLifecycleState;
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
// ignore: depend_on_referenced_packages
import 'package:stream_channel/stream_channel.dart';
import 'package:web_socket_channel/web_socket_channel.dart';

import 'offline_test.dart' show Rig, tk;

class _Sink implements WebSocketSink {
  final added = <Object?>[];
  bool closed = false;

  @override
  void add(Object? data) => added.add(data);
  @override
  void addError(Object error, [StackTrace? stackTrace]) => added.add(error);
  @override
  Future<void> addStream(Stream<Object?> stream) async {
    await for (final e in stream) {
      added.add(e);
    }
  }

  @override
  Future<void> close([int? closeCode, String? closeReason]) async {
    closed = true;
  }

  @override
  Future<void> get done async {}
}

/// A socket the test drives by hand. It has no way to be written to except
/// through [sink], whose writes are recorded: the phone must make none.
class _Socket extends StreamChannelMixin<dynamic> implements WebSocketChannel {
  final ctrl = StreamController<dynamic>();
  final _sink = _Sink();
  int? _code;

  @override
  Stream<dynamic> get stream => ctrl.stream;
  @override
  WebSocketSink get sink => _sink;
  @override
  int? get closeCode => _code;
  @override
  String? get closeReason => null;
  @override
  String? get protocol => null;
  @override
  Future<void> get ready async {}

  List<Object?> get sent => _sink.added;
  bool get closedByPhone => _sink.closed;

  void say(Map<String, dynamic> m) => ctrl.add(jsonEncode(m));
  void hint(String session) => say({'type': 'changes', 'session_id': session});
  Future<void> end([int? code]) {
    _code = code;
    return ctrl.close();
  }
}

class _Harness {
  _Harness({Duration silence = const Duration(minutes: 5)}) {
    rig = Rig();
    rig.server.extra = (req) async {
      if (req.url.path.endsWith('/changes') && gate != null) {
        final g = gate!;
        gate = null;
        await g.future;
      }
      if (req.url.path == kSocketTicketPath) {
        bearers.add(req.headers['Authorization']);
        tickets++;
        if (ticketErrors.isNotEmpty) return ticketErrors.removeAt(0);
        return http.Response(
            jsonEncode({
              'ticket': 'T$tickets',
              'expires_in_seconds': 30,
            }),
            200,
            headers: {'content-type': 'application/json'});
      }
      return null;
    };
    socket = ScannerSocketClient(
      client: rig.client,
      connect: (uri) async {
        uris.add(uri);
        if (script.isNotEmpty) {
          final next = script.removeAt(0);
          if (next is _Socket) {
            sockets.add(next);
            return next;
          }
          throw next;
        }
        await Completer<void>().future; // parked: nothing more to connect
        throw StateError('unreachable');
      },
      delay: (d) async {
        delays.add(d);
        await Future<void>.delayed(Duration.zero);
      },
      now: () => clock,
      silenceLimit: silence,
      onChanges: (org, sid) async {
        await rig.engine.changesHint(org, sid);
      },
      onResync: (org) async => resyncs++,
      onPassClosed: (org) async => passClosed.add(org),
    );
  }

  late final Rig rig;
  late final ScannerSocketClient socket;
  final uris = <Uri>[];
  final sockets = <_Socket>[];
  final delays = <Duration>[];
  final passClosed = <String>[];
  final ticketErrors = <http.Response>[];
  final bearers = <String?>[];

  /// Holds the next changes answer until completed.
  Completer<void>? gate;

  /// What the next connects do: a [_Socket] to hand out, or an error.
  final script = <Object>[];
  int tickets = 0;
  int resyncs = 0;
  DateTime clock = DateTime.utc(2026, 12, 5, 17);

  int get changesRequests => rig.server.where('/changes').length;

  Future<void> until(bool Function() cond) async {
    for (var i = 0; i < 400 && !cond(); i++) {
      await Future<void>.delayed(const Duration(milliseconds: 5));
    }
    expect(cond(), isTrue, reason: 'condition not reached');
  }

  Future<void> start() async {
    await rig.ready(tickets: [tk('t1'), tk('t2')]);
    // the scan screen of s1 is open
    await rig.engine.attach('o1', 's1');
    await rig.engine.idle;
  }

  Future<void> close() async {
    socket.dispose();
    for (final s in sockets) {
      if (!s.ctrl.isClosed) await s.ctrl.close();
    }
    await rig.close();
  }
}

void main() {
  test('a ticket is fetched, the socket opens on wss with it, nothing is sent',
      () async {
    final h = _Harness();
    final s = _Socket();
    h.script.add(s);
    await h.start();
    h.socket.retain();
    await h.until(() => h.sockets.length == 1);
    expect(
        h.uris.single.toString(), 'wss://api.test/v1/scanner-app/ws?ticket=T1');
    s.say({'type': 'ping'});
    s.say({'type': 'who_knows'});
    await Future<void>.delayed(const Duration(milliseconds: 20));
    expect(s.sent, isEmpty);
    expect(s.closedByPhone, isFalse);
    h.socket.release();
    await h.until(() => s.closedByPhone);
    expect(s.sent, isEmpty);
    await h.close();
  });

  test('a changes hint asks the changes of that session once', () async {
    final h = _Harness();
    final s = _Socket();
    h.script.add(s);
    await h.start();
    // a gap longer than the attach gap: the next sync is a real request
    h.rig.phone = h.rig.phone.add(const Duration(minutes: 1));
    final before = h.changesRequests;
    h.socket.retain();
    await h.until(() => h.sockets.length == 1);
    s.hint('s1');
    await h.until(() => h.changesRequests > before);
    await Future<void>.delayed(const Duration(milliseconds: 30));
    expect(h.changesRequests, before + 1);
    expect(s.sent, isEmpty);
    await h.close();
  });

  test('M2: a hint during a running sync runs exactly one more', () async {
    final h = _Harness();
    final s = _Socket();
    h.script.add(s);
    await h.start();
    h.rig.phone = h.rig.phone.add(const Duration(minutes: 1));
    final before = h.changesRequests;
    h.socket.retain();
    await h.until(() => h.sockets.length == 1);
    h.gate = Completer<void>();
    final gate = h.gate!;
    unawaited(h.rig.engine.syncSession('o1', 's1'));
    await h.until(() => h.changesRequests == before + 1);
    s.hint('s1');
    s.hint('s1'); // one more run, not two
    await Future<void>.delayed(const Duration(milliseconds: 20));
    gate.complete();
    await h.until(() => h.changesRequests == before + 2);
    await Future<void>.delayed(const Duration(milliseconds: 40));
    expect(h.changesRequests, before + 2);
    await h.close();
  });

  test('a hint for a screen that closed syncs nothing', () async {
    final h = _Harness();
    final s = _Socket();
    h.script.add(s);
    await h.start();
    h.rig.phone = h.rig.phone.add(const Duration(minutes: 1));
    h.socket.retain();
    await h.until(() => h.sockets.length == 1);
    h.rig.engine.detach('o1', 's1');
    final before = h.changesRequests;
    s.hint('s1');
    await Future<void>.delayed(const Duration(milliseconds: 40));
    expect(h.changesRequests, before);
    await h.close();
  });

  test('M3: a socket that goes silent is dropped and opened again', () async {
    final h = _Harness(silence: const Duration(milliseconds: 80));
    final a = _Socket(), b = _Socket();
    h.script.addAll([a, b]);
    await h.start();
    h.socket.retain();
    await h.until(() => h.sockets.length == 2);
    expect(a.closedByPhone, isTrue);
    expect(h.delays, [const Duration(seconds: 1)]);
    expect(h.resyncs, 1);
    await h.close();
  });

  test('a hint for a session that is not open downloads nothing', () async {
    final h = _Harness();
    final s = _Socket();
    h.script.add(s);
    await h.start();
    final requests = h.rig.server.requests.length;
    h.socket.retain();
    await h.until(() => h.sockets.length == 1);
    final afterTicket = h.rig.server.requests.length;
    expect(afterTicket, requests + 1); // only the ticket
    s.hint('other-session');
    await Future<void>.delayed(const Duration(milliseconds: 30));
    expect(h.rig.server.requests.length, afterTicket);
    await h.close();
  });

  test('revoked message: the device is wiped and nothing reconnects', () async {
    final h = _Harness();
    final s = _Socket();
    h.script.add(s);
    await h.start();
    h.socket.retain();
    await h.until(() => h.sockets.length == 1);
    expect(h.rig.client.state.orgs, isNotEmpty);
    s.say({'type': 'revoked'});
    await s.end(kCloseRevoked);
    await h.until(() => h.rig.client.state.orgs.isEmpty);
    await Future<void>.delayed(const Duration(milliseconds: 30));
    expect(h.uris, hasLength(1));
    expect(h.delays, isEmpty);
    await h.close();
  });

  test('close code 4401 alone is a revocation too', () async {
    final h = _Harness();
    final s = _Socket();
    h.script.add(s);
    await h.start();
    h.socket.retain();
    await h.until(() => h.sockets.length == 1);
    await s.end(kCloseRevoked);
    await h.until(() => h.rig.client.state.orgs.isEmpty);
    expect(h.uris, hasLength(1));
    await h.close();
  });

  test('pass_closed message and close code 4403: handled once, no reconnect',
      () async {
    final h = _Harness();
    final s = _Socket();
    h.script.add(s);
    await h.start();
    h.socket.retain();
    await h.until(() => h.sockets.length == 1);
    s.say({'type': 'pass_closed'});
    await s.end(kClosePassClosed);
    await h.until(() => h.passClosed.isNotEmpty);
    await Future<void>.delayed(const Duration(milliseconds: 30));
    expect(h.passClosed, ['o1']);
    expect(h.uris, hasLength(1));
    expect(h.delays, isEmpty);
    await h.close();
  });

  test('close code 4403 without the message is the same', () async {
    final h = _Harness();
    final s = _Socket();
    h.script.add(s);
    await h.start();
    h.socket.retain();
    await h.until(() => h.sockets.length == 1);
    await s.end(kClosePassClosed);
    await h.until(() => h.passClosed.isNotEmpty);
    expect(h.passClosed, ['o1']);
    expect(h.uris, hasLength(1));
    await h.close();
  });

  test(
      'other closes and errors reconnect with a growing pause, resync once '
      'per reconnect, and a stable minute resets the pause', () async {
    final h = _Harness();
    final a = _Socket(), b = _Socket(), c = _Socket(), d = _Socket();
    final e = _Socket();
    h.script.addAll([a, b, c, 'no network', d, e]);
    await h.start();
    h.socket.retain();
    await h.until(() => h.sockets.length == 1);
    expect(h.resyncs, 0, reason: 'the first connection is not a reconnect');

    await a.end(4409); // another socket of this device took over
    await h.until(() => h.sockets.length == 2);
    expect(h.delays, [const Duration(seconds: 1)]);
    expect(h.resyncs, 1);

    await b.end(1013);
    await h.until(() => h.sockets.length == 3);
    expect(h.delays.last, const Duration(seconds: 2));
    expect(h.resyncs, 2);

    c.ctrl.addError(StateError('boom'));
    // the connect that follows fails (script: 'no network'), then d opens
    await h.until(() => h.sockets.length == 4);
    expect(h.delays.sublist(2), [
      const Duration(seconds: 4),
      const Duration(seconds: 8),
    ]);

    // d held for more than a minute: the next pause is 1 s again
    h.clock = h.clock.add(const Duration(minutes: 2));
    await d.end(1008);
    await h.until(() => h.sockets.length == 5);
    expect(h.delays.last, const Duration(seconds: 1));
    for (final s in h.sockets) {
      expect(s.sent, isEmpty);
    }
    await h.close();
  });

  test('the pause stops growing at 30 seconds', () async {
    final h = _Harness();
    for (var i = 0; i < 8; i++) {
      h.script.add('down');
    }
    await h.start();
    h.socket.retain();
    await h.until(() => h.delays.length >= 8);
    expect(h.delays.take(8).map((d) => d.inSeconds).toList(),
        [1, 2, 4, 8, 16, 30, 30, 30]);
    await h.close();
  });

  test('429 on the ticket waits Retry-After, then connects', () async {
    final h = _Harness();
    final s = _Socket();
    h.ticketErrors.add(http.Response(
        jsonEncode({
          'error': {'code': 'scanner_app.too_many_ws_tickets', 'message': ''}
        }),
        429,
        headers: {'content-type': 'application/json', 'retry-after': '30'}));
    h.script.add(s);
    await h.start();
    h.socket.retain();
    await h.until(() => h.sockets.length == 1);
    expect(h.delays, [const Duration(seconds: 30)]);
    expect(h.tickets, 2);
    await h.close();
  });

  test('a closed pass answered on the ticket stops the socket', () async {
    final h = _Harness();
    h.ticketErrors.add(h.rig.server.error(403, 'scanner_app.pass_closed'));
    await h.start();
    h.socket.retain();
    await h.until(() => h.passClosed.isNotEmpty);
    await Future<void>.delayed(const Duration(milliseconds: 30));
    expect(h.tickets, 1);
    expect(h.uris, isEmpty);
    await h.close();
  });

  Future<void> pairSecond(_Harness h) => h.rig.client.addDevice({
        'access_token': 'a2',
        'access_expires_at':
            h.rig.phone.add(const Duration(days: 3)).toIso8601String(),
        'refresh_token': 'r2',
        'me': {
          'organization': {'id': 'o2', 'name': 'Two'},
          'device': {'id': 'd2'},
          'kind': 'organizer',
        },
      });

  test(
      'M4: switching organization moves the socket; an unpaired '
      'organization\'s socket closes', () async {
    final h = _Harness();
    final a = _Socket(), b = _Socket();
    h.script.addAll([a, b, _Socket()]);
    await h.start();
    h.socket.retain();
    await h.until(() => h.sockets.length == 1);
    await pairSecond(h); // o2 is selected now
    h.socket.refresh();
    await h.until(() => h.sockets.length == 2);
    expect(a.closedByPhone, isTrue);
    expect(h.bearers, ['Bearer a', 'Bearer a2']);
    // nothing moves while the organization stays the same
    h.socket.refresh();
    await Future<void>.delayed(const Duration(milliseconds: 30));
    expect(h.sockets, hasLength(2));
    // o2 is erased: its socket closes, o1 is not selected, so none opens
    await h.rig.client.forget('o2');
    await h.until(() => b.closedByPhone);
    await Future<void>.delayed(const Duration(milliseconds: 30));
    expect(h.sockets, hasLength(2));
    // o1 selected again: a socket for it opens
    await h.rig.client.selectOrganization('o1');
    h.socket.refresh();
    await h.until(() => h.sockets.length == 3);
    await h.close();
  });

  test(
      'M5: after a revocation the socket restarts when a device is paired '
      'again, but a closed pass does not restart by itself', () async {
    final h = _Harness();
    final a = _Socket(), b = _Socket();
    h.script.addAll([a, b]);
    await h.start();
    h.socket.retain();
    await h.until(() => h.sockets.length == 1);
    a.say({'type': 'revoked'});
    await a.end(kCloseRevoked);
    await h.until(() => h.rig.client.state.orgs.isEmpty);
    await Future<void>.delayed(const Duration(milliseconds: 30));
    expect(h.sockets, hasLength(1));
    await pairSecond(h);
    h.socket.refresh();
    await h.until(() => h.sockets.length == 2);
    expect(h.bearers.last, 'Bearer a2');
    // the pass of o2 closes: refreshes alone never open a socket for it
    b.say({'type': 'pass_closed'});
    await b.end(kClosePassClosed);
    await h.until(() => h.passClosed.contains('o2'));
    final tickets = h.tickets;
    h.socket.refresh();
    h.socket.refresh();
    await Future<void>.delayed(const Duration(milliseconds: 30));
    expect(h.tickets, tickets);
    await h.close();
  });

  test(
      'M6: the socket closes in the background and opens at once on '
      'resume, with one sync', () async {
    final h = _Harness();
    final a = _Socket(), b = _Socket();
    h.script.addAll([a, b]);
    await h.start();
    h.socket.retain();
    await h.until(() => h.sockets.length == 1);
    h.socket.didChangeAppLifecycleState(AppLifecycleState.inactive);
    await Future<void>.delayed(const Duration(milliseconds: 20));
    expect(a.closedByPhone, isFalse, reason: 'inactive is not background');
    h.socket.didChangeAppLifecycleState(AppLifecycleState.paused);
    await h.until(() => a.closedByPhone);
    expect(h.resyncs, 0);
    h.socket.didChangeAppLifecycleState(AppLifecycleState.resumed);
    await h.until(() => h.sockets.length == 2);
    await h.until(() => h.resyncs == 1);
    expect(h.delays, isEmpty);
    await h.close();
  });

  test('a closed pass gets a socket again once the pass is open', () async {
    final h = _Harness();
    final a = _Socket(), b = _Socket();
    h.script.addAll([a, b]);
    await h.start();
    h.socket.retain();
    await h.until(() => h.sockets.length == 1);
    a.say({'type': 'pass_closed'});
    await a.end(kClosePassClosed);
    await h.until(() => h.passClosed.isNotEmpty);
    h.socket.refresh();
    await Future<void>.delayed(const Duration(milliseconds: 30));
    expect(h.sockets, hasLength(1));
    h.socket.passReopened();
    await h.until(() => h.sockets.length == 2);
    await h.close();
  });

  test('a quick close and reopen of a session keeps it followed', () async {
    final h = _Harness();
    final s = _Socket();
    h.script.add(s);
    await h.start();
    h.rig.phone = h.rig.phone.add(const Duration(minutes: 1));
    h.socket.retain();
    await h.until(() => h.sockets.length == 1);
    h.rig.repo.retainSession('s1'); // the old screen
    h.rig.repo.retainSession('s1'); // the new one opens first
    h.rig.repo.detachSession('s1'); // the old one closes
    var before = h.changesRequests;
    s.hint('s1');
    await h.until(() => h.changesRequests > before);
    h.rig.repo.detachSession('s1'); // the last one closes
    h.rig.phone = h.rig.phone.add(const Duration(minutes: 1));
    before = h.changesRequests;
    s.hint('s1');
    await Future<void>.delayed(const Duration(milliseconds: 40));
    expect(h.changesRequests, before);
    await h.close();
  });

  test('plain ws only for a local development server', () {
    expect(socketUri('https://api.test', 'T').toString(),
        'wss://api.test/v1/scanner-app/ws?ticket=T');
    expect(socketUri('http://api.test', 'T').scheme, 'wss');
    expect(socketUri('http://localhost:8080', 'T').toString(),
        'ws://localhost:8080/v1/scanner-app/ws?ticket=T');
    expect(socketUri('http://10.0.2.2:8080', 'T').scheme, 'ws');
    expect(socketUri('http://127.0.0.1:8080', 'T').scheme, 'ws');
  });

  test('release with nobody left closes the socket and ends the loop',
      () async {
    final h = _Harness();
    final s = _Socket();
    h.script.addAll([s, _Socket()]);
    await h.start();
    h.socket.retain();
    h.socket.retain(); // two screens
    await h.until(() => h.sockets.length == 1);
    h.socket.release();
    await Future<void>.delayed(const Duration(milliseconds: 20));
    expect(s.closedByPhone, isFalse, reason: 'one screen is still open');
    h.socket.release();
    await h.until(() => s.closedByPhone);
    await s.end(1000);
    await Future<void>.delayed(const Duration(milliseconds: 30));
    expect(h.uris, hasLength(1), reason: 'closed by the phone: no reconnect');
    await h.close();
  });
}
