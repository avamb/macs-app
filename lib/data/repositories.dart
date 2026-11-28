/// The only way screens reach data. Real implementations (network, offline
/// copy) replace the in-memory ones later without touching the UI.
library;

import '../domain/models.dart';

abstract class DeviceRepository {
  /// The paired device, or null while the phone is not connected.
  DeviceInfo? get current;

  /// Accepts a link (`...?code=XXXXXXXX`) or a bare 8-character code.
  /// Returns null when it is not valid.
  Future<DeviceInfo?> pair(String linkOrCode);

  Future<void> unpair();

  /// Devices bound to the same pass as this phone.
  Future<List<ScannerDevice>> myDevices();
}

abstract class SessionsRepository {
  Future<List<EventSession>> list();
  Future<EventSession?> byId(String id);
  Future<SessionSummary> summary(String sessionId);
}

abstract class ScanRepository {
  /// Records a scan of [code] and answers with the verdict.
  Future<ScanResult> submit(String sessionId, String code);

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
