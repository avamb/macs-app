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

import 'package:flutter/widgets.dart';
import 'package:web_socket_channel/web_socket_channel.dart';

import '../diagnostics/diag_log.dart';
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

/// The socket's address for [baseUrl]: plain `ws` only for a development
/// server on this machine, `wss` for everything else.
Uri socketUri(String baseUrl, String ticket) {
  final base = Uri.parse(baseUrl);
  const local = {'localhost', '127.0.0.1', '10.0.2.2'};
  final root = base.path.endsWith('/')
      ? base.path.substring(0, base.path.length - 1)
      : base.path;
  return Uri(
    scheme: base.scheme == 'http' && local.contains(base.host) ? 'ws' : 'wss',
    host: base.host,
    port: base.hasPort ? base.port : null,
    path: '$root$kSocketPath',
    queryParameters: {'ticket': ticket},
  );
}

const kSocketTicketPath = '/v1/scanner-app/ws-ticket';
const kSocketPath = '/v1/scanner-app/ws';

/// Close codes of the server (5.3).
const kCloseRevoked = 4401;
const kClosePassClosed = 4403;

class ScannerSocketClient with WidgetsBindingObserver {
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
    this.silenceLimit = const Duration(seconds: 60),
  })  : _connect = connect ?? connectWebSocket,
        _delay = delay,
        _now = now ?? DateTime.now {
    // an organization erased (disconnect, revocation) takes its socket down;
    // the one now in use, if any, gets its own
    _removeErased = client.addErasedListener((org) {
      if (_terminalOrg == org) _terminalOrg = null;
      scheduleMicrotask(refresh);
    });
  }

  late final void Function() _removeErased;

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

  /// The server pings every 25 s: this long without any message and the
  /// socket is taken for dead and opened again.
  final Duration silenceLimit;

  int _users = 0;
  int _run = 0;
  WebSocketChannel? _channel;
  bool _disposed = false;

  /// The organization the running loop belongs to, and whether it runs.
  String? _org;
  bool _running = false;

  /// An organization whose pass is closed: no new socket for it until it is
  /// erased or another organization is in use.
  String? _terminalOrg;

  /// The app is in the background: no socket.
  bool _background = false;

  /// How many connections were opened (for tests).
  int connections = 0;

  bool get active => _users > 0;

  /// A screen that wants hints is open.
  void retain() {
    if (_disposed) return;
    _users++;
    if (_users == 1) _start();
  }

  void _start({bool resync = false}) {
    if (_disposed || _users == 0 || _background) return;
    final org = client.state.selected;
    if (org == null || org == _terminalOrg) {
      _org = null;
      _running = false;
      return;
    }
    _org = org;
    _running = true;
    final run = ++_run;
    unawaited(() async {
      try {
        await _loop(run, org, resync);
      } finally {
        if (run == _run) _running = false;
      }
    }());
  }

  /// The organization in use may have changed (or the socket ended for
  /// good): a socket of another organization closes and one for the
  /// current organization opens.
  void refresh() {
    if (_disposed || _users == 0 || _background) return;
    final sel = client.state.selected;
    if (_running && _org == sel) return;
    if (!_running && sel == null) return;
    _stop();
    _start();
  }

  /// The pass of the organization in use is open again: it may get a socket.
  void passReopened() {
    _terminalOrg = null;
    refresh();
  }

  /// The app went to the background: the socket closes. Back in front it
  /// opens at once and the changes are asked once.
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    final away = state == AppLifecycleState.paused ||
        state == AppLifecycleState.hidden ||
        state == AppLifecycleState.detached;
    if (away && !_background) {
      _background = true;
      _stop();
    } else if (state == AppLifecycleState.resumed && _background) {
      _background = false;
      _start(resync: true);
    }
  }

  void release() {
    if (_users == 0) return;
    _users--;
    if (_users == 0) _stop();
  }

  void dispose() {
    _removeErased();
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
    _running = false;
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

  bool _live(int run) => run == _run && !_disposed;

  Future<void> _loop(int run, String org, bool resync) async {
    var pause = minPause;
    var reconnecting = resync;
    while (_live(run)) {
      if (!client.state.orgs.containsKey(org)) return; // unpaired
      Duration? wait;
      try {
        final body = await client.authed('POST', kSocketTicketPath, orgId: org);
        final ticket = body['ticket'];
        if (ticket is! String || ticket.isEmpty) {
          throw const BadResponseException('no socket ticket');
        }
        if (!_live(run)) return;
        final channel = await _connect(socketUri(client.baseUrl, ticket));
        if (!_live(run)) {
          await _closeQuietly(channel);
          return;
        }
        _channel = channel;
        connections++;
        DiagLog.instance.add('socket', 'connected');
        final since = _now();
        if (reconnecting) {
          reconnecting = false;
          unawaited(_guard(() => onResync(org)));
        }
        final end = await _listen(run, org, channel);
        DiagLog.instance.add('socket',
            end == _End.stop ? 'closed for good' : 'closed, will reconnect');
        if (identical(_channel, channel)) _channel = null;
        if (end == _End.stop) return;
        if (_now().difference(since) >= stableAfter) pause = minPause;
      } on DeviceRevokedException {
        return; // the client erased the tokens; nothing to reconnect to
      } on NotPairedException {
        return;
      } on ApiException catch (e) {
        if (e.status == 403 && e.code == kPassClosed) {
          _terminalOrg = org;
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
      DiagLog.instance.add('socket', 'retry in ${d.inSeconds}s');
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
    Timer? watch;
    void arm() {
      watch?.cancel();
      watch = Timer(silenceLimit, () {
        // nothing, not even a ping: the socket is dead
        unawaited(_closeQuietly(channel));
        if (!done.isCompleted) done.complete();
      });
    }

    arm();
    final sub = channel.stream.listen((data) {
      if (!_live(run)) return;
      arm();
      if (data is! String) return;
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
          _terminalOrg = org;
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
    watch?.cancel();
    await sub.cancel();
    if (end == _End.again) {
      final code = channel.closeCode;
      if (code == kCloseRevoked) {
        end = _End.stop;
        await _revoked(org);
      } else if (code == kClosePassClosed) {
        end = _End.stop;
        _terminalOrg = org;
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
