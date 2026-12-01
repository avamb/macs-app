/// In-memory implementations on made-up data. One shared [MemoryStore] keeps
/// the scan screen, the guest list and the session list in agreement.
library;

import '../domain/models.dart';
import 'repositories.dart';

class MemoryStore {
  MemoryStore({DateTime Function()? now, DeviceInfo? pairedAs})
      : now = now ?? DateTime.now,
        device = pairedAs {
    final t = this.now();
    final day = DateTime(t.year, t.month, t.day);
    _sessions = [
      _s('s1', 'Evening concert', 'Palác Akropolis',
          t.add(const Duration(hours: 3))),
      _s('s2', 'Late show', 'Palác Akropolis',
          day.add(const Duration(hours: 23))),
      _s('s3', 'Weekend gala', 'Rudolfinum',
          day.add(const Duration(days: 3, hours: 19))),
      _s('s4', 'Chamber night', 'Rudolfinum',
          day.add(const Duration(days: 10, hours: 20))),
      _s('s5', 'Spring premiere', 'Estates Theatre',
          day.subtract(const Duration(days: 5)).add(const Duration(hours: 19))),
    ];
    for (final s in _sessions) {
      _guests[s.id] = _makeGuests(s.id, t);
    }
    _passes = [
      ScannerPass(
        id: 'p1',
        name: 'Main door',
        validUntil: day.add(const Duration(days: 1, hours: 6)),
        guestListAllowed: true,
        active: true,
        devices: [
          ScannerDevice(
              id: 'd1',
              name: 'Pixel 8',
              lastSeen: t.subtract(const Duration(minutes: 4)),
              active: true),
          ScannerDevice(
              id: 'd2',
              name: 'iPhone 14',
              lastSeen: t.subtract(const Duration(hours: 2)),
              active: false),
        ],
      ),
      ScannerPass(
        id: 'p2',
        name: 'Balcony',
        validUntil: day.add(const Duration(days: 1, hours: 6)),
        guestListAllowed: false,
        active: false,
        devices: const [],
      ),
    ];
  }

  final DateTime Function() now;
  DeviceInfo? device;
  bool sound = true;

  /// The entrance this phone stands at.
  static const gate = 'Main door';

  /// A code of a printed sample ticket; always refused.
  static const sampleCode = 'SAMPLE0000001';

  /// No connection: scans are decided from the local copy and queued.
  bool offline = false;
  DateTime? offlineSince;
  final List<({String code, DateTime at, bool admit})> queue = [];

  /// The last entry admitted on this phone (for "Undo").
  ({String sessionId, String ticketId, String label, DateTime at})? lastEntry;

  void setOffline(bool value) {
    if (value == offline) return;
    offline = value;
    if (value) {
      offlineSince = now();
    } else {
      offlineSince = null;
      queue.clear(); // the connection is back: the queue goes up
    }
  }

  /// Position of [g] among the tickets of its order: (n, of m).
  (int, int) orderPosition(String sid, Guest g) {
    final same = guests(sid).where((x) => x.orderNo == g.orderNo).toList();
    return (same.indexWhere((x) => x.ticketId == g.ticketId) + 1, same.length);
  }

  late final List<EventSession> _sessions;
  final Map<String, List<Guest>> _guests = {};
  late List<ScannerPass> _passes;
  final Map<String, List<RecentScan>> _recent = {};

  static EventSession _s(String id, String name, String venue, DateTime at) =>
      EventSession(
          id: id, name: name, venue: venue, startsAt: at, entered: 0, total: 0);

  static List<Guest> _makeGuests(String sid, DateTime t) {
    const names = [
      'Anna Novak',
      'Boris Petrov',
      'Carla Gomez',
      'David Cohen',
      'Eva Svobodova',
      'Filip Dvorak',
      'Greta Berg',
      'Hana Levi',
      'Ivan Horak',
      'Jana Kral',
      'Karel Vesely',
      'Lucia Ortega',
    ];
    return [
      for (var i = 0; i < names.length; i++)
        Guest(
          ticketId: '$sid-T${1000 + i}',
          code:
              '21000${sid.substring(1).padLeft(2, '0')}${i.toString().padLeft(3, '0')}',
          orderNo: '${5000 + i ~/ 2}',
          name: names[i],
          category: i < 4 ? 'VIP' : (i < 8 ? 'Stalls' : 'Balcony'),
          seat: i < 8 ? 'A-${i + 1}' : null,
          vip: i < 3,
          entered: i == 4 || i == 5,
          enteredAt:
              (i == 4 || i == 5) ? t.subtract(Duration(minutes: 20 + i)) : null,
          enteredGate: (i == 4 || i == 5) ? 'Side door' : null,
          enteredBy: (i == 4 || i == 5) ? 'Anna' : null,
          status: i == 11 ? GuestStatus.refunded : GuestStatus.valid,
          message: i == 6 ? 'Check the ID' : null,
        ),
      Guest(
        ticketId: '$sid-T1012',
        code: '21000${sid.substring(1).padLeft(2, '0')}012',
        orderNo: '5006',
        name: 'Marek Bila',
        category: 'Balcony',
        status: GuestStatus.cancelled,
      ),
      Guest(
        ticketId: '$sid-T1013',
        code: '21000${sid.substring(1).padLeft(2, '0')}013',
        orderNo: '5006',
        name: 'Nora Klein',
        category: 'Balcony',
        allowedGate: 'Side door',
      ),
      Guest(
        ticketId: '$sid-T1014',
        code: '21000${sid.substring(1).padLeft(2, '0')}014',
        orderNo: '5007',
        name: 'Oskar Wolf',
        category: 'Balcony',
        opensAt: t.add(const Duration(hours: 2)),
      ),
    ];
  }

  List<Guest> guests(String sid) => _guests[sid] ?? const [];

  void replaceGuest(String sid, Guest g) {
    final list = _guests[sid]!;
    final i = list.indexWhere((x) => x.ticketId == g.ticketId);
    list[i] = g;
  }

  void addRecent(String sid, RecentScan r) =>
      (_recent[sid] ??= []).insert(0, r);

  EventSession session(EventSession s) {
    final g = guests(s.id);
    return EventSession(
      id: s.id,
      name: s.name,
      venue: s.venue,
      startsAt: s.startsAt,
      entered: g.where((x) => x.entered).length,
      total: g.length,
    );
  }
}

class MemoryDeviceRepository implements DeviceRepository {
  MemoryDeviceRepository(this._store);
  final MemoryStore _store;

  @override
  DeviceInfo? get current => _store.device;

  @override
  Future<DeviceInfo?> pair(String linkOrCode, {String? controllerName}) async {
    final raw = linkOrCode.trim();
    final code =
        (Uri.tryParse(raw)?.queryParameters['code'] ?? raw).toUpperCase();
    DeviceInfo? info;
    if (code == 'ORG00001') {
      info = const DeviceInfo(
          name: 'Anna (organizer)', role: DeviceRole.organizer);
    } else if (code == 'CTL00001') {
      info = const DeviceInfo(
          name: 'Door 1',
          role: DeviceRole.controller,
          guestListAllowed: true,
          canSeeGuestNames: false);
    }
    _store.device = info;
    return info;
  }

  @override
  Future<void> unpair() async => _store.device = null;

  @override
  Future<UnpairScans> uploadBeforeUnpair() async =>
      (unsent: 0, kept: const KeptScans());

  @override
  Future<void> refresh() async {}

  @override
  Stream<DeviceChange> get changes => const Stream.empty();

  @override
  List<PairedOrganization> get pairedOrganizations => const [];

  @override
  Future<DeviceInfo?> selectOrganization(String id) async => _store.device;

  @override
  Future<List<ScannerDevice>> myDevices() async => _store._passes.first.devices;
}

class MemorySessionsRepository implements SessionsRepository {
  MemorySessionsRepository(this._store);
  final MemoryStore _store;

  @override
  Future<List<EventSession>> list() async =>
      _store._sessions.map(_store.session).toList();

  @override
  Future<EventSession?> byId(String id) async {
    for (final s in _store._sessions) {
      if (s.id == id) return _store.session(s);
    }
    return null;
  }

  @override
  Future<SessionSummary> summary(String sessionId) async {
    final g = _store.guests(sessionId);
    List<SummaryRow> group(String Function(Guest) key) {
      final m = <String, List<Guest>>{};
      for (final x in g) {
        (m[key(x)] ??= []).add(x);
      }
      return [
        for (final e in m.entries)
          SummaryRow(
            label: e.key,
            entered: e.value.where((x) => x.entered).length,
            total: e.value.length,
          ),
      ];
    }

    final entered = g.where((x) => x.entered).toList();
    return SessionSummary(
      byCategory: group((x) => x.category),
      entered: entered.length,
      total: g.length,
      updatedAt: _store.now(),
      namesIncluded: true,
      byGate: [
        GateCount(label: 'Main door', entered: (entered.length + 1) ~/ 2),
        GateCount(label: 'Side door', entered: entered.length ~/ 2),
      ],
      recent: [
        ...(_store._recent[sessionId] ?? const <RecentScan>[]),
        for (final x in entered)
          RecentScan(
            at: x.enteredAt ?? _store.now(),
            guestName: x.name,
            verdict: ScanVerdict.admitted,
            gate: 'Main door',
            ticketNumber: x.displayNumber,
          ),
      ].take(8).toList(),
      conflicts: 1,
    );
  }
}

/// Demo data: one ticket that went in twice.
class MemoryConflictsRepository implements ConflictsRepository {
  MemoryConflictsRepository(this._store);
  final MemoryStore _store;

  @override
  Future<ConflictsSnapshot> load(String sessionId) async {
    final now = _store.now();
    return ConflictsSnapshot([
      ScanConflict(
        scanRecordId: 'demo-conflict-1',
        ticketId: 'demo-ticket-1',
        ticketNumber: 'D-1001',
        holderName: 'Anna Novak',
        first: ConflictPass(
            at: now.subtract(const Duration(minutes: 40)),
            gate: 'Main door',
            controllerName: 'Eva',
            source: 'arena_app'),
        second: ConflictPass(
            at: now.subtract(const Duration(minutes: 12)),
            gate: 'Side door',
            controllerName: 'Pavel',
            source: 'arena_app',
            offline: true),
      ),
    ], loadedAt: now);
  }
}

class MemoryScanRepository implements ScanRepository {
  MemoryScanRepository(this._store);
  final MemoryStore _store;

  @override
  Future<ScanResult> submit(String sessionId, String code,
      {bool checkOnly = false}) async {
    final r = _judge(sessionId, code, mark: !checkOnly);
    // Offline, every refusal goes to the unsynced queue too (admissions are
    // queued inside _judge); the server must learn about each scan.
    if (!checkOnly && r.verdict == ScanVerdict.refused && _store.offline) {
      _store.queue.add((code: code, at: _store.now(), admit: false));
    }
    return r;
  }

  /// [mark] false judges without writing anything (check-only mode).
  ScanResult _judge(String sessionId, String code, {required bool mark}) {
    final now = _store.now();
    if (code == MemoryStore.sampleCode) {
      return const ScanResult(
          verdict: ScanVerdict.refused, reason: RefusalReason.sample);
    }
    Guest? hit;
    for (final g in _store.guests(sessionId)) {
      if (g.code == code) hit = g;
    }
    if (hit == null) {
      for (final other in _store._guests.entries) {
        if (other.key != sessionId && other.value.any((g) => g.code == code)) {
          return const ScanResult(
              verdict: ScanVerdict.refused, reason: RefusalReason.wrongSession);
        }
      }
      // Not in the local list: with a connection the server would know it,
      // without one only the scanner can decide.
      return _store.offline
          ? ScanResult(verdict: ScanVerdict.needsDecision, code: code)
          : const ScanResult(
              verdict: ScanVerdict.refused, reason: RefusalReason.unknown);
    }
    final (n, m) = _store.orderPosition(sessionId, hit);
    ScanResult refuse(RefusalReason r) => ScanResult(
          verdict: ScanVerdict.refused,
          reason: r,
          guest: hit,
          code: code,
          enteredAt: hit!.enteredAt,
          enteredGate: hit.enteredGate,
          enteredBy: hit.enteredBy,
          gate: hit.allowedGate,
          opensAt: hit.opensAt,
          ticketInOrder: n,
          ticketsInOrder: m,
        );
    if (hit.status == GuestStatus.refunded)
      return refuse(RefusalReason.refunded);
    if (hit.status == GuestStatus.cancelled)
      return refuse(RefusalReason.cancelled);
    if (hit.entered) return refuse(RefusalReason.alreadyUsed);
    if (hit.allowedGate != null && hit.allowedGate != MemoryStore.gate) {
      return refuse(RefusalReason.wrongGate);
    }
    if (hit.opensAt != null && hit.opensAt!.isAfter(now)) {
      return refuse(RefusalReason.gateNotOpen);
    }
    if (!mark) {
      return ScanResult(
        verdict: ScanVerdict.admitted,
        guest: hit,
        code: code,
        ticketInOrder: n,
        ticketsInOrder: m,
      );
    }
    final updated = hit.copyWith(
      entered: true,
      enteredAt: now,
      enteredGate: MemoryStore.gate,
      enteredBy: _store.device?.name,
    );
    _store.replaceGuest(sessionId, updated);
    _store.lastEntry = (
      sessionId: sessionId,
      ticketId: hit.ticketId,
      label: code,
      at: now,
    );
    _store.addRecent(
      sessionId,
      RecentScan(
          at: now,
          guestName: hit.name,
          verdict: ScanVerdict.admitted,
          gate: MemoryStore.gate),
    );
    if (_store.offline) _store.queue.add((code: code, at: now, admit: true));
    return ScanResult(
      verdict: ScanVerdict.admitted,
      guest: updated,
      code: code,
      ticketInOrder: n,
      ticketsInOrder: m,
    );
  }

  @override
  Future<void> decide(String sessionId, String code,
      {required bool admit}) async {
    final now = _store.now();
    _store.addRecent(
      sessionId,
      RecentScan(
        at: now,
        guestName: code,
        verdict: admit ? ScanVerdict.admitted : ScanVerdict.refused,
        gate: MemoryStore.gate,
      ),
    );
    _store.queue.add((code: code, at: now, admit: admit));
  }

  @override
  Future<void> syncNow() async {
    if (!_store.offline) _store.queue.clear();
  }

  @override
  LastAdmission? lastAdmission(String sessionId) {
    final e = _store.lastEntry;
    if (e == null || e.sessionId != sessionId) return null;
    if (_store.now().difference(e.at) >= LastAdmission.window) return null;
    return LastAdmission(label: e.label, at: e.at, scanId: e.ticketId);
  }

  @override
  Future<void> refreshCounters(String sessionId) async {}

  @override
  Future<void> undoLast(String sessionId, String scanId) async {
    final e = _store.lastEntry;
    if (e == null || e.sessionId != sessionId || e.ticketId != scanId) {
      throw const UndoRefusedException(UndoRefusal.nothingToUndo);
    }
    if (_store.now().difference(e.at) >= LastAdmission.window &&
        !(_store.device?.isOrganizer ?? false)) {
      throw const UndoRefusedException(UndoRefusal.tooLate);
    }
    for (final g in _store.guests(sessionId)) {
      if (g.ticketId == e.ticketId && g.entered) {
        _store.replaceGuest(sessionId, g.notEntered());
        _store.lastEntry = null;
        return;
      }
    }
    _store.lastEntry = null;
    throw const UndoRefusedException(UndoRefusal.nothingToUndo);
  }

  @override
  Future<ScanStatus> status(String sessionId) async {
    final g = _store.guests(sessionId);
    return ScanStatus(
      entered: g.where((x) => x.entered).length,
      total: g.length,
      connection: _store.offline ? LinkState.offline : LinkState.online,
      unsynced: _store.queue.length,
      offlineSince: _store.offlineSince,
    );
  }
}

class MemoryGuestsRepository implements GuestsRepository {
  MemoryGuestsRepository(this._store);
  final MemoryStore _store;

  @override
  Future<List<Guest>> list(String sessionId) async =>
      List.unmodifiable(_store.guests(sessionId));

  @override
  Future<GuestListing> listing(String sessionId) async =>
      GuestListing(await list(sessionId));

  @override
  Future<void> markEntered(String sessionId, String ticketId) async {
    for (final g in _store.guests(sessionId)) {
      if (g.ticketId == ticketId && !g.entered && g.isActive) {
        _store.replaceGuest(
            sessionId,
            g.copyWith(
                entered: true,
                enteredAt: _store.now(),
                enteredGate: MemoryStore.gate,
                enteredBy: _store.device?.name,
                undoable: true));
        return;
      }
    }
  }

  @override
  Future<void> undoMark(String sessionId, String ticketId) async {
    for (final g in _store.guests(sessionId)) {
      if (g.ticketId == ticketId && g.undoable) {
        _store.replaceGuest(sessionId, g.notEntered());
        return;
      }
    }
  }
}

class MemoryPassesRepository implements PassesRepository {
  MemoryPassesRepository(this._store);
  final MemoryStore _store;

  @override
  Future<List<ScannerPass>> list() async => List.unmodifiable(_store._passes);

  @override
  Future<void> setPassActive(String passId, bool active) async {
    _store._passes = [
      for (final p in _store._passes)
        p.id == passId ? p.copyWith(active: active) : p,
    ];
  }

  @override
  Future<void> setDeviceActive(
      String passId, String deviceId, bool active) async {
    _store._passes = [
      for (final p in _store._passes)
        if (p.id == passId)
          p.copyWith(devices: [
            for (final d in p.devices)
              d.id == deviceId ? d.copyWith(active: active) : d,
          ])
        else
          p,
    ];
  }
}
