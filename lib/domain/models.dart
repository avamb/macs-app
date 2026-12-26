/// Plain data types shared by the screens and the repositories.
library;

enum DeviceRole { organizer, controller }

/// Which screens a device may open. The server enforces the same rules;
/// the app only hides what the device could not use anyway.
class DeviceInfo {
  const DeviceInfo({
    required this.name,
    required this.role,
    this.guestListAllowed = false,
    bool? canSeeGuestNames,
    this.passClosed = false,
  }) : canSeeGuestNames = canSeeGuestNames ?? (role == DeviceRole.organizer);

  final String name;
  final DeviceRole role;

  /// A scanner sees the guest list only when the organizer enabled it in the pass.
  final bool guestListAllowed;

  /// May the guest's name be shown on a scan result. The organizer: always;
  /// a controller: only when the pass allows it (false by default).
  final bool canSeeGuestNames;

  /// The pass of this device ended or was switched off (spec 69, B.1):
  /// scanning is off, the phone only uploads what it already holds.
  final bool passClosed;

  DeviceInfo copyWith({bool? passClosed}) => DeviceInfo(
        name: name,
        role: role,
        guestListAllowed: guestListAllowed,
        canSeeGuestNames: canSeeGuestNames,
        passClosed: passClosed ?? this.passClosed,
      );

  bool get isOrganizer => role == DeviceRole.organizer;
  bool get canSeeControllers => isOrganizer;
  bool get canSeeSummary => isOrganizer;
  bool get canSeeGuests => isOrganizer || guestListAllowed;
}

class EventSession {
  const EventSession({
    required this.id,
    required this.name,
    required this.venue,
    required this.startsAt,
    required this.entered,
    required this.total,
    this.endsAt,
    this.doorsOpenAt,
    this.venueTimezone = '',
    this.status = 'scheduled',
    this.controlOnly = false,
    this.exitEnabled = false,
  });

  final String id;
  final String name;
  final String venue;
  final DateTime startsAt;
  final int entered;
  final int total;

  final DateTime? endsAt;
  final DateTime? doorsOpenAt;

  /// IANA name of the venue's zone; empty (demo data) means the phone's.
  final String venueTimezone;

  /// `scheduled`, `completed` or `cancelled`.
  final String status;
  final bool controlOnly;

  /// The session has an exit mode; false hides it.
  final bool exitEnabled;

  bool get isCancelled => status == 'cancelled';
}

/// The sessions list as the screen shows it.
class SessionsSnapshot {
  const SessionsSnapshot(this.sessions,
      {this.receivedAt, this.fromCache = false, this.hasMore = false});
  final List<EventSession> sessions;

  /// When the phone got this list (null for in-memory data).
  final DateTime? receivedAt;

  /// The server could not be reached; this is the last list received.
  final bool fromCache;
  final bool hasMore;
}

enum SessionBucket { today, upcoming, past }

enum GuestStatus { valid, refunded, cancelled }

enum VisitStatus { notEntered, inside, exited, refunded, cancelled }

class Guest {
  const Guest({
    required this.ticketId,
    required this.code,
    required this.orderNo,
    required this.name,
    required this.category,
    this.seat,
    this.vip = false,
    this.entered = false,
    this.exited = false,
    this.refundedAt,
    this.enteredAt,
    this.enteredGate,
    this.enteredBy,
    this.status = GuestStatus.valid,
    this.allowedGate,
    this.opensAt,
    this.message,
    this.number,
    this.undoable = false,
  });

  final String ticketId;

  /// The ticket number the person reads out (`system_ticket_id`); demo data
  /// has none and shows [ticketId].
  final String? number;
  String get displayNumber => number ?? ticketId;

  /// This phone marked the guest in by hand and the mark can still be taken
  /// back from the list.
  final bool undoable;
  final String code;
  final String orderNo;
  final String name;
  final String category;
  final String? seat;
  final bool vip;
  final bool entered;
  final bool exited;
  VisitStatus get visitStatus => switch (status) {
        GuestStatus.refunded => VisitStatus.refunded,
        GuestStatus.cancelled => VisitStatus.cancelled,
        GuestStatus.valid => exited
            ? VisitStatus.exited
            : entered
                ? VisitStatus.inside
                : VisitStatus.notEntered,
      };
  final DateTime? refundedAt;
  final DateTime? enteredAt;

  /// Entrance and scanner name of the first pass.
  final String? enteredGate;
  final String? enteredBy;
  final GuestStatus status;

  /// When set, only this entrance takes the ticket.
  final String? allowedGate;

  /// When set, the ticket is not taken before this time.
  final DateTime? opensAt;

  /// A note for the scanner ("check the ID"); shown on the result.
  final String? message;

  bool get isActive => status == GuestStatus.valid;

  /// The same guest as if nobody had entered (an entry was undone).
  Guest notEntered() => Guest(
        ticketId: ticketId,
        code: code,
        orderNo: orderNo,
        name: name,
        category: category,
        seat: seat,
        vip: vip,
        status: status,
        allowedGate: allowedGate,
        opensAt: opensAt,
        message: message,
        number: number,
      );

  Guest copyWith({
    bool? entered,
    DateTime? enteredAt,
    String? enteredGate,
    String? enteredBy,
    bool? undoable,
  }) =>
      Guest(
        ticketId: ticketId,
        code: code,
        orderNo: orderNo,
        name: name,
        category: category,
        seat: seat,
        vip: vip,
        entered: entered ?? this.entered,
        exited: entered == null && exited,
        refundedAt: refundedAt,
        enteredAt: enteredAt ?? this.enteredAt,
        enteredGate: enteredGate ?? this.enteredGate,
        enteredBy: enteredBy ?? this.enteredBy,
        status: status,
        allowedGate: allowedGate,
        opensAt: opensAt,
        message: message,
        number: number,
        undoable: undoable ?? this.undoable,
      );
}

/// The guest list of a session as the phone holds it: every ticket of the
/// offline copy (spec 69, G.9).
class GuestListing {
  const GuestListing(this.guests,
      {this.namesIncluded = true, this.hasCopy = true});
  final List<Guest> guests;

  /// The copy carries the holders' names (organizer devices always, a pass
  /// only when the organizer allowed it and until the names' time).
  final bool namesIncluded;

  /// The phone holds a copy of the session at all.
  final bool hasCopy;
}

/// Green, red or yellow on the scan screen. Yellow exists for one case only:
/// the ticket is not in the downloaded list and there is no connection.
enum ScanVerdict { admitted, refused, needsDecision }

enum RefusalReason {
  alreadyUsed,
  refunded,
  cancelled,
  wrongSession,
  wrongGate,
  gateNotOpen,
  sample,

  /// The code is not known here (server: `not_found`).
  unknown,

  /// `exit` on a session without an exit mode.
  exitDisabled,

  /// `exit` of a ticket that never entered.
  notInside,
  nonAdmitting,
  refundPending,

  /// An undo after the server's window ended (`undo_too_late`).
  undoTooLate,

  /// An undo of an entry made by another device (`undo_not_yours`).
  undoNotYours,

  /// An undo of a ticket that has no entry to undo (`nothing_to_undo`).
  nothingToUndo,

  /// A decision this device may not make (`override_not_allowed`).
  overrideNotAllowed,

  /// The phone would have let the ticket in by its offline copy, but could
  /// not write the entry to its storage: nobody is let in on an entry that
  /// would be lost with the app.
  notRecorded,

  /// A reason this app does not know: a generic refusal, never a crash.
  other,
}

class ScanResult {
  const ScanResult({
    required this.verdict,
    this.reason,
    this.guest,
    this.code,
    this.refundedAt,
    this.enteredAt,
    this.enteredGate,
    this.enteredBy,
    this.gate,
    this.opensAt,
    this.ticketInOrder,
    this.ticketsInOrder,
    this.orderNotEntered,
    this.timeSuspect = false,
    this.scanId,
    this.ticketNumber,
    this.replayed = false,
    this.conflict = false,
    this.decidedByPhone = false,
  });

  final ScanVerdict verdict;

  /// The server did not answer in time (or at all): this PHONE decided by the
  /// offline copy. The screen says so with a small marker.
  final bool decidedByPhone;

  /// The id this scan has on the server (null in demo data).
  final String? scanId;

  /// The number printed on the ticket, for the "Last: ..." strip.
  final String? ticketNumber;

  /// The server had already stored this scan and gave its first verdict.
  final bool replayed;

  /// The pass was not the first one in time (facts from the queue).
  final bool conflict;

  /// Set when [verdict] is [ScanVerdict.refused].
  final RefusalReason? reason;
  final Guest? guest;

  /// The scanned code; the decision on a yellow result refers to it.
  final String? code;

  /// For [RefusalReason.alreadyUsed]: when, where and by whom the first pass was.
  final DateTime? refundedAt;
  final DateTime? enteredAt;
  final String? enteredGate;
  final String? enteredBy;

  /// For [RefusalReason.wrongGate]: the entrance the ticket belongs to.
  final String? gate;

  /// For [RefusalReason.gateNotOpen]: when the entrance opens.
  final DateTime? opensAt;

  /// "Ticket 2 of 3 in the order".
  final int? ticketInOrder;
  final int? ticketsInOrder;

  /// Active tickets of the order that have not entered yet.
  final int? orderNotEntered;

  /// The time of this scan is not trusted (the phone's clock never synced).
  final bool timeSuspect;

  bool get isVip => guest?.vip ?? false;

  /// A note for the scanner from the ticket or the order.
  String? get message => guest?.message;
}

/// The last entry admitted on this phone, which can still be undone.
class LastAdmission {
  const LastAdmission(
      {required this.label, required this.at, this.scanId = ''});

  /// Ticket number, or the scanned code when the server sent none.
  final String label;
  final DateTime at;

  /// The scan this entry came from; "Undo" names exactly this one.
  final String scanId;

  /// How long the strip offers "Undo".
  static const window = Duration(minutes: 15);
}

enum LinkState { online, offline, syncing }

class ScanStatus {
  final Map<VisitStatus, int> visits;
  const ScanStatus({
    this.visits = const {},
    required this.entered,
    required this.total,
    required this.connection,
    required this.unsynced,
    this.offlineSince,
    this.notAccepted = 0,
    this.setAside = 0,
    this.offlineOff = false,
    this.unreadable = 0,
    this.clockUntrusted = false,
    this.copyExpired = false,
  });

  /// Saved records the phone cannot read now (offline mode off with files
  /// of an earlier run, or files that could not be read): they stay on the
  /// phone; disconnecting deletes them.
  final int unreadable;

  /// Offline mode is off on this phone: its data could not be kept out of
  /// backups (iOS). Scanning works only with a connection.
  final bool offlineOff;

  final bool clockUntrusted;
  final bool copyExpired;

  final int entered;
  final int total;
  final LinkState connection;
  final int unsynced;

  /// Scans the server refused to take (kept on the phone, never sent again).
  final int notAccepted;

  /// Saved queue files that could not be opened and were put aside: the
  /// scans in them could not be uploaded.
  final int setAside;

  /// Since when the phone has had no connection (null while online).
  final DateTime? offlineSince;
}

/// What disconnecting (or pairing the same organization again) would delete
/// besides the unsent scans: records the server did not accept and saved
/// records the phone cannot read. [unknown]: they could not be counted.
class KeptScans {
  const KeptScans(
      {this.notAccepted = 0, this.unreadable = 0, this.unknown = false});
  final int notAccepted;
  final int unreadable;
  final bool unknown;
  bool get any => notAccepted > 0 || unreadable > 0 || unknown;
}

/// Records of scans left on the phone after the server revoked its device
/// (A.3): they can no longer be uploaded (there is no token), so they are
/// kept until the person clears them. [unsent] were never uploaded,
/// [notAccepted] the server refused, [unreadable] are saved files the phone
/// cannot open (counted apart, as in [KeptScans]).
class KeptAfterRevocation {
  const KeptAfterRevocation({
    required this.orgId,
    this.orgName = '',
    this.unsent = 0,
    this.notAccepted = 0,
    this.unreadable = 0,
  });

  final String orgId;

  /// Empty when the name was never known.
  final String orgName;
  final int unsent;
  final int notAccepted;
  final int unreadable;

  /// The records of entries that did not reach the server.
  int get records => unsent + notAccepted;
  bool get any => records > 0 || unreadable > 0;
}

/// What was kept after a revocation changed after the person confirmed its
/// clearing: nothing was deleted, [now] is what is kept now.
class KeptRecordsChanged implements Exception {
  const KeptRecordsChanged(this.now);
  final KeptAfterRevocation now;
}

/// A single check of what the phone would lose by deleting its local data.
typedef UnpairScans = ({int unsent, KeptScans kept});

/// What the phone decided for a scan, as kept in its record.
enum PhoneVerdict { admitted, refused, needsDecision, other }

/// A scan the server did not accept (spec 69, V.3): kept on the phone and
/// shown to the person, who alone may delete it.
class NotAcceptedScan {
  const NotAcceptedScan({
    required this.scanId,
    required this.at,
    required this.phoneVerdict,
    required this.reason,
    this.ticketNumber,
    this.code = '',
  });

  final String scanId;

  /// When the scan was made (the record's `scanned_at`).
  final DateTime at;
  final PhoneVerdict phoneVerdict;

  /// The server's error code (or `unreadable_result`).
  final String reason;
  final String? ticketNumber;
  final String code;
}

/// The server's late answer to a scan the phone had decided on its own, when
/// the two differ (spec 69, V.4): shown on the scan screen and kept in the
/// local log (no list screen yet).
class SyncNotice {
  const SyncNotice({
    required this.scanId,
    required this.at,
    required this.code,
    required this.phoneAdmitted,
    required this.serverAdmitted,
    this.ticketNumber,
    this.serverReason,
    this.conflict = false,
    this.saveFailed = false,
    this.undoRefused = false,
  });

  factory SyncNotice.fromJson(Map<String, dynamic> j) => SyncNotice(
        scanId: '${j['scan_id']}',
        at: DateTime.parse('${j['at']}'),
        code: '${j['code'] ?? ''}',
        phoneAdmitted: j['phone_admitted'] == true,
        serverAdmitted: j['server_admitted'] == true,
        ticketNumber: j['ticket_number'] as String?,
        serverReason: j['server_reason'] as String?,
        conflict: j['conflict'] == true,
        saveFailed: j['save_failed'] == true,
        undoRefused: j['undo_refused'] == true,
      );

  final String scanId;
  final DateTime at;
  final String code;
  final bool phoneAdmitted;
  final bool serverAdmitted;

  /// The number printed on the ticket, when known.
  final String? ticketNumber;

  /// The server's `reason` as sent.
  final String? serverReason;

  /// The server says another entry came first in time.
  final bool conflict;

  /// Not a disagreement: the phone could not write this scan to its own
  /// storage (it is shown and kept in memory, not on disk). Never logged.
  final bool saveFailed;

  /// The server refused an undo of this phone (too late, not this phone's):
  /// the ticket stays entered.
  final bool undoRefused;

  Map<String, dynamic> toJson() => {
        'scan_id': scanId,
        'at': at.toUtc().toIso8601String(),
        'code': code,
        'phone_admitted': phoneAdmitted,
        'server_admitted': serverAdmitted,
        'ticket_number': ticketNumber,
        'server_reason': serverReason,
        'conflict': conflict,
        'save_failed': saveFailed,
        'undo_refused': undoRefused,
      };
}

class SummaryRow {
  const SummaryRow(
      {required this.label, required this.entered, required this.total});
  final String label;
  final int entered;
  final int total;
}

class RecentScan {
  const RecentScan({
    required this.at,
    required this.guestName,
    required this.verdict,
    required this.gate,
    this.ticketNumber = '',
  });
  final DateTime at;

  /// Empty when the copy carries no names (or the entry has no ticket).
  final String guestName;
  final ScanVerdict verdict;

  /// Empty when the gate is not known.
  final String gate;

  /// The number printed on the ticket, or the read code of an entry the
  /// copy has no ticket for; empty when there is none.
  final String ticketNumber;
}

/// Tickets of the first pass through one entrance.
class GateCount {
  const GateCount({required this.label, required this.entered});

  /// Empty: the entrance of those passes is not known.
  final String label;
  final int entered;
}

/// The session summary, built from the offline copy (spec 69, G.9) or, in
/// the demo, from made-up data.
class SessionSummary {
  const SessionSummary({
    required this.byCategory,
    required this.byGate,
    required this.recent,
    this.conflicts = 0,
    this.visits = const {},
    this.entered = 0,
    this.total = 0,
    this.updatedAt,
    this.hasCopy = true,
    this.namesIncluded = false,
  });

  /// The phone holds no copy of the session yet: nothing to count.
  const SessionSummary.noCopy()
      : byCategory = const [],
        byGate = const [],
        recent = const [],
        conflicts = 0,
        visits = const {},
        entered = 0,
        total = 0,
        updatedAt = null,
        hasCopy = false,
        namesIncluded = false;

  final Map<VisitStatus, int> visits;
  final List<SummaryRow> byCategory;
  final List<GateCount> byGate;
  final List<RecentScan> recent;

  /// Demo data only; the real count comes from the conflicts route.
  final int conflicts;
  final int entered;
  final int total;

  /// When the copy was last brought up to date; null when not known.
  final DateTime? updatedAt;
  final bool hasCopy;
  final bool namesIncluded;
}

/// One pass of a ticket in a conflict (spec 69, appendix B.6).
class ConflictPass {
  const ConflictPass({
    required this.at,
    this.gate,
    this.controllerName,
    this.deviceLabel,
    this.source = '',
    this.offline = false,
    this.timeSuspect = false,
  });
  final DateTime at;
  final String? gate;
  final String? controllerName;
  final String? deviceLabel;

  /// `arena_app`, `macs`, `arena_scanner` or `legacy` (anything else is shown
  /// as it came).
  final String source;
  final bool offline;
  final bool timeSuspect;
}

/// A ticket that went in twice: the first pass in time and the later one.
class ScanConflict {
  const ScanConflict({
    required this.scanRecordId,
    required this.ticketId,
    required this.ticketNumber,
    required this.first,
    required this.second,
    this.holderName,
  });
  final String scanRecordId;
  final String ticketId;
  final String ticketNumber;

  /// Null after the names' time, and for a device that may not see names.
  final String? holderName;
  final ConflictPass first;
  final ConflictPass second;
}

/// The conflicts of a session as the phone holds them.
class ConflictsSnapshot {
  const ConflictsSnapshot(this.conflicts,
      {required this.loadedAt, this.hasMore = false, this.fromCache = false});
  final List<ScanConflict> conflicts;

  /// When the phone loaded this list.
  final DateTime loadedAt;

  /// The server cut the list (200 conflicts at most).
  final bool hasMore;

  /// There was no connection; this is the last list loaded.
  final bool fromCache;

  ConflictsSnapshot asCached() => ConflictsSnapshot(conflicts,
      loadedAt: loadedAt, hasMore: hasMore, fromCache: true);
}

class ScannerDevice {
  const ScannerDevice({
    required this.id,
    required this.name,
    required this.lastSeen,
    required this.active,
  });
  final String id;
  final String name;
  final DateTime lastSeen;
  final bool active;

  ScannerDevice copyWith({bool? active}) => ScannerDevice(
        id: id,
        name: name,
        lastSeen: lastSeen,
        active: active ?? this.active,
      );
}

class ScannerPass {
  const ScannerPass({
    required this.id,
    required this.name,
    required this.validUntil,
    required this.guestListAllowed,
    required this.active,
    required this.devices,
  });
  final String id;
  final String name;
  final DateTime validUntil;
  final bool guestListAllowed;
  final bool active;
  final List<ScannerDevice> devices;

  ScannerPass copyWith({bool? active, List<ScannerDevice>? devices}) =>
      ScannerPass(
        id: id,
        name: name,
        validUntil: validUntil,
        guestListAllowed: guestListAllowed,
        active: active ?? this.active,
        devices: devices ?? this.devices,
      );
}
