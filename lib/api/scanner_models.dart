/// Bodies of `/v1/scanner-app/*` (spec 69, appendix A).
library;

import '../domain/models.dart';
import 'token_store.dart';

/// 403: the pass of this device is closed (appendix B.1).
const kPassClosed = 'scanner_app.pass_closed';

/// One session object of `/v1/scanner-app/sessions[/{id}]` (appendix B).
/// Unknown fields are ignored; a missing required one is a [FormatException].
EventSession parseSession(Object? raw) {
  if (raw is! Map) throw const FormatException('session is not an object');
  final j = raw.cast<String, dynamic>();
  final counters = requireMap(j, 'counters');
  int count(String key) {
    final v = counters[key];
    if (v is num) return v.toInt();
    throw FormatException('"counters.$key" is missing or not a number');
  }

  final doors = j['doors_open_at'];
  final venue = j['venue_name'];
  final zone = j['venue_timezone'];
  final control = j['control_only'];
  return EventSession(
    id: requireString(j, 'session_id'),
    name: requireString(j, 'title'),
    venue: venue is String ? venue : '',
    startsAt: requireTime(j, 'start_at'),
    endsAt: requireTime(j, 'end_at'),
    doorsOpenAt: doors == null ? null : requireTime(j, 'doors_open_at'),
    // null or blank: the phone's own zone (empty string).
    venueTimezone: zone is String ? zone.trim() : '',
    status: requireString(j, 'status'),
    controlOnly: control == true,
    // absent (older server) means the exit mode is off, as in offline/copy.dart
    exitEnabled: j['exit_enabled'] == true,
    entered: count('entered'),
    total: count('tickets_total'),
  );
}

/// The body of the list route. [SessionsSnapshot.receivedAt] is set by the
/// caller.
SessionsSnapshot parseSessionsList(Map<String, dynamic> j,
    {required DateTime receivedAt, bool fromCache = false}) {
  requireTime(j, 'server_time');
  final list = j['sessions'];
  if (list is! List) {
    throw const FormatException('"sessions" is missing or not a list');
  }
  return SessionsSnapshot(
    [for (final s in list) parseSession(s)],
    receivedAt: receivedAt,
    fromCache: fromCache,
    hasMore: j['has_more'] == true,
  );
}

class ScannerMe {
  const ScannerMe({
    required this.deviceId,
    required this.deviceLabel,
    required this.orgId,
    required this.orgName,
    required this.kind,
    required this.permissions,
    this.passLabel,
    this.passClosed = false,
    this.passClosedAt,
    this.uploadUntil,
    this.showGuestNames = false,
  });

  factory ScannerMe.fromJson(Map<String, dynamic> j) {
    final device = (j['device'] as Map?)?.cast<String, dynamic>() ?? const {};
    final org =
        (j['organization'] as Map?)?.cast<String, dynamic>() ?? const {};
    final pass = (j['pass'] as Map?)?.cast<String, dynamic>();
    return ScannerMe(
      deviceId: '${device['id'] ?? ''}',
      deviceLabel: '${device['label'] ?? ''}',
      orgId: '${org['id'] ?? ''}',
      orgName: '${org['name'] ?? ''}',
      kind: j['kind'] == 'pass' ? 'pass' : 'organizer',
      permissions: [for (final p in (j['permissions'] as List? ?? [])) '$p'],
      passLabel: pass == null ? null : '${pass['label'] ?? ''}',
      passClosed: pass != null && pass['state'] == 'closed',
      passClosedAt: _time(pass?['closed_at']),
      uploadUntil: _time(pass?['upload_until']),
      showGuestNames: pass?['show_guest_names'] == true,
    );
  }

  final String deviceId;
  final String deviceLabel;
  final String orgId;
  final String orgName;

  /// `organizer` or `pass`.
  final String kind;
  final List<String> permissions;
  final String? passLabel;

  /// `pass.state` is `closed` (spec 69, B.1): scanning is off.
  final bool passClosed;
  final DateTime? passClosedAt;
  final DateTime? uploadUntil;

  /// `pass.show_guest_names`: the pass may show the holder's name.
  final bool showGuestNames;

  bool get isPass => kind == 'pass';

  /// The screens' view of this device. An organizer always sees names; a
  /// pass only with `show_guest_names`. The guest list is built from the
  /// offline copy: a pass may open it with `show_guest_names`, and the
  /// screen still hides it while the copy has no names.
  DeviceInfo toDeviceInfo() {
    final label = deviceLabel.trim();
    return DeviceInfo(
      name: label.isNotEmpty
          ? label
          : (passLabel?.isNotEmpty ?? false)
              ? passLabel!
              : orgName,
      role: isPass ? DeviceRole.controller : DeviceRole.organizer,
      guestListAllowed: isPass && showGuestNames,
      canSeeGuestNames: !isPass || showGuestNames,
      passClosed: passClosed,
    );
  }
}

DateTime? _time(Object? v) => v is String ? DateTime.tryParse(v) : null;

String? _text(Object? v) =>
    v is String && v.trim().isNotEmpty ? v.trim() : null;

int? _int(Object? v) => v is num ? v.toInt() : null;

/// The counters of the ticket's session after a scan (appendix B.3).
class ScanCounters {
  const ScanCounters(this.sessionId, this.total, this.entered);
  final String sessionId;
  final int total;
  final int entered;
}

/// One entry of `results` of `POST /v1/scanner-app/scans` (appendix B.3).
/// Unknown fields are ignored; the shape is only checked where the app must
/// not guess (the verdict).
class ScanAnswer {
  const ScanAnswer({
    required this.scanId,
    required this.admitted,
    this.reason,
    this.marked = false,
    this.replayed = false,
    this.conflict = false,
    this.decisionMismatch = false,
    this.timeSuspect = false,
    this.ticket,
    this.firstEntry,
    this.allowedGates = const [],
    this.opensAt,
    this.counters,
    this.serverTime,
  });

  final String scanId;
  final bool admitted;

  /// The server's `reason` string as sent (null when none).
  final String? reason;
  final bool marked;
  final bool replayed;
  final bool conflict;

  /// The server and phone evaluated an offline exit differently.
  final bool decisionMismatch;

  /// The time of the record is not trusted (the phone's clock never synced).
  final bool timeSuspect;
  final Map<String, dynamic>? ticket;
  final Map<String, dynamic>? firstEntry;
  final List<String> allowedGates;
  final DateTime? opensAt;
  final ScanCounters? counters;
  final DateTime? serverTime;

  /// Takes the result for [scanId] out of a 200 body. A [FormatException]
  /// when there is no entry for that id (never the first one), or when the
  /// verdict is neither `admitted` nor `refused`: such an answer must show
  /// neither green nor red.
  factory ScanAnswer.fromBody(Map<String, dynamic> body, String scanId,
      {String? kind}) {
    final list = body['results'];
    if (list is! List || list.isEmpty) {
      throw const FormatException('"results" is missing or empty');
    }
    Map<String, dynamic>? pick;
    for (final r in list) {
      if (r is Map && r['scan_id'] == scanId) {
        if (pick != null) throw const FormatException('duplicate scan result');
        pick = r.cast<String, dynamic>();
      }
    }
    // No entry for the sent scan_id: this is not an answer to our question.
    if (pick == null) throw const FormatException('no result for this scan_id');
    final verdict = pick['verdict'];
    if (verdict != 'admitted' && verdict != 'refused') {
      throw const FormatException('unknown verdict');
    }
    if (kind != null && (pick['kind'] != kind || pick['marked'] is! bool) ||
        pick.containsKey('marked') && pick['marked'] is! bool) {
      throw const FormatException('invalid marked flag');
    }
    if (pick.containsKey('decision_mismatch') &&
        pick['decision_mismatch'] is! bool) {
      throw const FormatException('invalid decision mismatch flag');
    }
    if (pick['marked'] == true &&
        const {'entry', 'exit', 'manual', 'override'}.contains(kind)) {
      final ticket = pick['ticket'];
      final id = ticket is Map ? ticket['ticket_id'] : null;
      if (id is! String || id.trim().isEmpty) {
        throw const FormatException('marked result has no ticket id');
      }
    }
    final c = pick['counters'];
    ScanCounters? counters;
    if (c is Map) {
      final sid = _text(c['session_id']);
      final total = _int(c['tickets_total']);
      final entered = _int(c['entered']);
      if (sid != null && total != null && entered != null) {
        counters = ScanCounters(sid, total, entered);
      }
    }
    final t = pick['ticket'];
    final fe = pick['first_entry'];
    final gates = pick['allowed_gates'];
    return ScanAnswer(
      scanId: scanId,
      admitted: verdict == 'admitted',
      reason: _text(pick['reason']),
      marked: pick['marked'] == true,
      replayed: pick['replayed'] == true,
      conflict: pick['conflict'] == true,
      decisionMismatch: pick['decision_mismatch'] == true,
      timeSuspect: pick['time_suspect'] == true,
      ticket: t is Map ? t.cast<String, dynamic>() : null,
      firstEntry: fe is Map ? fe.cast<String, dynamic>() : null,
      allowedGates: [
        if (gates is List)
          for (final g in gates)
            if (_text(g) != null) _text(g)!,
      ],
      opensAt: _time(pick['opens_at']),
      counters: counters,
      serverTime: _time(body['server_time']),
    );
  }

  /// The ticket number shown on the screen, when the card has one.
  String? get ticketNumber => _text(ticket?['number']);

  /// The reasons of appendix B.3 as the screens know them. A reason this app
  /// does not know is [RefusalReason.other].
  static RefusalReason reasonOf(String? reason) => switch (reason) {
        'not_found' => RefusalReason.unknown,
        'already_used' => RefusalReason.alreadyUsed,
        'refunded' => RefusalReason.refunded,
        'cancelled' => RefusalReason.cancelled,
        'wrong_gate' => RefusalReason.wrongGate,
        'doors_not_open' => RefusalReason.gateNotOpen,
        'sample' => RefusalReason.sample,
        'exit_disabled' => RefusalReason.exitDisabled,
        'not_inside' => RefusalReason.notInside,
        'undo_too_late' => RefusalReason.undoTooLate,
        'undo_not_yours' => RefusalReason.undoNotYours,
        'nothing_to_undo' => RefusalReason.nothingToUndo,
        'override_not_allowed' => RefusalReason.overrideNotAllowed,
        _ => RefusalReason.other,
      };

  /// What the scan screen shows. [code] is the scanned string.
  ScanResult toResult({required String code}) {
    final t = ticket;
    Guest? guest;
    int? n;
    int? m;
    int? notEntered;
    if (t != null) {
      guest = Guest(
        ticketId: _text(t['ticket_id']) ?? '',
        code: code,
        orderNo: '${t['order_number'] ?? ''}',
        // Only an organizer's device (or a pass that may) gets a name.
        name: _text(t['holder_name']) ?? '',
        category: _text(t['category']) ?? '',
        seat: _text(t['seat']),
        vip: t['vip'] == true,
        message: _text(t['message']),
      );
      final pos = t['order_position'];
      if (pos is Map) {
        n = _int(pos['index']);
        m = _int(pos['total']);
      }
      notEntered = _int(t['order_not_entered']);
    }
    final fe = firstEntry;
    return ScanResult(
      verdict: admitted ? ScanVerdict.admitted : ScanVerdict.refused,
      reason: admitted ? null : reasonOf(reason),
      guest: guest,
      code: code,
      enteredAt: _time(fe?['at']),
      enteredGate: _text(fe?['gate']),
      enteredBy: _text(fe?['controller_name']),
      gate: allowedGates.isEmpty ? null : allowedGates.join(', '),
      opensAt: opensAt,
      ticketInOrder: n,
      ticketsInOrder: m,
      orderNotEntered: notEntered,
      timeSuspect: timeSuspect,
      scanId: scanId,
      ticketNumber: ticketNumber,
      replayed: replayed,
      conflict: conflict,
    );
  }
}

/// 403: the route is for the organizer's device only (appendix B.6).
const kOrganizerOnly = 'scanner_app.organizer_only';

/// The conflicts of a session (appendix B.6): the list and whether the server
/// cut it. A missing required field is a [FormatException].
({List<ScanConflict> conflicts, bool hasMore}) parseConflicts(
    Map<String, dynamic> j) {
  final list = j['conflicts'];
  if (list is! List) {
    throw const FormatException('"conflicts" is missing or not a list');
  }
  ConflictPass pass(Object? raw, String what) {
    if (raw is! Map) throw FormatException('"$what" is missing');
    final m = raw.cast<String, dynamic>();
    return ConflictPass(
      at: requireTime(m, 'at'),
      gate: _text(m['gate']),
      controllerName: _text(m['controller_name']),
      deviceLabel: _text(m['device_label']),
      source: _text(m['source']) ?? '',
      offline: m['offline'] == true,
      timeSuspect: m['time_suspect'] == true,
    );
  }

  final out = <ScanConflict>[];
  for (final raw in list) {
    if (raw is! Map) throw const FormatException('a conflict is not an object');
    final m = raw.cast<String, dynamic>();
    out.add(ScanConflict(
      scanRecordId: requireString(m, 'scan_record_id'),
      ticketId: requireString(m, 'ticket_id'),
      ticketNumber: _text(m['ticket_number']) ?? '',
      holderName: _text(m['holder_name']),
      first: pass(m['first'], 'first'),
      second: pass(m['second'], 'second'),
    ));
  }
  return (conflicts: out, hasMore: j['has_more'] == true);
}
