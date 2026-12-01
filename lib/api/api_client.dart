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

/// Local data could not be fully erased. The person can retry the operation.
class LocalErasureException implements Exception {
  const LocalErasureException();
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
  final Set<Future<void>> _storeWrites = {};
  Set<String> _pendingErasure = const {};
  Set<String> _deferredErasure = const {};
  final Map<String, Future<void>> _automaticErasures = {};
  bool _phoneWipeRecorded = false;

  final Map<(String, String), Future<OrgTokens>> _refreshing = {};
  final Map<String, _Backoff> _backoff = {};

  /// Organizations being disconnected by the person: no "revoked" notice.
  final Set<String> _leaving = {};
  final Set<String> _replacing = {};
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
  Set<String> get pendingErasure => _pendingErasure;
  Set<String> get deferredErasure => _deferredErasure;
  bool get phoneWipePending => _phoneWipeRecorded;
  bool isErasingOrganization(String org) =>
      _leaving.contains(org) || _replacing.contains(org) || _phoneWipeRecorded;
  bool get storageReadable => _loaded;

  /// Memory is ahead of the storage (a write failed and waits for a retry).
  bool get hasUnsavedChanges => _dirty;

  List<PairedOrg> get pairedOrganizations =>
      [for (final t in _state.orgs.values) PairedOrg(t.orgId, t.orgName)];

  // ---- token sets ---------------------------------------------------------

  /// Stores the answer of the code exchange and selects its organization.
  /// Throws [BadResponseException] (and stores nothing) when the answer is
  /// not what the contract promises.
  Future<void> addDevice(Map<String, dynamic> pairResponse,
      {bool eraseUnboundData = false, bool Function()? canPublish}) async {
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
    final org = tokens.orgId;
    void requireActive() {
      if (_phoneWipeRecorded || (canPublish != null && !canPublish())) {
        throw const LocalErasureException();
      }
    }

    requireActive();
    if (!_replacing.add(org)) throw const LocalErasureException();
    try {
      if (eraseUnboundData ||
          _state.orgs.containsKey(org) ||
          _deferredErasure.contains(org)) {
        final previous = _automaticErasures[org];
        if (previous != null) await previous.catchError((_) {});
        requireActive();
        _deferredErasure = Set.unmodifiable({..._deferredErasure, org});
        _dirty = true;
        await _persist();
        requireActive();
        try {
          await _notifyErased(org, strict: true);
        } catch (_) {
          throw const LocalErasureException();
        }
        requireActive();
        _deferredErasure = Set.unmodifiable(_deferredErasure.difference({org}));
      }
      _backoff.remove(org);
      await _commit(
          TokenState(orgs: {..._state.orgs, org: tokens}, selected: org));
    } finally {
      _replacing.remove(org);
    }
  }

  Future<void> selectOrganization(String orgId) async {
    if (_phoneWipeRecorded || !_state.orgs.containsKey(orgId)) return;
    await _commit(TokenState(orgs: _state.orgs, selected: orgId));
  }

  /// Stores a fresh `me` body. Throws [BadResponseException] for a body
  /// that is not one, or that names another organization.
  Future<void> updateMe(String orgId, Map<String, dynamic> me,
      {String? expectedPairing}) async {
    final Map<String, dynamic> parsed;
    final t = _state.orgs[orgId];
    if (isErasingOrganization(orgId) ||
        t == null ||
        expectedPairing != null && t.pairingId != expectedPairing) {
      return;
    }
    var closeRecorded = t.passCloseRecorded;
    final oldPass = t.me['pass'];
    final wasClosed =
        closeRecorded || oldPass is Map && oldPass['state'] == 'closed';
    try {
      parsed = parseMe(me);
      if (requireString(requireMap(parsed, 'organization'), 'id') != orgId) {
        throw const FormatException('me names another organization');
      }
      if (wasClosed) {
        final device = requireString(requireMap(parsed, 'device'), 'id');
        final current = requireString(requireMap(t.me, 'device'), 'id');
        final pass = requireString(requireMap(parsed, 'pass'), 'state');
        if (device != current ||
            parsed['kind'] != 'pass' ||
            pass != 'active' && pass != 'closed') {
          throw const FormatException('me does not confirm the pass state');
        }
        closeRecorded = pass == 'closed';
      }
    } on FormatException catch (e) {
      throw BadResponseException(e.message);
    }
    await _commit(TokenState(orgs: {
      ..._state.orgs,
      orgId: t.copyWith(
          me: parsed,
          passCloseRecorded: closeRecorded,
          offlineCopyGeneration:
              t.offlineCopyGeneration + (wasClosed && !closeRecorded ? 1 : 0)),
    }, selected: _state.selected));
  }

  /// Remembers a closed pass for this pairing even if /me cannot be read.
  Future<bool> recordPassClosure(String orgId, String pairing) async {
    final t = _state.orgs[orgId];
    if (isErasingOrganization(orgId) || t?.pairingId != pairing) return false;
    if (!t!.passCloseRecorded) {
      await _commit(TokenState(
          orgs: {..._state.orgs, orgId: t.copyWith(passCloseRecorded: true)},
          selected: _state.selected));
    }
    try {
      await _persistStrictly(
          canPersist: () =>
              !isErasingOrganization(orgId) &&
              _state.orgs[orgId]?.pairingId == pairing &&
              _state.orgs[orgId]?.passCloseRecorded == true);
      return true;
    } on LocalErasureException {
      return false;
    }
  }

  /// Erases one organization's tokens (and only its). Local only. When it
  /// was the one in use, none is selected afterwards: the app never moves to
  /// another organization by itself.
  Future<void> forget(String orgId) async {
    if (_phoneWipeRecorded || !_state.orgs.containsKey(orgId)) {
      return;
    }
    _eraseAutomatically(orgId);
    await _forgetTokens(orgId);
  }

  /// Persists the confirmed operation before any eraser runs. The same secure
  /// write replaces the disk tokens with the list of organizations to erase.
  /// Current memory tokens are available only for bounded server revocation.
  Future<void> beginPhoneUnpair(Iterable<String> localOrganizations) async {
    await init();
    if (!_loaded) throw const LocalErasureException();
    final organizations = {
      ..._pendingErasure,
      ..._state.orgs.keys,
      ..._deferredErasure,
      ...localOrganizations,
    };
    if (!_phoneWipeRecorded) {
      if (_dirty) {
        // A prior failed write may have left another binding on disk.
        await _waitForStoreWrites();
        try {
          final stored = await _store.read().timeout(storeTimeout);
          organizations.addAll(stored.orgs.keys);
          organizations.addAll(stored.pendingErasure);
          organizations.addAll(stored.deferredErasure);
        } catch (_) {
          throw const LocalErasureException();
        }
      }
    }
    _pendingErasure = Set.unmodifiable(organizations);
    _phoneWipeRecorded = true;
    await _persistStrictly();
  }

  /// Called after every local eraser completes. A failed final write is still
  /// retryable, and a process restart can safely repeat the local erasures.
  Future<void> finishPhoneUnpair() async {
    if (!_phoneWipeRecorded) return;
    if (_state.orgs.isNotEmpty) throw const LocalErasureException();
    await _waitForStoreWrites();
    try {
      // Do not retry a timed-out native delete here: it can still finish
      // later and remove the credentials of a new pairing. Keep pairing
      // blocked until the raw write finishes and the wipe is retried.
      while (_storeWrites.isNotEmpty) {
        await _waitForRawWrites();
      }
      await _writeStore(const TokenState()).timeout(storeTimeout);
    } catch (_) {
      throw const LocalErasureException();
    }
    _pendingErasure = const {};
    _deferredErasure = const {};
    _phoneWipeRecorded = false;
    _dirty = false;
  }

  Future<void> _forgetTokens(String orgId) async {
    await _commit(_withoutOrgTokens(orgId));
  }

  TokenState _withoutOrgTokens(String orgId) {
    final orgs = {..._state.orgs}..remove(orgId);
    if (!_loaded) _forgottenUnloaded.add(orgId);
    _backoff.remove(orgId);
    return TokenState(
        orgs: orgs,
        selected: _state.selected == orgId ? null : _state.selected);
  }

  /// "Disconnect this phone": tells the server (bounded by [unpairTimeout])
  /// and waits for local erasure whatever the answer. A storage failure can
  /// be retried, and the server response never becomes a revocation notice.
  Future<void> unpair(String orgId) async {
    final oldPairingId = _state.orgs[orgId]?.pairingId;
    _leaving.add(orgId);
    try {
      try {
        if (oldPairingId != null) {
          await _authedResponse('DELETE', devicePath,
                  orgId: orgId, requiredPairingId: oldPairingId)
              .timeout(unpairTimeout);
        }
      } catch (_) {
        // The phone erases its data even when the request did not get through.
      }
      await _notifyErased(orgId, strict: true);
      if (_phoneWipeRecorded) {
        _state =
            _withoutOrgTokens(orgId); // disk already contains only the marker
      } else {
        await _forgetTokens(orgId);
        if (_dirty) throw const LocalErasureException();
      }
    } catch (_) {
      throw const LocalErasureException();
    } finally {
      _leaving.remove(orgId);
    }
  }

  /// The server told this phone (on the hint socket) that the device is
  /// revoked: the same as a 401 `device_revoked` after a renewal.
  Future<void> deviceRevoked(String orgId) => _revoke(orgId);

  Future<void> _revoke(String orgId) async {
    if (isErasingOrganization(orgId)) return;
    final t = _state.orgs[orgId];
    if (t == null) return;
    final wasSelected = _state.selected == orgId;
    _eraseAutomatically(orgId);
    final written = _forgetTokens(orgId);
    if (!_revoked.isClosed) {
      _revoked.add(RevokedEvent(orgId, t.orgName, wasSelected: wasSelected));
    }
    await written;
  }

  final List<void Function(String orgId)> _erasedListeners = [];
  final List<Future<void> Function(String orgId, {required bool strict})>
      _localErasers = [];

  void _eraseAutomatically(String org) {
    _deferredErasure = Set.unmodifiable({..._deferredErasure, org});
    final cleanup = _notifyErased(org, strict: true);
    _automaticErasures[org] = cleanup;
    unawaited(cleanup.then((_) {
      if (!identical(_automaticErasures[org], cleanup)) return;
      _automaticErasures.remove(org);
      if (_phoneWipeRecorded) return;
      _deferredErasure = Set.unmodifiable(_deferredErasure.difference({org}));
      _dirty = true;
      unawaited(_persist());
    }, onError: (Object _, StackTrace __) {
      if (identical(_automaticErasures[org], cleanup)) {
        _automaticErasures.remove(org);
      }
    }));
  }

  /// [listener] is told whenever an organization's tokens are erased
  /// (disconnect, forget, revocation), so data kept next to them goes too.
  /// Returns a function that removes the listener.
  void Function() addErasedListener(void Function(String orgId) listener) {
    _erasedListeners.add(listener);
    return () => _erasedListeners.remove(listener);
  }

  /// Registers persistent local data that must be removed with an organization.
  void Function() addLocalEraser(
      Future<void> Function(String orgId, {required bool strict}) eraser) {
    _localErasers.add(eraser);
    return () => _localErasers.remove(eraser);
  }

  Future<void> _notifyErased(String orgId, {bool strict = false}) async {
    for (final l in List.of(_erasedListeners)) {
      try {
        l(orgId);
      } catch (_) {
        // a listener must never block the erasure
      }
    }
    try {
      await Future.wait([
        for (final eraser in List.of(_localErasers))
          Future.sync(() => eraser(orgId, strict: strict)),
      ]);
    } catch (_) {
      if (strict) rethrow;
      // Automatic revocation and replacement keep erasure best effort.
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
    if (stored.hasPendingWipe) {
      _pendingErasure = Set.unmodifiable(stored.pendingErasure);
      _phoneWipeRecorded = true;
      _state = const TokenState();
      _forgottenUnloaded.clear();
      _loaded = true;
      return true;
    }
    _deferredErasure = Set.unmodifiable({
      ...stored.deferredErasure,
      ..._deferredErasure,
    });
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

  Future<void> _waitForStoreWrites() async {
    await _writing;
    await _waitForRawWrites();
  }

  Future<void> _waitForRawWrites() async {
    try {
      await Future.wait([
        for (final write in _storeWrites) write.catchError((_) {}),
      ]).timeout(storeTimeout);
    } on TimeoutException {
      // An earlier native write might otherwise restore old tokens later.
      throw const LocalErasureException();
    }
  }

  Future<void> _persistStrictly({bool Function()? canPersist}) async {
    await _waitForStoreWrites();
    if (canPersist?.call() == false) throw const LocalErasureException();
    _dirty = true;
    await _persist();
    if (_dirty) throw const LocalErasureException();
  }

  Future<void> _writeStore(TokenState snapshot) {
    final write = Future.sync(() => _store.write(snapshot));
    _storeWrites.add(write);
    return write.whenComplete(() {
      _storeWrites.remove(write);
    });
  }

  Future<void> _flush() async {
    _flushQueued = false;
    if (!_dirty) return;
    if (!_loaded && !await _tryLoad()) return;
    for (var attempt = 1; attempt <= writeAttempts; attempt++) {
      try {
        // A Dart timeout does not cancel the underlying secure-store
        // write. Wait for it before taking a fresh snapshot and retrying.
        while (_storeWrites.isNotEmpty) {
          await _waitForRawWrites();
        }
        final tokens = _state;
        final pending = _pendingErasure;
        final deferred = _deferredErasure;
        final wiping = _phoneWipeRecorded;
        final snapshot = wiping
            ? TokenState(pendingErasure: pending, wipePending: true)
            : TokenState(
                orgs: tokens.orgs,
                selected: tokens.selected,
                deferredErasure: deferred);
        await _writeStore(snapshot).timeout(storeTimeout);
        if (identical(tokens, _state) &&
            identical(pending, _pendingErasure) &&
            identical(deferred, _deferredErasure) &&
            wiping == _phoneWipeRecorded) {
          _dirty = false;
        }
        return;
      } catch (_) {
        if (attempt < writeAttempts) {
          await Future<void>.delayed(writeRetryDelay * attempt);
        }
      }
    }
  }

  void _flushIfDirty() {
    if (_dirty && !_flushQueued && !_closed && !_phoneWipeRecorded) {
      unawaited(_persist());
    }
  }

  // ---- requests -----------------------------------------------------------

  /// A call that needs no sign-in (code exchange). Throws
  /// [BadResponseException] when the answer is not a JSON object.
  Future<Map<String, dynamic>> postPublic(
      String path, Map<String, dynamic> body) async {
    final r = await _send('POST', path, body: body);
    return _decodeObject(r);
  }

  /// Releases the server slot of a pairing that was never published locally.
  /// Uses only the provisional bearer, without refreshing or changing local
  /// bindings. The original pairing error still reaches the caller.
  Future<void> revokeProvisionalPair(Map<String, dynamic> response,
      Iterable<OrgTokens> originalBindings) async {
    final access = response['access_token'];
    if (access is! String || access.trim().isEmpty) return;
    final refresh = response['refresh_token'];
    final me = response['me'];
    final org = me is Map ? me['organization'] : null;
    final device = me is Map ? me['device'] : null;
    final orgId = org is Map ? org['id'] : null;
    final deviceId = device is Map ? device['id'] : null;
    for (final binding in [...originalBindings, ..._state.orgs.values]) {
      final boundDevice = binding.me['device'];
      if (binding.accessToken == access ||
          binding.refreshToken == refresh ||
          (binding.orgId == orgId &&
              deviceId is String &&
              deviceId.isNotEmpty &&
              boundDevice is Map &&
              boundDevice['id'] == deviceId)) {
        return;
      }
    }
    try {
      await _send('DELETE', devicePath, bearer: access).timeout(unpairTimeout);
    } catch (_) {
      // The service may already have revoked it or may be unreachable.
    }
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
  }) =>
      _authedResponse(method, path, body: body, orgId: orgId, headers: headers);

  Future<http.Response> _authedResponse(
    String method,
    String path, {
    Map<String, dynamic>? body,
    String? orgId,
    Map<String, String>? headers,
    String? requiredPairingId,
  }) async {
    _flushIfDirty();
    final org = orgId ?? _state.selected;
    final initial = _state.orgs[org];
    if (org == null || initial == null) {
      throw NotPairedException(org ?? '');
    }
    final pairingId = requiredPairingId ?? initial.pairingId;
    final deviceDelete = method == 'DELETE' && path == devicePath;
    OrgTokens forRequest(OrgTokens? tokens) {
      if (tokens == null ||
          tokens.pairingId != pairingId ||
          _state.orgs[org]?.pairingId != pairingId ||
          (!deviceDelete && isErasingOrganization(org))) {
        throw NotPairedException(org);
      }
      return tokens;
    }

    Future<http.Response> sendOnBinding(OrgTokens tokens) async {
      forRequest(tokens);
      try {
        return await _send(method, path,
            body: body, bearer: tokens.accessToken, headers: headers);
      } finally {
        forRequest(tokens);
      }
    }

    var tokens = forRequest(initial);
    if (tokens.accessExpiresAt.difference(_now()) <= refreshLeeway) {
      try {
        tokens = await _refresh(org, tokens);
      } on DeviceRevokedException {
        rethrow;
      } on NotPairedException {
        rethrow;
      } catch (_) {
        // Network, 5xx, 429, a broken answer: the old token still works
        // until it ends, so the request goes with it.
        final still = forRequest(_state.orgs[org]);
        if (!still.accessExpiresAt.isAfter(_now())) rethrow;
        tokens = still;
      }
    }
    try {
      return await sendOnBinding(tokens);
    } on ApiException catch (e) {
      if (e.status != 401) rethrow;
    }
    // 401: take the token somebody else may already have renewed, else renew.
    final latest = forRequest(_state.orgs[org]);
    final retryWith = forRequest(latest.accessToken != tokens.accessToken
        ? latest
        : await _refresh(org, latest));
    try {
      return await sendOnBinding(retryWith);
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

  /// One refresh per pairing at a time; callers share its result.
  Future<OrgTokens> _refresh(String org, OrgTokens current) {
    final key = (org, current.pairingId);
    final running = _refreshing[key];
    if (running != null) return running;
    final f = _doRefresh(org, current);
    _refreshing[key] = f;
    f.then((_) {}, onError: (Object _) {}).whenComplete(() {
      if (identical(_refreshing[key], f)) _refreshing.remove(key);
    });
    return f;
  }

  Future<OrgTokens> _doRefresh(String org, OrgTokens current) async {
    OrgTokens currentBinding() {
      final latest = _state.orgs[org];
      if (latest == null || latest.pairingId != current.pairingId) {
        throw NotPairedException(org);
      }
      return latest;
    }

    currentBinding();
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
      currentBinding();
      // Any 401 on renewal is a revocation; 5xx, 429 and the network leave
      // the tokens alone (A.3).
      if (e.status == 401) {
        await _revoke(org);
        throw DeviceRevokedException(org);
      }
      _noteFailure(org, e, e.retryAfter);
      rethrow;
    } on FormatException catch (e) {
      currentBinding();
      final err = BadResponseException(e.message);
      _noteFailure(org, err, null);
      throw err;
    } catch (e) {
      currentBinding();
      _noteFailure(org, e, null);
      rethrow;
    }
    final latest = currentBinding();
    _backoff.remove(org);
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
