/// The offline copy of one session (spec 69, appendix G): tickets with all
/// their codes, the samples, the cursor and the terms.
library;

import 'dart:convert';

import '../api/token_store.dart';
import 'matcher.dart';

/// First pass of a ticket, as the server reported it (or as this phone made
/// it, with no gate or controller known).
class FirstEntry {
  const FirstEntry({this.at, this.gate, this.controllerName});
  final DateTime? at;
  final String? gate;
  final String? controllerName;

  static FirstEntry? fromJson(Object? v) {
    if (v is! Map) return null;
    return FirstEntry(
      at: _time(v['at']),
      gate: _str(v['gate']),
      controllerName: _str(v['controller_name']),
    );
  }

  Map<String, dynamic> toJson() => {
        'at': at?.toUtc().toIso8601String(),
        'gate': gate,
        'controller_name': controllerName,
      };
}

class CopyCode {
  const CopyCode(this.code, this.source, this.revoked);
  final String code;
  final CodeSource source;
  final bool revoked;

  Map<String, dynamic> toJson() =>
      {'code': code, 'source': source.name, 'revoked': revoked};
}

/// One ticket record (G.4). E-mail and phone never come in the record.
class CopyTicket {
  const CopyTicket({
    required this.ticketId,
    this.number = '',
    this.orderNumber,
    this.tierId,
    this.seat,
    this.vip = false,
    this.message,
    this.state = 'active',
    this.refundedAt,
    this.enteredAt,
    this.inside = false,
    this.firstEntry,
    this.holderName,
    this.codes = const [],
  });

  /// Throws [FormatException] for a record without an id.
  factory CopyTicket.fromJson(Map<String, dynamic> j) {
    final codes = <CopyCode>[];
    final raw = j['codes'];
    if (raw is List) {
      for (final c in raw) {
        if (c is! Map) continue;
        final code = c['code'];
        final src = codeSourceOf(c['source']);
        if (code is! String || code.isEmpty || src == null) continue;
        codes.add(CopyCode(code, src, c['revoked'] == true));
      }
    }
    final state = _str(j['state']);
    return CopyTicket(
      ticketId: requireString(j, 'ticket_id'),
      number: _str(j['number']) ?? '',
      orderNumber: _str(j['order_number']),
      tierId: _str(j['tier_id']),
      seat: _str(j['seat']),
      vip: j['vip'] == true,
      message: _str(j['message']),
      state: state == 'refunded' || state == 'cancelled' ? state! : 'active',
      refundedAt: _time(j['refunded_at']),
      enteredAt: _time(j['entered_at']),
      inside: j['inside'] == true,
      firstEntry: FirstEntry.fromJson(j['first_entry']),
      holderName: _str(j['holder_name']),
      codes: codes,
    );
  }

  final String ticketId;
  final String number;
  final String? orderNumber;
  final String? tierId;
  final String? seat;
  final bool vip;
  final String? message;

  /// `active`, `refunded` or `cancelled`.
  final String state;
  final DateTime? refundedAt;
  final DateTime? enteredAt;
  final bool inside;
  final FirstEntry? firstEntry;
  final String? holderName;
  final List<CopyCode> codes;

  /// Already let in: with an exit mode `inside` says it, without one any
  /// first pass counts.
  bool usedWith({required bool exitEnabled}) =>
      inside || (!exitEnabled && enteredAt != null);

  CopyTicket copyWith({
    DateTime? enteredAt,
    bool? inside,
    FirstEntry? firstEntry,
    bool clearEntry = false,
    bool clearName = false,
    bool clearPrivate = false,
  }) =>
      CopyTicket(
        ticketId: ticketId,
        number: number,
        orderNumber: orderNumber,
        tierId: tierId,
        seat: seat,
        vip: vip,
        message: clearPrivate ? null : message,
        state: state,
        refundedAt: refundedAt,
        enteredAt: clearEntry ? null : (enteredAt ?? this.enteredAt),
        inside: clearEntry ? false : (inside ?? this.inside),
        firstEntry: clearEntry ? null : (firstEntry ?? this.firstEntry),
        holderName: clearName ? null : holderName,
        codes: codes,
      );

  Map<String, dynamic> toJson() => {
        'ticket_id': ticketId,
        'number': number,
        'order_number': orderNumber,
        'tier_id': tierId,
        'seat': seat,
        'vip': vip,
        'message': message,
        'state': state,
        'refunded_at': refundedAt?.toUtc().toIso8601String(),
        'entered_at': enteredAt?.toUtc().toIso8601String(),
        'inside': inside,
        'first_entry': firstEntry?.toJson(),
        if (holderName != null) 'holder_name': holderName,
        'codes': [for (final c in codes) c.toJson()],
      };
}

/// The session block of a copy answer.
class CopySessionInfo {
  const CopySessionInfo({
    this.startAt,
    this.endAt,
    this.doorsOpenAt,
    this.status = 'scheduled',
    this.exitEnabled = false,
  });

  factory CopySessionInfo.fromJson(Object? v) {
    if (v is! Map) return const CopySessionInfo();
    return CopySessionInfo(
      startAt: _time(v['start_at']),
      endAt: _time(v['end_at']),
      doorsOpenAt: _time(v['doors_open_at']),
      status: _str(v['status']) ?? 'scheduled',
      exitEnabled: v['exit_enabled'] == true,
    );
  }

  final DateTime? startAt;
  final DateTime? endAt;
  final DateTime? doorsOpenAt;
  final String status;
  final bool exitEnabled;

  Map<String, dynamic> toJson() => {
        'start_at': startAt?.toUtc().toIso8601String(),
        'end_at': endAt?.toUtc().toIso8601String(),
        'doors_open_at': doorsOpenAt?.toUtc().toIso8601String(),
        'status': status,
        'exit_enabled': exitEnabled,
      };
}

/// One session's copy. Mutable: changes and the phone's own marks are applied
/// in place, and the index follows.
class SessionCopy {
  SessionCopy({
    required this.sessionId,
    required this.cursor,
    required this.validUntil,
    this.namesEraseAt,
    this.namesIncluded = false,
    this.needsRefresh = false,
    this.bindingGeneration = 0,
    this.session = const CopySessionInfo(),
    this.categories = const {},
    List<String>? samples,
    Map<String, CopyTicket>? tickets,
  })  : samples = samples ?? [],
        tickets = tickets ?? {} {
    for (final t in this.tickets.values) {
      _indexTicket(t);
    }
    index.setSamples(this.samples);
  }

  factory SessionCopy.fromJson(Map<String, dynamic> j) {
    final generation = j['binding_generation'] ?? 0;
    if (generation is! int || generation < 0) {
      throw const FormatException('invalid copy binding generation');
    }
    final tickets = <String, CopyTicket>{};
    final list = j['tickets'];
    if (list is List) {
      for (final t in list) {
        if (t is! Map) continue;
        final ct = CopyTicket.fromJson(t.cast<String, dynamic>());
        tickets[ct.ticketId] = ct;
      }
    }
    return SessionCopy(
      sessionId: requireString(j, 'session_id'),
      cursor: requireString(j, 'cursor'),
      validUntil: requireTime(j, 'valid_until'),
      namesEraseAt: _time(j['names_erase_at']),
      namesIncluded: j['names_included'] == true,
      needsRefresh: j['needs_refresh'] == true,
      bindingGeneration: generation,
      session: CopySessionInfo.fromJson(j['session']),
      categories: parseCategories(j['categories']),
      samples: [
        for (final s in (j['samples'] as List? ?? const []))
          if (s is String) s
      ],
      tickets: tickets,
    )..syncedAt = _time(j['synced_at']);
  }

  final String sessionId;
  // Clones share a revision until any ticket or guest name changes.
  Object ticketRevision = Object();
  String cursor;
  DateTime validUntil;
  DateTime? namesEraseAt;
  bool namesIncluded;
  bool needsRefresh;
  int bindingGeneration;
  CopySessionInfo session;

  /// When this phone last got the server's data into the copy (its own
  /// clock). Only for showing the copy's age; no decision reads it.
  DateTime? syncedAt;

  /// tier id -> category name.
  Map<String, String> categories;
  List<String> samples;
  final Map<String, CopyTicket> tickets;
  final CopyIndex index = CopyIndex();

  /// An independent copy to apply a whole answer to: the original stays as it
  /// is until the answer is complete (records are immutable, so the maps are
  /// copied, not the tickets).
  SessionCopy clone() => SessionCopy(
        sessionId: sessionId,
        cursor: cursor,
        validUntil: validUntil,
        namesEraseAt: namesEraseAt,
        namesIncluded: namesIncluded,
        needsRefresh: needsRefresh,
        bindingGeneration: bindingGeneration,
        session: session,
        categories: Map.of(categories),
        samples: List.of(samples),
        tickets: Map.of(tickets),
      )
        ..syncedAt = syncedAt
        ..ticketRevision = ticketRevision;

  void _indexTicket(CopyTicket t) {
    for (final c in t.codes) {
      index.addCode(CodeHit(t.ticketId, c.code, c.source, c.revoked));
    }
  }

  /// Replaces the record of a ticket whole, with its codes. A name is kept
  /// only while the copy carries names.
  void upsert(CopyTicket t) {
    ticketRevision = Object();
    final stored =
        namesIncluded || t.holderName == null ? t : t.copyWith(clearName: true);
    if (tickets.containsKey(t.ticketId)) index.removeTicket(t.ticketId);
    tickets[t.ticketId] = stored;
    _indexTicket(stored);
  }

  void remove(String ticketId) {
    ticketRevision = Object();
    if (tickets.remove(ticketId) != null) index.removeTicket(ticketId);
  }

  void setSamples(List<String> codes) {
    samples = codes;
    index.setSamples(codes);
  }

  /// The phone's own entry, at once.
  void markEntered(String ticketId, DateTime at) {
    ticketRevision = Object();
    final t = tickets[ticketId];
    if (t == null) return;
    tickets[ticketId] = t.copyWith(
      enteredAt: t.enteredAt ?? at,
      inside: true,
      firstEntry: t.firstEntry ?? FirstEntry(at: at),
    );
  }

  void unmarkEntered(String ticketId) {
    ticketRevision = Object();
    final t = tickets[ticketId];
    if (t == null) return;
    tickets[ticketId] = t.copyWith(clearEntry: true);
  }

  /// Names go at [namesEraseAt] (G.6); returns whether anything changed.
  bool eraseNames({bool clearPrivate = false}) {
    var changed = namesIncluded;
    namesIncluded = false;
    for (final e in tickets.entries.toList()) {
      if (e.value.holderName != null ||
          (clearPrivate && e.value.message != null)) {
        tickets[e.key] =
            e.value.copyWith(clearName: true, clearPrivate: clearPrivate);
        changed = true;
      }
    }
    if (changed) ticketRevision = Object();
    return changed;
  }

  Map<String, dynamic> toJson({bool includeTickets = true}) => {
        'session_id': sessionId,
        'cursor': cursor,
        'valid_until': validUntil.toUtc().toIso8601String(),
        'names_erase_at': namesEraseAt?.toUtc().toIso8601String(),
        'names_included': namesIncluded,
        if (needsRefresh) 'needs_refresh': true,
        if (bindingGeneration != 0) 'binding_generation': bindingGeneration,
        if (syncedAt != null) 'synced_at': syncedAt!.toUtc().toIso8601String(),
        'session': session.toJson(),
        'categories': [
          for (final e in categories.entries)
            {'tier_id': e.key, 'name': e.value}
        ],
        'samples': samples,
        if (includeTickets)
          'tickets': [for (final t in tickets.values) t.toJson()],
      };

  String encode() => jsonEncode(toJson());
}

Map<String, String> parseCategories(Object? v) {
  final out = <String, String>{};
  if (v is List) {
    for (final c in v) {
      if (c is Map && c['tier_id'] is String) {
        out[c['tier_id'] as String] = '${c['name'] ?? ''}';
      }
    }
  }
  return out;
}

DateTime? _time(Object? v) => v is String ? DateTime.tryParse(v) : null;

String? _str(Object? v) => v is String && v.trim().isNotEmpty ? v : null;
