/// The hint socket of the scanner app (spec 69, 5.3, MA-25).
///
/// The server only says "ask for the changes of session X" on this socket;
/// the data itself always comes from the changes route by cursor. So the
/// phone NEVER sends anything on it (a message from the phone closes the
/// socket with 1008), and the 30-second changes poll of the scan screen stays
/// as the fallback for every moment the socket is down.
///
/// One socket per open screen group: [retain] when a screen that wants hints
/// opens, [release] when it closes. The socket opens on the first retain and
/// closes with the last release. A socket that dies is opened again with a
/// growing pause (1 s, 2 s, ... 30 s, reset once a connection held for a
/// minute), and the changes are asked once after every reconnect.
library;

import 'dart:async';
import 'dart:convert';

import 'package:web_socket_channel/web_socket_channel.dart';

import 'api_client.dart';
import 'api_exception.dart';
import 'scanner_models.dart' show kPassClosed;

/// Opens the socket at [uri]; the real one is [connectWebSocket].
typedef SocketFactory = Future<WebSocketChannel> Function(Uri uri);

/// The real factory: `WebSocketChannel.connect`, resolved once the upgrade
/// is done. A refused upgrade throws.
Future<WebSocketChannel> connectWebSocket(Uri uri) async {
  final c = WebSocketChannel.connect(uri);
  await c.ready;
  return c;
}

const kSocketTicketPath = '/v1/scanner-app/ws-ticket';
const kSocketPath = '/v1/scanner-app/ws';

/// Close codes of the server (5.3).
const kCloseRevoked = 4401;
const kClosePassClosed = 4403;

class ScannerSocketClient {
  ScannerSocketClient({
    required this.client,
    required this.onChanges,
    required this.onResync,
    required this.onPassClosed,
    SocketFactory? connect,
    Future<void> Function(Duration)? delay,
    DateTime Function()? now,
    this.minPause = const Duration(seconds: 1),
    this.maxPause = const Duration(seconds: 30),
    this.stableAfter = const Duration(minutes: 1),
  })  : _connect = connect ?? connectWebSocket,
        _delay = delay,
        _now = now ?? DateTime.now;

  final ApiClient client;

  /// "Ask for the changes of [sessionId]" for [org].
  final Future<void> Function(String org, String sessionId) onChanges;

  /// The socket is back after a loss: ask for the changes of what is open.
  final Future<void> Function(String org) onResync;

  /// The server closed the pass of [org] (message or close code): same
  /// handling as a 403 `scanner_app.pass_closed`.
  final Future<void> Function(String org) onPassClosed;

  final SocketFactory _connect;
  final Future<void> Function(Duration)? _delay;
  final DateTime Function() _now;
  final Duration minPause;
  final Duration maxPause;

  /// A connection that held this long resets the pause to [minPause].
  final Duration stableAfter;

  int _users = 0;
  int _run = 0;
  WebSocketChannel? _channel;
  bool _disposed = false;

  /// How many connections were opened (for tests).
  int connections = 0;

  bool get active => _users > 0;

  /// A screen that wants hints is open.
  void retain() {
    if (_disposed) return;
    _users++;
    if (_users == 1) {
      final run = ++_run;
      unawaited(_loop(run));
    }
  }

  void release() {
    if (_users == 0) return;
    _users--;
    if (_users == 0) _stop();
  }

  void dispose() {
    _disposed = true;
    _users = 0;
    _stop();
  }

  Timer? _timer;
  Completer<void>? _sleeping;

  /// A pause that [_stop] cuts short (no timer outlives the screens).
  Future<void> _sleep(Duration d) {
    final custom = _delay;
    if (custom != null) return custom(d);
    final c = Completer<void>();
    _sleeping = c;
    _timer = Timer(d, () {
      if (!c.isCompleted) c.complete();
    });
    return c.future;
  }

  void _stop() {
    _run++;
    _timer?.cancel();
    _timer = null;
    final sleeping = _sleeping;
    _sleeping = null;
    if (sleeping != null && !sleeping.isCompleted) sleeping.complete();
    final c = _channel;
    _channel = null;
    if (c != null) unawaited(_closeQuietly(c));
  }

  Future<void> _closeQuietly(WebSocketChannel c) async {
    try {
      await c.sink.close();
    } catch (_) {
      // already gone
    }
  }

  Uri _uri(String ticket) {
    final base = Uri.parse(client.baseUrl);
    return Uri(
      scheme: base.scheme == 'http' ? 'ws' : 'wss',
      host: base.host,
      port: base.hasPort ? base.port : null,
      path: '${base.path.endsWith('/') ? base.path.substring(0, base.path.length - 1) : base.path}$kSocketPath',
      queryParameters: {'ticket': ticket},
    );
  }

  bool _live(int run) => run == _run && !_disposed;

  Future<void> _loop(int run) async {
    var pause = minPause;
    var reconnecting = false;
    while (_live(run)) {
      final org = client.state.selected;
      if (org == null) return; // nothing paired: the next screen retains again
      Duration? wait;
      try {
        final body = await client.authed('POST', kSocketTicketPath, orgId: org);
        final ticket = body['ticket'];
        if (ticket is! String || ticket.isEmpty) {
          throw const BadResponseException('no socket ticket');
        }
        if (!_live(run)) return;
        final channel = await _connect(_uri(ticket));
        if (!_live(run)) {
          await _closeQuietly(channel);
          return;
        }
        _channel = channel;
        connections++;
        final since = _now();
        if (reconnecting) unawaited(_guard(() => onResync(org)));
        final end = await _listen(run, org, channel);
        if (identical(_channel, channel)) _channel = null;
        if (end == _End.stop) return;
        if (_now().difference(since) >= stableAfter) pause = minPause;
      } on DeviceRevokedException {
        return; // the client erased the tokens; nothing to reconnect to
      } on NotPairedException {
        return;
      } on ApiException catch (e) {
        if (e.status == 403 && e.code == kPassClosed) {
          await _guard(() => onPassClosed(org));
          return;
        }
        // 429: the server says how long; anything else grows the pause
        wait = e.status == 429 ? e.retryAfter : null;
      } catch (_) {
        // no network, a refused upgrade, a broken answer: try again
      }
      if (!_live(run)) return;
      reconnecting = true;
      final d = wait ?? pause;
      if (wait == null) {
        pause = pause * 2 > maxPause ? maxPause : pause * 2;
      }
      await _sleep(d);
    }
  }

  Future<void> _guard(Future<void> Function() f) async {
    try {
      await f();
    } catch (_) {
      // a handler's failure never ends the socket
    }
  }

  /// Reads the socket until it ends. [_End.stop]: nothing to reconnect to.
  Future<_End> _listen(int run, String org, WebSocketChannel channel) async {
    var end = _End.again;
    final done = Completer<void>();
    final sub = channel.stream.listen((data) {
      if (!_live(run) || data is! String) return;
      final Object? m;
      try {
        m = jsonDecode(data);
      } catch (_) {
        return;
      }
      if (m is! Map) return;
      switch (m['type']) {
        case 'changes':
          final sid = m['session_id'];
          if (sid is String && sid.isNotEmpty) {
            unawaited(_guard(() => onChanges(org, sid)));
          }
        case 'revoked':
          end = _End.stop;
          unawaited(_revoked(org));
        case 'pass_closed':
          end = _End.stop;
          unawaited(_guard(() => onPassClosed(org)));
        default:
          break; // ping and anything unknown
      }
    }, onError: (Object _) {
      if (!done.isCompleted) done.complete();
    }, onDone: () {
      if (!done.isCompleted) done.complete();
    }, cancelOnError: true);
    await done.future;
    await sub.cancel();
    if (end == _End.again) {
      final code = channel.closeCode;
      if (code == kCloseRevoked) {
        end = _End.stop;
        await _revoked(org);
      } else if (code == kClosePassClosed) {
        end = _End.stop;
        await _guard(() => onPassClosed(org));
      }
    }
    return _live(run) ? end : _End.stop;
  }

  Future<void> _revoked(String org) async {
    try {
      await client.deviceRevoked(org);
    } catch (_) {
      // erasing never throws further
    }
  }
}

enum _End { again, stop }
