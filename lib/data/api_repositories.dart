/// Repositories on the real Arena API. Sign-in, "who am I", token renewal
/// and unpairing exist on the server; sessions, scans, guests, the summary
/// and passes do not yet and answer [NotAvailableYetException].
library;

import 'dart:async';

import '../api/api_client.dart';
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
          PairedOrganization(o.id, o.name)
      ];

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

class UnavailableSessionsRepository implements SessionsRepository {
  @override
  Future<List<EventSession>> list() => Future.error(const NotAvailableYetException());
  @override
  Future<EventSession?> byId(String id) async => null;
  @override
  Future<SessionSummary> summary(String sessionId) =>
      Future.error(const NotAvailableYetException());
}

class UnavailableScanRepository implements ScanRepository {
  @override
  Future<ScanResult> submit(String sessionId, String code) =>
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
