/// Repositories on the real Arena API. Sign-in, "who am I", token renewal
/// and unpairing exist on the server; sessions, scans, guests, the summary
/// and passes do not yet and answer [NotAvailableYetException].
library;

import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';

import '../api/api_client.dart';
import '../api/token_store.dart';
import '../api/api_exception.dart';
import '../api/pair_code.dart';
import '../api/scanner_models.dart';
import '../domain/models.dart';
import 'repositories.dart';

class ApiDeviceRepository implements DeviceRepository {
  ApiDeviceRepository(this._client,
      {required this.platform, this.deviceLabel = '', this.linkHost}) {
    _current = _fromState();
    _sub = _client.revoked.listen((e) {
      // Another organization than the one in use: it just disappears from
      // the list, the screen in front of the person stays.
      if (!e.wasSelected) return;
      _current = _fromState();
      if (!_changes.isClosed) {
        _changes.add(DeviceChange(_current,
            revoked: true, revokedOrgName: e.orgName));
      }
    });
  }

  final ApiClient _client;

  /// `ios`, `android` or `other`.
  final String platform;
  final String deviceLabel;

  /// The host a pasted pairing link must name; the API host by default.
  final String? linkHost;

  DeviceInfo? _current;

  /// Organizations where a route answered 403 `pass_closed`: the pass counts
  /// as closed even before `me` says so.
  final Set<String> _closedSeen = {};
  late final StreamSubscription<RevokedEvent> _sub;
  final _changes = StreamController<DeviceChange>.broadcast();

  DeviceInfo? _fromState() {
    final t = _client.state.current;
    if (t == null) return null;
    final info = ScannerMe.fromJson(t.me).toDeviceInfo();
    return _closedSeen.contains(t.orgId)
        ? info.copyWith(passClosed: true)
        : info;
  }

  /// A route answered 403 `scanner_app.pass_closed`: the pass is closed from
  /// now on, whatever the cached `me` says; `me` is read again. No tokens
  /// are erased. [orgId] is the organization the failed REQUEST belonged to
  /// (captured before it was sent); the selected one when omitted.
  Future<void> passClosedSeen([String? orgId]) async {
    final org = orgId ?? _client.state.selected;
    if (org == null || !_closedSeen.add(org)) return;
    if (org == _client.state.selected) {
      _current = _fromState();
      if (!_changes.isClosed) _changes.add(DeviceChange(_current));
    }
    await _refreshOrg(org);
  }

  @override
  DeviceInfo? get current => _current;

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
  Future<DeviceInfo?> selectOrganization(String id) async {
    await _client.selectOrganization(id);
    return _current = _fromState();
  }

  @override
  Future<DeviceInfo?> pair(String linkOrCode, {String? controllerName}) async {
    // Checked here, so a wrong length, a foreign host or scheme never
    // reaches the server.
    final code = parsePairInput(linkOrCode, host: linkHost);
    if (code == null) return null;
    final name = controllerName?.trim() ?? '';
    try {
      final res = await _client.postPublic('/v1/scanner-app/pair', {
        'code': code,
        'platform': platform,
        'device_label': deviceLabel,
        if (name.isNotEmpty) 'controller_name': name,
      });
      await _client.addDevice(res);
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
    }
    return _current = _fromState();
  }

  @override
  Future<void> unpair() async {
    final org = _client.state.selected;
    if (org == null) return;
    // bounded in time, erases the local data in any case, never "revoked"
    await _client.unpair(org);
    _current = _fromState();
  }

  @override
  Future<void> refresh() async {
    final org = _client.state.selected;
    if (org == null) return;
    await _refreshOrg(org);
  }

  Future<void> _refreshOrg(String org) async {
    try {
      final me = await _client.authed('GET', '/v1/scanner-app/me', orgId: org);
      await _client.updateMe(org, me);
      // The pass is back: the "seen closed" mark of this organization goes.
      final stored = _client.state.orgs[org]?.me;
      if (stored != null && !ScannerMe.fromJson(stored).passClosed) {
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
}

class MemorySessionsCacheStore implements SessionsCacheStore {
  final Map<String, String> data = {};
  @override
  Future<String?> read(String orgId) async => data[orgId];
  @override
  Future<void> write(String orgId, String value) async => data[orgId] = value;
  @override
  Future<void> delete(String orgId) async => data.remove(orgId);
}

/// Secure storage, one key per organization.
class SecureSessionsCacheStore implements SessionsCacheStore {
  SecureSessionsCacheStore([FlutterSecureStorage? storage])
      : _storage = storage ?? SecureTokenStore.defaultStorage;
  final FlutterSecureStorage _storage;
  static String keyOf(String orgId) => 'scanner_sessions_v1_$orgId';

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
      {DateTime Function()? now, this.clock, this.onPassClosed})
      : _now = now ?? DateTime.now {
    _removeListener = _client.addErasedListener(_erase);
  }

  static const listPath = '/v1/scanner-app/sessions';

  final ApiClient _client;
  final SessionsCacheStore _cache;
  final DateTime Function() _now;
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

  void _erase(String orgId) {
    _erasures[orgId] = (_erasures[orgId] ?? 0) + 1;
    unawaited(_cache.delete(orgId).catchError((_) {}));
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
    final erasesAtStart = _erasures[org] ?? 0;
    final cached = await _readCache(org);
    try {
      final res = await _client.authedResponse('GET', listPath,
          orgId: org,
          headers: {
            if (cached?.etag != null) 'If-None-Match': cached!.etag!,
          });
      final received = _now();
      if (res.statusCode == 304) {
        if (cached == null) {
          throw const BadResponseException('304 without a stored list');
        }
        // still current: keep the list, remember that it was confirmed now
        final kept = _CachedList(cached.body, cached.etag, received);
        await _writeCache(org, kept, erasesAtStart);
        return kept.toSnapshot();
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
      return fresh.toSnapshot();
    } on NetworkException {
      if (cached != null) return cached.toSnapshot(fromCache: true);
      rethrow;
    } on ApiException catch (e) {
      if (e.status == 403 && e.code == kPassClosed) {
        await _passClosed(org);
        if (cached != null) return cached.toSnapshot(fromCache: true);
        rethrow;
      }
      if (e.isServerError && cached != null) {
        return cached.toSnapshot(fromCache: true);
      }
      rethrow;
    }
  }

  Future<void> _passClosed(String? org) async {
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
  Future<void> _writeCache(String org, _CachedList c, int erasesAtStart) async {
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
      final j = await _client.authed(
          'GET', '$listPath/${Uri.encodeComponent(id)}',
          orgId: org);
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

  @override
  Future<SessionSummary> summary(String sessionId) =>
      Future.error(const NotAvailableYetException());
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

/// The difference between the server's clock and the phone's, kept from the
/// latest answers (sessions list, scans). Until one answer was seen the phone
/// reports `clock_synced: false`.
class ServerClock {
  Duration _offset = Duration.zero;
  bool _synced = false;

  bool get synced => _synced;
  Duration get offset => _offset;

  /// [serverTime] came with an answer the phone received at [receivedAt].
  void observe(DateTime serverTime, {required DateTime receivedAt}) {
    _offset = serverTime.difference(receivedAt);
    _synced = true;
  }

  /// The server's time for the phone's time [phone].
  DateTime estimate(DateTime phone) => phone.add(_offset);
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
  _LastEntry(this.sessionId, this.scanId, this.label, this.at);
  final String sessionId;
  final String scanId;
  final String label;
  final DateTime at;
}

class _CountersAt {
  _CountersAt(this.counters, this.tick);
  final ScanCounters counters;

  /// When this value ARRIVED, on the repository's own monotonic counter.
  final int tick;
}

/// Scans on the real API (spec 69, appendix B). One request per scan; there
/// is no offline copy and no queue yet: a scan that got no answer is reported
/// as "not confirmed" and the person scans again.
class ApiScanRepository implements ScanRepository {
  ApiScanRepository(
    this._client, {
    ServerClock? clock,
    DateTime Function()? now,
    Random? random,
    this.onPassClosed,
    this.retryWindow = const Duration(minutes: 10),
  })  : clock = clock ?? ServerClock(),
        _now = now ?? DateTime.now,
        _random = random ?? Random.secure() {
    _removeListener = _client.addErasedListener((_) => _forget());
  }

  static const scansPath = '/v1/scanner-app/scans';

  final ApiClient _client;
  final ServerClock clock;
  final DateTime Function() _now;
  final Random _random;

  /// A route answered 403 `scanner_app.pass_closed` for the organization the
  /// request was sent for (re-reads `me`).
  final Future<void> Function(String? orgId)? onPassClosed;

  /// A scan that failed is sent again with the same `scan_id` for this long.
  final Duration retryWindow;
  late final void Function() _removeListener;

  final Map<String, _PendingScan> _pending = {};
  final Map<String, _CountersAt> _counters = {};

  /// Counts what was forgotten: an answer of a request that began before a
  /// forget belongs to the old device and is dropped.
  int _gen = 0;
  int _tick = 0;

  /// `session|code` -> the `scan_id` of the latest answered scan, for
  /// `override`.
  final Map<String, String> _scanIds = {};
  _LastEntry? _last;
  bool _online = true;
  DateTime? _offlineSince;

  void dispose() => _removeListener();

  void _forget() {
    _gen++;
    _pending.clear();
    _counters.clear();
    _scanIds.clear();
    _last = null;
  }

  void _ok() {
    _online = true;
    _offlineSince = null;
  }

  void _failed() {
    if (!_online) return;
    _online = false;
    _offlineSince = _now();
  }

  Future<void> _closed(String? org) async {
    try {
      await onPassClosed?.call(org);
    } catch (_) {
      // telling the app is best effort
    }
  }

  void _purge() {
    final now = _now();
    _pending.removeWhere((_, p) => now.difference(p.createdAt) >= retryWindow);
  }

  /// Sends one record. [key] names what is being asked, so the same question
  /// asked again after a failure keeps its `scan_id`.
  Future<ScanAnswer> _post(String key, Map<String, dynamic> fields) async {
    _purge();
    // The organization this request belongs to, fixed before it is sent.
    final org = _client.state.selected;
    final gen = _gen;
    var p = _pending[key];
    if (p == null) {
      final id = newUuidV4(_random);
      final at = _now();
      p = _PendingScan(id, at, {
        'scan_id': id,
        ...fields,
        'scanned_at': clock.estimate(at).toUtc().toIso8601String(),
        'clock_synced': clock.synced,
      });
      _pending[key] = p;
    }
    final Map<String, dynamic> body;
    try {
      body = await _client.authed('POST', scansPath, orgId: org, body: {
        'scans': [p.record],
      });
    } on NetworkException {
      _failed();
      throw const ScanNotConfirmedException();
    } on ApiException catch (e) {
      if (e.status == 403 && e.code == kPassClosed) {
        _pending.remove(key);
        await _closed(org);
        throw const PassClosedException();
      }
      if (e.isServerError) {
        _failed();
        throw const ScanNotConfirmedException();
      }
      if (e.status == 429) throw const ScanNotConfirmedException();
      _pending.remove(key);
      rethrow;
    } on BadResponseException {
      throw const ScanNotConfirmedException();
    }
    // The device identity was replaced or erased while this was in flight:
    // the answer belongs to the old one and is used for nothing.
    if (gen != _gen) throw const ScanNotConfirmedException();
    _ok();
    final serverTime = DateTime.tryParse('${body['server_time']}');
    if (serverTime != null) clock.observe(serverTime, receivedAt: _now());
    final ScanAnswer a;
    try {
      a = ScanAnswer.fromBody(body, p.scanId);
    } on FormatException {
      throw const ScanNotConfirmedException();
    }
    _pending.remove(key);
    final c = a.counters;
    if (c != null) _counters[c.sessionId] = _CountersAt(c, ++_tick);
    if (a.reason == 'pass_closed') {
      await _closed(org);
      throw const PassClosedException();
    }
    return a;
  }

  @override
  Future<ScanResult> submit(String sessionId, String code,
      {bool checkOnly = false}) async {
    final kind = checkOnly ? 'check' : 'entry';
    final a = await _post('$kind|$sessionId|$code', {
      'kind': kind,
      'session_ids': [sessionId],
      'code': code,
    });
    final sk = '$sessionId|$code';
    _scanIds.remove(sk);
    _scanIds[sk] = a.scanId;
    if (_scanIds.length > 100) _scanIds.remove(_scanIds.keys.first);
    if (!checkOnly && a.admitted) {
      _last = _LastEntry(sessionId, a.scanId, a.ticketNumber ?? code, _now());
    }
    return a.toResult(code: code);
  }

  @override
  Future<void> decide(String sessionId, String code,
      {required bool admit}) async {
    final target = _scanIds['$sessionId|$code'];
    if (target == null) {
      throw StateError('no scan of this code to decide on');
    }
    final decision = admit ? 'admit' : 'deny';
    final a = await _post('override|$sessionId|$target|$decision', {
      'kind': 'override',
      'session_ids': [sessionId],
      'target_scan_id': target,
      'decision': decision,
    });
    if (!a.admitted && a.reason == 'override_not_allowed') {
      throw const OverrideNotAllowedException();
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
    final l = _last;
    // Only exactly what the person confirmed: if the last entry is another
    // one by now, nothing is sent.
    if (l == null || l.sessionId != sessionId || l.scanId != scanId) {
      throw const UndoRefusedException(UndoRefusal.nothingToUndo);
    }
    final a = await _post('undo|$sessionId|${l.scanId}', {
      'kind': 'undo',
      'session_ids': [sessionId],
      'target_scan_id': l.scanId,
    });
    // Undo success is verdict `admitted` (documented by the server).
    if (a.admitted) {
      if (identical(_last, l)) _last = null;
      return;
    }
    final refusal = switch (a.reason) {
      'undo_too_late' => UndoRefusal.tooLate,
      'undo_not_yours' => UndoRefusal.notYours,
      'nothing_to_undo' => UndoRefusal.nothingToUndo,
      _ => UndoRefusal.other, // unknown or missing reason: generic message
    };
    if (refusal != UndoRefusal.other && identical(_last, l)) _last = null;
    throw UndoRefusedException(refusal);
  }

  /// `GET /v1/scanner-app/sessions/{id}`; keeps the counters when they are
  /// newer than what is held. [org] is the organization the request is for.
  Future<ScanCounters?> _readSession(String sessionId, String? org) async {
    final gen = _gen;
    final started = ++_tick;
    final j = await _client.authed('GET',
        '/v1/scanner-app/sessions/${Uri.encodeComponent(sessionId)}',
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
    try {
      await _readSession(sessionId, org);
    } on NetworkException {
      _failed();
    } on ApiException catch (e) {
      if (e.isServerError) {
        _failed();
      } else if (e.status == 403 && e.code == kPassClosed) {
        await _closed(org);
      }
    } catch (_) {
      // best effort: the counters shown stay as they are
    }
  }

  @override
  Future<ScanStatus> status(String sessionId) async {
    var c = _counters[sessionId]?.counters;
    if (c == null) {
      final org = _client.state.selected;
      try {
        c = await _readSession(sessionId, org);
      } on NetworkException {
        _failed();
      } on BadResponseException {
        // keep what there is
      } on FormatException {
        // keep what there is
      } on ApiException catch (e) {
        if (e.isServerError) {
          _failed();
        } else {
          if (e.status == 403 && e.code == kPassClosed) await _closed(org);
          rethrow;
        }
      }
    }
    return ScanStatus(
      entered: c?.entered ?? 0,
      total: c?.total ?? 0,
      connection: _online ? LinkState.online : LinkState.offline,
      unsynced: 0,
      offlineSince: _online ? null : _offlineSince,
    );
  }

  /// Nothing is queued yet.
  @override
  Future<void> syncNow() async {}
}

class UnavailableGuestsRepository implements GuestsRepository {
  @override
  Future<List<Guest>> list(String sessionId) =>
      Future.error(const NotAvailableYetException());
  @override
  Future<void> markEntered(String sessionId, String ticketId) =>
      Future.error(const NotAvailableYetException());
}

class UnavailablePassesRepository implements PassesRepository {
  @override
  Future<List<ScannerPass>> list() => Future.error(const NotAvailableYetException());
  @override
  Future<void> setPassActive(String passId, bool active) =>
      Future.error(const NotAvailableYetException());
  @override
  Future<void> setDeviceActive(String passId, String deviceId, bool active) =>
      Future.error(const NotAvailableYetException());
}
