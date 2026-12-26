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
import '../security/organizer_pin.dart';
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

/// The native store has not confirmed whether the replacement committed.
class PairPublicationPending implements Exception {
  const PairPublicationPending(this.completion);
  final Future<void> completion;
}

/// This authorized selection has an unresolved native storage result.
class SelectionPublicationPending implements Exception {
  const SelectionPublicationPending(this.completion);
  final Future<bool> completion;
}

/// A recovery refresh may have reached the server before its result was lost.
class RecoveryRefreshUncertain implements Exception {
  const RecoveryRefreshUncertain();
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

typedef _Renewal = ({
  String access,
  DateTime expires,
  String refresh,
  DateTime? refreshEnds,
});

/// Removes the local data of an organization (see
/// [ApiClient.addScanKeepingEraser]).
typedef LocalEraser = Future<void> Function(String orgId,
    {required bool strict, required bool keepScans, String? orgName});

class ApiClient implements OrganizerPinStore {
  ApiClient({
    required this.baseUrl,
    required http.Client http,
    required TokenStore store,
    DateTime Function()? now,
    this.timeout = const Duration(seconds: 15),
    this.tokenClock,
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
  final DateTime Function()? tokenClock;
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
  final Set<String> _journalErasures = {};
  final Map<String, (OrgTokens, bool)> _unrecordedInvalidations = {};
  final Map<String, Future<void>> _invalidationWrites = {};
  final Map<String, Future<void>> _rawInvalidationWrites = {};
  Timer? _invalidationRetry;
  Timer? _journalErasureRetry;
  bool _journalRecoveryStarted = false;
  bool _phoneWipeRecorded = false;
  String? _organizerPin;

  final Map<(String, String), Future<OrgTokens>> _refreshing = {};
  final Map<String, _Backoff> _backoff = {};

  /// Organizations being disconnected by the person: no "revoked" notice.
  final Set<String> _leaving = {};
  final Set<String> _replacing = {};
  final Set<String> _invalidatingPairings = {};
  bool get publishingPairing => _replacing.isNotEmpty;
  bool _selectingOrganization = false;
  bool _repairingSelection = false;
  final Set<String> _recoveredSelectionPairings = {};
  final Set<String> _unsavedRecoveryRenewals = {};
  final Map<(String, String), Future<_Renewal>> _rawRecoveryRenewals = {};
  Future<bool>? _pendingSelectionWrite;
  bool get committingBindingChange =>
      publishingPairing ||
      _selectingOrganization ||
      _repairingSelection ||
      _pendingSelectionWrite != null ||
      _unrecordedInvalidations.isNotEmpty;
  final Map<String, Future<void>> _pendingReplacementWrites = {};
  bool _mergingPairPublication = false;
  bool get hasPendingPairPublication =>
      _pendingReplacementWrites.isNotEmpty || _mergingPairPublication;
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
      _isErasingOrganization(org) ||
      _recoveredSelectionPairings.contains(_state.orgs[org]?.pairingId);

  bool _isErasingOrganization(String org) =>
      _leaving.contains(org) ||
      _replacing.contains(org) ||
      _invalidatingPairings.contains(_state.orgs[org]?.pairingId) ||
      _deferredErasure.contains(org) ||
      _phoneWipeRecorded;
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
    if (committingBindingChange || hasPendingPairPublication) {
      throw const LocalErasureException();
    }
    _replacing.add(org);
    // A new pairing starts the organization's erase bookkeeping afresh: its
    // next revocation tells the erase listeners again (names kept in memory
    // must go with it).
    _erasureAnnounced.remove(org);
    _erasureFailures.remove(org);
    _erasureNames.remove(org);
    try {
      // Requests that already sent a refresh credential must finish storing
      // its replacement before we start the secure publication transaction.
      final otherRefreshes = _activeRefreshes(except: org);
      if (otherRefreshes.isNotEmpty) {
        await Future.wait(otherRefreshes);
        requireActive();
      }
      if (eraseUnboundData ||
          _state.orgs.containsKey(org) ||
          _deferredErasure.contains(org)) {
        final previous = _automaticErasures[org];
        if (previous != null) await previous.catchError((_) {});
        requireActive();
        // The persisted marker can itself trigger erasure after a restart.
        // Once it is staged, finish the authorized replacement even if a
        // background event changes the previous selection.
        _deferredErasure = Set.unmodifiable({..._deferredErasure, org});
        await _persistStrictly();
        try {
          await _notifyErased(org, strict: true);
        } catch (_) {
          throw const LocalErasureException();
        }
        _journalErasures.remove(org);
        _state = _withoutOrgTokens(org);
        _dirty = true;
        await _publishReplacement(tokens);
      } else {
        _backoff.remove(org);
        await _commit(
            TokenState(orgs: {..._state.orgs, org: tokens}, selected: org));
      }
    } finally {
      _replacing.remove(org);
      if (_journalErasures.contains(org)) resumeSelectionErasures();
    }
  }

  /// Publishes the replacement only when the secure snapshot has committed.
  /// Until then the durable marker blocks both the prior and the new device.
  Future<void> _publishReplacement(OrgTokens replacement) =>
      _serializeSecureWrite(() => _writeReplacement(replacement));

  Future<void> _serializeSecureWrite(Future<void> Function() work) {
    final writing = _writing.then((_) => work());
    _writing = writing.then<void>((_) {}, onError: (Object _) {});
    return writing;
  }

  Future<void> _writeReplacement(OrgTokens replacement) async {
    final org = replacement.orgId;
    for (var attempt = 1; attempt <= writeAttempts; attempt++) {
      try {
        while (_storeWrites.isNotEmpty) {
          await _waitForRawWrites();
        }
        final before = _state;
        final deferred = _deferredErasure;
        final after =
            TokenState(orgs: {...before.orgs, org: replacement}, selected: org);
        final native = _writeStore(TokenState(
            orgs: after.orgs,
            selected: org,
            organizerPin: _organizerPin,
            deferredErasure: deferred.difference({org})));
        try {
          await native.timeout(storeTimeout);
        } on TimeoutException {
          final settling = _settleReplacement(replacement, native);
          _pendingReplacementWrites[org] = settling;
          // A direct caller may choose to rely on restart recovery.
          unawaited(settling.catchError((Object _) {}));
          throw PairPublicationPending(settling);
        }
        _dirty = !identical(before, _state) ||
            !identical(deferred, _deferredErasure);
        _state = _dirty
            ? TokenState(
                orgs: {..._state.orgs, org: replacement}, selected: org)
            : after;
        _deferredErasure = Set.unmodifiable(_deferredErasure.difference({org}));
        return;
      } on PairPublicationPending {
        rethrow;
      } catch (_) {
        if (attempt < writeAttempts) {
          await Future<void>.delayed(writeRetryDelay * attempt);
        }
      }
    }
    throw const LocalErasureException();
  }

  Future<void> _settleReplacement(
      OrgTokens replacement, Future<void> native) async {
    final org = replacement.orgId;
    try {
      await native;
      // The foreground operation ended. Keep any unrelated selection the
      // operator made while secure storage was busy.
      _state = TokenState(
          orgs: {..._state.orgs, org: replacement}, selected: _state.selected);
      _deferredErasure = Set.unmodifiable(_deferredErasure.difference({org}));
      _dirty = true;
    } finally {
      _mergingPairPublication = true;
      _pendingReplacementWrites.remove(org);
      try {
        if (_dirty && !_closed && !_phoneWipeRecorded) {
          await _persistStrictly();
        }
      } on LocalErasureException {
        // The replacement itself already settled. Keep other changes dirty
        // so the next request can retry their shared secure snapshot.
      } finally {
        _mergingPairPublication = false;
      }
    }
  }

  Future<void> selectOrganization(String orgId,
      {bool Function()? canSelect}) async {
    if (!_loaded || _closed) throw const LocalErasureException();
    final target = _state.orgs[orgId];
    if (_phoneWipeRecorded || target == null) return;
    if (committingBindingChange || hasPendingPairPublication) {
      throw const LocalErasureException();
    }
    final previous = _state.selected;
    final previousPairing = _state.current?.pairingId;
    bool current() =>
        !_closed &&
        !_isErasingOrganization(orgId) &&
        _unrecordedInvalidations.isEmpty &&
        _state.selected == previous &&
        _state.current?.pairingId == previousPairing &&
        !_invalidatingPairings.contains(previousPairing) &&
        _state.orgs[orgId]?.pairingId == target.pairingId;
    _selectingOrganization = true;
    try {
      await Future.wait(_activeRefreshes());
      if (!current() || canSelect?.call() == false) {
        throw const LocalErasureException();
      }
      final verified = _recoveredSelectionPairings.contains(target.pairingId)
          ? await _verifyRecoveredSelection(
              target, () => current() && canSelect?.call() != false)
          : null;
      await _serializeSecureWrite(() => _writeSelection(orgId, current,
          canSelect: canSelect, verified: verified));
    } finally {
      _selectingOrganization = false;
    }
  }

  /// Stored credentials from an interrupted transition cannot be used to
  /// scan. Selecting one explicitly can recover it after a fresh server
  /// response confirms the same device, organization, kind and pass.
  Future<OrgTokens> _verifyRecoveredSelection(
      OrgTokens binding, bool Function() authorized) async {
    try {
      final org = binding.orgId;
      final pairing = binding.pairingId;
      bool sameBinding() =>
          !_closed &&
          !_isErasingOrganization(org) &&
          _recoveredSelectionPairings.contains(pairing) &&
          _state.orgs[org]?.pairingId == pairing;
      OrgTokens requireAuthorized() {
        if (!sameBinding() || !authorized()) {
          throw const LocalErasureException();
        }
        return _state.orgs[org]!;
      }

      Future<void> saveRenewal() async {
        await _persistStrictly(canPersist: sameBinding);
        _unsavedRecoveryRenewals.remove(pairing);
      }

      void stage(OrgTokens tokens) {
        _state = TokenState(
            orgs: {..._state.orgs, org: tokens}, selected: _state.selected);
      }

      Future<void> finishRenewal(
          (String, String) credential, Future<_Renewal> request) async {
        // The deadline belongs to the foreground caller. The HTTP request
        // remains shared through a late response and until its token is staged.
        final renewed = await request.timeout(timeout);
        if (!sameBinding()) throw const LocalErasureException();
        final next = _withRenewal(_state.orgs[org]!, renewed)
            .copyWith(recoveryRefreshPending: false);
        _unsavedRecoveryRenewals.add(pairing);
        stage(next);
        _rawRecoveryRenewals.remove(credential);
        await saveRenewal();
      }

      Future<http.Response> readMe() => _send('GET', '/v1/scanner-app/me',
          bearer: requireAuthorized().accessToken);

      Future<void> startRenewal() async {
        final current = requireAuthorized();
        stage(current.copyWith(recoveryRefreshPending: true));
        try {
          // With the attempt on disk, a restart cannot repeat it when there
          // is no longer any way to retrieve the original response.
          await _persistStrictly(canPersist: sameBinding);
          requireAuthorized();
        } catch (_) {
          // The POST was never started. Cancel the attempt in secure storage
          // before returning so a restart can still use this credential.
          if (sameBinding()) {
            stage(_state.orgs[org]!.copyWith(recoveryRefreshPending: false));
            await _persistStrictly(canPersist: sameBinding);
          }
          rethrow;
        }
        final credential = (pairing, current.refreshToken);
        await finishRenewal(credential, _startRecoveryRenewal(credential));
      }

      // A previous attempt may have received new credentials while the
      // secure store was unavailable. Never use them before a durable write.
      if (_unsavedRecoveryRenewals.contains(pairing)) await saveRenewal();
      final current = requireAuthorized();
      final credential = (pairing, current.refreshToken);
      final inFlight = _rawRecoveryRenewals[credential];
      http.Response response;
      if (inFlight != null) {
        await finishRenewal(credential, inFlight);
        response = await readMe();
      } else {
        if (current.recoveryRefreshPending) {
          throw const RecoveryRefreshUncertain();
        }
        try {
          response = await readMe();
        } on ApiException catch (error) {
          if (error.status != 401 || error.code == kDeviceRevokedCode) rethrow;
          await startRenewal();
          response = await readMe();
        }
      }
      return _validateRecoveredMe(binding, requireAuthorized(), response);
    } on RecoveryRefreshUncertain {
      rethrow;
    } catch (_) {
      // A failed recovery leaves the binding fenced and its queue intact.
      final current = _state.orgs[binding.orgId];
      if (current != null &&
          current.pairingId == binding.pairingId &&
          current.recoveryRefreshPending &&
          !_rawRecoveryRenewals
              .containsKey((current.pairingId, current.refreshToken))) {
        throw const RecoveryRefreshUncertain();
      }
      throw const LocalErasureException();
    }
  }

  OrgTokens _validateRecoveredMe(
      OrgTokens binding, OrgTokens latest, http.Response response) {
    final me = parseMe(_decodeObject(response));
    final kind = requireString(me, 'kind');
    if (kind != binding.me['kind'] ||
        requireString(requireMap(me, 'organization'), 'id') != binding.orgId ||
        requireString(requireMap(me, 'device'), 'id') !=
            requireString(requireMap(binding.me, 'device'), 'id')) {
      throw const FormatException('me changes the paired device identity');
    }
    var closed = binding.passCloseRecorded;
    if (kind == 'pass') {
      final pass = requireMap(me, 'pass');
      final state = requireString(pass, 'state');
      if (requireString(pass, 'id') !=
              requireString(requireMap(binding.me, 'pass'), 'id') ||
          state != 'active' && state != 'closed') {
        throw const FormatException('me does not confirm the stored pass');
      }
      closed = closed || state == 'closed';
    } else if (kind != 'organizer' || me['pass'] != null) {
      throw const FormatException('me does not confirm the organizer role');
    }
    return latest.copyWith(
        me: me,
        passCloseRecorded: closed,
        offlineCopyGeneration: latest.offlineCopyGeneration + 1);
  }

  Future<void> _writeSelection(String org, bool Function() current,
      {bool Function()? canSelect, OrgTokens? verified}) async {
    var fenced = false;
    for (var attempt = 1; attempt <= writeAttempts; attempt++) {
      try {
        while (_storeWrites.isNotEmpty) {
          await _waitForRawWrites();
        }
        if (!fenced) {
          if (!current() || canSelect?.call() == false) {
            throw const LocalErasureException();
          }
          // Revoke and forget can arrive while a native snapshot write cannot
          // be canceled. Mark all credentials the snapshot could restore.
          await _writeSelectionFence({
            ..._recoveredSelectionPairings,
            for (final binding in _state.orgs.values) binding.pairingId,
          });
          fenced = true;
        }
        if (!current() || canSelect?.call() == false) {
          throw const LocalErasureException();
        }
        final before = _state;
        final deferred = _deferredErasure;
        final native = _writeStore(TokenState(
            orgs: verified == null
                ? before.orgs
                : {...before.orgs, org: verified},
            selected: org,
            selectionSourcePairing: before.current?.pairingId,
            deferredErasure: deferred,
            organizerPin: _organizerPin));
        try {
          await native.timeout(storeTimeout);
        } on TimeoutException {
          throw _waitForSelection(org, current, native, verified: verified);
        }
        if (!current()) {
          throw _waitForSelection(org, () => false, native);
        }
        _dirty = !identical(before, _state) ||
            !identical(deferred, _deferredErasure);
        _publishSelectedPairing(org, verified);
        final clearing = _clearSelectionFence();
        try {
          if (!await clearing.timeout(storeTimeout)) {
            throw const LocalErasureException();
          }
        } on TimeoutException {
          _pendingSelectionWrite = clearing;
          unawaited(clearing.whenComplete(() {
            if (identical(_pendingSelectionWrite, clearing)) {
              _pendingSelectionWrite = null;
            }
          }));
          throw SelectionPublicationPending(clearing);
        }
        return;
      } on LocalErasureException {
        rethrow;
      } on SelectionPublicationPending {
        rethrow;
      } catch (_) {
        if (attempt < writeAttempts) {
          await Future<void>.delayed(writeRetryDelay * attempt);
        }
      }
    }
    throw const LocalErasureException();
  }

  void _publishSelectedPairing(String org, OrgTokens? verified) {
    if (verified != null) {
      _recoveredSelectionPairings.remove(verified.pairingId);
    }
    _state = TokenState(
        orgs: verified == null ? _state.orgs : {..._state.orgs, org: verified},
        selected: org);
  }

  Future<void> _writeSelectionFence(Set<String> pairings) =>
      _trackStoreWrite(() => _store.writeSelectionFence(pairings))
          .timeout(storeTimeout);

  Future<bool> _clearSelectionFence() async {
    while (!_closed) {
      try {
        while (_storeWrites.isNotEmpty) {
          await _waitForRawWrites();
        }
        if (_unrecordedInvalidations.isEmpty) {
          await _writeSelectionFence(Set.of(_recoveredSelectionPairings));
          return true;
        }
      } catch (_) {
        // Retrying keeps the durable restart fence in place.
      }
      await Future<void>.delayed(const Duration(seconds: 1));
    }
    return false;
  }

  SelectionPublicationPending _waitForSelection(
      String org, bool Function() current, Future<void> native,
      {OrgTokens? verified}) {
    final settling = _settleSelection(org, current, native, verified);
    _pendingSelectionWrite = settling;
    return SelectionPublicationPending(settling);
  }

  Future<bool> _settleSelection(String org, bool Function() current,
      Future<void> native, OrgTokens? verified) async {
    var committed = false;
    var changed = false;
    try {
      await native;
      committed = true;
      if (!_closed && !_phoneWipeRecorded && current()) {
        _publishSelectedPairing(org, verified);
        changed = true;
      }
    } catch (_) {
      // The write failed or the authorization stopped being current.
    }
    _repairingSelection = true;
    _pendingSelectionWrite = null;
    try {
      if (changed) {
        // The authorized choice is already durable. Clear the transition
        // fence before merging any unrelated, deferred token changes.
        await _clearSelectionFence();
      }
      while (!_closed && !_phoneWipeRecorded) {
        if (_unrecordedInvalidations.isNotEmpty) {
          await Future<void>.delayed(const Duration(seconds: 1));
          continue;
        }
        try {
          await _persistStrictly();
          if (!changed) await _clearSelectionFence();
          break;
        } on LocalErasureException {
          // A committed but no longer authorized choice remains indeterminate
          // until the prior runtime selection is confirmed on disk.
          if (!committed || changed) break;
          await Future<void>.delayed(const Duration(seconds: 1));
        }
      }
    } finally {
      _repairingSelection = false;
    }
    return changed && !_closed;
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
      final device = requireString(requireMap(parsed, 'device'), 'id');
      final current = requireString(requireMap(t.me, 'device'), 'id');
      final kind = requireString(parsed, 'kind');
      if (device != current ||
          kind != t.me['kind'] ||
          kind != 'organizer' && kind != 'pass' ||
          (parsed['pass'] is Map) != (kind == 'pass') ||
          kind == 'organizer' && parsed['pass'] != null) {
        throw const FormatException('me changes the paired device identity');
      }
      if (wasClosed) {
        final pass = requireString(requireMap(parsed, 'pass'), 'state');
        if (kind != 'pass' || pass != 'active' && pass != 'closed') {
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
    final tokens = _state.orgs[orgId];
    if (_phoneWipeRecorded || tokens == null) return;
    await _removeBinding(tokens, revoked: false);
  }

  /// Persists the confirmed operation before any eraser runs. The same secure
  /// write replaces the disk tokens with the list of organizations to erase.
  /// Current memory tokens are available only for bounded server revocation.
  Future<void> beginPhoneUnpair(Iterable<String> localOrganizations) async {
    if (committingBindingChange) throw const LocalErasureException();
    try {
      await Future.wait(_pendingReplacementWrites.values
              .toList()
              .map((write) => write.catchError((Object _) {})))
          .timeout(storeTimeout);
    } on TimeoutException {
      throw const LocalErasureException();
    }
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
    if (committingBindingChange) throw const LocalErasureException();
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
      await _trackStoreWrite(_store.clearInvalidatedPairings)
          .timeout(storeTimeout);
      await _writeSelectionFence(const {});
      await _writeStore(const TokenState()).timeout(storeTimeout);
    } catch (_) {
      throw const LocalErasureException();
    }
    _pendingErasure = const {};
    _deferredErasure = const {};
    _journalErasures.clear();
    _recoveredSelectionPairings.clear();
    _unsavedRecoveryRenewals.clear();
    _phoneWipeRecorded = false;
    _organizerPin = null;
    _dirty = false;
  }

  Future<void> _forgetTokens(String orgId) async {
    await _commit(_withoutOrgTokens(orgId));
  }

  TokenState _withoutOrgTokens(String orgId) {
    final old = _state.orgs[orgId];
    if (old != null) {
      _rawRecoveryRenewals.remove((old.pairingId, old.refreshToken));
      _unsavedRecoveryRenewals.remove(old.pairingId);
    }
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
    final t = _state.orgs[orgId];
    if (t == null ||
        (_isErasingOrganization(orgId) &&
            !_unrecordedInvalidations.containsKey(t.pairingId))) {
      return;
    }
    await _removeBinding(t, revoked: true);
  }

  Future<void> _removeBinding(OrgTokens binding,
      {required bool revoked}) async {
    final pairing = binding.pairingId;
    final pending = _invalidationWrites[pairing];
    if (pending != null) {
      if (revoked && _unrecordedInvalidations.containsKey(pairing)) {
        _unrecordedInvalidations[pairing] = (binding, true);
      }
      return pending;
    }
    if (!_selectingOrganization &&
        _pendingSelectionWrite == null &&
        !_repairingSelection &&
        !_recoveredSelectionPairings.contains(pairing) &&
        !_unrecordedInvalidations.containsKey(pairing)) {
      return _completeBindingRemoval(binding, revoked: revoked);
    }

    _invalidatingPairings.add(pairing);
    final previouslyRevoked = _unrecordedInvalidations[pairing]?.$2 ?? false;
    _unrecordedInvalidations[pairing] = (binding, revoked || previouslyRevoked);
    // The selection write may still contain this old binding. Record the
    // invalidation independently before publishing it or erasing its data.
    final write = _recordInvalidation(binding);
    _invalidationWrites[pairing] = write;
    try {
      await write;
    } finally {
      _invalidationWrites.remove(pairing);
    }
  }

  Future<void> _recordInvalidation(OrgTokens binding) async {
    final pairing = binding.pairingId;
    for (var attempt = 1; attempt <= writeAttempts && !_closed; attempt++) {
      try {
        final native = _rawInvalidationWrites.putIfAbsent(
            pairing,
            () => _trackStoreWrite(
                        () => _store.invalidatePairing(pairing, binding.orgId))
                    .whenComplete(() {
                  _rawInvalidationWrites.remove(pairing);
                }));
        await native.timeout(storeTimeout);
      } catch (_) {
        if (attempt < writeAttempts) {
          await Future<void>.delayed(writeRetryDelay * attempt);
        }
        continue;
      }
      final revoked = _unrecordedInvalidations.remove(pairing)!.$2;
      try {
        await _completeBindingRemoval(binding,
            revoked: revoked, journaled: true);
      } finally {
        _invalidatingPairings.remove(pairing);
      }
      return;
    }
    if (!_closed) {
      _invalidationRetry ??= Timer(const Duration(seconds: 1), () {
        _invalidationRetry = null;
        for (final (binding, revoked)
            in _unrecordedInvalidations.values.toList()) {
          unawaited(_removeBinding(binding, revoked: revoked)
              .catchError((Object _) {}));
        }
      });
    }
    throw const LocalErasureException();
  }

  Future<void> _completeBindingRemoval(OrgTokens binding,
      {required bool revoked, bool journaled = false}) async {
    final org = binding.orgId;
    if (_closed || _state.orgs[org]?.pairingId != binding.pairingId) return;
    final wasSelected = _state.selected == org;
    if (journaled) _journalErasures.add(org);
    _eraseAutomatically(org, orgName: binding.orgName);
    final written = _forgetTokens(org);
    if (revoked && !_revoked.isClosed) {
      _revoked
          .add(RevokedEvent(org, binding.orgName, wasSelected: wasSelected));
    }
    await written;
  }

  final List<void Function(String orgId)> _erasedListeners = [];
  final List<LocalEraser> _localErasers = [];

  /// Resume scoped journal cleanups once all local erasers are registered.
  /// Also an automatic erase that failed earlier (its organization is still
  /// in [deferredErasure] with no tokens) is tried again here: at start, and
  /// a second after a failure.
  void resumeSelectionErasures() {
    _journalRecoveryStarted = true;
    if (_closed || _phoneWipeRecorded || _localErasers.isEmpty) return;
    final waitingPublication = hasPendingPairPublication ||
        _pendingSelectionWrite != null ||
        _selectingOrganization ||
        _repairingSelection;
    for (final org in {..._journalErasures, ..._deferredErasure}) {
      if (!_state.orgs.containsKey(org) &&
          !_automaticErasures.containsKey(org) &&
          !_replacing.contains(org) &&
          !_leaving.contains(org) &&
          !_erasureRetries.containsKey(org) &&
          (_journalErasures.contains(org) || !waitingPublication)) {
        _eraseAutomatically(org, orgName: _erasureNames[org]);
      }
    }
    unawaited(dropPinIfUnused());
  }

  /// Failed automatic erases: how many tries failed, the timer of the next
  /// one, the organization's name as the first try knew it.
  final Map<String, int> _erasureFailures = {};
  final Map<String, Timer> _erasureRetries = {};
  final Map<String, String> _erasureNames = {};

  /// Organizations whose erase listeners were told in this run: a retry
  /// calls only the local erasers (the tokens are long gone, and a listener
  /// must not reset the organization in use every time).
  final Set<String> _erasureAnnounced = {};

  static const _maxErasureRetry = Duration(minutes: 5);

  void _retryErasureLater(String org) {
    if (_closed || _erasureRetries.containsKey(org)) return;
    final n = _erasureFailures[org] = (_erasureFailures[org] ?? 0) + 1;
    final seconds = 1 << (n - 1).clamp(0, 9);
    final wait = Duration(seconds: seconds) < _maxErasureRetry
        ? Duration(seconds: seconds)
        : _maxErasureRetry;
    _erasureRetries[org] = Timer(wait, () {
      _erasureRetries.remove(org);
      if (_closed ||
          _phoneWipeRecorded ||
          _state.orgs.containsKey(org) ||
          !_deferredErasure.contains(org) ||
          _automaticErasures.containsKey(org) ||
          _replacing.contains(org) ||
          _leaving.contains(org)) {
        return;
      }
      if (hasPendingPairPublication ||
          _pendingSelectionWrite != null ||
          _selectingOrganization ||
          _repairingSelection) {
        _erasureFailures[org] = n - 1; // not a failed try: wait as long again
        _retryErasureLater(org);
        return;
      }
      _eraseAutomatically(org, orgName: _erasureNames[org]);
    });
  }

  /// Asked before the PIN of a phone with no organization is let go: whether
  /// records of scans are still kept after a revocation (their clearing
  /// needs the PIN). Set by the offline engine; null means nothing is kept.
  Future<bool> Function()? keptRecordsCheck;

  /// The organizer PIN protects the organizations on this phone and the
  /// records kept after a revocation. With neither left (the organizer
  /// revoked the phone, or the kept records were cleared) there is nothing
  /// to protect: the PIN goes, so a phone whose PIN was forgotten is free
  /// again after a revocation in the bot.
  Future<void> dropPinIfUnused() async {
    bool unused() =>
        _loaded &&
        !_closed &&
        !_phoneWipeRecorded &&
        _organizerPin != null &&
        _state.orgs.isEmpty &&
        _deferredErasure.isEmpty &&
        _automaticErasures.isEmpty &&
        _unrecordedInvalidations.isEmpty &&
        !committingBindingChange &&
        !hasPendingPairPublication;
    if (!unused()) return;
    final pin = _organizerPin;
    final check = keptRecordsCheck;
    try {
      if (check != null && await check()) return;
    } catch (_) {
      return; // not known: the PIN stays
    }
    if (!unused() || _organizerPin != pin) return;
    _organizerPin = null;
    _dirty = true;
    await _persist();
  }

  /// A revocation, a forgotten binding or a journaled erase found at start:
  /// the tokens and the offline copies go, the records of scans the server
  /// has not taken stay on the phone until the person clears them.
  void _eraseAutomatically(String org, {String? orgName}) {
    _deferredErasure = Set.unmodifiable({..._deferredErasure, org});
    if (orgName != null && orgName.trim().isNotEmpty) {
      _erasureNames[org] = orgName;
    }
    final announce = _erasureAnnounced.add(org);
    final cleanup = _notifyErased(org,
        strict: true,
        keepScans: true,
        orgName: orgName ?? _erasureNames[org],
        listeners: announce);
    _automaticErasures[org] = cleanup;
    unawaited(cleanup.then((_) {
      if (!identical(_automaticErasures[org], cleanup)) return;
      _automaticErasures.remove(org);
      _journalErasures.remove(org);
      _erasureFailures.remove(org);
      _erasureNames.remove(org);
      _erasureAnnounced.remove(org);
      if (_phoneWipeRecorded) return;
      _deferredErasure = Set.unmodifiable(_deferredErasure.difference({org}));
      _dirty = true;
      unawaited(_persist());
      unawaited(dropPinIfUnused());
    }, onError: (Object _, StackTrace __) {
      if (identical(_automaticErasures[org], cleanup)) {
        _automaticErasures.remove(org);
        // The organization stays in [deferredErasure] (nothing of it is
        // used) until a later try succeeds: tried again after 1, 2, 4...
        // seconds, at most every 5 minutes, and at the next start.
        _retryErasureLater(org);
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
          Future<void> Function(String orgId, {required bool strict}) eraser) =>
      addScanKeepingEraser((org,
              {required strict, required keepScans, orgName}) =>
          eraser(org, strict: strict));

  /// Like [addLocalEraser], for data that holds records of scans: with
  /// `keepScans` (an erase the person did not ask for: a revocation) those
  /// records stay, everything else of the organization goes. [orgName] is
  /// the organization's name when it is known.
  void Function() addScanKeepingEraser(LocalEraser eraser) {
    _localErasers.add(eraser);
    return () => _localErasers.remove(eraser);
  }

  Future<void> _notifyErased(String orgId,
      {bool strict = false,
      bool keepScans = false,
      String? orgName,
      bool listeners = true}) async {
    for (final l in listeners ? List.of(_erasedListeners) : const []) {
      try {
        l(orgId);
      } catch (_) {
        // a listener must never block the erasure
      }
    }
    try {
      await Future.wait([
        for (final eraser in List.of(_localErasers))
          Future.sync(() => eraser(orgId,
              strict: strict, keepScans: keepScans, orgName: orgName)),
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

  @override
  String? get cachedPin => _organizerPin;

  @override
  Future<String?> readPin() async {
    if (!await _tryLoad() || _phoneWipeRecorded) {
      throw const TokenStoreReadException();
    }
    return _organizerPin;
  }

  @override
  Future<void> writePin(String? previous, String encoded) async {
    if (!_loaded ||
        _closed ||
        _phoneWipeRecorded ||
        committingBindingChange ||
        hasPendingPairPublication ||
        _organizerPin != previous) {
      throw const LocalErasureException();
    }
    _organizerPin = encoded;
    _dirty = true;
    await _persistStrictly(
        canPersist: () =>
            !_closed && !_phoneWipeRecorded && _organizerPin == encoded);
  }

  Future<bool> _tryLoad() async {
    if (_loaded) return true;
    final TokenState stored;
    final Map<String, String> invalidated;
    final Set<String> selectionFence;
    try {
      stored = await _store.read().timeout(storeTimeout);
      invalidated =
          await _store.readInvalidatedPairings().timeout(storeTimeout);
      selectionFence = await _store.readSelectionFence().timeout(storeTimeout);
    } catch (_) {
      return false;
    }
    if (_loaded) return true;
    _organizerPin = stored.organizerPin;
    if (stored.hasPendingWipe) {
      _pendingErasure = Set.unmodifiable(stored.pendingErasure);
      _phoneWipeRecorded = true;
      _state = const TokenState();
      _forgottenUnloaded.clear();
      _loaded = true;
      return true;
    }
    _journalErasures.addAll([
      for (final entry in invalidated.entries)
        if (stored.orgs[entry.value]?.pairingId == entry.key ||
            (stored.orgs[entry.value] == null &&
                stored.deferredErasure.contains(entry.value)))
          entry.value,
    ]);
    _deferredErasure = Set.unmodifiable({
      ...stored.deferredErasure,
      ..._deferredErasure,
      ..._journalErasures,
    });
    // What is in memory (pairings made while the storage was unreadable) wins
    // over what was stored; what was forgotten meanwhile stays forgotten.
    final orgs = <String, OrgTokens>{
      for (final e in stored.orgs.entries)
        if (!_forgottenUnloaded.contains(e.key) &&
            !_deferredErasure.contains(e.key))
          e.key: e.value,
      for (final e in _state.orgs.entries)
        if (!_deferredErasure.contains(e.key)) e.key: e.value,
    };
    _recoveredSelectionPairings.addAll([
      for (final binding in orgs.values)
        if (binding.recoveryRefreshPending ||
            selectionFence.contains(binding.pairingId))
          binding.pairingId,
    ]);
    final sel = _state.selected ??
        (invalidated.containsKey(stored.selectionSourcePairing)
            ? null
            : stored.selected);
    final selectedTokens = orgs[sel];
    _state = TokenState(
        orgs: orgs,
        selected: selectedTokens == null ||
                _recoveredSelectionPairings.contains(selectedTokens.pairingId)
            ? null
            : sel);
    _forgottenUnloaded.clear();
    _loaded = true;
    if (_journalRecoveryStarted) resumeSelectionErasures();
    return true;
  }

  /// Changes the state at once and writes it. Never throws: a write that
  /// keeps failing leaves the tokens working from memory, and it is retried
  /// on the next commit or request. Completes once the write is done (or
  /// given up), so a new pair is on disk before anyone else uses it.
  Future<void> _commit(TokenState next) {
    _state = next;
    _dirty = true;
    if (_pendingReplacementWrites.isNotEmpty ||
        _pendingSelectionWrite != null) {
      return Future.value();
    }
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

  Future<void> _writeStore(TokenState snapshot) =>
      _trackStoreWrite(() => _store.write(snapshot));

  Future<void> _trackStoreWrite(Future<void> Function() mutate) {
    final write = Future.sync(mutate);
    _storeWrites.add(write);
    return write.whenComplete(() {
      _storeWrites.remove(write);
    });
  }

  Future<void> _flush() async {
    _flushQueued = false;
    if (!_dirty ||
        _pendingReplacementWrites.isNotEmpty ||
        _pendingSelectionWrite != null) return;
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
        final pin = _organizerPin;
        final snapshot = wiping
            ? TokenState(
                pendingErasure: pending, wipePending: true, organizerPin: pin)
            : TokenState(
                orgs: tokens.orgs,
                selected: tokens.selected,
                deferredErasure: deferred,
                organizerPin: pin);
        await _writeStore(snapshot).timeout(storeTimeout);
        if (identical(tokens, _state) &&
            identical(pending, _pendingErasure) &&
            identical(deferred, _deferredErasure) &&
            pin == _organizerPin &&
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
    if (_dirty &&
        !_flushQueued &&
        !_closed &&
        !_phoneWipeRecorded &&
        _pendingReplacementWrites.isEmpty &&
        _pendingSelectionWrite == null) {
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
    if (tokens.accessExpiresAt.difference(tokenClock?.call() ?? _now()) <=
        refreshLeeway) {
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
        if (!still.accessExpiresAt.isAfter(tokenClock?.call() ?? _now()))
          rethrow;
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

  List<Future<void>> _activeRefreshes({String? except}) => [
        for (final entry in _refreshing.entries)
          if (entry.key.$1 != except &&
              _state.orgs[entry.key.$1]?.pairingId == entry.key.$2)
            entry.value.then<void>((_) {}, onError: (Object _) {}),
      ];

  /// One refresh per pairing at a time; callers share its result.
  Future<OrgTokens> _refresh(String org, OrgTokens current) {
    final key = (org, current.pairingId);
    final running = _refreshing[key];
    if (running != null) return running;
    if (committingBindingChange || hasPendingPairPublication) {
      // A server refresh consumes a credential. Do not send it when the
      // new token set cannot be saved independently of this publication.
      return Future.error(
          const NetworkException('token renewal waits for secure storage'));
    }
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
    final _Renewal renewed;
    try {
      renewed = await _requestRenewal(current.refreshToken);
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
    final next = _withRenewal(latest, renewed);
    // On disk before the waiting requests use it (A.3).
    await _commit(TokenState(
        orgs: {..._state.orgs, org: next}, selected: _state.selected));
    return next;
  }

  Future<_Renewal> _startRecoveryRenewal((String, String) credential) =>
      _rawRecoveryRenewals.putIfAbsent(credential, () {
        final request = _requestRenewal(credential.$2, waitForTransport: true);
        unawaited(request.then<void>((_) {}, onError: (Object _) {
          if (identical(_rawRecoveryRenewals[credential], request)) {
            _rawRecoveryRenewals.remove(credential);
          }
        }));
        return request;
      });

  Future<_Renewal> _requestRenewal(String refreshToken,
      {bool waitForTransport = false}) async {
    final json = _decodeObject(await _send('POST', refreshPath,
        body: {'refresh_token': refreshToken},
        waitForTransport: waitForTransport));
    return (
      access: requireString(json, 'access_token'),
      expires: requireTime(json, 'access_expires_at'),
      refresh: requireString(json, 'refresh_token'),
      refreshEnds: _optionalTime(json['refresh_expires_at']),
    );
  }

  OrgTokens _withRenewal(OrgTokens binding, _Renewal renewed) =>
      binding.copyWith(
          accessToken: renewed.access,
          accessExpiresAt: renewed.expires,
          refreshToken: renewed.refresh,
          refreshExpiresAt: renewed.refreshEnds);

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
    bool waitForTransport = false,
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
      // The default deadline covers connecting, headers and body. A
      // recovery caller handles its own deadline without canceling transport.
      final receiving =
          (() async => http.Response.fromStream(await _http.send(req)))();
      res = await (waitForTransport ? receiving : receiving.timeout(timeout));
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
    _rawRecoveryRenewals.clear();
    _invalidationRetry?.cancel();
    _journalErasureRetry?.cancel();
    for (final t in _erasureRetries.values) {
      t.cancel();
    }
    _erasureRetries.clear();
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
