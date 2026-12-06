/// What the phone keeps for one organization's session: the copy, the queue
/// of scans not uploaded yet, the phone's own entries (the overlay), the
/// records the server did not accept and the local log of late
/// disagreements. Two sealed files per organization and session: the copy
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
    stagedIntents.clear();
    log.clear();
    _durablyViewed.clear();
    overlay.clear();
    rejected.clear();
    _readLists(j);
    final n = (j['next_seq'] as num?)?.toInt() ?? 0;
    if (n > nextSeq) nextSeq = n;
    for (final q in queue) {
      if (q.seq >= nextSeq) nextSeq = q.seq + 1;
    }
  }

  void _readLists(Map<String, dynamic> j) {
    for (final item in (j['staged_intents'] as List? ?? const [])) {
      final intent = (item as Map).cast<String, dynamic>();
      if (intent['pairing_id'] is! String ||
          intent['record'] is! Map ||
          (intent['record'] as Map)['scan_id'] is! String) {
        throw const FormatException('invalid staged intent');
      }
      stagedIntents.add(intent);
    }
    for (final q in (j['queue'] as List? ?? const [])) {
      queue.add(QueuedScan.fromJson((q as Map).cast<String, dynamic>()));
    }
    for (final n in (j['log'] as List? ?? const [])) {
      final notice = SyncNotice.fromJson((n as Map).cast<String, dynamic>());
      log.add(notice);
      if (notice.kind == 'exit' && notice.viewed) {
        _durablyViewed.add((notice.scanId, notice.identityMismatch));
      }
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
    for (final intent in mem.stagedIntents) {
      // Preserve conflicting payloads or pairings, even for the same scan
      // id: only a future reconciliation protocol may resolve ambiguity.
      if (!stagedIntents.any((x) => jsonEncode(x) == jsonEncode(intent))) {
        stagedIntents.add(intent);
      }
    }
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

  /// Unreconciled online intents. They are never uploaded or discarded here.
  final List<Map<String, dynamic>> stagedIntents = [];
  final List<SyncNotice> log = [];
  final Set<(String, bool)> _durablyViewed = {};
  final List<OwnEntry> overlay = [];
  final List<RejectedScan> rejected = [];
  int nextSeq = 0;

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
      stagedIntents.isEmpty &&
      log.isEmpty &&
      overlay.isEmpty &&
      rejected.isEmpty;

  void addNotice(SyncNotice n) {
    log.add(n);
    while (log.length > maxLog) {
      final removable = log.indexWhere((x) =>
          x.kind != 'exit' ||
          (x.viewed &&
              _durablyViewed.contains((x.scanId, x.identityMismatch))));
      if (removable < 0) break; // unseen physical-fact notices are retained
      final removed = log.removeAt(removable);
      _durablyViewed.remove((removed.scanId, removed.identityMismatch));
    }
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
  CopyTicket? effectiveTicket(String ticketId) {
    final t = copy?.tickets[ticketId];
    if (t == null) return null;
    final own = ownEntryAtTicket(ticketId);
    if (own == null) return t;
    return t.copyWith(
      enteredAt: t.enteredAt ?? own,
      inside: true,
      firstEntry: t.firstEntry ?? FirstEntry(at: own),
    );
  }

  /// The copy file: the copy only (the queue has its own file).
  String encode() => jsonEncode({
        'v': 2,
        'org_id': orgId,
        'session_id': sessionId,
        'next_seq': nextSeq,
        'copy': copy?.toJson(),
      });

  /// The queue file, or null when there is nothing to keep in it.
  String? encodeQueue() => queue.isEmpty &&
          stagedIntents.isEmpty &&
          log.isEmpty &&
          overlay.isEmpty &&
          rejected.isEmpty
      ? null
      : jsonEncode({
          'v': 2,
          'org_id': orgId,
          'session_id': sessionId,
          'next_seq': nextSeq,
          'queue': [for (final q in queue) q.toJson()],
          'staged_intents': stagedIntents,
          'log': [for (final n in log) n.toJson()],
          'overlay': [for (final o in overlay) o.toJson()],
          'rejected': [for (final r in rejected) r.toJson()],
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
            state = SessionState.fromJson(org, session,
                (jsonDecode(json) as Map).cast<String, dynamic>());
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

  /// Queue files of [org] on disk, including quarantined and unfinished
  /// writes: read from the names only. Throws when listing fails.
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

  /// Queue files of [org] that are quarantined or unfinished. Their contents
  /// cannot be assumed empty and need the person's attention.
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
      name.endsWith('.queue.tmp') ||
      (name.contains('.queue.') && name.endsWith('.bad'));

  /// Leftovers of a session's copy that may still carry names: a half
  /// written `.tmp` and copies set aside as `.bad`. The set-aside queue
  /// files stay (no names in them; they are counted).
  Future<void> purgeNamedCopy(SessionState state, {required bool deleteCopy}) =>
      _locked(_id(state.orgId, state.sessionId), () async {
        if (!_writable(state)) return;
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
    // Capture only flags included in this exact serialized snapshot. A view
    // acknowledged during the asynchronous write is not durable yet.
    final durableViewed = s.log
        .where((n) => n.kind == 'exit' && n.viewed)
        .map((n) => (n.scanId, n.identityMismatch))
        .toSet();
    if (body == s._qWritten) return true;
    final name = offlineQueueFileName(s.orgId, s.sessionId);
    try {
      if (body == null) {
        await files.delete(name);
        s._qWritten = null;
        s._durablyViewed.clear();
        return true;
      }
      final key = await _ensureKey(s.orgId);
      final bytes =
          await _sealer.seal(key, s.orgId, s.sessionId, body, queue: true);
      if (s.dropped) return false;
      await files.write(name, bytes);
      if ((_erasures[s.orgId] ?? 0) != gen) {
        try {
          await files.delete(name);
        } catch (_) {}
        return false; // erased meanwhile: not on disk
      }
      s._qWritten = body;
      s._durablyViewed
        ..clear()
        ..addAll(durableViewed);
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
          } else {
            final key = await _ensureKey(s.orgId);
            final bytes =
                await _sealer.seal(key, s.orgId, s.sessionId, s.encode());
            if (!_writable(s) || s.discardPending) return;
            await files.write(name, bytes);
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

  /// Everything of [org]: files, key, memory.
  Future<void> eraseOrg(String org, {bool strict = false}) async {
    final states = (await requireCompleteListing(org)).states;
    if (states.any((s) => s.stagedIntents.isNotEmpty)) {
      throw StateError('unresolved scanner intent');
    }
    _erasures[org] = (_erasures[org] ?? 0) + 1;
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
    try {
      final prefix = offlineFilePrefix(org);
      for (final name in await files.list()) {
        if (!name.startsWith(prefix)) continue;
        try {
          await files.delete(name);
        } catch (error) {
          failure ??= error;
        }
      }
    } catch (error) {
      failure ??= error;
    }
    // Keep the key until every file is gone so a failed deletion can be
    // inspected safely on retry, including for unresolved staged intents.
    if (failure == null) {
      try {
        await keys.delete(org);
      } catch (error) {
        failure ??= error;
      }
    }
    if (strict && failure != null) throw failure;
  }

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
    // Never sweep files after a protected organization failed its preflight.
    if (failure != null) throw failure;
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
      } catch (_) {}
      try {
        await files.delete(offlineQueueFileName(s.orgId, s.sessionId));
      } catch (_) {}
    });
  }
}
