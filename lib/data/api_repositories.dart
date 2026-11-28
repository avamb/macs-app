/// Repositories on the real Arena API. Sign-in, "who am I", token renewal
/// and unpairing exist on the server; sessions, scans, guests, the summary
/// and passes do not yet and answer [NotAvailableYetException].
library;

import 'dart:async';
import 'dart:convert';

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
  late final StreamSubscription<RevokedEvent> _sub;
  final _changes = StreamController<DeviceChange>.broadcast();

  DeviceInfo? _fromState() {
    final t = _client.state.current;
    return t == null ? null : ScannerMe.fromJson(t.me).toDeviceInfo();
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
    try {
      final me = await _client.authed('GET', '/v1/scanner-app/me', orgId: org);
      await _client.updateMe(org, me);
      _current = _fromState();
      if (!_changes.isClosed) _changes.add(DeviceChange(_current));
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
  ApiSessionsRepository(this._client, this._cache, {DateTime Function()? now})
      : _now = now ?? DateTime.now {
    _removeListener = _client.addErasedListener(_erase);
  }

  static const listPath = '/v1/scanner-app/sessions';

  final ApiClient _client;
  final SessionsCacheStore _cache;
  final DateTime Function() _now;
  late final void Function() _removeListener;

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
      final fresh = _CachedList(body, res.headers['etag'], received);
      await _writeCache(org, fresh, erasesAtStart);
      return fresh.toSnapshot();
    } on NetworkException {
      if (cached != null) return cached.toSnapshot(fromCache: true);
      rethrow;
    } on ApiException catch (e) {
      if (e.isServerError && cached != null) {
        return cached.toSnapshot(fromCache: true);
      }
      rethrow;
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
    try {
      final j = await _client.authed(
          'GET', '$listPath/${Uri.encodeComponent(id)}');
      try {
        return parseSession(j);
      } on FormatException catch (e) {
        throw BadResponseException(e.message);
      }
    } on ApiException catch (e) {
      if (e.status == 404 && e.code == kSessionNotFound) return null;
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

class UnavailableScanRepository implements ScanRepository {
  @override
  Future<ScanResult> submit(String sessionId, String code,
          {bool checkOnly = false}) =>
      Future.error(const NotAvailableYetException());
  @override
  Future<void> decide(String sessionId, String code, {required bool admit}) =>
      Future.error(const NotAvailableYetException());
  @override
  Future<ScanStatus> status(String sessionId) =>
      Future.error(const NotAvailableYetException());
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
