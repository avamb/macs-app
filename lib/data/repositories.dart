/// The only way screens reach data. Real implementations (network, offline
/// copy) replace the in-memory ones later without touching the UI.
library;

import '../domain/models.dart';

/// Why a pairing attempt did not succeed. Each one has its own sentence.
enum PairFailure {
  invalid,
  codeNotFound,
  passFull,
  tooManyAttempts,
  network,

  /// The server answered, but not with what the contract promises.
  badResponse,
}

class PairException implements Exception {
  const PairException(this.failure, {this.retryAfter});
  final PairFailure failure;

  /// For [PairFailure.tooManyAttempts]: how long the server asks to wait.
  final Duration? retryAfter;

  @override
  String toString() => 'PairException($failure)';
}

/// The device changed behind the UI's back (a revocation, a refreshed `me`).
class DeviceChange {
  const DeviceChange(this.device, {this.revoked = false, this.revokedOrgName});
  final DeviceInfo? device;

  /// The server revoked the device that was in use: show the reason.
  final bool revoked;

  /// The organization that revoked it, for the sentence on the pairing screen.
  final String? revokedOrgName;
}

/// An organization this phone is connected to.
class PairedOrganization {
  const PairedOrganization(this.id, this.name,
      {this.passLabel, this.selected = false});
  final String id;
  final String name;

  /// The pass this phone was connected with, when it is a controller pass.
  final String? passLabel;

  /// The organization in use now.
  final bool selected;
}

/// Raised by repositories whose server routes do not exist yet.
class NotAvailableYetException implements Exception {
  const NotAvailableYetException();
  @override
  String toString() => 'NotAvailableYetException';
}

abstract class DeviceRepository {
  /// The paired device, or null while the phone is not connected.
  DeviceInfo? get current;

  /// Accepts a link (`https://host/scan/pair#CODE`) or a bare 8-character
  /// code. Returns null when it cannot be a code; throws [PairException]
  /// when the server refuses it. [controllerName] is for a pass.
  Future<DeviceInfo?> pair(String linkOrCode, {String? controllerName});

  /// Disconnects this phone and erases its local data, even when the
  /// server could not be reached.
  Future<void> unpair();

  /// Asks the server who this device is; keeps the cached answer on a
  /// network error.
  Future<void> refresh();

  /// Changes of [current] that the UI did not cause.
  Stream<DeviceChange> get changes;

  /// Every organization the phone holds tokens for, the one in use too.
  List<PairedOrganization> get pairedOrganizations;

  /// Chosen by the person (never automatically); returns the device.
  Future<DeviceInfo?> selectOrganization(String id);

  /// Devices bound to the same pass as this phone.
  Future<List<ScannerDevice>> myDevices();
}

abstract class SessionsRepository {
  Future<List<EventSession>> list();
  Future<EventSession?> byId(String id);
  Future<SessionSummary> summary(String sessionId);
}

abstract class ScanRepository {
  /// Records a scan of [code] and answers with the verdict. With [checkOnly]
  /// the ticket is judged exactly as for an entry, but nothing is marked as
  /// entered, queued or counted.
  Future<ScanResult> submit(String sessionId, String code,
      {bool checkOnly = false});

  /// The scanner's answer to a yellow result: let the ticket in or refuse it.
  /// The decision is queued and uploaded like any other scan.
  Future<void> decide(String sessionId, String code, {required bool admit});

  Future<ScanStatus> status(String sessionId);

  /// Uploads the queued scans now. Does nothing while there is no connection.
  Future<void> syncNow();
}

abstract class GuestsRepository {
  Future<List<Guest>> list(String sessionId);

  /// Manual check-in; goes through the same path as a scan.
  Future<void> markEntered(String sessionId, String ticketId);
}

abstract class PassesRepository {
  Future<List<ScannerPass>> list();
  Future<void> setPassActive(String passId, bool active);
  Future<void> setDeviceActive(String passId, String deviceId, bool active);
}
