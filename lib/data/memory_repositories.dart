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
      _s('s1', 'Evening concert', 'Palác Akropolis', t.add(const Duration(hours: 3))),
      _s('s2', 'Late show', 'Palác Akropolis', day.add(const Duration(hours: 23))),
      _s('s3', 'Weekend gala', 'Rudolfinum', day.add(const Duration(days: 3, hours: 19))),
      _s('s4', 'Chamber night', 'Rudolfinum', day.add(const Duration(days: 10, hours: 20))),
      _s('s5', 'Spring premiere', 'Estates Theatre', day.subtract(const Duration(days: 5)).add(const Duration(hours: 19))),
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
          ScannerDevice(id: 'd1', name: 'Pixel 8', lastSeen: t.subtract(const Duration(minutes: 4)), active: true),
          ScannerDevice(id: 'd2', name: 'iPhone 14', lastSeen: t.subtract(const Duration(hours: 2)), active: false),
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
  late final List<EventSession> _sessions;
  final Map<String, List<Guest>> _guests = {};
  late List<ScannerPass> _passes;
  final Map<String, List<RecentScan>> _recent = {};

  static EventSession _s(String id, String name, String venue, DateTime at) =>
      EventSession(id: id, name: name, venue: venue, startsAt: at, entered: 0, total: 0);

  static List<Guest> _makeGuests(String sid, DateTime t) {
    const names = [
      'Anna Novak', 'Boris Petrov', 'Carla Gomez', 'David Cohen', 'Eva Svobodova',
      'Filip Dvorak', 'Greta Berg', 'Hana Levi', 'Ivan Horak', 'Jana Kral',
      'Karel Vesely', 'Lucia Ortega',
    ];
    return [
      for (var i = 0; i < names.length; i++)
        Guest(
          ticketId: '$sid-T${1000 + i}',
          code: '21000${sid.substring(1).padLeft(2, '0')}${i.toString().padLeft(3, '0')}',
          orderNo: '${5000 + i ~/ 2}',
          name: names[i],
          category: i < 4 ? 'VIP' : (i < 8 ? 'Stalls' : 'Balcony'),
          seat: i < 8 ? 'A-${i + 1}' : null,
          vip: i < 3,
          entered: i == 4 || i == 5,
          enteredAt: (i == 4 || i == 5) ? t.subtract(Duration(minutes: 20 + i)) : null,
          status: i == 11 ? GuestStatus.revoked : GuestStatus.valid,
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
  Future<DeviceInfo?> pair(String linkOrCode) async {
    final raw = linkOrCode.trim();
    final code = (Uri.tryParse(raw)?.queryParameters['code'] ?? raw).toUpperCase();
    DeviceInfo? info;
    if (code == 'ORG00001') {
      info = const DeviceInfo(name: 'Anna (organizer)', role: DeviceRole.organizer);
    } else if (code == 'CTL00001') {
      info = const DeviceInfo(name: 'Door 1', role: DeviceRole.controller, guestListAllowed: true);
    }
    _store.device = info;
    return info;
  }

  @override
  Future<void> unpair() async => _store.device = null;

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
      byGate: [
        SummaryRow(label: 'Main door', entered: (entered.length + 1) ~/ 2, total: g.length),
        SummaryRow(label: 'Side door', entered: entered.length ~/ 2, total: g.length),
      ],
      recent: [
        ...(_store._recent[sessionId] ?? const <RecentScan>[]),
        for (final x in entered)
          RecentScan(
            at: x.enteredAt ?? _store.now(),
            guestName: x.name,
            verdict: ScanVerdict.valid,
            gate: 'Main door',
          ),
      ].take(8).toList(),
      conflicts: 1,
    );
  }
}

class MemoryScanRepository implements ScanRepository {
  MemoryScanRepository(this._store);
  final MemoryStore _store;

  @override
  Future<ScanResult> submit(String sessionId, String code) async {
    final now = _store.now();
    Guest? hit;
    for (final g in _store.guests(sessionId)) {
      if (g.code == code) hit = g;
    }
    if (hit == null) {
      return const ScanResult(verdict: ScanVerdict.invalid, reason: ScanReason.notFound);
    }
    if (hit.status == GuestStatus.revoked) {
      return ScanResult(verdict: ScanVerdict.invalid, reason: ScanReason.revoked, guest: hit);
    }
    if (hit.entered) {
      return ScanResult(
        verdict: ScanVerdict.alreadyUsed,
        guest: hit,
        enteredAt: hit.enteredAt,
      );
    }
    final updated = hit.copyWith(entered: true, enteredAt: now);
    _store.replaceGuest(sessionId, updated);
    _store.addRecent(
      sessionId,
      RecentScan(at: now, guestName: hit.name, verdict: ScanVerdict.valid, gate: 'Main door'),
    );
    return ScanResult(verdict: ScanVerdict.valid, guest: updated);
  }

  @override
  Future<ScanStatus> status(String sessionId) async {
    final g = _store.guests(sessionId);
    return ScanStatus(
      entered: g.where((x) => x.entered).length,
      total: g.length,
      connection: LinkState.online,
      unsynced: 0,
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
  Future<void> markEntered(String sessionId, String ticketId) async {
    for (final g in _store.guests(sessionId)) {
      if (g.ticketId == ticketId && !g.entered && g.status == GuestStatus.valid) {
        _store.replaceGuest(sessionId, g.copyWith(entered: true, enteredAt: _store.now()));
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
      for (final p in _store._passes) p.id == passId ? p.copyWith(active: active) : p,
    ];
  }

  @override
  Future<void> setDeviceActive(String passId, String deviceId, bool active) async {
    _store._passes = [
      for (final p in _store._passes)
        if (p.id == passId)
          p.copyWith(devices: [
            for (final d in p.devices) d.id == deviceId ? d.copyWith(active: active) : d,
          ])
        else
          p,
    ];
  }
}
