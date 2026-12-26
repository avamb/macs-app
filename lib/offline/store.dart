/// What the phone keeps for one organization's session: the copy, the queue
/// of scans not uploaded yet, the phone's own entries (the overlay), the
/// records the server did not accept and the local log of late
/// disagreements. Sealed files per organization and session: the copy, its optional
/// refresh metadata for large events,
/// (big, saved lazily) and the queue file with everything else (small,
/// written at once: a queued scan is a person who already went in, and must
/// survive a crash or a damaged copy).
library;

import 'dart:async';
import 'dart:convert';

import '../domain/models.dart';
import 'copy.dart';
import 'crypto.dart';
import 'matcher.dart';

/// One scan waiting to be uploaded (V.2). [record] is exactly what is sent;
/// the rest is the phone's own bookkeeping and never leaves it.
class QueuedScan {
  QueuedScan({
    required this.seq,
    required this.record,
    required this.sessionId,
    required this.phoneAdmitted,
    this.code = '',
    this.ticketId,
    this.ticketNumber,
    this.undone = false,
  });

  factory QueuedScan.fromJson(Map<String, dynamic> j) => QueuedScan(
        seq: (j['seq'] as num).toInt(),
        record: (j['record'] as Map).cast<String, dynamic>(),
        sessionId: '${j['session_id']}',
        phoneAdmitted: j['phone_admitted'] == true,
        code: '${j['code'] ?? ''}',
        ticketId: j['ticket_id'] as String?,
        ticketNumber: j['ticket_number'] as String?,
        undone: j['undone'] == true,
      );

  /// Insertion order, the tie-break for equal `scanned_at`.
  int seq;
  final Map<String, dynamic> record;
  final String sessionId;

  /// The phone let this entry in (only meaningful for `kind` entry).
  final bool phoneAdmitted;
  final String code;

  /// The ticket the phone let in with this entry.
  final String? ticketId;
  final String? ticketNumber;

  /// An undo of this entry is queued behind it.
  bool undone;

  String get scanId => '${record['scan_id']}';
  String get kind => '${record['kind']}';

  /// What the phone decided for a record from the queue (`offline.verdict`).
  String? get phoneVerdict {
    final o = record['offline'];
    return o is Map ? o['verdict'] as String? : null;
  }

  DateTime get scannedAt =>
      DateTime.tryParse('${record['scanned_at']}') ??
      DateTime.fromMillisecondsSinceEpoch(0, isUtc: true);

  Map<String, dynamic> toJson() => {
        'seq': seq,
        'record': record,
        'session_id': sessionId,
        'phone_admitted': phoneAdmitted,
        'code': code,
        'ticket_id': ticketId,
        'ticket_number': ticketNumber,
        'undone': undone,
      };
}

/// An entry this phone let in, or that the server let in for this phone's
/// question. It counts as "inside" for every offline decision until the
/// server's own data shows it (or, once uploaded, for at least
/// [SessionState.ownEntryKeep]). It is found by its ticket and also by the
/// read code: a yellow code let in by the controller has no ticket in the
/// copy, and the same code read again on this phone must not pass twice.
///
/// An undo does not take it out: [undoScanId] names the undo that waits for
/// the server, and the entry goes only when the server accepts that undo.
class OwnEntry {
  OwnEntry({
    required this.scanId,
    required this.ticketId,
    required this.at,
    this.code,
    this.undoScanId,
    this.manual = false,
  });

  factory OwnEntry.fromJson(Map<String, dynamic> j) => OwnEntry(
        scanId: '${j['scan_id']}',
        ticketId: j['ticket_id'] is String ? j['ticket_id'] as String : null,
        at: DateTime.parse('${j['at']}'),
        code: j['code'] as String?,
        undoScanId: j['undo_scan_id'] as String?,
        manual: j['manual'] == true,
      );

  final String scanId;

  /// Null for a code that is not in the copy (until the server names it).
  String? ticketId;

  /// The server's time of the entry, as the phone estimated it.
  final DateTime at;

  /// The read code, when the entry came from a scan of this phone.
  final String? code;

  /// An undo of this entry that the server has not answered yet.
  String? undoScanId;

  /// A manual mark from the guest list (`kind: manual`): the list offers to
  /// take it back.
  final bool manual;

  Map<String, dynamic> toJson() => {
        'scan_id': scanId,
        'ticket_id': ticketId,
        'at': at.toUtc().toIso8601String(),
        if (code != null) 'code': code,
        if (undoScanId != null) 'undo_scan_id': undoScanId,
        if (manual) 'manual': true,
      };
}

/// A record the server refused to take (a 400 for it alone, or a result the
/// app cannot read). It never goes up again, but it is never dropped either:
/// it is counted on the scan screen and kept here.
class RejectedScan {
  const RejectedScan({
    required this.record,
    required this.reason,
    required this.at,
    this.code = '',
    this.phoneAdmitted = false,
    this.ticketNumber,
  });

  factory RejectedScan.fromJson(Map<String, dynamic> j) => RejectedScan(
        record: (j['record'] as Map).cast<String, dynamic>(),
        reason: '${j['reason']}',
        at: DateTime.parse('${j['at']}'),
        code: '${j['code'] ?? ''}',
        phoneAdmitted: j['phone_admitted'] == true,
        ticketNumber: j['ticket_number'] as String?,
      );

  final Map<String, dynamic> record;

  /// The server's error code, or `unreadable_result`.
  final String reason;
  final DateTime at;
  final String code;
  final bool phoneAdmitted;
  final String? ticketNumber;

  String get scanId => '${record['scan_id']}';

  Map<String, dynamic> toJson() => {
        'record': record,
        'reason': reason,
        'at': at.toUtc().toIso8601String(),
        'code': code,
        'phone_admitted': phoneAdmitted,
        'ticket_number': ticketNumber,
      };
}

/// The state of one session on this phone.
class SessionState {
  SessionState(this.orgId, this.sessionId);

  factory SessionState.fromJson(
      String org, String session, Map<String, dynamic> j) {
    final s = SessionState(org, session);
    final c = j['copy'];
    if (c is Map) s.copy = SessionCopy.fromJson(c.cast<String, dynamic>());
    // A copy file of an older version also carried the queue.
    s._readLists(j);
    s.nextSeq = (j['next_seq'] as num?)?.toInt() ?? s.queue.length;
    return s;
  }

  /// Takes the content of the queue file (it wins over anything the copy file
  /// of an older version carried).
  void applyQueueJson(Map<String, dynamic> j) {
    queue.clear();
    log.clear();
    overlay.clear();
    rejected.clear();
    _readLists(j);
    revoked = j['revoked'] == true;
    final name = j['org_name'];
    keptOrgName = name is String ? name : null;
    final n = (j['next_seq'] as num?)?.toInt() ?? 0;
    if (n > nextSeq) nextSeq = n;
    if (!revoked && j['discard_pending'] != true) {
      final restored = <QueuedScan>[];
      for (final r in rejected) {
        if (r.reason != 'unknown' ||
            r.scanId.isEmpty ||
            r.record['scan_id'] is! String) continue;
        if (queue.any((q) => q.scanId == r.scanId) ||
            restored.any((q) => q.scanId == r.scanId)) continue;
        restored.add(QueuedScan(
            seq: nextSeq++,
            record: r.record,
            sessionId: sessionId,
            phoneAdmitted: r.phoneAdmitted,
            code: r.code,
            ticketNumber: r.ticketNumber,
            ticketId: r.record['ticket_id'] as String?));
      }
      if (restored.isNotEmpty) {
        queue.insertAll(0, restored);
        rejected.removeWhere((r) => restored.any((q) => q.scanId == r.scanId));
      }
    }
    for (final q in queue) {
      if (q.seq >= nextSeq) nextSeq = q.seq + 1;
    }
  }

  void _readLists(Map<String, dynamic> j) {
    for (final q in (j['queue'] as List? ?? const [])) {
      queue.add(QueuedScan.fromJson((q as Map).cast<String, dynamic>()));
    }
    for (final n in (j['log'] as List? ?? const [])) {
      log.add(SyncNotice.fromJson((n as Map).cast<String, dynamic>()));
    }
    for (final o in (j['overlay'] as List? ?? const [])) {
      overlay.add(OwnEntry.fromJson((o as Map).cast<String, dynamic>()));
    }
    for (final r in (j['rejected'] as List? ?? const [])) {
      rejected.add(RejectedScan.fromJson((r as Map).cast<String, dynamic>()));
    }
  }

  /// What was kept in memory while the files could not be read joins what
  /// the files hold, after it.
  void absorb(SessionState mem) {
    for (final q in mem.queue) {
      if (queue.any((x) => x.scanId == q.scanId)) continue;
      q.seq = nextSeq++;
      queue.add(q);
    }
    for (final o in mem.overlay) {
      if (!overlay.any((x) => x.scanId == o.scanId)) overlay.add(o);
    }
    for (final r in mem.rejected) {
      if (!rejected.any((x) => x.scanId == r.scanId)) rejected.add(r);
    }
    for (final n in mem.log) {
      addNotice(n);
    }
  }

  final String orgId;
  final String sessionId;
  SessionCopy? copy;
  final List<QueuedScan> queue = [];
  final List<SyncNotice> log = [];
  final List<OwnEntry> overlay = [];
  final List<RejectedScan> rejected = [];
  int nextSeq = 0;

  /// Kept after the device was revoked: only the records the server has not
  /// taken are left (no copy, no names), until the person clears them.
  bool revoked = false;

  /// The organization's name, as known when the device was revoked.
  String? keptOrgName;

  /// The organization's erase count when this state was made. After an
  /// erase an older state is an orphan: its changes are never written.
  int gen = 0;

  /// Taken out of the store (nothing left to keep): never written again.
  bool dropped = false;

  /// The leftovers that may carry names were deleted after the names' time.
  bool namesPurged = false;
  bool deleteNamedCopy = false;
  int namesRevision = 0;
  Future<void>? namesPurge;

  /// Its files could not be READ (a storage error, not "no file"): nothing
  /// is written over them, the phone decides nothing by it (yellow) and the
  /// read is tried again on the next access. What happens meanwhile is kept
  /// in memory and joins the files once they open.
  bool unreadable = false;

  bool _dirty = false;
  Future<void>? _saving;
  SessionCopy? _savedCopy;
  Object? _writtenRevision;
  String? _snapshotId;
  String? _writtenTerms;

  bool discardPending = false;
  Future<void>? discardingCopy;
  Timer? discardRetry;

  /// The queue file: writes are chained, [_qWritten] is what is on disk now
  /// (null = no file).
  Future<void> _qChain = Future.value();
  String? _qWritten;
  Timer? namesTimer;

  static const maxLog = 200;

  /// An own entry the server has answered stays at least this long when the
  /// server's data does not show it yet.
  static const ownEntryKeep = Duration(hours: 2);

  bool get isEmpty =>
      copy == null &&
      !discardPending &&
      queue.isEmpty &&
      log.isEmpty &&
      overlay.isEmpty &&
      rejected.isEmpty;

  void addNotice(SyncNotice n) {
    log.add(n);
    if (log.length > maxLog) log.removeRange(0, log.length - maxLog);
  }

  bool isQueued(String scanId) => queue.any((q) => q.scanId == scanId);

  /// The earliest own entry of [ticketId], or null.
  DateTime? ownEntryAt(String ticketId) {
    DateTime? at;
    for (final o in overlay) {
      if (o.ticketId == ticketId && (at == null || o.at.isBefore(at))) {
        at = o.at;
      }
    }
    return at;
  }

  /// The earliest own entry of the ticket: by its id, or by any of its
  /// codes (an entry made by reading a code the copy did not know yet, which
  /// a later sync turned into this ticket).
  DateTime? ownEntryAtTicket(String ticketId) {
    var at = ownEntryAt(ticketId);
    // an entry made by a typed or read code the copy now resolves (with its
    // own normalisation, human codes included) to this ticket
    for (final o in overlay) {
      if (o.ticketId == null &&
          o.code != null &&
          copy?.index.find(o.code!)?.ticketId == ticketId &&
          (at == null || o.at.isBefore(at))) {
        at = o.at;
      }
    }
    final t = copy?.tickets[ticketId];
    if (t != null && overlay.any((o) => o.code != null)) {
      for (final c in t.codes) {
        final x = ownEntryForCode(c.code);
        if (x != null && (at == null || x.isBefore(at))) at = x;
      }
    }
    return at;
  }

  /// An own entry of the ticket (by id or by any of its codes) that the
  /// server has not received yet.
  bool hasUnsentOwnTicket(String ticketId) {
    if (overlay.any((o) =>
        isQueued(o.scanId) &&
        (o.ticketId == ticketId ||
            (o.ticketId == null &&
                o.code != null &&
                copy?.index.find(o.code!)?.ticketId == ticketId)))) {
      return true;
    }
    final t = copy?.tickets[ticketId];
    return t != null && t.codes.any((c) => hasUnsentOwn(c.code));
  }

  /// The earliest own entry made by a read of [code] (any of its EAN-13
  /// forms), or null.
  DateTime? ownEntryForCode(String code) {
    final c = lookupCode(code);
    if (c == null) return null;
    final forms = codeCandidates(c).toSet();
    DateTime? at;
    for (final o in overlay) {
      final oc = o.code == null ? null : lookupCode(o.code!);
      if (oc == null || !codeCandidates(oc).any(forms.contains)) continue;
      if (at == null || o.at.isBefore(at)) at = o.at;
    }
    return at;
  }

  /// An own entry for [code] (by its ticket or by the code itself) whose
  /// record has not reached the server yet.
  bool hasUnsentOwn(String code) {
    final hit = copy?.index.find(code);
    final c = lookupCode(code);
    final forms = c == null ? const <String>{} : codeCandidates(c).toSet();
    return overlay.any((o) {
      if (!isQueued(o.scanId)) return false;
      if (hit != null && o.ticketId == hit.ticketId) return true;
      final oc = o.code == null ? null : lookupCode(o.code!);
      return oc != null && codeCandidates(oc).any(forms.contains);
    });
  }

  /// Adds [e]; an entry already held for its `scan_id` only learns the
  /// ticket it lacked.
  void addOwn(OwnEntry e) {
    for (final o in overlay) {
      if (o.scanId != e.scanId) continue;
      o.ticketId ??= e.ticketId;
      return;
    }
    overlay.add(e);
  }

  /// The record of [ticketId] as the offline decision sees it: the copy's,
  /// with this phone's own entry on top.
  // A short-lived snapshot for one complete pass over the guest list.
  Map<String, DateTime> indexedEntries() {
    final ids = <String, DateTime>{};
    final codes = <String, DateTime>{};
    void keep(Map<String, DateTime> m, String? key, DateTime when) {
      if (key != null && (m[key] == null || when.isBefore(m[key]!)))
        m[key] = when;
    }

    for (final o in overlay) {
      keep(ids, o.ticketId, o.at);
      if (o.code == null) continue;
      if (o.ticketId == null)
        keep(ids, copy?.index.find(o.code!)?.ticketId, o.at);
      final raw = lookupCode(o.code!);
      if (raw != null) {
        for (final v in codeCandidates(raw)) {
          keep(codes, v, o.at);
        }
      }
    }
    if (codes.isNotEmpty && copy != null) {
      for (final t in copy!.tickets.entries) {
        for (final c in t.value.codes) {
          final raw = lookupCode(c.code);
          if (raw == null) continue;
          for (final v in codeCandidates(raw)) {
            final at = codes[v];
            if (at != null) keep(ids, t.key, at);
          }
        }
      }
    }
    return ids;
  }

  CopyTicket? effectiveTicket(String ticketId, {Map<String, DateTime>? index}) {
    final t = copy?.tickets[ticketId];
    if (t == null) return null;
    final own = index == null ? ownEntryAtTicket(ticketId) : index[ticketId];
    if (own == null) return t;
    return t.copyWith(
      enteredAt: t.enteredAt ?? own,
      inside: true,
      firstEntry: t.firstEntry ?? FirstEntry(at: own),
    );
  }

  /// The copy file: the copy only (the queue has its own file).
  String encode({String? snapshotId}) => jsonEncode({
        if (snapshotId != null) 'snapshot_id': snapshotId,
        'v': 2,
        'org_id': orgId,
        'session_id': sessionId,
        'next_seq': nextSeq,
        'copy': copy?.toJson(),
      });

  /// The queue file, or null when there is nothing to keep in it.
  String? encodeQueue() =>
      queue.isEmpty && log.isEmpty && overlay.isEmpty && rejected.isEmpty
          ? null
          : jsonEncode({
              'v': 2,
              'org_id': orgId,
              'session_id': sessionId,
              'next_seq': nextSeq,
              'queue': [for (final q in queue) q.toJson()],
              'log': [for (final n in log) n.toJson()],
              'overlay': [for (final o in overlay) o.toJson()],
              'rejected': [for (final r in rejected) r.toJson()],
              if (revoked) 'revoked': true,
              if (keptOrgName != null) 'org_name': keptOrgName,
            });
}

class _KeyAt {
  const _KeyAt(this.gen, this.key);
  final int gen;
  final List<int> key;
}

/// Sealed files of the organization exist, but the keystore has no key.
class _NoKeyForFiles implements Exception {
  const _NoKeyForFiles();
}

/// Thrown when an erase happened while the key was being read: the key that
/// came back belongs to the erased data and is used for nothing.
class _ErasedMeanwhile implements Exception {
  const _ErasedMeanwhile();
}

/// Loads, keeps and saves the [SessionState]s. The copy is saved coalesced (a
/// burst of changes costs one write at a time). The queue is different:
/// [persistQueue] writes it at once and tells whether it reached the disk, and
/// the scan screen answers only after that. [flush] waits for everything
/// written so far.
///
/// Every load, write and delete of one session's files runs under that
/// session's lock, one after another: a drop never deletes what a newer
/// state of the same session wrote.
class OfflineStore {
  OfflineStore({
    required this.files,
    required this.keys,
    Sealer? sealer,
  }) : _sealer = sealer ?? Sealer();

  final OfflineFiles files;
  final OfflineKeyStore keys;
  final Sealer _sealer;

  final Map<String, SessionState> _states = {};
  final Map<String, Future<SessionState>> _loading = {};
  final Set<String> _listed = {};
  final Map<String, Future<void>> _locks = {};
  final Map<String, _KeyAt> _keyCache = {};

  /// How many times each organization was erased: a load or a write that
  /// began before an erase must leave nothing behind.
  final Map<String, int> _erasures = {};

  /// Called when a state is dropped (for its timers).
  void Function(SessionState)? onDropped;

  /// Called once for every state read from disk.
  void Function(SessionState)? onLoaded;

  int generation(String org) => _erasures[org] ?? 0;

  String _id(String org, String session) => '$org|$session';

  /// Runs [f] when every earlier load, write and delete of [id] is done.
  Future<T> _locked<T>(String id, Future<T> Function() f) {
    final prev = _locks[id] ?? Future<void>.value();
    final done = Completer<void>();
    final mine = done.future;
    _locks[id] = mine;
    return prev.then((_) => f()).whenComplete(() {
      done.complete();
      if (identical(_locks[id], mine)) _locks.remove(id);
    });
  }

  /// Every state held in memory for [org].
  Iterable<SessionState> loaded(String org) =>
      _states.values.where((s) => s.orgId == org);

  Iterable<SessionState> loadedAll() => _states.values;

  SessionState? peek(String org, String session) => _states[_id(org, session)];

  /// The state of a session, read from disk the first time. A file that is
  /// missing is an empty part of the state; a file that does not open is put
  /// aside (`.bad`) and counts as empty, so a damaged copy file never takes
  /// the queue with it. A state whose files could not be read is retried here.
  Future<SessionState> state(String org, String session) {
    final id = _id(org, session);
    final have = _states[id];
    if (have != null && !have.unreadable) return Future.value(have);
    return _loading[id] ??=
        _locked(id, () => _load(org, session, have)).whenComplete(() {
      _loading.remove(id); // a block: never wait for the removed future
    });
  }

  /// The key of [org], or null when it has none. A read that began before an
  /// erase throws [_ErasedMeanwhile]; any other failure is thrown as it is.
  Future<List<int>?> _readKey(String org) async {
    final gen = _erasures[org] ?? 0;
    final cached = _keyCache[org];
    if (cached != null && cached.gen == gen) return cached.key;
    final key = await keys.read(org);
    if ((_erasures[org] ?? 0) != gen) throw const _ErasedMeanwhile();
    if (key != null) _keyCache[org] = _KeyAt(gen, key);
    return key;
  }

  int _asideSeq = 0;

  /// Moves [name] aside under a name of its own (`<name>.<n>.bad`), so a
  /// second damaged file never replaces the first one set aside.
  Future<void> _keepAside(String name, {bool throwOnFailure = false}) async {
    try {
      final n = '${DateTime.now().microsecondsSinceEpoch}${_asideSeq++}';
      await files.rename(name, '$name.$n.bad');
    } catch (_) {
      if (throwOnFailure) rethrow;
      // An unreadable copy can be replaced. A queue must stay intact.
    }
  }

  Future<SessionState> _load(
      String org, String session, SessionState? mem) async {
    final gen = _erasures[org] ?? 0;
    final id = _id(org, session);
    final current = _states[id];
    if (current != null && !current.unreadable) return current;
    var state = SessionState(org, session);
    var unreadable = false;
    final copyName = offlineFileName(org, session);
    final queueName = offlineQueueFileName(org, session);
    try {
      final discard = mem?.discardPending == true ||
          await files.read('$copyName.discard') != null ||
          await files.read('$copyName.discard.tmp') != null;
      final key = await _readKey(org);
      final copyBytes = await files.read(copyName);
      final queueBytes = await files.read(queueName);
      if (key == null) {
        // Sealed files but no key: the keystore may answer "nothing" for a
        // while (locked, restored) — never a reason to set the files aside or
        // to make a new key over them. Nothing of it is known: yellow.
        if (copyBytes != null || queueBytes != null) {
          throw const _NoKeyForFiles();
        }
      } else {
        if (copyBytes != null) {
          try {
            final json = await _sealer.open(key, org, session, copyBytes);
            final snapshot = (jsonDecode(json) as Map).cast<String, dynamic>();
            final id = snapshot['snapshot_id'];
            if (id is String && snapshot['copy'] is Map) {
              final bytes = await files.read('$copyName.terms');
              if (bytes != null) {
                try {
                  final terms =
                      jsonDecode(await _sealer.open(key, org, session, bytes));
                  if (terms is Map &&
                      terms['snapshot_id'] == id &&
                      terms['terms'] is Map) {
                    (snapshot['copy'] as Map).addAll(terms['terms'] as Map);
                  }
                } catch (_) {
                  // Never trust a damaged refresh or extend the original expiry.
                  (snapshot['copy'] as Map)['needs_refresh'] = true;
                }
              }
            }
            state = SessionState.fromJson(org, session, snapshot);
            if (id is String) {
              state._snapshotId = id;
              state._writtenRevision = state.copy?.ticketRevision;
            }
          } on SealedFileException {
            await _keepAside(copyName);
            state = SessionState(org, session);
          } on FormatException {
            await _keepAside(copyName);
            state = SessionState(org, session);
          } on TypeError {
            await _keepAside(copyName);
            state = SessionState(org, session);
          }
        }
        if (queueBytes != null) {
          try {
            final json =
                await _sealer.open(key, org, session, queueBytes, queue: true);
            state.applyQueueJson(
                (jsonDecode(json) as Map).cast<String, dynamic>());
            state._qWritten = state.encodeQueue();
          } on SealedFileException {
            await _keepAside(queueName, throwOnFailure: true);
          } on FormatException {
            await _keepAside(queueName, throwOnFailure: true);
          } on TypeError {
            await _keepAside(queueName, throwOnFailure: true);
          }
        }
      }
      if (discard) {
        state.discardPending = true;
        state.copy = null;
      }
    } on _ErasedMeanwhile {
      state = SessionState(org, session)..gen = -1;
      return state; // an orphan: never saved
    } catch (_) {
      // The key or a file could not be read, or a bad queue is still in place.
      unreadable = true;
      state = SessionState(org, session);
    }
    if ((_erasures[org] ?? 0) != gen) {
      return SessionState(org, session)..gen = -1;
    }
    state.gen = gen;
    if (unreadable) {
      if (mem != null) {
        mem.unreadable = true;
        return mem;
      }
      state.unreadable = true;
      _states[id] = state;
      return state;
    }
    final again = _states[id];
    if (again != null && !again.unreadable) return again;
    if (mem != null) {
      state.absorb(mem);
      mem.dropped = true; // the files' state takes over
      onDropped?.call(mem);
    }
    _states[id] = state;
    try {
      onLoaded?.call(state);
    } catch (_) {}
    if (mem != null) unawaited(persistQueue(state));
    return state;
  }

  /// Whether any sealed copy or queue file of [org] is on disk.
  Future<bool> hasSealedFiles(String org) async {
    final prefix = offlineFilePrefix(org);
    for (final name in await files.list()) {
      if (name.startsWith(prefix) &&
          (name.endsWith('.sealed') || name.endsWith('.queue'))) {
        return true;
      }
    }
    return false;
  }

  /// Queue files of [org] on disk (as they are, set aside ones too): read
  /// from the names only, nothing is opened. Throws when the directory
  /// cannot be listed.
  Future<int> queueFilesOnDisk(String org) async {
    final prefix = offlineFilePrefix(org);
    var n = 0;
    for (final name in await files.list()) {
      if (name.startsWith(prefix) &&
          (name.endsWith('.queue') || _isSetAsideQueue(name))) {
        n++;
      }
    }
    return n;
  }

  /// Queue files of [org] that could not be opened and were set aside: the
  /// scans in them are lost to this phone, and the person is told how many.
  Future<int> setAsideQueues(String org) async {
    try {
      return await _countSetAsideQueues(org);
    } catch (_) {
      return 0;
    }
  }

  Future<int> _countSetAsideQueues(String org) async {
    final prefix = offlineFilePrefix(org);
    final names = await files.list();
    return names
        .where((name) => name.startsWith(prefix) && _isSetAsideQueue(name))
        .length;
  }

  bool _isSetAsideQueue(String name) =>
      name.contains('.queue.') && name.endsWith('.bad');

  /// Leftovers of a session's copy that may still carry names: a half
  /// written `.tmp` and copies set aside as `.bad`. The set-aside queue
  /// files stay (no names in them; they are counted).
  Future<void> purgeNamedCopy(SessionState state, {required bool deleteCopy}) =>
      _locked(_id(state.orgId, state.sessionId), () async {
        if (!_writable(state)) return;
        if (deleteCopy) state._snapshotId = null;
        await _purgeCopyFiles(offlineFileName(state.orgId, state.sessionId),
            deleteCopy: deleteCopy);
      });

  /// The marker prevents a rejected copy from being published on restart
  /// before its canonical, temporary and quarantined files are gone.
  Future<void> purgeDiscardedCopy(SessionState state) async {
    final id = _id(state.orgId, state.sessionId);
    final name = offlineFileName(state.orgId, state.sessionId);
    final marker = '$name.discard';
    await _locked(id, () async {
      if (!_writable(state)) throw const _ErasedMeanwhile();
      if (await files.read(marker) == null) {
        try {
          await files.write(marker, const [1]);
        } catch (_) {
          // A failure to create a file may still allow the old files to
          // be deleted. Keep trying until the entire copy is gone.
        }
      }
    });
    // Older copies can still be the sole durable source of queued scans.
    if (!await persistQueue(state)) throw StateError('queue not saved');
    await _locked(id, () async {
      if (!_writable(state)) throw const _ErasedMeanwhile();
      await _purgeCopyFiles(name, deleteCopy: true);
      await files.delete('$marker.tmp');
      await files.delete(marker);
      state._snapshotId = null;
      state._savedCopy = null;
      state.discardPending = false;
    });
  }

  static final _copyArtifact =
      RegExp(r'^([A-Za-z0-9_-]+)\.sealed\.(?:tmp|\d+\.bad)$');

  /// A copy-only temporary or quarantined file has no deadline to enforce
  /// once the committed copy is gone. Remove it under the session lock.
  Future<void> scrubOrphanedCopyArtifacts(String org) async {
    final gen = generation(org);
    final prefix = offlineFilePrefix(org);
    final sessions = <String>{};
    for (final name in await files.list()) {
      if (!name.startsWith(prefix)) continue;
      final match = _copyArtifact.firstMatch(name.substring(prefix.length));
      if (match != null) sessions.add(match.group(1)!);
    }
    for (final sid in sessions) {
      await _locked(_id(org, sid), () async {
        if (generation(org) != gen) return;
        final copyName = offlineFileName(org, sid);
        if (await files.read(copyName) == null && generation(org) == gen) {
          await _purgeCopyFiles(copyName, deleteCopy: false);
        }
      });
    }
  }

  Future<void> _purgeCopyFiles(String copyName,
      {required bool deleteCopy}) async {
    if (deleteCopy) {
      await files.delete(copyName);
      await files.delete('$copyName.terms');
      await files.delete('$copyName.terms.tmp');
      await files.delete('$copyName.tmp');
    }
    for (final name in await files.list()) {
      if ((!deleteCopy && name == '$copyName.tmp') ||
          (name.startsWith('$copyName.') && name.endsWith('.bad'))) {
        await files.delete(name);
      }
    }
  }

  /// Loads every session known on disk and throws if the directory could not
  /// be read. Destructive flows use this rather than the best-effort cache
  /// below: an incomplete directory listing must never look like no scans.
  Future<({List<SessionState> states, int setAside})> requireCompleteListing(
      String org) async {
    final gen = _erasures[org] ?? 0;
    await _loadListedSessions(org, gen);
    // Loading can put corrupt queues aside. Count them after the load so
    // both previously quarantined and newly quarantined files are included.
    final setAside = await _countSetAsideQueues(org);
    if ((_erasures[org] ?? 0) != gen) throw const _ErasedMeanwhile();
    return (states: loaded(org).toList(), setAside: setAside);
  }

  static final _sessionFile =
      RegExp(r'^([A-Za-z0-9_-]+)\.(?:queue|sealed(?:\.discard(?:\.tmp)?)?)$');

  Future<void> _loadListedSessions(String org, int gen) async {
    final prefix = offlineFilePrefix(org);
    final names = await files.list();
    if ((_erasures[org] ?? 0) != gen) throw const _ErasedMeanwhile();
    final seen = <String>{};
    for (final name in names) {
      if (!name.startsWith(prefix)) continue;
      final match = _sessionFile.firstMatch(name.substring(prefix.length));
      if (match == null) continue;
      final session = match.group(1)!;
      if (!seen.add(session)) continue;
      await state(org, session);
      if ((_erasures[org] ?? 0) != gen) throw const _ErasedMeanwhile();
    }
  }

  /// Loads every session file of [org] (once), so the queue of sessions that
  /// are not open now can be uploaded too.
  Future<List<SessionState>> allOf(String org) async {
    if (_listed.add(org)) {
      final gen = _erasures[org] ?? 0;
      try {
        await _loadListedSessions(org, gen);
      } catch (_) {
        if ((_erasures[org] ?? 0) == gen) _listed.remove(org);
      }
    }
    final out = loaded(org).toList();
    // states whose files could not be read are tried again
    for (final s in out.where((s) => s.unreadable).toList()) {
      try {
        await state(org, s.sessionId);
      } catch (_) {}
    }
    return loaded(org).toList();
  }

  bool _writable(SessionState s) =>
      !s.dropped && !s.unreadable && s.gen == (_erasures[s.orgId] ?? 0);

  /// Marks [s] changed and writes it as soon as the previous write is done.
  void save(SessionState s) {
    if (!_writable(s)) return;
    s._dirty = true;
    s._saving ??= _saveLoop(s).whenComplete(() => s._saving = null);
  }

  Future<bool> copySaved(SessionState state, SessionCopy copy) async {
    await state._saving;
    return _writable(state) &&
        !state.discardPending &&
        identical(state.copy, copy) &&
        identical(state._savedCopy, copy);
  }

  final Map<String, Future<List<int>>> _keyFlights = {};

  /// The organization's key, made once even when two writes ask together. A
  /// flight belongs to one erase generation: a write after an erase never
  /// shares a key read that began before it.
  Future<List<int>> _ensureKey(String org) {
    final k = '$org#${_erasures[org] ?? 0}';
    return _keyFlights[k] ??= _makeKey(org).whenComplete(() {
      _keyFlights.remove(k);
    });
  }

  Future<List<int>> _makeKey(String org) async {
    final gen = _erasures[org] ?? 0;
    // A key that cannot be READ is an error, never a reason for a new key.
    var key = await _readKey(org);
    if (key == null) {
      // A sealed file of this organization means a key existed: a new key
      // would make every one of them unreadable for ever.
      if (await hasSealedFiles(org)) throw const _NoKeyForFiles();
      if ((_erasures[org] ?? 0) != gen) throw const _ErasedMeanwhile();
      key = _sealer.newKey();
      await keys.write(org, key);
      if ((_erasures[org] ?? 0) != gen) {
        // erased while the key was being made: it must not outlive it
        await keys.delete(org);
        throw StateError('erased');
      }
      _keyCache[org] = _KeyAt(gen, key);
    }
    return key;
  }

  /// Writes the queue file of [s] now (atomic temp + rename) and says whether
  /// it is on disk. False for a state that was dropped (the caller looks the
  /// session up again), whose files could not be read, or of an organization
  /// erased meanwhile (nothing is on disk: an entry shown as written would be
  /// a person let in on nothing). Writes of one session run one after
  /// another, each with the queue as it is when its turn comes; an unchanged
  /// queue costs nothing.
  Future<bool> persistQueue(SessionState s) {
    if (s.gen != (_erasures[s.orgId] ?? 0)) return Future.value(false);
    if (s.dropped || s.unreadable) return Future.value(false);
    final f = s._qChain
        .then((_) => _locked(_id(s.orgId, s.sessionId), () => _writeQueue(s)));
    s._qChain = f.then<void>((_) {}, onError: (Object _) {});
    return f;
  }

  Future<bool> _writeQueue(SessionState s) async {
    final gen = _erasures[s.orgId] ?? 0;
    if (s.gen != gen) return false;
    if (s.dropped || s.unreadable) return false;
    final body = s.encodeQueue();
    if (body == s._qWritten) return true;
    final name = offlineQueueFileName(s.orgId, s.sessionId);
    try {
      if (body == null) {
        await files.delete(name);
        s._qWritten = null;
        return true;
      }
      final key = await _ensureKey(s.orgId);
      final bytes =
          await _sealer.seal(key, s.orgId, s.sessionId, body, queue: true);
      if (s.dropped) return false;
      await files.write(name, bytes);
      if ((_erasures[s.orgId] ?? 0) != gen) {
        // Erased meanwhile: this write is not on disk. An erase that keeps
        // the records gets the queue as it was before this write (what was
        // shown as written stays, what was not is not kept); any other erase
        // gets no file.
        try {
          final before = s._qWritten;
          if (_erasureKeeps[s.orgId] == true && before != null) {
            await files.write(
                name,
                await _sealer.seal(key, s.orgId, s.sessionId, before,
                    queue: true));
          } else {
            await files.delete(name);
          }
        } catch (_) {}
        return false;
      }
      s._qWritten = body;
      return true;
    } catch (_) {
      return false;
    }
  }

  Future<void> _saveLoop(SessionState s) async {
    while (s._dirty && _writable(s)) {
      s._dirty = false;
      final gen = _erasures[s.orgId] ?? 0;
      final name = offlineFileName(s.orgId, s.sessionId);
      try {
        // the queue first: whatever happens to the copy, it is on disk
        if (!await persistQueue(s)) throw StateError('queue not saved');
        await _locked(_id(s.orgId, s.sessionId), () async {
          if (!_writable(s) || s.discardPending) return;
          final copy = s.copy;
          if (copy == null) {
            await files.delete(name);
            await files.delete('$name.terms');
            s._snapshotId = null;
          } else {
            final key = await _ensureKey(s.orgId);
            final revision = copy.ticketRevision;
            final terms = jsonEncode(copy.toJson(includeTickets: false));
            final id = s._snapshotId;
            if (id != null &&
                identical(revision, s._writtenRevision) &&
                !copy.needsRefresh &&
                copy.tickets.length >= 1000) {
              if (terms != s._writtenTerms) {
                // A tiny authenticated sidecar renews the cursor and expiry.
                // Its random id binds it to exactly one atomic snapshot.
                final bytes = await _sealer.seal(
                    key,
                    s.orgId,
                    s.sessionId,
                    jsonEncode(
                        {'snapshot_id': id, 'terms': jsonDecode(terms)}));
                if (!_writable(s) || s.discardPending) return;
                await files.write('$name.terms', bytes);
              }
            } else {
              final nextId = base64UrlEncode(_sealer.newKey());
              final bytes = await _sealer.seal(
                  key, s.orgId, s.sessionId, s.encode(snapshotId: nextId));
              if (!_writable(s) || s.discardPending) return;
              await files.write(name, bytes);
              s._snapshotId = nextId;
              s._writtenRevision = revision;
              if (id != null) await files.delete('$name.terms');
            }
            s._writtenTerms = terms;
          }
          s._savedCopy = copy;
        });
      } catch (_) {
        // A failed quarantine write must not leave the former copy usable
        // on restart. The protected queue is independent of this file.
        if (s.copy?.needsRefresh == true) {
          try {
            await _locked(_id(s.orgId, s.sessionId), () async {
              if (_writable(s) && s.copy?.needsRefresh == true) {
                await files.delete(name);
              }
            });
          } catch (_) {}
        }
        // The next change or flush tries again.
        s._dirty = _writable(s);
        if ((_erasures[s.orgId] ?? 0) != gen) s._dirty = false;
        return;
      }
      if ((_erasures[s.orgId] ?? 0) != gen) {
        // erased while writing: take the file back out
        s._dirty = false;
        try {
          await files.delete(name);
        } catch (_) {}
        return;
      }
    }
  }

  /// Completes when every started write is done.
  Future<void> flush() async {
    for (final s in _states.values.toList()) {
      if (s._dirty && s._saving == null) save(s);
      final f = s._saving;
      if (f != null) await f;
      await persistQueue(s); // a queue write that failed earlier is retried
    }
  }

  /// Everything of [org]: files, key, memory. With [keepScans] (the device
  /// was revoked, the person asked for nothing) the records of scans the
  /// server has not taken are first moved into the organization's kept store
  /// ([keptStoreId]): the unsent and the not accepted records (names never
  /// among them) and the queue files that do not open. The kept store has
  /// files and a key of its own, so a new pairing of the same organization
  /// never meets them; it is cleared only on the person's request. A file
  /// whose records could not be moved is not deleted (nor the key that opens
  /// it) and the erase fails, to be tried again.
  ///
  /// A kept store ([isKeptStoreId]) loses its key only once every one of its
  /// files is gone.
  Future<void> eraseOrg(String org,
      {bool strict = false, bool keepScans = false, String? orgName}) async {
    _erasures[org] = (_erasures[org] ?? 0) + 1;
    _erasureKeeps[org] = keepScans;
    _listed.remove(org);
    _keyCache.remove(org);
    for (final id
        in _states.keys.where((k) => k.startsWith('$org|')).toList()) {
      final s = _states.remove(id)!;
      s._dirty = false;
      onDropped?.call(s);
    }
    _loading.removeWhere((k, _) => k.startsWith('$org|'));
    if (strict) {
      await Future.wait([
        for (final entry in _locks.entries)
          if (entry.key.startsWith('$org|')) entry.value,
      ]);
    }
    Object? failure;
    final prefix = offlineFilePrefix(org);
    // sessions whose files may still hold records that are not moved yet
    final unmoved = <String>{};
    if (keepScans) {
      final kid = keptStoreId(org);
      try {
        await _keptLocked(
            kid, () => _moveToKept(org, _erasures[org] ?? 0, orgName, unmoved));
      } catch (error) {
        failure = error;
      }
    }
    try {
      for (final name in await files.list()) {
        if (!name.startsWith(prefix)) continue;
        if (_holdsUnmoved(name.substring(prefix.length), unmoved)) continue;
        try {
          await files.delete(name);
        } catch (error) {
          failure ??= error;
        }
      }
    } catch (error) {
      failure ??= error;
    }
    // After a revocation, or for a kept store, the key goes only with every
    // file it opens: a retry moves (again, without doubles) what is left.
    final keyLast = keepScans || isKeptStoreId(org);
    if (unmoved.isEmpty && (!keyLast || failure == null)) {
      try {
        await keys.delete(org);
      } catch (error) {
        failure ??= error;
      }
    }
    if (strict && failure != null) throw failure;
  }

  /// [rest] (a file name without the organization's prefix) may hold records
  /// of a session in [unmoved]: its queue, a queue set aside, or a copy file
  /// (an older version kept the queue in it).
  bool _holdsUnmoved(String rest, Set<String> unmoved) {
    if (unmoved.isEmpty) return false;
    if (_isSetAsideQueue(rest)) return true;
    if (unmoved.contains('*')) {
      return rest.endsWith('.queue') || rest.endsWith('.sealed');
    }
    final match = _sessionFile.firstMatch(rest);
    final session = match?.group(1);
    if (session == null || !unmoved.contains(session)) return false;
    return rest.endsWith('.queue') || rest.endsWith('.sealed');
  }

  /// Whether the last erase of [org] kept its records of scans.
  final Map<String, bool> _erasureKeeps = {};

  /// Moves into and clears of one kept store run one after another.
  final Map<String, Future<void>> _keptChains = {};

  Future<T> _keptLocked<T>(String kid, Future<T> Function() f) {
    final prev = _keptChains[kid] ?? Future<void>.value();
    final done = Completer<void>();
    _keptChains[kid] = done.future;
    return prev.then((_) => f()).whenComplete(() {
      done.complete();
      if (identical(_keptChains[kid], done.future)) _keptChains.remove(kid);
    });
  }

  /// Runs [f] (a count, then a clear) with no move into [kid] in between.
  Future<T> inKeptStore<T>(String kid, Future<T> Function() f) =>
      _keptLocked(kid, f);

  static const _keptFilePrefix = 'kept_';

  /// Ids of the kept stores on this phone, read from the FILES (a key alone
  /// keeps nothing; files without a key are kept records that cannot be
  /// read). A key of a kept store with no file left is deleted. Throws when
  /// the directory or the keystore cannot be listed.
  Future<List<String>> keptStoreIds() async {
    final byPrefix = <String, String>{
      for (final id in await keys.organizationIds())
        if (isKeptStoreId(id)) offlineFilePrefix(id): id,
    };
    final found = <String>{};
    final out = <String>{};
    for (final name in await files.list()) {
      if (!name.startsWith(_keptFilePrefix)) continue;
      final cut = name.indexOf('__');
      if (cut < 0) continue;
      final prefix = name.substring(0, cut + 2);
      found.add(prefix);
      out.add(byPrefix[prefix] ??
          keptStoreId(
              prefix.substring(_keptFilePrefix.length, prefix.length - 2)));
    }
    // A key with no file is deleted under the kept store's lock, and only
    // when no file is there even then: a move may be writing files under it.
    for (final e in byPrefix.entries) {
      if (found.contains(e.key)) continue;
      try {
        await _keptLocked(e.value, () async {
          if ((await files.list()).any((n) => n.startsWith(e.key))) return;
          await keys.delete(e.value);
        });
      } catch (_) {}
    }
    return out.toList()..sort();
  }

  /// Whether any kept file is on disk. True when that cannot be told.
  Future<bool> hasKeptFiles() async {
    try {
      return (await files.list())
          .any((n) => n.startsWith(_keptFilePrefix) && n.contains('__'));
    } catch (_) {
      return true;
    }
  }

  /// The key of the kept store [kid], made when it has none. Kept files with
  /// no key: the keystore may answer "nothing" for a while (locked,
  /// restored), so that is a failed try (made again later), never a reason
  /// to set them aside or to make a new key over them.
  Future<List<int>> _keptKey(String kid) async {
    final have = await keys.read(kid);
    if (have != null) return have;
    final prefix = offlineFilePrefix(kid);
    if ((await files.list())
        .any((n) => n.startsWith(prefix) && n.endsWith('.queue'))) {
      throw const _NoKeyForFiles();
    }
    final key = _sealer.newKey();
    await keys.write(kid, key);
    return key;
  }

  /// Moves the records of scans of a revoked [org] into its kept store.
  /// Throws when the key of [org] cannot be read or a kept file cannot be
  /// written; [unmoved] then names the sessions ('*': all) whose files may
  /// still hold records, which the caller does not delete.
  Future<void> _moveToKept(
      String org, int gen, String? orgName, Set<String> unmoved) async {
    final prefix = offlineFilePrefix(org);
    final kid = keptStoreId(org);
    final kprefix = offlineFilePrefix(kid);
    final names = await files.list();
    final sessions = <String>{};
    final setAside = <String>[];
    for (final name in names) {
      if (!name.startsWith(prefix)) continue;
      final rest = name.substring(prefix.length);
      final match = _sessionFile.firstMatch(rest);
      if (match != null) sessions.add(match.group(1)!);
      if (_isSetAsideQueue(rest)) setAside.add(rest);
    }
    if (sessions.isEmpty && setAside.isEmpty) return;
    unmoved.add('*');
    // A key that cannot be read, or no key while its files are there (the
    // keystore may answer "nothing" for a while): a failed try, made again
    // later; nothing of the files is touched.
    final key = await keys.read(org);
    if (key == null && sessions.isNotEmpty) throw const _NoKeyForFiles();
    unmoved
      ..remove('*')
      ..addAll(sessions);
    // The kept store changes on disk: what memory held of it goes.
    _erasures[kid] = (_erasures[kid] ?? 0) + 1;
    _listed.remove(kid);
    _keyCache.remove(kid);
    for (final id
        in _states.keys.where((k) => k.startsWith('$kid|')).toList()) {
      final s = _states.remove(id)!;
      s._dirty = false;
      onDropped?.call(s);
    }
    final kkey = await _keptKey(kid);
    for (final session in sessions.toList()..sort()) {
      await _locked(_id(kid, session), () async {
        if ((_erasures[org] ?? 0) != gen) {
          throw StateError('erased again meanwhile');
        }
        final copyName = offlineFileName(org, session);
        final queueName = offlineQueueFileName(org, session);
        final copyBytes = await files.read(copyName);
        final queueBytes = await files.read(queueName);
        var s = SessionState(org, session);
        if (copyBytes != null && key != null) {
          try {
            s = SessionState.fromJson(
                org,
                session,
                (jsonDecode(await _sealer.open(key, org, session, copyBytes))
                        as Map)
                    .cast<String, dynamic>());
          } catch (_) {
            // a copy that does not open holds nothing to keep
          }
        }
        var queueOpened = false;
        if (queueBytes != null && key != null) {
          try {
            s.applyQueueJson((jsonDecode(await _sealer
                    .open(key, org, session, queueBytes, queue: true)) as Map)
                .cast<String, dynamic>());
            queueOpened = true;
          } catch (_) {
            // moved below as it is, a file that cannot be read
          }
        }
        // what an earlier revocation of the same organization kept
        final target = offlineQueueFileName(kid, session);
        final kept = SessionState(kid, session);
        final keptBytes = await files.read(target);
        if (keptBytes != null) {
          try {
            kept.applyQueueJson((jsonDecode(await _sealer
                    .open(kkey, kid, session, keptBytes, queue: true)) as Map)
                .cast<String, dynamic>());
          } catch (_) {
            // a kept file that does not open is set aside, never lost
            await _keepAside(target, throwOnFailure: true);
          }
        }
        for (final q in s.queue) {
          if (kept.queue.any((x) => x.scanId == q.scanId)) continue;
          kept.queue.add(QueuedScan.fromJson(_withoutNames(q.toJson()))
            ..seq = kept.nextSeq++);
        }
        for (final r in s.rejected) {
          if (kept.rejected.any((x) => x.scanId == r.scanId)) continue;
          kept.rejected.add(RejectedScan.fromJson(_withoutNames(r.toJson())));
        }
        kept.overlay.clear();
        kept.log.clear();
        kept.revoked = true;
        if (orgName != null && orgName.trim().isNotEmpty) {
          kept.keptOrgName = orgName;
        }
        final body = kept.encodeQueue();
        if (body != null) {
          await files.write(target,
              await _sealer.seal(kkey, kid, session, body, queue: true));
        }
        // A queue that did not open moves as it is (moved, never copied:
        // a retry finds nothing to move twice).
        if (queueBytes != null && !queueOpened) {
          final n = '${DateTime.now().microsecondsSinceEpoch}${_asideSeq++}';
          await files.rename(queueName, '$target.$n.bad');
        }
        // Everything of the session is in the kept store now.
        await files.delete(queueName);
        await files.delete(copyName);
        await files.delete('$copyName.terms');
        await files.delete('$copyName.terms.tmp');
        unmoved.remove(session);
      });
    }
    unmoved.add('*aside');
    for (final rest in setAside) {
      await files.rename('$prefix$rest', '$kprefix$rest');
    }
    unmoved.remove('*aside');
    // nothing ended up kept: the kept store has no reason to exist
    final left = (await files.list()).any((n) => n.startsWith(kprefix));
    if (!left) await keys.delete(kid);
  }

  static const _nameKeys = {'holder_name', 'guest_name', 'name'};

  static Map<String, dynamic> _withoutNames(Map<String, dynamic> m) => {
        for (final e in m.entries)
          if (!_nameKeys.contains(e.key)) e.key: _scrub(e.value),
      };

  static Object? _scrub(Object? v) => switch (v) {
        Map() => _withoutNames(v.cast<String, dynamic>()),
        List() => [for (final x in v) _scrub(x)],
        _ => v,
      };

  static final _scannerFile = RegExp(
      r'^[A-Za-z0-9_-]+__[A-Za-z0-9_-]+\.(?:queue(?:\.tmp|\.\d+\.bad)?|sealed(?:\.tmp|\.\d+\.bad|\.discard(?:\.tmp)?)?)$');

  Future<Set<String>> localOrganizationIds() async => {
        ...await keys.organizationIds(),
        for (final state in loadedAll()) state.orgId,
      };

  Future<bool> hasUnattributedScannerData(Set<String> organizations) async {
    final prefixes = organizations.map(offlineFilePrefix).toList();
    for (final name in await files.list()) {
      // Older sealed copies also contained pending or rejected scans.
      if (_scannerFile.hasMatch(name) && !prefixes.any(name.startsWith)) {
        return true;
      }
    }
    return false;
  }

  /// Final scoped sweep for older scanner data whose binding was lost.
  Future<void> eraseRemainingScannerData() async {
    Object? failure;
    for (final org in await localOrganizationIds()) {
      try {
        await eraseOrg(org, strict: true);
      } catch (error) {
        failure ??= error;
      }
    }
    for (final name in await files.list()) {
      if (!_scannerFile.hasMatch(name)) continue;
      try {
        await files.delete(name);
      } catch (error) {
        failure ??= error;
      }
    }
    if (failure != null) throw failure;
  }

  /// A session's copy and queue, when nothing is left to keep. The files are
  /// deleted under the session's lock: a write of [s] already running ends
  /// first, a later one sees [SessionState.dropped] and writes nothing, and a
  /// new state of the session is read only after the delete.
  Future<void> dropSession(SessionState s) {
    if (s.discardPending) return Future.value();
    final id = _id(s.orgId, s.sessionId);
    s.dropped = true;
    s._dirty = false;
    final registered = _states[id];
    final mine = registered == null || identical(registered, s);
    if (identical(registered, s)) _states.remove(id);
    onDropped?.call(s);
    if (!mine || s.unreadable) return Future.value();
    final gen = _erasures[s.orgId] ?? 0;
    return _locked(id, () async {
      // a newer state of the session owns the files now
      final now = _states[id];
      if (now != null && !identical(now, s)) return;
      if ((_erasures[s.orgId] ?? 0) != gen) return;
      try {
        await files.delete(offlineFileName(s.orgId, s.sessionId));
        await files.delete('${offlineFileName(s.orgId, s.sessionId)}.terms');
      } catch (_) {}
      try {
        await files.delete(offlineQueueFileName(s.orgId, s.sessionId));
      } catch (_) {}
    });
  }
}
