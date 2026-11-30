/// HTTP client of the Arena API for the scanner app (spec 69, appendix A).
///
/// Holds the token sets, refreshes the access token ahead of time and once
/// after a 401, lets simultaneous requests share ONE refresh, and tells the
/// app when the server no longer accepts this device.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:http/http.dart' as http;

import '../diagnostics/diag_log.dart';
import 'api_exception.dart';
import 'token_store.dart';

const kDefaultApiBaseUrl = 'https://api.arenasoldout.com';

/// `--dart-define=API_BASE_URL=...`; the production API by default.
const String kApiBaseUrl =
    String.fromEnvironment('API_BASE_URL', defaultValue: kDefaultApiBaseUrl);

/// A 2xx answer that is not what the contract promises (a field is missing
/// or has the wrong type, the body is not JSON). Nothing is stored from it.
class BadResponseException implements Exception {
  const BadResponseException([this.reason = '']);
  final String reason;

  @override
  String toString() => 'BadResponseException($reason)';
}

/// The phone holds no tokens for [orgId] (never paired, or disconnected by
/// the person). Not a revocation: nothing is shown about it.
class NotPairedException implements Exception {
  const NotPairedException(this.orgId);
  final String orgId;

  @override
  String toString() => 'NotPairedException($orgId)';
}

/// The server revoked this device for one organization (its tokens are
/// already erased).
class RevokedEvent {
  const RevokedEvent(this.orgId, this.orgName, {required this.wasSelected});
  final String orgId;
  final String orgName;

  /// It was the organization in use; the app must go to the pairing screen.
  final bool wasSelected;
}

/// One paired organization, for choosing between them.
class PairedOrg {
  const PairedOrg(this.id, this.name);
  final String id;
  final String name;
}

class _Backoff {
  const _Backoff(this.failures, this.until, this.error);
  final int failures;
  final DateTime until;
  final Object error;
}

class ApiClient {
  ApiClient({
    required this.baseUrl,
    required http.Client http,
    required TokenStore store,
    DateTime Function()? now,
    this.timeout = const Duration(seconds: 15),
    this.refreshLeeway = const Duration(minutes: 5),
    this.storeTimeout = const Duration(seconds: 5),
    this.writeAttempts = 3,
    this.writeRetryDelay = const Duration(milliseconds: 200),
    this.refreshBackoffBase = const Duration(seconds: 2),
    this.refreshBackoffMax = const Duration(minutes: 2),
    this.unpairTimeout = const Duration(seconds: 10),
  })  : _http = http,
        _store = store,
        _now = now ?? DateTime.now;

  final String baseUrl;

  /// For a whole request: connecting, sending and reading the body.
  final Duration timeout;

  /// The access token is renewed when it has less than this left.
  final Duration refreshLeeway;

  /// For one read or write of the secure storage.
  final Duration storeTimeout;

  /// A failed write is tried this many times in a row; after that the
  /// tokens keep working from memory and the write is tried again later.
  final int writeAttempts;
  final Duration writeRetryDelay;

  /// After a failed renewal the next one waits base, 2×base, 4×base … max.
  final Duration refreshBackoffBase;
  final Duration refreshBackoffMax;

  /// "Disconnect this phone" waits for the server at most this long.
  final Duration unpairTimeout;

  final http.Client _http;
  final TokenStore _store;
  final DateTime Function() _now;

  static const _channel = 'scanner_app';
  static const refreshPath = '/v1/scanner-app/token/refresh';
  static const devicePath = '/v1/scanner-app/device';

  TokenState _state = const TokenState();

  /// The storage was read successfully; until then nothing is written.
  bool _loaded = false;

  /// Memory holds changes the storage does not have yet.
  bool _dirty = false;
  bool _flushQueued = false;

  /// Forgotten while the storage was unreadable: dropped from it on merge.
  final Set<String> _forgottenUnloaded = {};
  Future<void> _writing = Future.value();

  final Map<String, Future<OrgTokens>> _refreshing = {};
  final Map<String, _Backoff> _backoff = {};

  /// Organizations being disconnected by the person: no "revoked" notice.
  final Set<String> _leaving = {};
  bool _closed = false;
  int _pairingSeq = 0;
  final _random = Random();
  final _revoked = StreamController<RevokedEvent>.broadcast();

  /// Organizations whose device the server revoked (tokens already erased).
  Stream<RevokedEvent> get revoked => _revoked.stream;

  /// Reads the stored token sets; call once before use. A storage that
  /// cannot be read leaves the client "not read" ([storageReadable] false):
  /// it works from memory and never writes over the storage until a later
  /// read succeeds.
  Future<void> init() async {
    for (var i = 0; i < writeAttempts; i++) {
      if (await _tryLoad()) return;
      await Future<void>.delayed(writeRetryDelay * (i + 1));
    }
  }

  TokenState get state => _state;
  bool get storageReadable => _loaded;

  /// Memory is ahead of the storage (a write failed and waits for a retry).
  bool get hasUnsavedChanges => _dirty;

  List<PairedOrg> get pairedOrganizations =>
      [for (final t in _state.orgs.values) PairedOrg(t.orgId, t.orgName)];

  // ---- token sets ---------------------------------------------------------

  /// Stores the answer of the code exchange and selects its organization.
  /// Throws [BadResponseException] (and stores nothing) when the answer is
  /// not what the contract promises.
  Future<void> addDevice(Map<String, dynamic> pairResponse) async {
    final OrgTokens tokens;
    try {
      final me = parseMe(pairResponse['me']);
      final org = requireMap(me, 'organization');
      final name = org['name'];
      tokens = OrgTokens(
        orgId: requireString(org, 'id'),
        orgName: name is String ? name : '',
        accessToken: requireString(pairResponse, 'access_token'),
        accessExpiresAt: requireTime(pairResponse, 'access_expires_at'),
        refreshToken: requireString(pairResponse, 'refresh_token'),
        me: me,
        refreshExpiresAt: _optionalTime(pairResponse['refresh_expires_at']),
        pairingId: _newPairingId(),
      );
    } on FormatException catch (e) {
      throw BadResponseException(e.message);
    }
    // Do not write over a storage that was never read: try once more first.
    if (!_loaded) await _tryLoad();
    // A new device identity for an organization already held: nothing
    // remembered for the old one may serve the new one.
    if (_state.orgs.containsKey(tokens.orgId)) _notifyErased(tokens.orgId);
    _backoff.remove(tokens.orgId);
    await _commit(TokenState(
        orgs: {..._state.orgs, tokens.orgId: tokens}, selected: tokens.orgId));
  }

  Future<void> selectOrganization(String orgId) async {
    if (!_state.orgs.containsKey(orgId)) return;
    await _commit(TokenState(orgs: _state.orgs, selected: orgId));
  }

  /// Stores a fresh `me` body. Throws [BadResponseException] for a body
  /// that is not one, or that names another organization.
  Future<void> updateMe(String orgId, Map<String, dynamic> me) async {
    final Map<String, dynamic> parsed;
    try {
      parsed = parseMe(me);
      if (requireString(requireMap(parsed, 'organization'), 'id') != orgId) {
        throw const FormatException('me names another organization');
      }
    } on FormatException catch (e) {
      throw BadResponseException(e.message);
    }
    final t = _state.orgs[orgId];
    if (t == null) return;
    await _commit(TokenState(
        orgs: {..._state.orgs, orgId: t.copyWith(me: parsed)},
        selected: _state.selected));
  }

  /// Erases one organization's tokens (and only its). Local only. When it
  /// was the one in use, none is selected afterwards: the app never moves to
  /// another organization by itself.
  Future<void> forget(String orgId) async {
    if (!_state.orgs.containsKey(orgId)) return;
    _notifyErased(orgId);
    final orgs = {..._state.orgs}..remove(orgId);
    if (!_loaded) _forgottenUnloaded.add(orgId);
    _backoff.remove(orgId);
    await _commit(TokenState(
        orgs: orgs,
        selected: _state.selected == orgId ? null : _state.selected));
  }

  /// "Disconnect this phone": tells the server (bounded by [unpairTimeout])
  /// and erases the local tokens whatever the answer. Never reported as a
  /// revocation, never throws.
  Future<void> unpair(String orgId) async {
    _leaving.add(orgId);
    try {
      await authed('DELETE', devicePath, orgId: orgId).timeout(unpairTimeout);
    } catch (_) {
      // The phone erases its data even when the request did not get through.
    }
    try {
      await forget(orgId);
    } catch (_) {
      // forget never throws; a write that failed is retried later
    } finally {
      _leaving.remove(orgId);
    }
  }

  /// The server told this phone (on the hint socket) that the device is
  /// revoked: the same as a 401 `device_revoked` after a renewal.
  Future<void> deviceRevoked(String orgId) => _revoke(orgId);

  Future<void> _revoke(String orgId) async {
    final t = _state.orgs[orgId];
    if (t == null) return;
    final wasSelected = _state.selected == orgId;
    _notifyErased(orgId);
    final orgs = {..._state.orgs}..remove(orgId);
    if (!_loaded) _forgottenUnloaded.add(orgId);
    _backoff.remove(orgId);
    final written = _commit(
        TokenState(orgs: orgs, selected: wasSelected ? null : _state.selected));
    if (!_leaving.contains(orgId) && !_revoked.isClosed) {
      _revoked.add(RevokedEvent(orgId, t.orgName, wasSelected: wasSelected));
    }
    await written;
  }

  final List<void Function(String orgId)> _erasedListeners = [];

  /// [listener] is told whenever an organization's tokens are erased
  /// (disconnect, forget, revocation), so data kept next to them goes too.
  /// Returns a function that removes the listener.
  void Function() addErasedListener(void Function(String orgId) listener) {
    _erasedListeners.add(listener);
    return () => _erasedListeners.remove(listener);
  }

  void _notifyErased(String orgId) {
    for (final l in List.of(_erasedListeners)) {
      try {
        l(orgId);
      } catch (_) {
        // a listener must never block the erasure
      }
    }
  }

  final List<void Function(bool ok)> _linkListeners = [];

  /// [listener] hears every request: true when the server answered (below
  /// 500), false when it could not be reached or failed. Returns a function
  /// that removes it.
  void Function() addLinkListener(void Function(bool ok) listener) {
    _linkListeners.add(listener);
    return () => _linkListeners.remove(listener);
  }

  bool? _lastLinkOk;

  void _link(bool ok) {
    if (_lastLinkOk != ok) {
      _lastLinkOk = ok;
      DiagLog.instance
          .add('sync', ok ? 'server reachable' : 'server unreachable');
    }
    for (final l in List.of(_linkListeners)) {
      try {
        l(ok);
      } catch (_) {
        // a listener never breaks a request
      }
    }
  }

  String _newPairingId() =>
      '${_now().microsecondsSinceEpoch}-${_pairingSeq++}-${_random.nextInt(1 << 32)}';

  // ---- storage ------------------------------------------------------------

  Future<bool> _tryLoad() async {
    if (_loaded) return true;
    final TokenState stored;
    try {
      stored = await _store.read().timeout(storeTimeout);
    } catch (_) {
      return false;
    }
    if (_loaded) return true;
    // What is in memory (pairings made while the storage was unreadable) wins
    // over what was stored; what was forgotten meanwhile stays forgotten.
    final orgs = <String, OrgTokens>{
      for (final e in stored.orgs.entries)
        if (!_forgottenUnloaded.contains(e.key)) e.key: e.value,
      ..._state.orgs,
    };
    final sel = _state.selected ?? stored.selected;
    _state =
        TokenState(orgs: orgs, selected: orgs.containsKey(sel) ? sel : null);
    _forgottenUnloaded.clear();
    _loaded = true;
    return true;
  }

  /// Changes the state at once and writes it. Never throws: a write that
  /// keeps failing leaves the tokens working from memory, and it is retried
  /// on the next commit or request. Completes once the write is done (or
  /// given up), so a new pair is on disk before anyone else uses it.
  Future<void> _commit(TokenState next) {
    _state = next;
    _dirty = true;
    return _persist();
  }

  Future<void> _persist() {
    _flushQueued = true;
    final f = _writing.then((_) => _flush());
    // the chain itself never stays failed
    _writing = f.then((_) {}, onError: (Object _) {});
    return _writing;
  }

  Future<void> _flush() async {
    _flushQueued = false;
    if (!_dirty) return;
    if (!_loaded && !await _tryLoad()) return;
    for (var attempt = 1; attempt <= writeAttempts; attempt++) {
      final snapshot = _state;
      try {
        await _store.write(snapshot).timeout(storeTimeout);
        if (identical(snapshot, _state)) _dirty = false;
        return;
      } catch (_) {
        if (attempt < writeAttempts) {
          await Future<void>.delayed(writeRetryDelay * attempt);
        }
      }
    }
  }

  void _flushIfDirty() {
    if (_dirty && !_flushQueued && !_closed) unawaited(_persist());
  }

  // ---- requests -----------------------------------------------------------

  /// A call that needs no sign-in (code exchange). Throws
  /// [BadResponseException] when the answer is not a JSON object.
  Future<Map<String, dynamic>> postPublic(
      String path, Map<String, dynamic> body) async {
    final r = await _send('POST', path, body: body);
    return _decodeObject(r);
  }

  /// A call with the bearer token of [orgId] (default: the selected one).
  /// Returns the JSON body, or an empty map for 204.
  Future<Map<String, dynamic>> authed(
    String method,
    String path, {
    Map<String, dynamic>? body,
    String? orgId,
  }) async =>
      _decode(await authedResponse(method, path, body: body, orgId: orgId));

  /// Same sign-in and renewal rules as [authed], but hands back the whole
  /// response (headers too). [headers] are extra request headers; with
  /// `If-None-Match` a 304 comes back as a normal response (empty body).
  Future<http.Response> authedResponse(
    String method,
    String path, {
    Map<String, dynamic>? body,
    String? orgId,
    Map<String, String>? headers,
  }) async {
    _flushIfDirty();
    final org = orgId ?? _state.selected;
    if (org == null || !_state.orgs.containsKey(org)) {
      throw NotPairedException(org ?? '');
    }
    var tokens = _state.orgs[org]!;
    if (tokens.accessExpiresAt.difference(_now()) <= refreshLeeway) {
      try {
        tokens = await _refresh(org);
      } on DeviceRevokedException {
        rethrow;
      } on NotPairedException {
        rethrow;
      } catch (_) {
        // Network, 5xx, 429, a broken answer: the old token still works
        // until it ends, so the request goes with it.
        final still = _state.orgs[org];
        if (still == null) throw NotPairedException(org);
        if (!still.accessExpiresAt.isAfter(_now())) rethrow;
        tokens = still;
      }
    }
    try {
      return await _send(method, path,
          body: body, bearer: tokens.accessToken, headers: headers);
    } on ApiException catch (e) {
      if (e.status != 401) rethrow;
    }
    // 401: take the token somebody else may already have renewed, else renew.
    final latest = _state.orgs[org];
    if (latest == null) throw NotPairedException(org);
    final retryWith =
        latest.accessToken != tokens.accessToken ? latest : await _refresh(org);
    try {
      return await _send(method, path,
          body: body, bearer: retryWith.accessToken, headers: headers);
    } on ApiException catch (e) {
      if (e.status == 401) {
        // A second 401 right after renewing means the device is gone, unless
        // the organization was paired again in the meantime.
        if (_state.orgs[org]?.pairingId != retryWith.pairingId) {
          throw NotPairedException(org);
        }
        await _revoke(org);
        throw DeviceRevokedException(org);
      }
      rethrow;
    }
  }

  /// One refresh per organization at a time; callers share its result.
  Future<OrgTokens> _refresh(String org) {
    final running = _refreshing[org];
    if (running != null) return running;
    final f = _doRefresh(org);
    _refreshing[org] = f;
    f.then((_) {}, onError: (Object _) {}).whenComplete(() {
      if (identical(_refreshing[org], f)) _refreshing.remove(org);
    });
    return f;
  }

  Future<OrgTokens> _doRefresh(String org) async {
    final current = _state.orgs[org];
    if (current == null) throw NotPairedException(org);
    final wait = _backoff[org];
    if (wait != null && _now().isBefore(wait.until)) {
      // the last renewal failed a moment ago: not again at once
      throw wait.error;
    }
    final String access;
    final DateTime expires;
    final String refresh;
    final DateTime? refreshEnds;
    try {
      final json = _decodeObject(await _send('POST', refreshPath,
          body: {'refresh_token': current.refreshToken}));
      access = requireString(json, 'access_token');
      expires = requireTime(json, 'access_expires_at');
      refresh = requireString(json, 'refresh_token');
      refreshEnds = _optionalTime(json['refresh_expires_at']);
    } on ApiException catch (e) {
      // Any 401 on renewal is a revocation; 5xx, 429 and the network leave
      // the tokens alone (A.3).
      if (e.status == 401) {
        final latest = _state.orgs[org];
        if (latest == null) throw NotPairedException(org);
        if (latest.pairingId != current.pairingId) return latest;
        await _revoke(org);
        throw DeviceRevokedException(org);
      }
      _noteFailure(org, e, e.retryAfter);
      rethrow;
    } on FormatException catch (e) {
      final err = BadResponseException(e.message);
      _noteFailure(org, err, null);
      throw err;
    } catch (e) {
      _noteFailure(org, e, null);
      rethrow;
    }
    _backoff.remove(org);
    final latest = _state.orgs[org];
    if (latest == null) throw NotPairedException(org);
    // Paired again while the call was in flight: the new pairing's tokens
    // win, this answer belongs to the old device.
    if (latest.pairingId != current.pairingId) return latest;
    // copy onto the LATEST set, so a `me` stored meanwhile is kept
    final next = latest.copyWith(
        accessToken: access,
        accessExpiresAt: expires,
        refreshToken: refresh,
        refreshExpiresAt: refreshEnds);
    // On disk before the waiting requests use it (A.3).
    await _commit(TokenState(
        orgs: {..._state.orgs, org: next}, selected: _state.selected));
    return next;
  }

  void _noteFailure(String org, Object error, Duration? retryAfter) {
    final n = (_backoff[org]?.failures ?? 0) + 1;
    var delay = refreshBackoffBase * pow(2, min(n - 1, 16)).toInt();
    if (delay > refreshBackoffMax) delay = refreshBackoffMax;
    if (retryAfter != null && retryAfter > delay) delay = retryAfter;
    _backoff[org] = _Backoff(n, _now().add(delay), error);
  }

  Future<http.Response> _send(
    String method,
    String path, {
    Map<String, dynamic>? body,
    String? bearer,
    Map<String, String>? headers,
  }) async {
    if (_closed) throw const NetworkException('client closed');
    final abort = Completer<void>();
    final req = http.AbortableRequest(method, Uri.parse('$baseUrl$path'),
        abortTrigger: abort.future);
    req.headers['Accept'] = 'application/json';
    req.headers['X-Client-Channel'] = _channel;
    if (bearer != null) req.headers['Authorization'] = 'Bearer $bearer';
    if (headers != null) req.headers.addAll(headers);
    if (body != null) {
      req.headers['Content-Type'] = 'application/json';
      req.body = jsonEncode(body);
    }
    final http.Response res;
    final clock = Stopwatch()..start();
    try {
      // one deadline for connecting, the headers AND the body
      res =
          await (() async => http.Response.fromStream(await _http.send(req)))()
              .timeout(timeout);
    } catch (e) {
      DiagLog.instance.http(method, path, null, clock.elapsed);
      _link(false);
      throw NetworkException(e);
    } finally {
      if (!abort.isCompleted) abort.complete();
    }
    _link(res.statusCode < 500);
    if (res.statusCode >= 200 && res.statusCode < 300) {
      DiagLog.instance.http(method, path, res.statusCode, clock.elapsed);
      return res;
    }
    if (res.statusCode == 304 && headers?['If-None-Match'] != null) {
      DiagLog.instance.http(method, path, res.statusCode, clock.elapsed);
      return res;
    }
    final failure = _errorOf(res);
    DiagLog.instance.http(method, path, res.statusCode, clock.elapsed,
        errorCode: failure.code);
    throw failure;
  }

  ApiException _errorOf(http.Response res) {
    var code = 'unknown';
    var message = '';
    try {
      final env = (jsonDecode(utf8.decode(res.bodyBytes)) as Map)['error'];
      if (env is Map) {
        code = '${env['code'] ?? code}';
        message = '${env['message'] ?? ''}';
      }
    } catch (_) {
      // not the JSON envelope (a proxy page): keep the status only
    }
    final secs = int.tryParse(res.headers['retry-after']?.trim() ?? '');
    return ApiException(
      status: res.statusCode,
      code: code,
      message: message,
      retryAfter: secs == null ? null : Duration(seconds: secs),
    );
  }

  /// Lenient: an empty body (204) is an empty map.
  Map<String, dynamic> _decode(http.Response res) {
    if (res.bodyBytes.isEmpty) return const {};
    return _decodeObject(res);
  }

  /// Strict: the body must be a JSON object.
  Map<String, dynamic> _decodeObject(http.Response res) {
    final Object? v;
    try {
      v = jsonDecode(utf8.decode(res.bodyBytes));
    } catch (_) {
      throw const BadResponseException('not JSON');
    }
    if (v is! Map) throw const BadResponseException('not a JSON object');
    return v.cast<String, dynamic>();
  }

  /// Safe with requests in flight: they end with [NetworkException].
  void close() {
    if (_closed) return;
    _closed = true;
    if (!_revoked.isClosed) unawaited(_revoked.close());
    try {
      _http.close();
    } catch (_) {
      // a client that cannot close twice
    }
  }
}

/// A `me` body: an object with an `organization` object that has an id.
/// Throws [FormatException] otherwise.
Map<String, dynamic> parseMe(Object? me) {
  if (me is! Map) throw const FormatException('"me" is not an object');
  final m = me.cast<String, dynamic>();
  requireString(requireMap(m, 'organization'), 'id');
  return m;
}

DateTime? _optionalTime(Object? v) => v is String ? DateTime.tryParse(v) : null;
