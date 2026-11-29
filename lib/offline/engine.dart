/// The offline engine of the scan screen (spec 69, MA-24a): keeps each
/// session's copy fresh, decides by it when the server does not answer, keeps
/// the queue of scans and uploads it in batches.
///
/// The phone's own entries live in an OVERLAY next to the queue (same file):
/// an entry this phone let in, or that the server let in for it, counts as
/// "inside" for every offline decision until the server's own data shows it,
/// and for at least two hours once uploaded. The copy itself only ever holds
/// what the server sent, and a new copy (or a set of changes) takes over only
/// when the whole answer arrived.
///
/// Everything is per organization: its files and key are erased together when
/// the client erases its tokens (disconnect, forget, revocation, pairing
/// again). Nothing here throws to the caller; a failure leaves the copy and
/// the queue as they were.
library;

import 'dart:async';

import '../api/api_client.dart';
import '../api/api_exception.dart';
import '../api/scanner_models.dart';
import '../api/server_clock.dart';
import '../domain/models.dart';
import 'copy.dart';
import 'decider.dart';
import 'store.dart';
import 'sync.dart';

/// The whole batch could not be parsed (V.3): only then is it split.
const kInvalidBatch = 'scanner_app.invalid_batch';

/// The server's data shows an own entry when its first entry is at most this
/// much before the phone's (the clock difference the server allows).
const kOwnEntryTolerance = Duration(minutes: 2);

/// A copy whose term passed this long ago is deleted (its queue, overlay and
/// not-accepted records stay until uploaded).
const kExpiredCopyKeep = Duration(hours: 48);

class OfflineEngine {
  OfflineEngine({
    required this.client,
    required this.store,
    ServerClock? clock,
    DateTime Function()? now,
    CopyDownloader? downloader,
    this.onPassClosed,
    this.batchSize = 100,
    this.attachSyncGap = const Duration(seconds: 10),
    this.defaultRetry = const Duration(seconds: 60),
  })  : clock = clock ?? ServerClock(),
        _now = now ?? DateTime.now,
        _down = downloader ?? CopyDownloader(client) {
    _removeListener = client.addErasedListener(_onErased);
    store.onDropped = (s) {
      s.namesTimer?.cancel();
      s.namesTimer = null;
    };
    store.onLoaded = (s) => scheduleMicrotask(() => _housekeep(s));
  }

  final ApiClient client;
  final OfflineStore store;
  final ServerClock clock;
  final DateTime Function() _now;
  final CopyDownloader _down;

  /// The pass is closed (403 on a copy route): the device is told.
  final Future<void> Function(String? orgId)? onPassClosed;

  /// Records per upload request (V.2: at most 100).
  final int batchSize;

  /// A session that was synced less than this ago is not synced again just
  /// because the screen asked for its status.
  final Duration attachSyncGap;

  /// How long to wait after a 429 without a `Retry-After`.
  final Duration defaultRetry;

  /// A request succeeded (true) or got no answer (false).
  void Function(bool ok)? onLink;

  /// The counters of a session came with an upload answer.
  void Function(ScanCounters counters)? onCounters;

  late final void Function() _removeListener;
  final _notices = StreamController<SyncNotice>.broadcast();
  final Map<String, Future<void>> _flights = {};
  final Map<String, DateTime> _holdUntil = {};
  final Map<String, DateTime> _lastSync = {};
  final Map<String, Set<String>> _attached = {};
  final Map<String, Future<void>> _erasing = {};
  final Set<String> _uploading = {};
  bool _closed = false;

  /// Late disagreements between the server and this phone, newest last.
  Stream<SyncNotice> get notices => _notices.stream;

  /// The server's time now, by the phone's clock and what it learned.
  DateTime serverNow() => clock.synced ? clock.estimate(_now()) : _now();

  /// How far the copy's term and the doors are moved to the safe side: the
  /// full margin when the phone never learned the server's clock.
  Duration get _margin =>
      clock.synced ? Duration.zero : kUnsyncedClockMargin;

  void dispose() {
    _closed = true;
    _removeListener();
    for (final s in store.loadedAll()) {
      s.namesTimer?.cancel();
    }
    if (!_notices.isClosed) unawaited(_notices.close());
  }

  /// Completes when every erase and every started write is done.
  Future<void> get idle async {
    await Future.wait(_erasing.values.toList());
    await store.flush();
  }

  Future<void> _clockReady() async {
    if (clock.synced) return;
    try {
      await clock.restored.timeout(const Duration(seconds: 2));
    } catch (_) {
      // judged with the margin
    }
  }

  /// At the start of the app: every stored session of every paired
  /// organization is read, names past their time are erased (memory and
  /// file), the names timers are set, and copies whose term passed long ago
  /// are deleted.
  Future<void> start() async {
    for (final org in client.state.orgs.keys.toList()) {
      try {
        for (final s in await store.allOf(org)) {
          _housekeep(s);
        }
      } catch (_) {
        // the next start, or the next open, tries again
      }
    }
  }

  void _housekeep(SessionState s) {
    if (_closed || s.dropped || s.unreadable) return;
    final c = s.copy;
    if (c != null &&
        serverNow().isAfter(c.validUntil.add(kExpiredCopyKeep))) {
      s.namesTimer?.cancel();
      s.namesTimer = null;
      s.copy = null;
      if (s.isEmpty) {
        unawaited(store.dropSession(s));
      } else {
        store.save(s);
      }
      return;
    }
    _checkNames(s);
  }

  // ---- erase --------------------------------------------------------------

  void _onErased(String org) {
    _holdUntil.removeWhere((k, _) => k.startsWith('$org|') || k == org);
    _lastSync.removeWhere((k, _) => k.startsWith('$org|'));
    _attached.remove(org);
    final f = store.eraseOrg(org);
    _erasing[org] = f;
    unawaited(f.whenComplete(() {
      if (identical(_erasing[org], f)) _erasing.remove(org);
    }));
  }

  // ---- sessions -----------------------------------------------------------

  /// The state of a session (read from disk the first time), with names past
  /// their time removed.
  Future<SessionState> open(String org, String sessionId) async {
    final erasing = _erasing[org];
    if (erasing != null) await erasing;
    final s = await store.state(org, sessionId);
    _checkNames(s);
    return s;
  }

  /// The scan screen of [sessionId] is open: load its copy and, unless that
  /// was done a moment ago, bring it up to date in the background.
  Future<void> attach(String org, String sessionId) async {
    if (_closed) return;
    try {
      await open(org, sessionId);
    } catch (_) {
      return;
    }
    (_attached[org] ??= {}).add(sessionId);
    final last = _lastSync['$org|$sessionId'];
    if (last == null || _now().difference(last) >= attachSyncGap) {
      unawaited(syncSession(org, sessionId));
    }
    unawaited(uploadOrg(org));
  }

  /// Everything the phone owes or is owed for [org]: the queue, then the
  /// changes of every session that was opened.
  Future<void> syncOrg(String org) async {
    await uploadOrg(org);
    for (final sid in (_attached[org] ?? const <String>{}).toList()) {
      await syncSession(org, sid);
    }
  }

  Future<void> syncSession(String org, String sessionId) =>
      _single('$org|$sessionId', () => _syncSession(org, sessionId));

  Future<void> _single(String key, Future<void> Function() f) {
    final cur = _flights[key];
    if (cur != null) return cur;
    late final Future<void> fut;
    fut = (() async {
      try {
        await f();
      } catch (_) {
        // never reaches the caller
      } finally {
        if (identical(_flights[key], fut)) _flights.remove(key);
      }
    })();
    _flights[key] = fut;
    return fut;
  }

  bool _held(String key) {
    final until = _holdUntil[key];
    return until != null && _now().isBefore(until);
  }

  void _observe(DateTime serverTime) =>
      clock.observe(serverTime, receivedAt: _now());

  Future<void> _syncSession(String org, String sid) async {
    if (_closed || _held('$org|$sid')) return;
    final s = await open(org, sid);
    if (s.unreadable) return; // nothing could be kept from it anyway
    final gen = store.generation(org);
    _lastSync['$org|$sid'] = _now();
    final base = s.copy;
    try {
      SessionCopy? next;
      var full = base == null;
      if (base != null) {
        try {
          // applied to a new copy: a failing page leaves [base] untouched
          next = await _down.fetchChanges(org, base, onServerTime: _observe);
        } on ApiException catch (e) {
          if (e.status == 400 && e.code == kInvalidCursor ||
              e.status == 410 && e.code == kCopyStale) {
            full = true;
          } else {
            rethrow;
          }
        }
      }
      if (full) {
        SessionCopy? fresh;
        for (var attempt = 0; attempt < 2 && fresh == null; attempt++) {
          try {
            fresh = await _down.download(org, sid, onServerTime: _observe);
          } on ApiException catch (e) {
            final stale = e.status == 400 && e.code == kInvalidCursor ||
                e.status == 410 && e.code == kCopyStale;
            if (!stale || attempt == 1) rethrow;
          }
        }
        // The new copy takes over only while its own term holds; until then
        // the old one keeps answering.
        next = fresh != null && serverNow().isBefore(fresh.validUntil)
            ? fresh
            : null;
      }
      if (store.generation(org) != gen || s.dropped) return;
      if (next != null && identical(s.copy, base)) {
        s.copy = next;
        _confirmOwn(s);
        _afterChange(s);
      }
      onLink?.call(true);
    } on NetworkException {
      onLink?.call(false);
    } on ApiException catch (e) {
      await _apiError(org, s, e);
    } on BadResponseException {
      // a broken answer: keep what there is
    } on DeviceRevokedException {
      // the erase listener has already cleaned up
    } on NotPairedException {
      // not paired any more
    }
  }

  /// Own entries the server's data now shows leave the overlay; so do own
  /// entries that were uploaded long enough ago. An entry still in the queue
  /// never leaves (the server does not know it).
  void _confirmOwn(SessionState s) {
    final c = s.copy;
    final now = serverNow();
    s.overlay.removeWhere((o) {
      if (s.isQueued(o.scanId)) return false;
      if (now.difference(o.at) >= SessionState.ownEntryKeep) return true;
      if (c == null) return false;
      final t = c.tickets[o.ticketId];
      if (t == null || !t.usedWith(exitEnabled: c.session.exitEnabled)) {
        return false;
      }
      final first = t.enteredAt;
      if (first != null && !first.isBefore(o.at.subtract(kOwnEntryTolerance))) {
        return true;
      }
      return c.session.exitEnabled && t.inside;
    });
  }

  /// Marks a session's copy as changed: names are checked, the file saved.
  void _afterChange(SessionState s) {
    s.namesTimer?.cancel();
    s.namesTimer = null;
    _checkNames(s);
    store.save(s);
  }

  Future<void> _apiError(String org, SessionState s, ApiException e) async {
    if (e.status == 403 && e.code == kPassClosed) {
      try {
        await onPassClosed?.call(org);
      } catch (_) {}
      await closeOrg(org);
    } else if (e.status == 404 && e.code == 'scanner_app.session_not_found') {
      // The session is not this device's any more: its copy goes, what was
      // scanned stays in the queue until it is uploaded.
      s.namesTimer?.cancel();
      s.copy = null;
      if (s.isEmpty) {
        await store.dropSession(s);
      } else {
        store.save(s);
      }
    } else if (e.status == 429) {
      _holdUntil['$org|${s.sessionId}'] =
          _now().add(e.retryAfter ?? defaultRetry);
    } else if (e.isServerError) {
      onLink?.call(false);
    }
  }

  /// The pass of [org] is closed: the queue goes up first, and only a queue
  /// that is empty afterwards lets the copies go.
  Future<void> closeOrg(String org) => _single('close|$org', () async {
        await uploadOrg(org);
        final gen = store.generation(org);
        for (final s in await store.allOf(org)) {
          if (store.generation(org) != gen) return;
          if (s.queue.isNotEmpty || s.unreadable) continue;
          if (s.copy == null && s.overlay.isEmpty) continue;
          s.namesTimer?.cancel();
          s.copy = null;
          // nothing is decided by this pass any more: the own entries go
          // with the copy (records the server did not accept stay)
          s.overlay.clear();
          if (s.isEmpty) {
            await store.dropSession(s);
          } else {
            store.save(s);
          }
        }
      });

  // ---- names --------------------------------------------------------------

  void _checkNames(SessionState s) {
    final c = s.copy;
    if (c == null || s.dropped) return;
    final at = c.namesEraseAt;
    if (at == null) return;
    final left = at.difference(serverNow());
    if (left <= Duration.zero) {
      s.namesTimer?.cancel();
      s.namesTimer = null;
      if (c.eraseNames()) store.save(s);
      return;
    }
    if (s.namesTimer == null && !_closed) {
      s.namesTimer = Timer(left, () {
        s.namesTimer = null;
        _checkNames(s);
      });
    }
  }

  // ---- decisions ----------------------------------------------------------

  /// Whether the phone could decide by its copy right now.
  Future<bool> hasUsableCopy(String org, String sessionId) async {
    await _clockReady();
    final s = await open(org, sessionId);
    final c = s.copy;
    return !s.unreadable &&
        c != null &&
        serverNow().add(_margin).isBefore(c.validUntil);
  }

  /// Whether [code] is a ticket this phone let in by a record the server has
  /// not received yet: asking the server about it could let it in twice.
  Future<bool> hasUnsentOwnEntry(
      String org, String sessionId, String code) async {
    final s = await open(org, sessionId);
    final hit = s.copy?.index.find(code);
    if (hit == null) return false;
    return s.overlay
        .any((o) => o.ticketId == hit.ticketId && s.isQueued(o.scanId));
  }

  /// Adds something to the state of a session and writes the queue file. A
  /// state that was dropped meanwhile is looked up again and [add] runs on
  /// the new one ([undo] takes it back out of the old one). Returns whether
  /// it reached the disk.
  Future<bool> _addDurably(
    String org,
    String sessionId,
    void Function(SessionState s) add,
    void Function(SessionState s) undo,
  ) async {
    for (var attempt = 0; attempt < 3; attempt++) {
      final s = await open(org, sessionId);
      add(s);
      final saved = await store.persistQueue(s);
      if (saved || !s.dropped) {
        store.save(s);
        return saved;
      }
      undo(s);
    }
    return false;
  }

  /// The phone decides [code] by the copy and its own entries. Unless
  /// [checkOnly], the decision is queued as [record] with its `offline` block
  /// (the same `scan_id` that was sent as a question), and an admitted entry
  /// joins the overlay — both on disk before this returns.
  Future<ScanResult> decide(
    String org,
    String sessionId,
    Map<String, dynamic> record,
    String code, {
    required bool checkOnly,
  }) async {
    await _clockReady();
    final scanId = '${record['scan_id']}';
    var s = await open(org, sessionId);
    OfflineDecision judge(SessionState st) => decideByCopy(
        st.unreadable ? null : st.copy, code,
        serverNow: serverNow(), margin: _margin, ownEntryAt: st.ownEntryAt);
    var d = judge(s);
    var result = resultOf(d, s.copy, code: code, scanId: scanId);
    if (checkOnly) return result;
    QueuedScan? q;
    final saved = await _addDurably(org, sessionId, (st) {
      if (!identical(st, s)) {
        s = st;
        d = judge(st);
        result = resultOf(d, st.copy, code: code, scanId: scanId);
      }
      final ticket = d.ticket;
      final admits = d.admitted && ticket != null;
      q = QueuedScan(
        seq: st.nextSeq++,
        record: {
          ...record,
          'offline': {
            'verdict': switch (d.verdict) {
              ScanVerdict.admitted => 'admitted',
              ScanVerdict.refused => 'refused',
              ScanVerdict.needsDecision => 'needs_decision',
            },
            if (d.wireReason != null) 'reason': d.wireReason,
          },
        },
        sessionId: sessionId,
        phoneAdmitted: d.admitted,
        code: code,
        ticketId: admits ? ticket.ticketId : null,
        ticketNumber: ticket?.number,
      );
      st.queue.add(q!);
      if (admits) {
        st.addOwn(OwnEntry(
            scanId: scanId, ticketId: ticket.ticketId, at: serverNow()));
      }
    }, (st) {
      st.queue.remove(q);
      st.overlay.removeWhere((o) => o.scanId == scanId);
    });
    // The queue reaches the disk BEFORE the decision is shown: a scan that was
    // let in must never be lost with the app.
    if (!saved && q != null) _saveFailed(q!);
    return result;
  }

  /// The scan is shown but could not be written to the phone's storage: the
  /// person is told (the queue still holds it in memory and tries again).
  void _saveFailed(QueuedScan q) {
    if (_notices.isClosed) return;
    _notices.add(SyncNotice(
      scanId: q.scanId,
      at: _now(),
      code: q.code,
      phoneAdmitted: q.phoneAdmitted,
      serverAdmitted: false,
      ticketNumber: q.ticketNumber,
      saveFailed: true,
    ));
  }

  /// Puts another record (an undo, a decision on a yellow) in the queue.
  Future<void> enqueue(
    String org,
    String sessionId,
    Map<String, dynamic> record, {
    required String verdict,
    String? reason,
  }) async {
    QueuedScan? q;
    final saved = await _addDurably(org, sessionId, (s) {
      q = QueuedScan(
        seq: s.nextSeq++,
        record: {
          ...record,
          'offline': {'verdict': verdict, if (reason != null) 'reason': reason},
        },
        sessionId: sessionId,
        phoneAdmitted: false,
      );
      s.queue.add(q!);
    }, (s) => s.queue.remove(q));
    if (!saved && q != null) _saveFailed(q!);
  }

  /// The queued entry with this `scan_id`, if it has not been answered yet.
  QueuedScan? findQueued(String org, String scanId) {
    for (final s in store.loaded(org)) {
      for (final q in s.queue) {
        if (q.scanId == scanId) return q;
      }
    }
    return null;
  }

  /// An entry is undone while it still waits in the queue: it leaves the
  /// overlay now (the undo record itself is queued behind it).
  void undoQueued(String org, String scanId) {
    for (final s in store.loaded(org)) {
      for (final q in s.queue) {
        if (q.scanId != scanId) continue;
        q.undone = true;
        s.overlay.removeWhere((o) => o.scanId == scanId);
        store.save(s);
        return;
      }
    }
  }

  /// A server verdict of an entry that went through the network: an entry
  /// joins the overlay (so the phone refuses the ticket offline at once); an
  /// undo takes the ticket's own entries out, and its mark out of the copy.
  Future<void> markLocal(
      String org, String sessionId, String ticketId, bool entered,
      {String? scanId}) async {
    try {
      if (entered) {
        await _addDurably(org, sessionId, (s) {
          s.addOwn(OwnEntry(
              scanId: scanId ?? 'server:$ticketId:${serverNow().toIso8601String()}',
              ticketId: ticketId,
              at: serverNow()));
        }, (s) {});
        return;
      }
      final s = await open(org, sessionId);
      s.overlay.removeWhere((o) => o.ticketId == ticketId);
      s.copy?.unmarkEntered(ticketId);
      store.save(s);
    } catch (_) {
      // best effort: the copy's own data still decides
    }
  }

  // ---- queue --------------------------------------------------------------

  /// Scans not uploaded yet, over all sessions of [org].
  Future<int> unsynced(String org) async {
    final erasing = _erasing[org];
    if (erasing != null) await erasing;
    var n = 0;
    for (final s in await store.allOf(org)) {
      n += s.queue.length;
    }
    return n;
  }

  /// Records the server did not accept, over all sessions of [org].
  Future<int> notAccepted(String org) async {
    final erasing = _erasing[org];
    if (erasing != null) await erasing;
    var n = 0;
    for (final s in await store.allOf(org)) {
      n += s.rejected.length;
    }
    return n;
  }

  /// Counts from the copy itself (with this phone's own entries), for a
  /// screen that has no number from the server.
  Future<ScanCounters?> copyCounters(String org, String sessionId) async {
    final s = await open(org, sessionId);
    final c = s.copy;
    if (c == null) return null;
    final entered = c.tickets.keys
        .where((id) => s.effectiveTicket(id)?.enteredAt != null)
        .length;
    return ScanCounters(sessionId, c.tickets.length, entered);
  }

  bool uploading(String org) => _uploading.contains(org);

  void _notify(SessionState s, SyncNotice n) {
    s.addNotice(n);
    if (!_notices.isClosed) _notices.add(n);
  }

  /// The answer to [scanId] has come (from the upload, or late from the
  /// question the phone had asked): the record leaves the queue, and a
  /// verdict that differs from the phone's becomes a notice.
  void resolve(String org, ScanAnswer a) {
    for (final s in store.loaded(org)) {
      final i = s.queue.indexWhere((q) => q.scanId == a.scanId);
      if (i < 0) continue;
      final q = s.queue.removeAt(i);
      final ticketNumber = a.ticketNumber ??
          (q.ticketNumber == null || q.ticketNumber!.isEmpty
              ? null
              : q.ticketNumber);
      if (q.kind == 'entry') {
        final phoneRefused = q.phoneVerdict == 'refused';
        final differs = a.conflict ||
            (q.phoneAdmitted && !a.admitted) ||
            (phoneRefused && a.admitted);
        if (differs) {
          _notify(
              s,
              SyncNotice(
                scanId: q.scanId,
                at: _now(),
                code: q.code,
                phoneAdmitted: q.phoneAdmitted,
                serverAdmitted: a.admitted,
                ticketNumber: ticketNumber,
                serverReason: a.reason,
                conflict: a.conflict,
              ));
        }
      }
      _ownFromAnswer(s, q.kind, a,
          undoneTarget: q.kind == 'undo' ? '${q.record['target_scan_id']}' : null);
      final c = a.counters;
      if (c != null) onCounters?.call(c);
      store.save(s);
      return;
    }
  }

  /// The server let a ticket in for this phone (a mark that changed the
  /// ticket): it joins the overlay. An admitted undo takes its target out.
  void _ownFromAnswer(SessionState s, String kind, ScanAnswer a,
      {String? undoneTarget}) {
    if (kind == 'undo') {
      if (a.admitted && undoneTarget != null) {
        s.overlay.removeWhere((o) => o.scanId == undoneTarget);
      }
      return;
    }
    if (kind != 'entry' && kind != 'manual' && kind != 'override') return;
    final tid = a.ticket?['ticket_id'];
    if (!a.marked || tid is! String || tid.isEmpty) return;
    s.addOwn(OwnEntry(scanId: a.scanId, ticketId: tid, at: serverNow()));
  }

  /// Uploads the queue of [org] in batches of up to [batchSize], oldest
  /// `scanned_at` first. A batch without an answer is sent again whole; a
  /// record leaves the queue only when its result came back.
  Future<void> uploadOrg(String org) =>
      _single('up|$org', () => _upload(org));

  /// Uploads the queue of every paired organization.
  Future<void> uploadAll() async {
    for (final org in client.state.orgs.keys.toList()) {
      await uploadOrg(org);
    }
  }

  Future<void> _upload(String org) async {
    if (_closed || _held('up|$org')) return;
    final gen = store.generation(org);
    _uploading.add(org);
    try {
      while (!_closed) {
        final all = <(SessionState, QueuedScan)>[
          for (final s in await store.allOf(org))
            for (final q in s.queue) (s, q),
        ]..sort((a, b) {
            final t = a.$2.scannedAt.compareTo(b.$2.scannedAt);
            if (t != 0) return t;
            final k = a.$1.sessionId.compareTo(b.$1.sessionId);
            return k != 0 ? k : a.$2.seq.compareTo(b.$2.seq);
          });
        if (all.isEmpty) break;
        final batch = all.take(batchSize).toList();
        final answered = await _sendBatch(org, batch, gen);
        if (answered == null) break;
        if (answered == 0) break;
      }
      await _tidy(org);
    } finally {
      _uploading.remove(org);
    }
  }

  /// Sends [batch]; returns how many records got a result (or were set
  /// aside as not accepted), or null when the upload must stop (no answer,
  /// 429, 5xx, device gone).
  Future<int?> _sendBatch(
      String org, List<(SessionState, QueuedScan)> batch, int gen) async {
    final Map<String, dynamic> body;
    try {
      body = await client.authed('POST', '/v1/scanner-app/scans',
          orgId: org,
          body: {
            'scans': [for (final e in batch) e.$2.record],
          });
    } on NetworkException {
      onLink?.call(false);
      return null;
    } on ApiException catch (e) {
      if (e.status == 429) {
        _holdUntil['up|$org'] = _now().add(e.retryAfter ?? defaultRetry);
      } else if (e.isServerError) {
        onLink?.call(false);
      } else if (e.status == 400 && batch.length == 1) {
        // This one record is refused, and will be every time: set aside,
        // counted and shown, never sent again, never dropped.
        _rejected(batch.single, e.code);
        return 1;
      } else if (e.status == 400 &&
          e.code == kInvalidBatch &&
          batch.length > 1) {
        // One bad record must not hold the others back: one by one.
        var n = 0;
        for (final one in batch) {
          final r = await _sendBatch(org, [one], gen);
          if (r == null) return n == 0 ? null : n;
          n += r;
        }
        return n;
      }
      return null;
    } on BadResponseException {
      return null;
    } on DeviceRevokedException {
      return null;
    } on NotPairedException {
      return null;
    }
    if (store.generation(org) != gen) return null;
    onLink?.call(true);
    final st = DateTime.tryParse('${body['server_time']}');
    if (st != null) _observe(st);
    final results = body['results'];
    var n = 0;
    for (final e in batch) {
      try {
        final a = ScanAnswer.fromBody(body, e.$2.scanId);
        resolve(org, a);
        n++;
      } on FormatException {
        // A result for this record that cannot be read is set aside; no
        // result at all leaves it queued (not confirmed, sent again).
        final present = results is List &&
            results.any((r) => r is Map && r['scan_id'] == e.$2.scanId);
        if (present) {
          _rejected(e, 'unreadable_result');
          n++;
        }
      }
    }
    return n;
  }

  /// The server refused this record (or answered it unreadably): it moves to
  /// the session's not-accepted list, which is kept on disk and shown.
  void _rejected((SessionState, QueuedScan) e, String reason) {
    final s = e.$1;
    final q = e.$2;
    if (!s.queue.remove(q)) return;
    s.rejected.add(RejectedScan(
      record: q.record,
      reason: reason,
      at: _now(),
      code: q.code,
      phoneAdmitted: q.phoneAdmitted,
      ticketNumber: q.ticketNumber,
    ));
    store.save(s);
  }

  /// A session with nothing left in it has no file.
  Future<void> _tidy(String org) async {
    for (final s in store.loaded(org).toList()) {
      if (s.isEmpty && !s.unreadable) await store.dropSession(s);
    }
  }

  /// The local log of disagreements for [org] (newest last).
  Future<List<SyncNotice>> log(String org) async => [
        for (final s in await store.allOf(org)) ...s.log,
      ]..sort((a, b) => a.at.compareTo(b.at));
}
