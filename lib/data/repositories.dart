/// The only way screens reach data. Real implementations (network, offline
/// copy) replace the in-memory ones later without touching the UI.
library;

import '../domain/models.dart';

/// Saved scans changed while the person was confirming their deletion.
class UnpairScansChanged implements Exception {
  const UnpairScansChanged(this.scans);
  final UnpairScans scans;
}

/// Why a pairing attempt did not succeed. Each one has its own sentence.
enum PairFailure {
  invalid,
  codeNotFound,
  passFull,
  tooManyAttempts,
  network,
  pinRequired,
  storagePending,

  /// The server answered, but not with what the contract promises.
  badResponse,

  /// The phone already holds this organization and still has scans of it
  /// that could not be sent: the person kept them (or was not asked).
  unsentKept,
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

/// A scan got no answer (no connection, timeout, 5xx, 429, a broken body).
/// The screen says "not confirmed - scan again"; it is never a refusal and
/// never a pass.
class ScanNotConfirmedException implements Exception {
  const ScanNotConfirmedException();
  @override
  String toString() => 'ScanNotConfirmedException';
}

/// Informational staging status only. It is not a request or proof to ACK,
/// and cannot activate offline exit or alter any scan decision.
class UnverifiedFreezeStatus {
  const UnverifiedFreezeStatus({
    required this.orgId,
    required this.pairingId,
    required this.deviceId,
    required this.sessionId,
    required this.roundId,
    required this.sourceRevision,
    required this.targetEnabled,
  });
  final String orgId;
  final String pairingId;
  final String deviceId;
  final String sessionId;
  final String roundId;
  final int sourceRevision;
  final bool targetEnabled;
  bool get ackEligible => false;
}

abstract interface class UnverifiedFreezeStatusSource {
  Future<UnverifiedFreezeStatus?> readUnverifiedFreezeStatus(String sessionId);
}

/// The phone could not write a decision (an admit on a yellow, an undo) to
/// its storage: it was taken back and nothing was stored. The screen says so
/// and never acts as if it were done.
class EntryNotRecordedException implements Exception {
  const EntryNotRecordedException();
  @override
  String toString() => 'EntryNotRecordedException';
}

/// The server answered 403 `scanner_app.pass_closed`.
class PassClosedException implements Exception {
  const PassClosedException();
  @override
  String toString() => 'PassClosedException';
}

enum UndoRefusal { tooLate, notYours, nothingToUndo, other }

/// The server refused to undo an entry.
class UndoRefusedException implements Exception {
  const UndoRefusedException(this.refusal);
  final UndoRefusal refusal;
  @override
  String toString() => 'UndoRefusedException($refusal)';
}

/// `override_not_allowed`: this device may not decide against the server.
class OverrideNotAllowedException implements Exception {
  const OverrideNotAllowedException();
  @override
  String toString() => 'OverrideNotAllowedException';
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

  /// Before "Disconnect": attempts to upload pending scans, then checks
  /// what would be lost across every organization. [KeptScans.unknown]
  /// reports that some saved scans could not be counted.
  Future<UnpairScans> uploadBeforeUnpair();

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
  /// Throws [OverrideNotAllowedException] when the server will not take it.
  Future<void> decide(String sessionId, String code, {required bool admit});

  Future<ScanStatus> status(String sessionId);

  /// The last entry admitted on this phone for [sessionId], while it can
  /// still be undone (null otherwise).
  LastAdmission? lastAdmission(String sessionId);

  /// Undoes the entry the person confirmed: [scanId] is the one of the
  /// [LastAdmission] shown. When that is no longer the last admitted entry,
  /// nothing is sent and [UndoRefusedException] (`nothingToUndo`) is thrown.
  /// Otherwise throws it with the server's reason, or
  /// [ScanNotConfirmedException] when it got no answer.
  Future<void> undoLast(String sessionId, String scanId);

  /// Reads the session's counters from the server again (best effort, never
  /// throws). The status shows whichever is newer: this or a scan answer.
  Future<void> refreshCounters(String sessionId);

  /// Uploads the queued scans now. Does nothing while there is no connection.
  Future<void> syncNow();
}

/// A scan repository that can tell the screen the server disagreed with the
/// phone's own decision (spec 69, V.4).
abstract class ScanNoticeSource {
  /// A late server answer that differs from what this phone decided.
  Stream<SyncNotice> get notices;

  /// The local log of such disagreements, oldest first.
  Future<List<SyncNotice>> noticeLog();
}

/// A durable acknowledgement of a specific exit notice.
abstract class ExitNoticeAcknowledger {
  Future<bool> acknowledgeExitNotice(String sessionId, String scanId,
      {required bool identityMismatch});
}

/// A scan repository that keeps the scans the server did not accept
/// (spec 69, V.3) until the person deletes them.
abstract class NotAcceptedSource {
  /// The scans of the organization in use the server did not accept, oldest
  /// first.
  Future<List<NotAcceptedScan>> notAcceptedScans();

  /// The person deletes the ones they were shown ([scanIds]; one refused
  /// later stays). With [passClosed] (or when a closed pass was waiting for
  /// them) the closed pass is then finished once nothing is left: the
  /// organization's tokens and files go (V.1).
  Future<void> clearNotAccepted(Iterable<String> scanIds,
      {required bool passClosed});
}

/// A manual mark the server (or the phone's own check) did not take: the
/// ticket is already in, cancelled, refunded or not in this session.
class MarkRefusedException implements Exception {
  const MarkRefusedException(this.reason);

  /// The server's `reason`, or null for a refusal without one.
  final String? reason;
  @override
  String toString() => 'MarkRefusedException($reason)';
}

/// A scan repository that can stop following a session once its scan screen
/// closed.
abstract class SessionDetach {
  /// A scan screen of [sessionId] opened (counted: a quick close and reopen
  /// keeps the session followed).
  void retainSession(String sessionId);

  void detachSession(String sessionId);
}

abstract class GuestsRepository {
  Future<List<Guest>> list(String sessionId);

  /// The list with what the screen needs to decide what to show: whether
  /// the copy has names and whether there is a copy at all.
  Future<GuestListing> listing(String sessionId);

  /// Manual check-in: a scan record `kind: manual` through the same path as a
  /// scan (works without a connection: it is queued like a scan).
  Future<void> markEntered(String sessionId, String ticketId);

  /// Takes back a manual mark this phone made (the same undo path).
  Future<void> undoMark(String sessionId, String ticketId);
}

/// The server says conflicts are for the organizer's device only (403
/// `scanner_app.organizer_only`): the screens hide them.
class ConflictsHiddenException implements Exception {
  const ConflictsHiddenException();
  @override
  String toString() => 'ConflictsHiddenException';
}

/// The session is gone or hidden from this device (404
/// `scanner_app.session_not_found`).
class SessionGoneException implements Exception {
  const SessionGoneException();
  @override
  String toString() => 'SessionGoneException';
}

/// Scans that were not the first pass of their ticket (spec 69, B.6).
abstract class ConflictsRepository {
  /// Asks the server; without a connection answers with the last list loaded
  /// (marked [ConflictsSnapshot.fromCache]) or, when there is none, throws
  /// what the network threw. Throws [ConflictsHiddenException] and
  /// [SessionGoneException].
  Future<ConflictsSnapshot> load(String sessionId);
}

abstract class PassesRepository {
  Future<List<ScannerPass>> list();
  Future<void> setPassActive(String passId, bool active);
  Future<void> setDeviceActive(String passId, String deviceId, bool active);
}
