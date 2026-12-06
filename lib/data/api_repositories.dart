/// Repositories on the real Arena API. Sign-in, "who am I", token renewal
/// and unpairing exist on the server; sessions, scans, guests, the summary
/// and passes do not yet and answer [NotAvailableYetException].
library;

import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';

import '../api/api_client.dart';
import '../api/server_clock.dart';
import '../api/token_store.dart';
import '../api/api_exception.dart';
import '../api/pair_code.dart';
import '../api/scanner_models.dart';
import '../domain/models.dart';
import '../offline/decider.dart' show OfflineDecision, kOfflineDecisionTimeout;
import '../offline/engine.dart';
import 'repositories.dart';
import 'summary_builder.dart';

export '../api/server_clock.dart';

typedef _LocalInventory = ({Set<String> organizations, bool unknown});
typedef _PairSnapshot = ({UnpairScans scans, Set<(bool, String)> entries});
typedef _UnpairSnapshot = ({
  _LocalInventory inventory,
  UnpairScans scans,
  Set<(String, bool, String)> entries,
});

class ApiDeviceRepository implements DeviceRepository {
  ApiDeviceRepository(this._client,
      {required this.platform,
      this.deviceLabel = '',
      this.linkHost,
      OfflineEngine? offline,
      SessionsCacheStore? sessionsCache,
      this.unpairUploadTimeout = const Duration(seconds: 10)})
      : _offline = offline,
        _sessionsCache = sessionsCache {
    _current = _fromState();
    _sub = _client.revoked.listen((e) {
      // Another organization than the one in use: it just disappears from
      // the list, the screen in front of the person stays.
      if (!e.wasSelected || hasPendingUnpair) return;
      _current = _fromState();
      if (!_changes.isClosed) {
        _changes.add(
            DeviceChange(_current, revoked: true, revokedOrgName: e.orgName));
      }
    });
  }

  final ApiClient _client;
  final OfflineEngine? _offline;
  final SessionsCacheStore? _sessionsCache;

  /// How long "Disconnect" waits for the queue to go up.
  final Duration unpairUploadTimeout;

  /// `ios`, `android` or `other`.
  final String platform;
  final String deviceLabel;

  /// The host a pasted pairing link must name; the API host by default.
  final String? linkHost;

  DeviceInfo? _current;
  Future<void>? _unpairFlight;
  int _pairEpoch = 0;
  _UnpairSnapshot? _warnedSnapshot;

  bool get hasPendingUnpair =>
      _unpairFlight != null || _client.phoneWipePending;

  bool get bindingChangePending =>
      _client.committingBindingChange || _client.hasPendingPairPublication;

  /// Organizations where a route answered 403 `pass_closed`: the pass counts
  /// as closed even before `me` says so.
  final Set<String> _closedSeen = {};
  late final StreamSubscription<RevokedEvent> _sub;
  final _changes = StreamController<DeviceChange>.broadcast();

  DeviceInfo? _fromState() {
    final t = _client.state.current;
    if (t == null) return null;
    final info = ScannerMe.fromJson(t.me).toDeviceInfo();
    return t.passCloseRecorded || _closedSeen.contains(t.orgId)
        ? info.copyWith(passClosed: true)
        : info;
  }

  /// A route answered 403 `scanner_app.pass_closed`: the pass is closed from
  /// now on, whatever the cached `me` says; `me` is read again. No tokens
  /// are erased. [orgId] is the organization the failed REQUEST belonged to
  /// (captured before it was sent); the selected one when omitted.
  Future<void> passClosedSeen([String? orgId]) async {
    final org = orgId ?? _client.state.selected;
    if (org == null) return;
    _offline?.markPassClosed(org);
    if (!_closedSeen.add(org)) return;
    if (org == _client.state.selected) {
      _current = _fromState();
      if (!_changes.isClosed) _changes.add(DeviceChange(_current));
    }
    await _refreshOrg(org);
  }

  /// The tokens of [org] were wiped after its closed pass had nothing left
  /// to upload (V.1): the screens follow the device state.
  void orgWiped(String org) {
    _closedSeen.remove(org);
    if (hasPendingUnpair) return;
    _current = _fromState();
    if (!_changes.isClosed) _changes.add(DeviceChange(_current));
  }

  @override
  DeviceInfo? get current => _current;

  ({
    String? organization,
    String? pairing,
    DeviceRole? role,
    bool hasOrganizations,
  }) get selectedPairing {
    final tokens = _client.state.current;
    final me = tokens?.me;
    final role = switch (me?['kind']) {
      'pass' => DeviceRole.controller,
      'organizer' when me?['pass'] == null => DeviceRole.organizer,
      _ => null,
    };
    return (
      organization: tokens?.orgId,
      pairing: tokens?.pairingId,
      role: role,
      hasOrganizations: _client.state.orgs.isNotEmpty,
    );
  }

  @override
  Stream<DeviceChange> get changes => _changes.stream;

  @override
  List<PairedOrganization> get pairedOrganizations => [
        for (final o in _client.pairedOrganizations)
          PairedOrganization(o.id, o.name,
              passLabel: _passLabelOf(o.id),
              selected: _client.state.selected == o.id)
      ];

  String? _passLabelOf(String orgId) {
    final me = _client.state.orgs[orgId]?.me;
    if (me == null) return null;
    final label = ScannerMe.fromJson(me).passLabel?.trim();
    return label == null || label.isEmpty ? null : label;
  }

  @override
  Future<DeviceInfo?> selectOrganization(String id,
      {bool Function()? canSelect}) async {
    try {
      await _client.selectOrganization(id, canSelect: canSelect);
    } on SelectionPublicationPending catch (pending) {
      throw SelectionPublicationPending(pending.completion.then((changed) {
        if (changed) {
          _current = _fromState();
          if (!_changes.isClosed) _changes.add(DeviceChange(_current));
        }
        return changed;
      }));
    }
    return _current = _fromState();
  }

  @override
  Future<DeviceInfo?> pair(String linkOrCode, {String? controllerName}) =>
      pairConfirming(linkOrCode, controllerName: controllerName);

  /// The organization a pairing answer names, or null.
  static String? _orgOf(Map<String, dynamic> res) {
    final me = res['me'];
    final org = me is Map ? me['organization'] : null;
    final id = org is Map ? org['id'] : null;
    return id is String && id.isNotEmpty ? id : null;
  }

  Future<void> _uploadBeforeErasing(OfflineEngine e, String org) async {
    if (_client.state.orgs.containsKey(org)) {
      try {
        await e.uploadOrg(org).timeout(unpairUploadTimeout);
      } on TimeoutException {
        // The inspection below counts what is still saved on the phone.
      }
    }
  }

  Future<_PairSnapshot> _inspectOrgBeforeErasing(
      OfflineEngine e, String org) async {
    try {
      return await e.inspectBeforeErasing(org).timeout(unpairUploadTimeout);
    } catch (_) {
      return (
        scans: (unsent: 0, kept: const KeptScans(unknown: true)),
        entries: <(bool, String)>{},
      );
    }
  }

  Future<_LocalInventory> _localInventory() async {
    final organizations = {
      ..._client.state.orgs.keys,
      ..._client.deferredErasure,
      ..._client.pendingErasure,
    };
    var unknown = false;
    final cache = _sessionsCache;
    final e = _offline;
    for (final read in [
      if (cache != null) cache.organizationIds,
      if (e != null) e.localOrganizationIds,
    ]) {
      try {
        organizations.addAll(await read().timeout(unpairUploadTimeout));
      } catch (_) {
        unknown = true;
      }
    }
    if (e != null) {
      try {
        final unattributed = await e
            .hasUnattributedScannerData(organizations)
            .timeout(unpairUploadTimeout);
        unknown = unknown || unattributed;
      } catch (_) {
        unknown = true;
      }
    }
    return (organizations: organizations, unknown: unknown);
  }

  /// "Delete data and unpair this phone" covers EVERY organization the phone
  /// holds, so the warning adds up all of them.
  @override
  Future<UnpairScans> uploadBeforeUnpair() async {
    final snapshot = await _inspectUnpair(upload: true);
    _warnedSnapshot = snapshot;
    return snapshot.scans;
  }

  Future<_UnpairSnapshot> _inspectUnpair({required bool upload}) async {
    final inventory = await _localInventory();
    var unsent = 0;
    var notAccepted = 0;
    var unreadable = 0;
    var unknown = inventory.unknown;
    final entries = <(String, bool, String)>{};
    final e = _offline;
    if (e != null) {
      for (final org in inventory.organizations) {
        if (upload) await _uploadBeforeErasing(e, org);
        final local = await _inspectOrgBeforeErasing(e, org);
        final (unsent: left, kept: k) = local.scans;
        unsent += left;
        notAccepted += k.notAccepted;
        unreadable += k.unreadable;
        unknown = unknown || k.unknown;
        entries.addAll(local.entries.map((entry) => (org, entry.$1, entry.$2)));
      }
    }
    return (
      inventory: inventory,
      scans: (
        unsent: unsent,
        kept: KeptScans(
            notAccepted: notAccepted, unreadable: unreadable, unknown: unknown),
      ),
      entries: entries,
    );
  }

  bool _sameUnpairSnapshot(_UnpairSnapshot a, _UnpairSnapshot b) {
    return a.inventory.organizations.length ==
            b.inventory.organizations.length &&
        a.inventory.organizations.containsAll(b.inventory.organizations) &&
        _sameScanCounts(a.scans, b.scans) &&
        a.entries.length == b.entries.length &&
        a.entries.containsAll(b.entries);
  }

  bool _sameScanCounts(UnpairScans left, UnpairScans right) =>
      left.unsent == right.unsent &&
      left.kept.notAccepted == right.kept.notAccepted &&
      left.kept.unreadable == right.kept.unreadable &&
      left.kept.unknown == right.kept.unknown;

  /// Before a new device of an organization the phone already holds replaces
  /// the old one (which erases the old one's local data): the old device's
  /// queue goes up with its own tokens, bounded by [unpairUploadTimeout].
  /// What is still not sent is lost only when [confirmUnsent] says so, and
  /// records the server did not accept (or that cannot be read) only when
  /// [confirmKept] says so; without them, or on "no", the old device and its
  /// scans stay and [PairFailure.unsentKept] is thrown.
  Future<void> _confirmBeforeReplacing(
      OfflineEngine e,
      String org,
      Future<bool> Function(int unsent)? confirmUnsent,
      Future<bool> Function(KeptScans kept)? confirmKept) async {
    var before = await _inspectOrgBeforeErasing(e, org);
    while (true) {
      final (:unsent, :kept) = before.scans;
      if (unsent > 0 && !(await confirmUnsent?.call(unsent) ?? false)) {
        throw const PairException(PairFailure.unsentKept);
      }
      if (kept.any && !(await confirmKept?.call(kept) ?? false)) {
        throw const PairException(PairFailure.unsentKept);
      }
      final after = await _inspectOrgBeforeErasing(e, org);
      if (_sameScanCounts(before.scans, after.scans) &&
          before.entries.length == after.entries.length &&
          before.entries.containsAll(after.entries)) {
        return;
      }
      before = after;
    }
  }

  /// [pair], with the question asked when a re-pairing would lose scans.
  Future<DeviceInfo?> pairConfirming(String linkOrCode,
      {String? controllerName,
      Future<bool> Function(int unsent)? confirmUnsent,
      Future<bool> Function(KeptScans kept)? confirmKept,
      bool Function()? canPair}) async {
    if (hasPendingUnpair) {
      throw const PairException(PairFailure.network);
    }
    if (_client.hasPendingPairPublication) {
      throw const PairException(PairFailure.storagePending);
    }
    final pairEpoch = _pairEpoch;
    // Checked here, so a wrong length, a foreign host or scheme never
    // reaches the server.
    final code = parsePairInput(linkOrCode, host: linkHost);
    if (code == null) return null;
    if (!_client.storageReadable) await _client.init();
    if (!_client.storageReadable ||
        hasPendingUnpair ||
        pairEpoch != _pairEpoch) {
      throw const PairException(PairFailure.network);
    }
    final name = controllerName?.trim() ?? '';
    final originalBindings = _client.state.orgs.values.toList(growable: false);
    final selectionAtStart = _client.state.selected;
    Map<String, dynamic>? provisionalPair;
    try {
      if (canPair?.call() == false) {
        throw const PairException(PairFailure.pinRequired);
      }
      final res = await _client.postPublic('/v1/scanner-app/pair', {
        'code': code,
        'platform': platform,
        'device_label': deviceLabel,
        if (name.isNotEmpty) 'controller_name': name,
      });
      provisionalPair = res;
      if (pairEpoch != _pairEpoch || canPair?.call() == false)
        throw const PairException(PairFailure.network);
      final org = _orgOf(res);
      final e = _offline;
      if (e != null && org != null) await _uploadBeforeErasing(e, org);
      try {
        if (e != null && org != null) {
          await e.pauseQueueWrites().timeout(unpairUploadTimeout);
          await _confirmBeforeReplacing(e, org, confirmUnsent, confirmKept);
        }
        await _client.addDevice(res,
            eraseUnboundData: _offline != null || _sessionsCache != null,
            canPublish: () =>
                pairEpoch == _pairEpoch && canPair?.call() != false);
        provisionalPair = null;
      } finally {
        if (e != null && org != null) e.resumeQueueWrites();
      }
      _closedSeen.clear();
    } on ApiException catch (e) {
      switch (e.code) {
        case kCodeNotFound:
          throw const PairException(PairFailure.codeNotFound);
        case kPassFull:
          throw const PairException(PairFailure.passFull);
        case kTooManyAttempts:
          throw PairException(PairFailure.tooManyAttempts,
              retryAfter: e.retryAfter);
      }
      throw const PairException(PairFailure.network);
    } on BadResponseException {
      throw const PairException(PairFailure.badResponse);
    } on NetworkException {
      throw const PairException(PairFailure.network);
    } on PairPublicationPending catch (pending) {
      final waiting = provisionalPair;
      provisionalPair = null;
      unawaited(pending.completion.then<void>((_) {
        _current = _fromState();
        if (!_changes.isClosed) _changes.add(DeviceChange(_current));
      }, onError: (Object _, StackTrace __) async {
        if (waiting != null) {
          await _client.revokeProvisionalPair(waiting, originalBindings);
        }
      }));
      throw const PairException(PairFailure.storagePending);
    } on LocalErasureException {
      throw const PairException(PairFailure.network);
    } finally {
      final abandoned = provisionalPair;
      if (abandoned != null) {
        await _client.revokeProvisionalPair(abandoned, originalBindings);
      }
      if (_client.state.selected != selectionAtStart) {
        _current = _fromState();
        if (!_changes.isClosed) _changes.add(DeviceChange(_current));
      }
    }
    return _current = _fromState();
  }

  /// Every organization of this phone: the server is told (bounded in time),
  /// and all local data must be erased before reporting success.
  @override
  Future<void> unpair() {
    final active = _unpairFlight;
    if (active != null) return active;
    if (_client.committingBindingChange) {
      return Future.error(const LocalErasureException());
    }
    _pairEpoch++;
    return _unpairFlight = _unpairAll().whenComplete(() {
      _unpairFlight = null;
    });
  }

  Future<void> _unpairAll() async {
    try {
      await _offline?.pauseQueueWrites().timeout(unpairUploadTimeout);
      final warned = _warnedSnapshot;
      final _LocalInventory inventory;
      if (!_client.phoneWipePending && warned != null) {
        final current = await _inspectUnpair(upload: false);
        inventory = current.inventory;
        if (!_sameUnpairSnapshot(warned, current)) {
          _warnedSnapshot = current;
          throw UnpairScansChanged(current.scans);
        }
      } else {
        inventory = await _localInventory();
      }
      await _client.beginPhoneUnpair(inventory.organizations);
      _warnedSnapshot = null;
      await _erasePhoneData();
    } finally {
      _offline?.resumeQueueWrites();
    }
  }

  Future<void> _erasePhoneData() async {
    var failed = false;
    for (final org in _client.pendingErasure) {
      try {
        await _client.unpair(org);
      } on LocalErasureException {
        // Continue with the other organizations and retry this one on request.
        failed = true;
      }
    }
    if (failed) throw const LocalErasureException();
    try {
      await _offline?.eraseRemainingScannerData();
      final cache = _sessionsCache;
      if (cache != null) {
        for (final org in await cache.organizationIds()) {
          await cache.delete(org);
        }
      }
    } catch (_) {
      throw const LocalErasureException();
    }
    await _client.finishPhoneUnpair();
    _closedSeen.clear();
    _current = _fromState();
  }

  @override
  Future<void> refresh() async {
    final org = _client.state.selected;
    if (org == null) return;
    await _refreshOrg(org);
  }

  Future<void> _refreshOrg(String org) async {
    final binding = _client.state.orgs[org];
    if (binding == null) return;
    final pairing = binding.pairingId;
    final wasClosed = binding.passCloseRecorded ||
        ScannerMe.fromJson(binding.me).passClosed ||
        _closedSeen.contains(org);
    final epoch = _offline?.copyEpoch(org);
    bool stillCurrent() =>
        _client.state.orgs[org]?.pairingId == pairing &&
        _offline?.copyEpoch(org) == epoch;
    try {
      final me = await _client.authed('GET', '/v1/scanner-app/me', orgId: org);
      if (!stillCurrent()) return;
      await _client.updateMe(org, me, expectedPairing: pairing);
      if (!stillCurrent()) return;
      // The pass is back: the "seen closed" mark of this organization goes.
      final stored = _client.state.orgs[org]?.me;
      if (stored != null && !ScannerMe.fromJson(stored).passClosed) {
        if (epoch != null && wasClosed) {
          _offline?.passReopened(org, pairing, epoch);
        }
        _closedSeen.remove(org);
      }
      if (org == _client.state.selected) {
        _current = _fromState();
        if (!_changes.isClosed) _changes.add(DeviceChange(_current));
      }
    } catch (_) {
      // revoked: the revocation event already told the UI; network, 5xx,
      // a broken answer: keep the cached one
    }
  }

  /// No server route lists the devices yet; Settings shows "none".
  @override
  Future<List<ScannerDevice>> myDevices() async => const [];

  void dispose() {
    _sub.cancel();
    _changes.close();
  }
}

/// Where the last received sessions list of each organization is kept.
/// Entries are erased together with the organization's tokens.
abstract class SessionsCacheStore {
  Future<String?> read(String orgId);
  Future<void> write(String orgId, String value);
  Future<void> delete(String orgId);
  Future<Set<String>> organizationIds();
}

class MemorySessionsCacheStore implements SessionsCacheStore {
  final Map<String, String> data = {};
  @override
  Future<String?> read(String orgId) async => data[orgId];
  @override
  Future<void> write(String orgId, String value) async => data[orgId] = value;
  @override
  Future<void> delete(String orgId) async => data.remove(orgId);
  @override
  Future<Set<String>> organizationIds() async => data.keys.toSet();
}

/// Secure storage, one key per organization.
class SecureSessionsCacheStore implements SessionsCacheStore {
  SecureSessionsCacheStore([FlutterSecureStorage? storage])
      : _storage = storage ?? SecureTokenStore.defaultStorage;
  final FlutterSecureStorage _storage;
  static const _prefix = 'scanner_sessions_v1_';
  static String keyOf(String orgId) => '$_prefix$orgId';

  @override
  Future<Set<String>> organizationIds() =>
      storedOrganizationIds(_storage, _prefix);

  @override
  Future<String?> read(String orgId) => _storage.read(key: keyOf(orgId));
  @override
  Future<void> write(String orgId, String value) =>
      _storage.write(key: keyOf(orgId), value: value);
  @override
  Future<void> delete(String orgId) => _storage.delete(key: keyOf(orgId));
}

const kSessionNotFound = 'scanner_app.session_not_found';

/// Sessions of this device (spec 69, appendix B).
class ApiSessionsRepository implements SessionsRepository {
  ApiSessionsRepository(this._client, this._cache,
      {DateTime Function()? now,
      this.clock,
      this.onPassClosed,
      OfflineEngine? offline})
      : _now = now ?? DateTime.now,
        _offline = offline {
    _removeListener = _client.addLocalEraser(_erase);
  }

  static const listPath = '/v1/scanner-app/sessions';

  final ApiClient _client;
  final SessionsCacheStore _cache;
  final DateTime Function() _now;
  final OfflineEngine? _offline;
  late final void Function() _removeListener;

  /// Learns the server's clock from every fresh list.
  final ServerClock? clock;

  /// A route answered 403 `scanner_app.pass_closed` for the organization
  /// the request was sent for.
  final Future<void> Function(String? orgId)? onPassClosed;

  /// How many times each organization was erased. A list request that was in
  /// flight during an erase must not leave its copy behind, even when the
  /// organization is paired again before that copy is written.
  final Map<String, int> _erasures = {};
  final Map<String, Set<Future<void>>> _cacheWrites = {};

  Future<void> _erase(String orgId, {required bool strict}) async {
    _erasures[orgId] = (_erasures[orgId] ?? 0) + 1;
    if (strict) await Future.wait(_cacheWrites[orgId]?.toList() ?? []);
    await _cache.delete(orgId);
  }

  void dispose() => _removeListener();

  @override
  Future<List<EventSession>> list() async => (await snapshot()).sessions;

  /// Asks the server (conditionally); on a network error or 5xx answers with
  /// the last list received, marked [SessionsSnapshot.fromCache]. A device
  /// revocation and a broken answer are not hidden by the copy.
  Future<SessionsSnapshot> snapshot() async {
    final org = _client.state.selected;
    if (org == null) throw NotPairedException('');
    final pairing = _client.state.orgs[org]?.pairingId;
    final erasesAtStart = _erasures[org] ?? 0;
    void requireCurrent() {
      if (pairing == null ||
          _client.state.selected != org ||
          _client.state.orgs[org]?.pairingId != pairing ||
          _client.isErasingOrganization(org) ||
          (_erasures[org] ?? 0) != erasesAtStart) {
        throw NotPairedException(org);
      }
    }

    SessionsSnapshot result(_CachedList list, {bool fromCache = false}) {
      requireCurrent();
      return list.toSnapshot(fromCache: fromCache);
    }

    requireCurrent();
    final cached = await _readCache(org);
    requireCurrent();
    try {
      final res =
          await _client.authedResponse('GET', listPath, orgId: org, headers: {
        if (cached?.etag != null) 'If-None-Match': cached!.etag!,
      });
      requireCurrent();
      final received = _now();
      if (res.statusCode == 304) {
        if (cached == null) {
          throw const BadResponseException('304 without a stored list');
        }
        // still current: keep the list, remember that it was confirmed now
        final kept = _CachedList(cached.body, cached.etag, received);
        await _writeCache(org, kept, erasesAtStart);
        return result(kept);
      }
      final Map<String, dynamic> body;
      try {
        final v = jsonDecode(utf8.decode(res.bodyBytes));
        if (v is! Map) throw const FormatException('not an object');
        body = v.cast<String, dynamic>();
        parseSessionsList(body, receivedAt: received); // validates
      } on FormatException catch (e) {
        throw BadResponseException(e.message);
      }
      final serverTime = DateTime.tryParse('${body['server_time']}');
      if (serverTime != null) clock?.observe(serverTime, receivedAt: received);
      final fresh = _CachedList(body, res.headers['etag'], received);
      await _writeCache(org, fresh, erasesAtStart);
      return result(fresh);
    } on NetworkException {
      requireCurrent();
      if (cached != null) return result(cached, fromCache: true);
      rethrow;
    } on ApiException catch (e) {
      requireCurrent();
      if (e.status == 403 && e.code == kPassClosed) {
        await _passClosed(org);
        requireCurrent();
        if (cached != null) return result(cached, fromCache: true);
        rethrow;
      }
      if (e.isServerError && cached != null) {
        return result(cached, fromCache: true);
      }
      rethrow;
    }
  }

  Future<void> _passClosed(String? org) async {
    if (org != null) _offline?.markPassClosed(org);
    try {
      await onPassClosed?.call(org);
    } catch (_) {
      // telling the app is best effort
    }
  }

  Future<_CachedList?> _readCache(String org) async {
    try {
      final raw = await _cache.read(org);
      if (raw == null) return null;
      final j = (jsonDecode(raw) as Map).cast<String, dynamic>();
      final c = _CachedList(
        (j['body'] as Map).cast<String, dynamic>(),
        j['etag'] as String?,
        DateTime.parse(j['received_at'] as String),
      );
      c.toSnapshot(); // must parse
      return c;
    } catch (_) {
      return null; // unreadable copy: as if there were none
    }
  }

  /// [erasesAtStart] is the organization's erase count when the request
  /// began. If it changed, the organization was erased while this list was in
  /// flight: nothing is written, and an entry written meanwhile is removed,
  /// even if the organization is present again.
  Future<void> _writeCache(String org, _CachedList c, int erasesAtStart) {
    final pending = _cacheWrites.putIfAbsent(org, () => {});
    final write = _storeCache(org, c, erasesAtStart);
    pending.add(write);
    return write.whenComplete(() {
      pending.remove(write);
      if (pending.isEmpty) _cacheWrites.remove(org);
    });
  }

  Future<void> _storeCache(String org, _CachedList c, int erasesAtStart) async {
    // The organization may have been disconnected while the call was in flight.
    if (!_client.state.orgs.containsKey(org)) return;
    if ((_erasures[org] ?? 0) != erasesAtStart) return;
    try {
      await _cache.write(org, jsonEncode(c.toJson()));
      if (!_client.state.orgs.containsKey(org) ||
          (_erasures[org] ?? 0) != erasesAtStart) {
        await _cache.delete(org);
      }
    } catch (_) {
      // the copy is a convenience; never fail the screen because of it
    }
  }

  @override
  Future<EventSession?> byId(String id) async {
    final org = _client.state.selected;
    try {
      final j = await _client
          .authed('GET', '$listPath/${Uri.encodeComponent(id)}', orgId: org);
      try {
        return parseSession(j);
      } on FormatException catch (e) {
        throw BadResponseException(e.message);
      }
    } on ApiException catch (e) {
      if (e.status == 404 && e.code == kSessionNotFound) return null;
      if (e.status == 403 && e.code == kPassClosed) await _passClosed(org);
      rethrow;
    }
  }

  /// Built from the offline copy only (spec 69, G.9): there is no server
  /// route for the summary. Without a copy it asks for one once.
  @override
  Future<SessionSummary> summary(String sessionId) async {
    final org = _client.state.selected;
    final e = _offline;
    if (e == null) throw const NotAvailableYetException();
    if (org == null) throw NotPairedException('');
    var view = await e.guestCopy(org, sessionId);
    if (view == null) {
      await e.syncSession(org, sessionId);
      view = await e.guestCopy(org, sessionId);
    }
    if (view == null) return const SessionSummary.noCopy();
    return summaryFromCopy(view);
  }

  /// The summary screen of [sessionId] opened: the session is followed (the
  /// socket's hints bring its changes) and brought up to date once, when
  /// there is a connection. Never throws.
  Future<void> followSession(String sessionId) async {
    final org = _client.state.selected;
    final e = _offline;
    if (org == null || e == null) return;
    try {
      await e.attach(org, sessionId);
      await e.idle;
    } catch (_) {
      // the screen shows what the phone holds
    }
  }
}

class _CachedList {
  _CachedList(this.body, this.etag, this.receivedAt);
  final Map<String, dynamic> body;
  final String? etag;
  final DateTime receivedAt;

  SessionsSnapshot toSnapshot({bool fromCache = false}) =>
      parseSessionsList(body, receivedAt: receivedAt, fromCache: fromCache);

  Map<String, dynamic> toJson() => {
        'body': body,
        'etag': etag,
        'received_at': receivedAt.toUtc().toIso8601String(),
      };
}

/// A v4 UUID from [random] (`Random.secure()` in the app).
String newUuidV4(Random random) {
  final b = List<int>.generate(16, (_) => random.nextInt(256));
  b[6] = (b[6] & 0x0f) | 0x40;
  b[8] = (b[8] & 0x3f) | 0x80;
  final h = [for (final x in b) x.toRadixString(16).padLeft(2, '0')].join();
  return '${h.substring(0, 8)}-${h.substring(8, 12)}-${h.substring(12, 16)}-'
      '${h.substring(16, 20)}-${h.substring(20)}';
}

class _PendingScan {
  _PendingScan(this.scanId, this.createdAt, this.record);
  final String scanId;
  final DateTime createdAt;

  /// Sent again unchanged after a failure: the same `scan_id`, the same time.
  final Map<String, dynamic> record;
}

class _LastEntry {
  _LastEntry(this.sessionId, this.scanId, this.label, this.at, {this.ticketId});
  final String sessionId;
  final String scanId;
  final String label;
  final DateTime at;

  /// The ticket this entry marked, to take the mark out of the offline copy
  /// when the entry is undone.
  final String? ticketId;
}

/// A manual mark made on this phone, kept for the undo window (the same
/// window as the last scan's) whatever happens to the copy meanwhile.
class _ManualMark {
  _ManualMark(this.scanId, this.at);
  final String scanId;
  final DateTime at;
}

class _CountersAt {
  _CountersAt(this.counters, this.tick);
  final ScanCounters counters;

  /// When this value ARRIVED, on the repository's own monotonic counter.
  final int tick;
}

/// Scans on the real API (spec 69, appendices B and G). One request per scan.
/// With an [OfflineEngine] a scan the server does not answer within
/// [decisionTimeout] (or at all) is decided by the phone from its copy of the
/// session and queued with the same `scan_id`; without one, such a scan is
/// reported as "not confirmed" and the person scans again.
typedef _ScanBinding = ({String org, String pairingId, int generation});

class ApiScanRepository
    implements
        ScanRepository,
        ScanNoticeSource,
        ExitNoticeAcknowledger,
        NotAcceptedSource,
        UnverifiedFreezeStatusSource,
        SessionDetach {
  ApiScanRepository(
    this._client, {
    ServerClock? clock,
    DateTime Function()? now,
    Random? random,
    this.onPassClosed,
    this.retryWindow = const Duration(minutes: 10),
    OfflineEngine? offline,
    this.decisionTimeout = kOfflineDecisionTimeout,
  })  : clock = clock ?? ServerClock(),
        _now = now ?? DateTime.now,
        _random = random ?? Random.secure(),
        _offline = offline {
    _removeListener = _client.addErasedListener((_) => _forget());
    final e = _offline;
    if (e != null) {
      e.onLink = (ok) => ok ? _ok() : _failed();
      e.onCounters = (c) => _counters[c.sessionId] = _CountersAt(c, ++_tick);
      e.onManualAnswer = (sid, tid, scanId, admitted) {
        final key = '$sid|$tid';
        if (admitted) {
          _marks[key] = _ManualMark(scanId, _now());
        } else if (_marks[key]?.scanId == scanId) {
          _marks.remove(key); // no "Undo" for a mark the server rejected
        }
      };
    }
  }

  static const scansPath = '/v1/scanner-app/scans';

  final ApiClient _client;
  final ServerClock clock;
  final DateTime Function() _now;
  final Random _random;
  final OfflineEngine? _offline;

  /// How long the server has to answer before the phone decides by its copy.
  final Duration decisionTimeout;

  /// A route answered 403 `scanner_app.pass_closed` for the organization the
  /// request was sent for (re-reads `me`).
  final Future<void> Function(String? orgId)? onPassClosed;

  /// A scan that failed is sent again with the same `scan_id` for this long.
  final Duration retryWindow;
  late final void Function() _removeListener;

  final Map<String, _PendingScan> _pending = {};
  final Map<String, _CountersAt> _counters = {};

  /// `session|ticket` -> the manual mark made here, for its undo.
  final Map<String, _ManualMark> _marks = {};

  /// Counts what was forgotten: an answer of a request that began before a
  /// forget belongs to the old device and is dropped.
  int _gen = 0;
  int _tick = 0;

  _ScanBinding _captureBinding() {
    final org = _client.state.selected;
    final pairing = _client.state.orgs[org]?.pairingId;
    if (org == null || pairing == null) {
      throw const ScanNotConfirmedException();
    }
    final binding = (org: org, pairingId: pairing, generation: _gen);
    _requireBinding(binding);
    return binding;
  }

  bool _isCurrentBinding(_ScanBinding binding) =>
      binding.generation == _gen &&
      _client.state.orgs[binding.org]?.pairingId == binding.pairingId &&
      !_client.isErasingOrganization(binding.org);

  void _requireBinding(_ScanBinding binding) {
    if (!_isCurrentBinding(binding)) throw const ScanNotConfirmedException();
  }

  static final _freezeUuid = RegExp(
      r'^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}$');
  static bool _validFreezeUuid(String value) =>
      _freezeUuid.hasMatch(value) &&
      value != '00000000-0000-0000-0000-000000000000';

  /// Explicitly requested, informational read: no polling, local freeze,
  /// ACK or capability change follows this response.
  @override
  Future<UnverifiedFreezeStatus?> readUnverifiedFreezeStatus(
      String sessionId) async {
    if (!_validFreezeUuid(sessionId))
      throw const BadResponseException('invalid session identity');
    final binding = _captureBinding();
    String? deviceOf() {
      final device = _client.state.orgs[binding.org]?.me['device'];
      final id = device is Map ? device['id'] : null;
      return id is String && id.isNotEmpty ? id : null;
    }

    final deviceId = deviceOf();
    if (deviceId == null) throw const ScanNotConfirmedException();
    void requireCurrent() {
      _requireBinding(binding);
      if (_client.state.selected != binding.org || deviceOf() != deviceId) {
        throw const ScanNotConfirmedException();
      }
    }

    final Map<String, dynamic> body;
    try {
      body = await _client.authed(
          'GET', '/v1/scanner-app/sessions/$sessionId/freeze-staging',
          orgId: binding.org, followRedirects: false);
    } on ApiException catch (error) {
      requireCurrent();
      if (error.status == 404) return null;
      rethrow;
    } catch (_) {
      requireCurrent();
      rethrow;
    }
    requireCurrent();
    final round = body['round_id'];
    final revision = body['source_revision'];
    final target = body['target_enabled'];
    if (round is! String ||
        !_validFreezeUuid(round) ||
        body['session_id'] != sessionId ||
        revision is! int ||
        revision < 0 ||
        target is! bool ||
        body['ack_eligible'] != false ||
        body['state'] != 'staged_unverified') {
      throw const BadResponseException('invalid unverified freeze status');
    }
    return UnverifiedFreezeStatus(
      orgId: binding.org,
      pairingId: binding.pairingId,
      deviceId: deviceId,
      sessionId: sessionId,
      roundId: round,
      sourceRevision: revision,
      targetEnabled: target,
    );
  }

  Future<bool> _requireNoStaged(_ScanBinding binding, String sessionId) async {
    final engine = _offline;
    if (engine == null || !await engine.usable) return false;
    _requireBinding(binding);
    final state = await engine.open(binding.org, sessionId);
    _requireBinding(binding);
    if (state.stagedIntents.isNotEmpty) throw const ScanNotConfirmedException();
    return state.unreadable;
  }

  /// `session|code` -> the `scan_id` of the latest answered scan, for
  /// `override`.
  final Map<String, String> _scanIds = {};
  _LastEntry? _last;
  bool _online = true;
  DateTime? _offlineSince;

  void dispose() => _removeListener();

  @override
  Stream<SyncNotice> get notices =>
      _offline?.notices.where((n) {
        final org = _client.state.selected;
        return org != null &&
            n.sourceOrg == org &&
            n.sourcePairing != null &&
            n.sourcePairing == _client.state.orgs[org]?.pairingId;
      }) ??
      const Stream.empty();

  @override
  Future<List<SyncNotice>> noticeLog() async {
    final org = _client.state.selected;
    final e = _offline;
    if (org == null || e == null) return const [];
    final binding = _captureBinding();
    final result = await e.log(org);
    _requireBinding(binding);
    if (_client.state.selected != org) throw const ScanNotConfirmedException();
    return result;
  }

  @override
  Future<bool> acknowledgeExitNotice(String sessionId, String scanId,
      {required bool identityMismatch}) async {
    final binding = _captureBinding();
    final engine = _offline;
    if (engine == null) return false;
    final saved = await engine.acknowledgeExitNotice(
        binding.org, sessionId, scanId,
        identityMismatch: identityMismatch);
    _requireBinding(binding);
    return saved;
  }

  void _forget() {
    _gen++;
    _pending.clear();
    _counters.clear();
    _scanIds.clear();
    _marks.clear();
    _last = null;
  }

  /// The `scan_id` of the manual mark of [ticketId] made on this phone that
  /// can still be undone, or null.
  String? manualMarkId(String sessionId, String ticketId) {
    final m = _marks['$sessionId|$ticketId'];
    if (m == null) return null;
    if (_now().difference(m.at) >= LastAdmission.window) {
      _marks.remove('$sessionId|$ticketId');
      return null;
    }
    return m.scanId;
  }

  /// The scan screen of [sessionId] closed: hints stop syncing it.
  final Map<String, int> _open = {};

  @override
  void retainSession(String sessionId) =>
      _open[sessionId] = (_open[sessionId] ?? 0) + 1;

  @override
  void detachSession(String sessionId) {
    final n = (_open[sessionId] ?? 0) - 1;
    if (n > 0) {
      _open[sessionId] = n; // another screen of it is still open
      return;
    }
    _open.remove(sessionId);
    final org = _client.state.selected;
    if (org != null) _offline?.detach(org, sessionId);
  }

  void _ok() {
    final wasOffline = !_online;
    _online = true;
    _offlineSince = null;
    // A request got through after a failure: the queue and the changes go at
    // once, not at the next tick.
    final org = _client.state.selected;
    if (wasOffline && org != null) unawaited(_offline?.syncOrg(org));
  }

  void _failed() {
    if (!_online) return;
    _online = false;
    _offlineSince = _now();
  }

  Future<void> _closed(String? org, {_ScanBinding? binding}) async {
    final epoch = org != null && (binding == null || _isCurrentBinding(binding))
        ? _offline?.markPassClosed(org)
        : null;
    try {
      await onPassClosed?.call(org);
    } catch (_) {
      // telling the app is best effort
    }
    // The queue goes up first, then the copies go (V.1).
    if (org != null &&
        epoch != null &&
        (binding == null || _isCurrentBinding(binding))) {
      unawaited(_offline?.closeOrg(org, epoch: epoch));
    }
  }

  void _purge() {
    final now = _now();
    _pending.removeWhere((_, p) => now.difference(p.createdAt) >= retryWindow);
  }

  /// The pending record of [key]; a question asked again after a failure
  /// keeps its `scan_id`.
  _PendingScan _pendingFor(String key, Map<String, dynamic> fields) {
    _purge();
    var p = _pending[key];
    if (p == null) {
      final id = newUuidV4(_random);
      final at = _now();
      final clockSynced = clock.synced;
      final scannedAt = clockSynced ? clock.estimate(at) : at;
      p = _PendingScan(id, at, {
        'scan_id': id,
        ...fields,
        'scanned_at': scannedAt.toUtc().toIso8601String(),
        'clock_synced': clockSynced,
      });
      _pending[key] = p;
    }
    return p;
  }

  void _settle(String key, _PendingScan p) {
    if (identical(_pending[key], p)) _pending.remove(key);
  }

  Future<ScanAnswer> _send(
      String key, _PendingScan p, _ScanBinding binding) async {
    _requireBinding(binding);
    final org = binding.org;
    final Map<String, dynamic> body;
    try {
      body = await _client.authed('POST', scansPath, orgId: org, body: {
        'scans': [p.record],
      });
    } on NetworkException {
      _requireBinding(binding);
      _failed();
      throw const ScanNotConfirmedException();
    } on NotPairedException {
      throw const ScanNotConfirmedException();
    } on ApiException catch (e) {
      _requireBinding(binding);
      if (e.status == 403 && e.code == kPassClosed) {
        _settle(key, p);
        await _closed(org, binding: binding);
        _requireBinding(binding);
        throw const PassClosedException();
      }
      if (e.isServerError) {
        _failed();
        throw const ScanNotConfirmedException();
      }
      if (e.status == 429) throw const ScanNotConfirmedException();
      _settle(key, p);
      rethrow;
    } on BadResponseException {
      throw const ScanNotConfirmedException();
    }
    // The device identity was replaced or erased while this was in flight:
    // the answer belongs to the old one and is used for nothing.
    _requireBinding(binding);
    _ok();
    final ScanAnswer a;
    try {
      a = ScanAnswer.fromBody(body, p.scanId, kind: p.record['kind'] as String);
    } on FormatException {
      throw const ScanNotConfirmedException();
    }
    final serverTime = a.serverTime;
    if (serverTime != null) clock.observe(serverTime, receivedAt: _now());
    _settle(key, p);
    final c = a.counters;
    if (c != null) _counters[c.sessionId] = _CountersAt(c, ++_tick);
    if (a.reason == 'pass_closed') {
      await _closed(org, binding: binding);
      _requireBinding(binding);
      throw const PassClosedException();
    }
    return a;
  }

  /// Asks the server, and when it does not answer within [decisionTimeout]
  /// (or cannot be reached) hands the record to [offline] and answers null:
  /// the phone decided. The question stays in flight after the timeout; its
  /// late answer is compared with the phone's decision.
  Future<ScanAnswer?> _ask(
    _ScanBinding binding,
    String key,
    Map<String, dynamic> fields, {
    required Future<void> Function(String org, Map<String, dynamic> record)
        offline,
  }) async {
    // Offline mode off (iOS: no backup exclusion): only the server decides.
    _requireBinding(binding);
    final offlineOn = await _offline?.usable ?? false;
    _requireBinding(binding);
    final org = binding.org;
    final p = _pendingFor(key, fields);
    final sessionIds = fields['session_ids'];
    if (offlineOn &&
        _offline != null &&
        sessionIds is List &&
        sessionIds.length == 1 &&
        sessionIds.first is String) {
      await _offline!.guardStagedIntent(
          org, sessionIds.first as String, binding.pairingId, p.record);
      _requireBinding(binding);
    }
    final eng = _offline;
    final asked = Completer<void>();
    final late = Completer<void>();
    eng?.trackScanFlight(
        Future.wait([asked.future, late.future]).then<void>((_) {}));
    var awaitingLate = false;
    try {
      final sent = _send(key, p, binding);
      if (eng == null || !offlineOn) return await sent;
      try {
        final answer = await sent.timeout(decisionTimeout);
        _requireBinding(binding);
        return answer;
      } on TimeoutException {
        awaitingLate = true;
        unawaited(sent.then<void>((a) {
          if (_isCurrentBinding(binding)) eng.resolve(org, a);
        }, onError: (Object _) {}).whenComplete(() => late.complete()));
      } on ScanNotConfirmedException {
        // no connection, 5xx, 429 or a broken body: the phone decides
      }
      _requireBinding(binding);
      _settle(key, p); // settled by the phone: a new scan is a new scan_id
      await offline(org, p.record);
      _requireBinding(binding);
      return null;
    } finally {
      asked.complete();
      if (!awaitingLate) late.complete();
    }
  }

  /// This phone let the ticket of [code] in by a record still in its queue:
  /// the queue goes up first (within [decisionTimeout]). True when that
  /// record is still not on the server, and the phone must decide itself —
  /// a question now could let the same ticket in a second time.
  Future<bool> _mustDecideLocally(
      _ScanBinding binding, String sessionId, String code) async {
    final e = _offline;
    if (e == null) return false;
    final org = binding.org;
    try {
      if (!await e.hasUnsentOwnEntry(org, sessionId, code)) return false;
      _requireBinding(binding);
      try {
        await e.uploadOrg(org).timeout(decisionTimeout);
      } on TimeoutException {
        // still going up in the background
      }
      _requireBinding(binding);
      return await e.hasUnsentOwnEntry(org, sessionId, code);
    } catch (_) {
      return true; // when in doubt, never ask a question that admits
    }
  }

  @override
  Future<ScanResult> submit(String sessionId, String code,
      {bool checkOnly = false}) async {
    final binding = _captureBinding();
    final preflightUnreadable = await _requireNoStaged(binding, sessionId);
    final org = binding.org;
    final kind = checkOnly ? 'check' : 'entry';
    final key = '$kind|$sessionId|$code';
    final fields = {
      'kind': kind,
      'session_ids': [sessionId],
      'code': code,
    };
    ScanResult? byPhone;
    final ScanAnswer? a;
    final decideLocally = preflightUnreadable ||
        await _mustDecideLocally(binding, sessionId, code);
    _requireBinding(binding);
    if (decideLocally) {
      final p = _pendingFor(key, fields);
      _settle(key, p);
      byPhone = await _offline!.decide(org, sessionId, p.record, code,
          checkOnly: checkOnly, forceUnknown: preflightUnreadable);
      a = null;
    } else {
      a = await _ask(binding, key, fields, offline: (org, record) async {
        byPhone = await _offline!
            .decide(org, sessionId, record, code, checkOnly: checkOnly);
      });
    }
    _requireBinding(binding);
    final sk = '$sessionId|$code';
    if (a == null) {
      final r = byPhone!;
      _scanIds.remove(sk);
      _scanIds[sk] = r.scanId!;
      if (!checkOnly && r.verdict == ScanVerdict.admitted) {
        _last = _LastEntry(sessionId, r.scanId!, r.ticketNumber ?? code, _now(),
            ticketId: r.guest?.ticketId);
        _bumpEntered(sessionId, 1);
      }
      return r;
    }
    _scanIds.remove(sk);
    _scanIds[sk] = a.scanId;
    if (_scanIds.length > 100) _scanIds.remove(_scanIds.keys.first);
    final ticketId = a.ticket?['ticket_id'];
    if (!checkOnly && a.admitted) {
      _last = _LastEntry(sessionId, a.scanId, a.ticketNumber ?? code, _now(),
          ticketId: ticketId is String ? ticketId : null);
      final e = _offline;
      if (a.marked && ticketId is String && e != null) {
        // in the overlay before the green is shown: offline, the same ticket
        // is refused at once
        await e.markLocal(org, sessionId, ticketId, true,
            scanId: a.scanId, code: code);
        _requireBinding(binding);
      }
    }
    return a.toResult(code: code);
  }

  /// The entered count the screen holds moves with the phone's own entries.
  void _bumpEntered(String sessionId, int by) {
    final have = _counters[sessionId];
    if (have == null) return;
    final c = have.counters;
    _counters[sessionId] = _CountersAt(
        ScanCounters(sessionId, c.total, (c.entered + by).clamp(0, c.total)),
        ++_tick);
  }

  @override
  Future<void> decide(String sessionId, String code,
      {required bool admit}) async {
    final binding = _captureBinding();
    if (await _requireNoStaged(binding, sessionId)) {
      throw const ScanNotConfirmedException();
    }
    final target = _scanIds['$sessionId|$code'];
    if (target == null) {
      throw StateError('no scan of this code to decide on');
    }
    final decision = admit ? 'admit' : 'deny';
    final key = 'override|$sessionId|$target|$decision';
    final fields = {
      'kind': 'override',
      'session_ids': [sessionId],
      'target_scan_id': target,
      'decision': decision,
    };
    final verdict = admit ? 'admitted' : 'refused';
    final org = binding.org;
    final e = _offline;
    // The scan this decision is about still waits in the queue: the server
    // does not know it yet, so the decision goes up behind it.
    if (e != null && e.findQueued(org, target) != null) {
      final p = _pendingFor(key, fields);
      _settle(key, p);
      await e.enqueue(org, sessionId, p.record,
          verdict: verdict, admitsCode: admit ? code : null);
      _requireBinding(binding);
      return;
    }
    final a = await _ask(binding, key, fields,
        offline: (org, record) => e!.enqueue(org, sessionId, record,
            verdict: verdict, admitsCode: admit ? code : null));
    _requireBinding(binding);
    if (a == null) return;
    if (!a.admitted && a.reason == 'override_not_allowed') {
      throw const OverrideNotAllowedException();
    }
    final tid = a.ticket?['ticket_id'];
    if (admit && a.marked && tid is String && e != null) {
      await e.markLocal(org, sessionId, tid, true,
          scanId: a.scanId, code: code);
      _requireBinding(binding);
    }
  }

  @override
  LastAdmission? lastAdmission(String sessionId) {
    final l = _last;
    if (l == null || l.sessionId != sessionId) return null;
    if (_now().difference(l.at) >= LastAdmission.window) return null;
    return LastAdmission(label: l.label, at: l.at, scanId: l.scanId);
  }

  @override
  Future<void> undoLast(String sessionId, String scanId) async {
    final binding = _captureBinding();
    final l = _last;
    // Only exactly what the person confirmed: if the last entry is another
    // one by now, nothing is sent.
    if (l == null || l.sessionId != sessionId || l.scanId != scanId) {
      throw const UndoRefusedException(UndoRefusal.nothingToUndo);
    }
    await _undoEntry(binding, sessionId, l.scanId, ticketId: l.ticketId,
        forget: () {
      if (identical(_last, l)) _last = null;
    });
  }

  /// Manual check-in from the guest list: a scan record `kind: manual`
  /// through the same ask-then-decide-by-phone path as a scan. Without a
  /// connection it is queued with the phone's own entry (so a scan of the
  /// same ticket is refused at once) and uploaded later. Throws
  /// [MarkRefusedException] when the server did not take it.
  Future<void> markManual(String sessionId, String ticketId) async {
    final binding = _captureBinding();
    if (await _requireNoStaged(binding, sessionId)) {
      throw const ScanNotConfirmedException();
    }
    final key = 'manual|$sessionId|$ticketId';
    final fields = {
      'kind': 'manual',
      'session_ids': [sessionId],
      'ticket_id': ticketId,
    };
    final org = binding.org;
    final e = _offline;
    OfflineDecision? refusal;
    String? madeId;

    // The phone decides by its copy with the rules of a scan of that ticket.
    Future<void> byPhone(String o, Map<String, dynamic> record) async {
      _requireBinding(binding);
      final d = await e!.decideManual(o, sessionId, record, ticketId);
      _requireBinding(binding);
      if (d.admitted) {
        madeId = '${record['scan_id']}';
      } else {
        refusal = d;
      }
    }

    final ScanAnswer? a;
    final decideLocally =
        e != null && await e.hasUnsentOwnTicket(org, sessionId, ticketId);
    _requireBinding(binding);
    if (decideLocally) {
      // an entry of this ticket still waits in the queue: never ask the server
      final p = _pendingFor(key, fields);
      _settle(key, p);
      await byPhone(org, p.record);
      a = null;
    } else {
      a = await _ask(binding, key, fields, offline: byPhone);
    }
    _requireBinding(binding);
    if (a == null) {
      final d = refusal;
      if (d != null) throw MarkRefusedException(d.wireReason);
      _marks['$sessionId|$ticketId'] = _ManualMark(madeId!, _now());
      _bumpEntered(sessionId, 1);
      return;
    }
    if (!a.admitted) throw MarkRefusedException(a.reason);
    _marks['$sessionId|$ticketId'] = _ManualMark(a.scanId, _now());
    if (a.marked && e != null) {
      await e.markLocal(org, sessionId, ticketId, true,
          scanId: a.scanId, manual: true);
      _requireBinding(binding);
    }
  }

  /// Takes back a manual mark this phone made (the same undo path as the
  /// last entry's). Available for the undo window, whatever the copy says.
  Future<void> undoManual(String sessionId, String ticketId) async {
    final binding = _captureBinding();
    final org = binding.org;
    final e = _offline;
    final target = manualMarkId(sessionId, ticketId) ??
        (e == null ? null : await e.manualMarkOf(org, sessionId, ticketId));
    _requireBinding(binding);
    if (target == null) {
      throw const UndoRefusedException(UndoRefusal.nothingToUndo);
    }
    await _undoEntry(binding, sessionId, target,
        ticketId: ticketId,
        forget: () => _marks.remove('$sessionId|$ticketId'));
    // the server's journal carries the undo: the copy follows
    _requireBinding(binding);
    if (e != null) unawaited(e.syncSession(org, sessionId));
  }

  /// The undo of the own entry [scanId]. [forget] drops what the screen
  /// remembers about it once it is settled.
  Future<void> _undoEntry(_ScanBinding binding, String sessionId, String scanId,
      {String? ticketId, void Function()? forget}) async {
    _requireBinding(binding);
    if (await _requireNoStaged(binding, sessionId)) {
      throw const ScanNotConfirmedException();
    }
    final key = 'undo|$sessionId|$scanId';
    final fields = {
      'kind': 'undo',
      'session_ids': [sessionId],
      'target_scan_id': scanId,
    };
    final org = binding.org;
    final e = _offline;

    void undone() {
      forget?.call();
      _bumpEntered(sessionId, -1);
    }

    if (e != null && e.findQueued(org, scanId) != null) {
      // not uploaded yet: the undo goes up behind the entry, which it marks
      // undone in the same write (nothing is marked when that write fails:
      // EntryNotRecordedException)
      final p = _pendingFor(key, fields);
      _settle(key, p);
      // the entry keeps counting until the server accepts the undo
      await e.enqueue(org, sessionId, p.record,
          verdict: 'admitted', undoes: scanId);
      _requireBinding(binding);
      undone();
      return;
    }
    final a = await _ask(binding, key, fields, offline: (org, record) async {
      // Never taken out of the copy here: the server may still refuse the
      // undo (too late), and then the person is inside.
      await e!
          .enqueue(org, sessionId, record, verdict: 'admitted', undoes: scanId);
    });
    _requireBinding(binding);
    if (a == null) {
      undone();
      return;
    }
    // Undo success is verdict `admitted` (documented by the server).
    if (a.admitted) {
      if (e != null) {
        await e.undoAccepted(org, sessionId,
            targetScanId: scanId, ticketId: ticketId);
        _requireBinding(binding);
      }
      forget?.call();
      return;
    }
    final refusal = switch (a.reason) {
      'undo_too_late' => UndoRefusal.tooLate,
      'undo_not_yours' => UndoRefusal.notYours,
      'nothing_to_undo' => UndoRefusal.nothingToUndo,
      _ => UndoRefusal.other, // unknown or missing reason: generic message
    };
    if (refusal != UndoRefusal.other) forget?.call();
    throw UndoRefusedException(refusal);
  }

  /// `GET /v1/scanner-app/sessions/{id}`; keeps the counters when they are
  /// newer than what is held. [org] is the organization the request is for.
  Future<ScanCounters?> _readSession(String sessionId, String? org) async {
    final gen = _gen;
    final started = ++_tick;
    final j = await _client.authed(
        'GET', '/v1/scanner-app/sessions/${Uri.encodeComponent(sessionId)}',
        orgId: org);
    final s = parseSession(j);
    if (gen != _gen) return null; // the old device's answer
    _ok();
    final have = _counters[sessionId];
    // A scan answer that arrived while this was in flight is newer.
    if (have == null || started > have.tick) {
      _counters[sessionId] =
          _CountersAt(ScanCounters(sessionId, s.total, s.entered), ++_tick);
    }
    return _counters[sessionId]?.counters;
  }

  @override
  Future<void> refreshCounters(String sessionId) async {
    final org = _client.state.selected;
    final e = _offline;
    try {
      final binding = _captureBinding();
      if (e != null) {
        // The copy and queue ride along with the scan screen's counters.
        await e.syncSession(binding.org, sessionId);
        _requireBinding(binding);
        await e.uploadOrg(binding.org);
        _requireBinding(binding);
      }
      await _readSession(sessionId, org);
    } on NetworkException {
      _failed();
    } on ApiException catch (ex) {
      if (ex.isServerError) {
        _failed();
      } else if (ex.status == 403 && ex.code == kPassClosed) {
        await _closed(org);
      }
    } catch (_) {
      // best effort: the counters shown stay as they are
    }
  }

  @override
  Future<ScanStatus> status(String sessionId) async {
    final org = _client.state.selected;
    final e = _offline;
    if (e != null && org != null) unawaited(e.attach(org, sessionId));
    var c = _counters[sessionId]?.counters;
    if (c == null) {
      try {
        c = await _readSession(sessionId, org);
      } on NetworkException {
        _failed();
      } on BadResponseException {
        // keep what there is
      } on FormatException {
        // keep what there is
      } on ApiException catch (ex) {
        if (ex.isServerError) {
          _failed();
        } else {
          if (ex.status == 403 && ex.code == kPassClosed) await _closed(org);
          rethrow;
        }
      }
    }
    var unsynced = 0;
    var notAccepted = 0;
    var setAside = 0;
    var syncing = false;
    var offlineOff = false;
    var unreadable = 0;
    var copyExpired = false;
    if (e != null && org != null) {
      offlineOff = !await e.usable;
      try {
        unreadable = await e.unreadableFiles(org);
      } catch (_) {
        // the next status tries again
      }
      unsynced = await e.unsynced(org);
      notAccepted = await e.notAccepted(org);
      setAside = await e.setAsideQueues(org);
      syncing = e.uploading(org) && unsynced > 0;
      c ??= await e.copyCounters(org, sessionId);
      copyExpired = await e.hasExpiredCopy(org, sessionId);
    }
    return ScanStatus(
      entered: c?.entered ?? 0,
      total: c?.total ?? 0,
      connection: !_online
          ? LinkState.offline
          : syncing
              ? LinkState.syncing
              : LinkState.online,
      unsynced: unsynced,
      offlineSince: _online ? null : _offlineSince,
      notAccepted: notAccepted,
      setAside: setAside,
      offlineOff: offlineOff,
      unreadable: unreadable,
      clockUntrusted: e != null && org != null && !offlineOff && !clock.synced,
      copyExpired: copyExpired,
    );
  }

  @override
  Future<List<NotAcceptedScan>> notAcceptedScans() async {
    final org = _client.state.selected;
    final e = _offline;
    if (org == null || e == null) return const [];
    return e.notAcceptedList(org);
  }

  @override
  Future<void> clearNotAccepted(Iterable<String> scanIds,
      {required bool passClosed}) async {
    final e = _offline;
    if (e == null || _client.state.selected == null) return;
    final binding = _captureBinding();
    await e.clearNotAccepted(binding.org,
        scanIds: scanIds, closePass: passClosed);
  }

  /// Uploads the queue now, then asks for the changes of every open session.
  @override
  Future<void> syncNow() async {
    final e = _offline;
    if (e == null || _client.state.selected == null) return;
    final binding = _captureBinding();
    await e.syncOrg(binding.org);
    _requireBinding(binding);
    await e.idle;
  }
}

/// The guest list, built from the offline copy only (spec 69, G.9): there is
/// no server route for it. Search and filters work without a connection, and
/// a manual mark is a scan record through [ApiScanRepository].
class ApiGuestsRepository implements GuestsRepository {
  ApiGuestsRepository(this._client, this._offline, this._scans);
  final ApiClient _client;
  final OfflineEngine? _offline;
  final ApiScanRepository? _scans;

  @override
  Future<List<Guest>> list(String sessionId) async =>
      (await listing(sessionId)).guests;

  @override
  Future<GuestListing> listing(String sessionId) async {
    final org = _client.state.selected;
    final e = _offline;
    if (org == null || e == null) {
      return const GuestListing([], namesIncluded: false, hasCopy: false);
    }
    var view = await e.guestCopy(org, sessionId);
    if (view == null) {
      // No copy yet: ask for it once (a no-op without a connection).
      await e.syncSession(org, sessionId);
      view = await e.guestCopy(org, sessionId);
    }
    if (view == null) {
      return const GuestListing([], namesIncluded: false, hasCopy: false);
    }
    final guests = <Guest>[
      for (final g in view.tickets) _guestOf(sessionId, g, view.namesIncluded),
    ]..sort((a, b) => a.displayNumber.compareTo(b.displayNumber));
    return GuestListing(guests, namesIncluded: view.namesIncluded);
  }

  Guest _guestOf(String sessionId, GuestCopyTicket g, bool names) {
    final t = g.ticket;
    final entered = t.enteredAt != null;
    final at = t.firstEntry?.at ?? t.enteredAt;
    return Guest(
      ticketId: t.ticketId,
      number: t.number.isEmpty ? null : t.number,
      code: '',
      orderNo: t.orderNumber ?? '',
      name: names ? (t.holderName ?? '') : '',
      category: g.category,
      seat: t.seat,
      vip: t.vip,
      entered: entered,
      enteredAt: at,
      enteredGate: t.firstEntry?.gate,
      enteredBy: t.firstEntry?.controllerName,
      status: switch (t.state) {
        'refunded' => GuestStatus.refunded,
        'cancelled' => GuestStatus.cancelled,
        _ => GuestStatus.valid,
      },
      message: t.message,
      undoable: entered &&
          (g.undoable || _scans?.manualMarkId(sessionId, t.ticketId) != null),
    );
  }

  @override
  Future<void> markEntered(String sessionId, String ticketId) async {
    final scans = _scans;
    if (scans == null) throw const NotAvailableYetException();
    await scans.markManual(sessionId, ticketId);
  }

  @override
  Future<void> undoMark(String sessionId, String ticketId) async {
    final scans = _scans;
    if (scans == null) throw const NotAvailableYetException();
    await scans.undoManual(sessionId, ticketId);
  }
}

/// The double passes of a session (appendix B.6), asked from the server
/// through the same client, with the same renewal and revocation rules.
/// The last list stays in memory only (it may carry guests' names, which the
/// phone keeps on disk only inside the encrypted offline copy).
class ApiConflictsRepository implements ConflictsRepository {
  ApiConflictsRepository(this._client,
      {DateTime Function()? now, this.onPassClosed})
      : _now = now ?? DateTime.now {
    _removeListener = _client.addErasedListener((org) {
      _last.removeWhere((k, _) => k.startsWith('$org|'));
    });
  }

  final ApiClient _client;
  final DateTime Function() _now;
  final Future<void> Function(String? orgId)? onPassClosed;
  late final void Function() _removeListener;
  final Map<String, ConflictsSnapshot> _last = {};

  void dispose() => _removeListener();

  static String path(String sessionId) =>
      '/v1/scanner-app/sessions/${Uri.encodeComponent(sessionId)}/conflicts';

  @override
  Future<ConflictsSnapshot> load(String sessionId) async {
    final org = _client.state.selected;
    if (org == null) throw NotPairedException('');
    final key = '$org|$sessionId';
    try {
      final j = await _client.authed('GET', path(sessionId), orgId: org);
      final ({List<ScanConflict> conflicts, bool hasMore}) parsed;
      try {
        parsed = parseConflicts(j);
      } on FormatException catch (e) {
        throw BadResponseException(e.message);
      }
      final snap = ConflictsSnapshot(parsed.conflicts,
          loadedAt: _now(), hasMore: parsed.hasMore);
      // the organization may have been erased while the call was in flight
      if (_client.state.orgs.containsKey(org)) _last[key] = snap;
      return snap;
    } on NetworkException {
      final last = _last[key];
      if (last != null) return last.asCached();
      rethrow;
    } on ApiException catch (e) {
      if (e.status == 403 && e.code == kOrganizerOnly) {
        throw const ConflictsHiddenException();
      }
      if (e.status == 404 && e.code == kSessionNotFound) {
        _last.remove(key);
        throw const SessionGoneException();
      }
      if (e.status == 403 && e.code == kPassClosed) {
        try {
          await onPassClosed?.call(org);
        } catch (_) {}
      }
      final last = _last[key];
      if ((e.isServerError || e.code == kPassClosed) && last != null) {
        return last.asCached();
      }
      rethrow;
    }
  }
}

class UnavailablePassesRepository implements PassesRepository {
  @override
  Future<List<ScannerPass>> list() =>
      Future.error(const NotAvailableYetException());
  @override
  Future<void> setPassActive(String passId, bool active) =>
      Future.error(const NotAvailableYetException());
  @override
  Future<void> setDeviceActive(String passId, String deviceId, bool active) =>
      Future.error(const NotAvailableYetException());
}
