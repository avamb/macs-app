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
/// the client erases its tokens on the person's request (disconnect, pairing
/// again). An erase the person did not ask for (revocation, forget) takes the
/// copies but keeps the records the server has not taken, with their key,
/// until the person clears them ([keptAfterRevocation], [clearKept]).
/// Nothing here throws to the caller; a failure leaves the copy and the queue
/// as they were.
library;

import 'dart:async';

import '../api/api_client.dart';
import '../api/api_exception.dart';
import '../api/scanner_models.dart';
import '../api/server_clock.dart';
import '../data/repositories.dart'
    show
        EntryNotRecordedException,
        PassClosedException,
        ScanNotConfirmedException;
import '../domain/models.dart';
import 'copy.dart';
import 'crypto.dart';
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

typedef _SessionIdentity = ({String? pairingId, int generation});

class OfflineEngine {
  OfflineEngine({
    required this.client,
    required this.store,
    ServerClock? clock,
    DateTime Function()? now,
    CopyDownloader? downloader,
    this.onPassClosed,
    this.onNamesErased,
    this.batchSize = 100,
    this.attachSyncGap = const Duration(seconds: 10),
    this.defaultRetry = const Duration(seconds: 60),
    Future<bool> Function()? storageCheck,
  })  : clock = clock ?? ServerClock(),
        _now = now ?? DateTime.now,
        _down = downloader ?? CopyDownloader(client),
        _storageCheck = storageCheck {
    _removeListener = client.addScanKeepingEraser(_onErased);
    client.keptRecordsCheck = hasKeptRecords;
    _removeClockListener = this.clock.addListener(_onClockChanged);
    store.onDropped = (s) {
      s.namesTimer?.cancel();
      s.namesTimer = null;
      s.discardRetry?.cancel();
      s.discardRetry = null;
      if (s.copy?.eraseNames() == true) onNamesErased?.call(s.sessionId);
    };
    // Names and old copies are judged by the server's time: only once the
    // kept clock offset was read.
    store.onLoaded = (s) => unawaited(_afterClock(() => _housekeep(s)));
  }

  /// Whether the phone may keep offline data at all (iOS: its directory is
  /// out of every backup). Null: always.
  final Future<bool> Function()? _storageCheck;

  /// Whether offline mode is on: the storage check passed. While it is off
  /// nothing is downloaded, kept, queued or decided by the phone; scanning
  /// goes to the server only. Asked every time: the check keeps its own
  /// definite answer, and an error (the directory could not be made) counts
  /// as "off" only for this call, never for the rest of the run.
  Future<bool> get usable async {
    final check = _storageCheck;
    if (check == null) return true;
    try {
      return await check();
    } catch (_) {
      return false;
    }
  }

  /// Scans whose record was taken back because it could not be written
  /// (their question may still be answered late by the server), by scan_id.
  final Map<String, _RolledBack> _rolledBack = {};

  /// How long a late answer to a taken-back scan is still used.
  static const rolledBackKeep = Duration(minutes: 10);

  Future<void> _afterClock(Future<void> Function() f) async {
    try {
      await clock.restored;
    } catch (_) {}
    await f();
  }

  final ApiClient client;
  final OfflineStore store;
  final ServerClock clock;
  final DateTime Function() _now;
  final CopyDownloader _down;

  /// The pass is closed (403 on a copy route): the device is told.
  final Future<void> Function(String? orgId)? onPassClosed;
  final void Function(String sessionId)? onNamesErased;

  /// Records per upload request (V.2: at most 100).
  final int batchSize;

  /// A session that was synced less than this ago is not synced again just
  /// because the screen asked for its status.
  final Duration attachSyncGap;

  /// How long to wait after a 429 without a `Retry-After`.
  final Duration defaultRetry;

  /// A request succeeded (true) or got no answer (false).
  void Function(bool ok)? onLink;

  /// The tokens of an organization were wiped after its closed pass had
  /// nothing left to upload (V.1): the device screens follow.
  void Function(String org)? onWiped;

  /// The counters of a session came with an upload answer.
  void Function(ScanCounters counters)? onCounters;

  late final void Function() _removeListener;
  late final void Function() _removeClockListener;

  /// Closed passes that keep their tokens only for records the server did
  /// not accept: deleting those finishes the close.
  final Set<String> _closeWaiting = {};
  final _notices = StreamController<SyncNotice>.broadcast();
  final Map<String, Future<void>> _flights = {};
  final Set<Future<bool>> _queueWrites = {};
  int _queueWritePauses = 0;
  final Map<String, Duration> _holdUntil = {};
  final Map<String, DateTime> _lastSync = {};
  final Map<String, Set<String>> _attached = {};
  final Map<String, Future<void>> _erasing = {};
  final Set<String> _uploading = {};
  bool _closed = false;

  /// Late disagreements between the server and this phone, newest last.
  Stream<SyncNotice> get notices => _notices.stream;

  /// The server's time now, by the phone's clock and what it learned.
  DateTime serverNow() => clock.synced ? clock.estimate(_now()) : _now();

  void dispose() {
    _closed = true;
    _removeListener();
    if (client.keptRecordsCheck == hasKeptRecords) {
      client.keptRecordsCheck = null;
    }
    _removeClockListener();
    for (final s in store.loadedAll()) {
      s.namesTimer?.cancel();
      s.discardRetry?.cancel();
    }
    if (!_notices.isClosed) unawaited(_notices.close());
  }

  /// Completes when every erase and every started write is done.
  Future<void> get idle async {
    await Future.wait(_erasing.values.toList());
    await Future.wait(_closingMarkers.values.toList());
    await Future.wait(_discarding.toList());
    await Future.wait(
        store.loadedAll().map((s) => s.namesPurge).whereType<Future<void>>());
    await store.flush();
    await clock.idle;
  }

  Future<void> _clockReady() async {
    if (clock.synced) return;
    try {
      await clock.restored.timeout(const Duration(seconds: 2));
    } catch (_) {
      // Offline decisions require verified time.
    }
  }

  /// At the start of the app: every stored session of every paired
  /// organization is read, names past their time are erased (memory and
  /// file), the names timers are set, and old or closed-pass copies are
  /// deleted.
  Future<void> start() async {
    if (!await usable) return;
    // The cleanup reads the server's time: the kept offset comes first.
    try {
      await clock.restored;
    } catch (_) {}
    for (final org in client.state.orgs.keys.toList()) {
      try {
        for (final s in await store.allOf(org)) {
          await _housekeep(s);
        }
        await store.scrubOrphanedCopyArtifacts(org);
      } catch (_) {
        // the next start, or the next open, tries again
      }
    }
  }

  Future<void> _housekeep(SessionState s) async {
    if (_closed || s.dropped || s.unreadable) return;
    final c = s.copy;
    if (s.discardPending ||
        c != null &&
            (_copyIsObsolete(s) ||
                _passIsClosed(s.orgId, _sessionIdentity(s.orgId)) ||
                serverNow().isAfter(c.validUntil.add(kExpiredCopyKeep)))) {
      await _discardCopy(s);
      return;
    }
    _checkNames(s);
  }

  // ---- erase --------------------------------------------------------------

  Future<void> _onErased(String org,
      {required bool strict, bool keepScans = false, String? orgName}) {
    // every hold of the old device, the upload's ('up|<org>') included
    _holdUntil.removeWhere(
        (k, _) => k.startsWith('$org|') || k == org || k == 'up|$org');
    _lastSync.removeWhere((k, _) => k.startsWith('$org|'));
    _attached.remove(org);
    _closeWaiting.remove(org);
    _closedCopyPairings.remove(org);
    _copyEpochs.remove(org);
    _rolledBack.removeWhere((_, r) => r.org == org);
    final previous = _erasing[org];
    final f = (() async {
      if (previous != null) {
        try {
          await previous;
        } catch (_) {
          // A new wipe retries local deletions that failed earlier.
        }
      }
      await store.eraseOrg(org,
          strict: strict, keepScans: keepScans, orgName: orgName);
      if (keepScans) _keptChanged();
    })();
    _erasing[org] = f;
    return f.whenComplete(() {
      if (identical(_erasing[org], f)) _erasing.remove(org);
    });
  }

  // ---- sessions -----------------------------------------------------------

  /// The state of a session (read from disk the first time), with names past
  /// their time removed.
  Future<SessionState> open(String org, String sessionId) =>
      _open(org, sessionId, _sessionIdentity(org));

  _SessionIdentity _sessionIdentity(String org) => (
        pairingId: client.state.orgs[org]?.pairingId,
        generation: store.generation(org),
      );

  void _requireSessionIdentity(String org, _SessionIdentity identity) {
    if (!_isCurrentSessionIdentity(org, identity)) {
      throw const ScanNotConfirmedException();
    }
  }

  bool _isCurrentSessionIdentity(String org, _SessionIdentity identity) =>
      !_closed &&
      identity.pairingId != null &&
      !client.isErasingOrganization(org) &&
      _sessionIdentity(org) == identity;

  Future<SessionState> _open(
      String org, String sessionId, _SessionIdentity identity) async {
    _requireSessionIdentity(org, identity);
    final erasing = _erasing[org];
    if (erasing != null) await erasing;
    _requireSessionIdentity(org, identity);
    final s = await store.state(org, sessionId);
    _requireSessionIdentity(org, identity);
    if (!s.unreadable && (s.discardPending || _copyIsObsolete(s))) {
      unawaited(_discardCopy(s));
    }
    if (s.copy?.namesIncluded == true) {
      await _clockReady();
      _requireSessionIdentity(org, identity);
      if (_copyIsObsolete(s)) unawaited(_discardCopy(s));
    }
    _checkNames(s);
    return s;
  }

  /// The scan screen of [sessionId] is open: load its copy and, unless that
  /// was done a moment ago, bring it up to date in the background.
  Future<void> attach(String org, String sessionId) async {
    if (_closed || !await usable) return;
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

  /// A hint of the socket: the server says [sessionId] has changes. Asked
  /// through the ordinary changes sync, and only for a session whose scan
  /// screen was opened (a hint never starts a download of a new copy).
  /// Returns whether a sync ran.
  Future<bool> changesHint(String org, String sessionId) async {
    if (_closed || !(_attached[org]?.contains(sessionId) ?? false)) {
      return false;
    }
    await syncSession(org, sessionId, again: true);
    return true;
  }

  /// The socket (or any other path) learned that the pass of [org] is
  /// closed: the same as a 403 `pass_closed` on a copy route.
  Future<void> passClosed(String org) async {
    final identity = _sessionIdentity(org);
    if (!_isCurrentSessionIdentity(org, identity)) return;
    final epoch = markPassClosed(org);
    try {
      await onPassClosed?.call(org);
    } catch (_) {}
    if (_isCurrentSessionIdentity(org, identity)) {
      await closeOrg(org, epoch: epoch);
    }
  }

  /// Everything the phone owes or is owed for [org]: the queue, then the
  /// changes of every session that was opened.
  Future<void> syncOrg(String org) async {
    final identity = _sessionIdentity(org);
    if (!_isCurrentSessionIdentity(org, identity)) return;
    await uploadOrg(org);
    for (final sid in (_attached[org] ?? const <String>{}).toList()) {
      if (!_isCurrentSessionIdentity(org, identity)) return;
      await syncSession(org, sid);
    }
  }

  /// With [again], a call that finds a sync already running makes it run
  /// once more when it ends: what the hint announced may have arrived after
  /// that sync had read the journal.
  Future<void> syncSession(String org, String sessionId,
          {bool again = false}) =>
      _single('$org|$sessionId', () => _syncSession(org, sessionId),
          again: again);

  final Set<String> _rerun = {};

  /// The session's scan screen was closed: hints no longer sync it.
  void detach(String org, String sessionId) {
    _attached[org]?.remove(sessionId);
  }

  Future<void> _single(String key, Future<void> Function() f,
      {bool again = false}) {
    final cur = _flights[key];
    if (cur != null) {
      if (again) _rerun.add(key);
      return cur;
    }
    late final Future<void> fut;
    fut = (() async {
      try {
        do {
          _rerun.remove(key);
          await f();
        } while (_rerun.contains(key) && !_closed);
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
    return until != null && clock.elapsed < until;
  }

  void _observe(DateTime serverTime) =>
      clock.observe(serverTime, receivedAt: _now());

  final Map<String, String> _closedCopyPairings = {};
  final Map<String, int> _copyEpochs = {};
  final Map<String, Future<void>> _closingMarkers = {};

  int copyEpoch(String org) => _copyEpochs[org] ?? 0;

  /// Stops admissions before a closed-pass notification can await I/O.
  int markPassClosed(String org) {
    final identity = _sessionIdentity(org);
    final pairing = identity.pairingId;
    if (pairing == null || _closedCopyPairings[org] == pairing) {
      return copyEpoch(org);
    }
    _closedCopyPairings[org] = pairing;
    final epoch = _copyEpochs[org] = copyEpoch(org) + 1;
    final marker = _rememberPassClosure(org, identity, epoch);
    _closingMarkers[org] = marker;
    unawaited(marker.whenComplete(() {
      if (identical(_closingMarkers[org], marker)) _closingMarkers.remove(org);
    }));
    for (final s in store.loaded(org)) {
      if (s.copy case final copy? when copy.namesIncluded) {
        _eraseNames(s, copy);
      }
    }
    return epoch;
  }

  Future<void> _rememberPassClosure(
      String org, _SessionIdentity identity, int epoch) async {
    if (await client.recordPassClosure(org, identity.pairingId!)) return;
    bool stillClosing() =>
        _isCurrentSessionIdentity(org, identity) &&
        client.state.orgs[org]?.passCloseRecorded == true &&
        copyEpoch(org) == epoch;
    if (!stillClosing()) return;
    // If secure storage is unavailable, independently tombstone the copies.
    // Their queues can still be uploaded when the pass remains closed.
    try {
      final (:states, :setAside) = await store.requireCompleteListing(org);
      for (final s in states) {
        if (!stillClosing()) return;
        if (!s.unreadable && (s.copy != null || s.discardPending)) {
          await _discardCopy(s);
        }
      }
    } catch (_) {
      // The copy fence remains closed in memory if both stores are down.
    }
  }

  /// An authoritative /me response for the still-current pairing can
  /// reopen it; advancing the epoch keeps pre-close requests fenced.
  void passReopened(String org, String pairing, int observedEpoch) {
    if (client.state.orgs[org]?.pairingId != pairing ||
        copyEpoch(org) != observedEpoch) return;
    _closedCopyPairings.remove(org);
    _copyEpochs[org] = observedEpoch + 1;
    _closeWaiting.remove(org);
    for (final s in store.loaded(org)) {
      if (_copyIsObsolete(s)) {
        unawaited(_discardCopy(s));
      }
    }
    for (final sid in _attached[org] ?? const <String>{}) {
      unawaited(syncSession(org, sid, again: true));
    }
  }

  bool _passIsClosed(String org, _SessionIdentity identity) {
    final tokens = client.state.orgs[org];
    final pass = tokens?.me['pass'];
    return _closedCopyPairings[org] == identity.pairingId ||
        tokens?.passCloseRecorded == true ||
        pass is Map && pass['state'] == 'closed';
  }

  int? _bindingCopyGeneration(String org) =>
      client.state.orgs[org]?.offlineCopyGeneration;

  bool _copyIsObsolete(SessionState s) =>
      s.copy != null &&
      s.copy!.bindingGeneration != _bindingCopyGeneration(s.orgId);

  bool _maySyncCopy(String org, _SessionIdentity identity, int epoch) =>
      _isCurrentSessionIdentity(org, identity) &&
      !_passIsClosed(org, identity) &&
      copyEpoch(org) == epoch;

  void _requireOpenPass(String org, _SessionIdentity identity, int epoch) {
    _requireSessionIdentity(org, identity);
    if (_passIsClosed(org, identity) || copyEpoch(org) != epoch) {
      throw const PassClosedException();
    }
  }

  /// The fence after an admitting record was written. A record that reached
  /// the disk and still waits in the queue will be uploaded as an entry, so
  /// a pass closed during the write does not take the decision back: the
  /// screen shows what the file holds, and the next scan meets the closure.
  /// An erase or another pairing meanwhile (a new session identity) still
  /// throws, and so does a closure when nothing was stored.
  void _requireOpenPassUnlessStored(String org, _SessionIdentity identity,
      int epoch, bool saved, QueuedScan? q) {
    _requireSessionIdentity(org, identity);
    if (saved && q != null && findQueued(org, q.scanId) != null) return;
    _requireOpenPass(org, identity, epoch);
  }

  Future<void> _syncSession(String org, String sid) async {
    final identity = _sessionIdentity(org);
    final epoch = copyEpoch(org);
    final copyGeneration = _bindingCopyGeneration(org);
    bool currentCopyScope() =>
        _maySyncCopy(org, identity, epoch) &&
        _bindingCopyGeneration(org) == copyGeneration;
    if (client.pendingErasure.contains(org)) return;
    if (!currentCopyScope() || _held('$org|$sid') || !await usable) return;
    var s = await _open(org, sid, identity);
    if (s.discardPending) {
      await s.discardingCopy;
      if (!currentCopyScope()) return;
    }
    if (s.dropped) s = await _open(org, sid, identity);
    if (!currentCopyScope() || s.unreadable || s.discardPending || s.dropped) {
      return;
    }
    _lastSync['$org|$sid'] = _now();
    final base = s.copy;
    final namesRevision = s.namesRevision;
    DateTime? serverTime;
    void rememberTime(DateTime time) => serverTime = time;
    try {
      SessionCopy? next;
      var full = base == null ||
          base.needsRefresh ||
          (!base.namesIncluded &&
              clock.synced &&
              (base.namesEraseAt?.isAfter(serverNow()) ?? false) &&
              _restoreNames.remove('$org|$sid'));
      if (base != null && !full) {
        try {
          // applied to a new copy: a failing page leaves [base] untouched
          next =
              await _down.fetchChanges(org, base, onServerTime: rememberTime);
        } on ApiException catch (e) {
          if (e.status == 400 && e.code == kInvalidCursor ||
              e.status == 410 && e.code == kCopyStale) {
            full = true;
            if (e.status == 410 &&
                currentCopyScope() &&
                identical(s.copy, base)) {
              _eraseNames(s, base, clearPrivate: true);
              await s.namesPurge;
              if (!currentCopyScope()) return;
            }
          } else {
            rethrow;
          }
        }
      }
      if (full) {
        if (!currentCopyScope()) return;
        SessionCopy? fresh;
        for (var attempt = 0; attempt < 2 && fresh == null; attempt++) {
          try {
            fresh = await _down.download(org, sid, onServerTime: rememberTime);
          } on ApiException catch (e) {
            final stale = e.status == 400 && e.code == kInvalidCursor ||
                e.status == 410 && e.code == kCopyStale;
            if (!stale || attempt == 1) rethrow;
          }
        }
        // The new copy takes over only while its own term holds; until then
        // the old one keeps answering.
        next = fresh != null && serverTime!.isBefore(fresh.validUntil)
            ? fresh
            : null;
      }
      if (!currentCopyScope() || s.discardPending || s.dropped) return;
      if (next != null && identical(s.copy, base)) {
        // A delta that overlapped the privacy timer must not restore names
        // cloned before the timer fired.
        if (!full && s.namesRevision != namesRevision) next.eraseNames();
        final lostNames = base?.namesIncluded == true && !next.namesIncluded;
        next.syncedAt = _now();
        next.bindingGeneration = copyGeneration!;
        s.copy = next;
        if (next.namesIncluded) s.namesPurged = false;
        if (lostNames) _eraseNames(s, next, wasNamed: true);
        final sample = serverTime;
        if (sample != null) _observe(sample);
        _afterChange(s);
        if (s.overlay.isNotEmpty &&
            await store.copySaved(s, next) &&
            currentCopyScope()) {
          _confirmOwn(s);
          store.save(s);
        }
      }
      onLink?.call(true);
    } on NetworkException {
      onLink?.call(false);
    } on ApiException catch (e) {
      if (currentCopyScope()) await _apiError(org, s, e);
    } on BadResponseException {
      if (base != null &&
          !s.dropped &&
          currentCopyScope() &&
          identical(s.copy, base)) {
        base.needsRefresh = true;
        store.save(s);
      }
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

  final Set<Future<void>> _discarding = {};

  Future<void> _discardCopy(SessionState s) {
    final active = s.discardingCopy;
    if (active != null) return active;
    s.namesTimer?.cancel();
    s.namesTimer = null;
    s.discardRetry?.cancel();
    s.discardRetry = null;
    if (s.copy?.eraseNames() == true) onNamesErased?.call(s.sessionId);
    s.copy = null;
    s.discardPending = true;
    final discard = (() async {
      // The guest snapshot is already redacted while disk I/O is pending.
      try {
        await store.purgeDiscardedCopy(s);
      } catch (_) {
        if (!_closed && !s.dropped && s.gen == store.generation(s.orgId)) {
          s.discardRetry = Timer(const Duration(minutes: 1), () {
            s.discardRetry = null;
            unawaited(_discardCopy(s));
          });
        }
        return;
      }
      if (s.copy == null && s.isEmpty) await store.dropSession(s);
    })();
    s.discardingCopy = discard;
    _discarding.add(discard);
    return discard.whenComplete(() {
      s.discardingCopy = null;
      _discarding.remove(discard);
    });
  }

  Future<void> _apiError(String org, SessionState s, ApiException e) async {
    if (e.status == 403 && e.code == kPassClosed) {
      await passClosed(org);
    } else if (e.status == 404 && e.code == 'scanner_app.session_not_found') {
      // The session is not this device's any more: its copy goes, what was
      // scanned stays in the queue until it is uploaded.
      await _discardCopy(s);
    } else if (e.status == 429) {
      _holdUntil['$org|${s.sessionId}'] =
          clock.elapsed + (e.retryAfter ?? defaultRetry);
    } else if (e.isServerError) {
      onLink?.call(false);
    }
  }

  /// The pass of [org] is closed: the queue goes up first, and only a queue
  /// that is empty afterwards lets the copies go. The tokens (and with them
  /// every file of the organization) go only when nothing is left that the
  /// server has not taken: no queue, no unreadable file and no record the
  /// server refused — those wait until the person has seen and deleted them
  /// ([clearNotAccepted]).
  Future<void> closeOrg(String org, {int? epoch}) {
    final identity = _sessionIdentity(org);
    if (!_isCurrentSessionIdentity(org, identity)) return Future.value();
    final closingEpoch = epoch ?? markPassClosed(org);
    bool stillClosing() =>
        _isCurrentSessionIdentity(org, identity) &&
        _closedCopyPairings[org] == identity.pairingId &&
        copyEpoch(org) == closingEpoch;
    if (!stillClosing()) return Future.value();
    return _single('close|$org|${identity.pairingId}|$closingEpoch', () async {
      await _closingMarkers[org];
      if (!stillClosing()) return;
      final canRead = await usable;
      if (!stillClosing()) return;
      if (!canRead) {
        // Offline mode off: nothing new is kept. Queue files of an earlier
        // run (that cannot be read now) keep the tokens and the key; when
        // the directory cannot even be listed, so do they.
        try {
          if (await store.queueFilesOnDisk(org) > 0) return;
        } catch (_) {
          return;
        }
        if (!stillClosing()) return;
        await client.forget(org);
        try {
          onWiped?.call(org);
        } catch (_) {}
        return;
      }
      await uploadOrg(org);
      if (!stillClosing()) return;
      for (final s in await store.allOf(org)) {
        if (!stillClosing()) return;
        if (s.unreadable) continue;
        if (s.queue.isNotEmpty) {
          if (s.copy case final copy?) _eraseNames(s, copy);
          continue;
        }
        if (s.copy == null && s.overlay.isEmpty) continue;
        // nothing is decided by this pass any more: the own entries go
        // with the copy (records the server did not accept stay)
        s.overlay.clear();
        await _discardCopy(s);
        if (!stillClosing()) return;
        if (!s.dropped) store.save(s);
      }
      // V.1: the tokens go once the queue is empty. With them goes
      // everything kept for the organization (copies, notices): the erase
      // listener deletes the files and key. Records the server did not
      // accept are never erased this way: they keep the tokens until the
      // person deleted them.
      if (!stillClosing()) return;
      // A best-effort listing can miss a queue when the directory is
      // unavailable or another caller is still loading sessions.
      try {
        final (:states, :setAside) = await store.requireCompleteListing(org);
        if (!stillClosing()) return;
        if (setAside > 0 ||
            states.any((s) => s.queue.isNotEmpty || s.unreadable)) {
          return;
        }
        if (states.any((s) => s.rejected.isNotEmpty)) {
          _closeWaiting.add(org);
          return;
        }
      } catch (_) {
        return;
      }
      _closeWaiting.remove(org);
      await client.forget(org);
      try {
        onWiped?.call(org);
      } catch (_) {}
    });
  }

  // ---- names --------------------------------------------------------------

  /// The clock state changed (offset learned or moved, kept one read, wall
  /// clock moved): every names timer is planned again from the new state,
  /// and a clock no longer trusted erases the names at once.
  void _onClockChanged() {
    if (_closed) return;
    for (final s in store.loadedAll().toList()) {
      s.namesTimer?.cancel();
      s.namesTimer = null;
      _checkNames(s);
    }
  }

  /// On foreground return, check deadlines against the current device time.
  void recheckClock() => _onClockChanged();

  /// Names go at `names_erase_at` by the server's time (G.6). When the phone
  /// does not know the server's time (never learned, too old, or the wall
  /// clock moved), they go at once: the safe side.
  final _restoreNames = <String>{};

  void _checkNames(SessionState s) {
    final c = s.copy;
    if (c == null || s.dropped) return;
    final at = c.namesIncluded ? c.namesEraseAt : null;
    final remaining = clock.freshnessRemaining;
    // Bound offline disclosure even when a pre-upgrade copy has a long lifetime.
    const lease = Duration(minutes: 15);
    final age = c.syncedAt == null ? lease : _now().difference(c.syncedAt!);
    final budget = age.isNegative ? Duration.zero : lease - age;
    final deadline = at?.difference(serverNow());
    final toDeadline =
        deadline == null || deadline < budget ? deadline : budget;
    final left = toDeadline == null || remaining == null
        ? Duration.zero
        : remaining < toDeadline
            ? remaining
            : toDeadline;
    if (left <= Duration.zero) {
      if (at != null && (remaining == null || budget <= Duration.zero)) {
        _restoreNames.add('${s.orgId}|${s.sessionId}');
      }
      s.namesTimer?.cancel();
      s.namesTimer = null;
      _eraseNames(s, c, clearPrivate: budget <= Duration.zero);
      return;
    }
    if (s.namesTimer == null && !_closed) {
      s.namesTimer = Timer(left, () {
        s.namesTimer = null;
        _checkNames(s);
      });
    }
  }

  void _eraseNames(SessionState s, SessionCopy c,
      {bool wasNamed = false, bool clearPrivate = false}) {
    if (s.namesPurged && !c.namesIncluded && !wasNamed && !clearPrivate) return;
    final changed = c.eraseNames(clearPrivate: clearPrivate);
    if (changed || wasNamed) {
      s.namesRevision++;
      s.namesPurged = false;
      s.deleteNamedCopy = true;
      onNamesErased?.call(s.sessionId);
    }
    if (s.namesPurged || s.namesPurge != null || _closed || s.dropped) return;
    final revision = s.namesRevision;
    s.namesPurge = (() async {
      try {
        await store.purgeNamedCopy(s, deleteCopy: s.deleteNamedCopy);
        if (revision == s.namesRevision) {
          s.namesPurged = true;
          s.deleteNamedCopy = false;
        }
        if (!s.dropped) store.save(s);
      } catch (_) {
        if (!_closed && !s.dropped) {
          s.namesTimer?.cancel();
          s.namesTimer = Timer(const Duration(minutes: 1), () {
            s.namesTimer = null;
            if (s.copy case final copy?) _eraseNames(s, copy);
          });
        }
      } finally {
        s.namesPurge = null;
      }
    })();
  }

  // ---- decisions ----------------------------------------------------------

  /// Whether the phone could decide by its copy right now.
  Future<bool> hasUsableCopy(String org, String sessionId) async {
    final identity = _sessionIdentity(org);
    final epoch = copyEpoch(org);
    if (!_maySyncCopy(org, identity, epoch)) return false;
    if (!await usable) return false;
    await _clockReady();
    final s = await _open(org, sessionId, identity);
    final c = s.copy;
    return _maySyncCopy(org, identity, epoch) &&
        clock.synced &&
        !s.unreadable &&
        c != null &&
        !_copyIsObsolete(s) &&
        !c.needsRefresh &&
        serverNow().isBefore(c.validUntil);
  }

  Future<bool> hasExpiredCopy(String org, String sessionId) async {
    if (!await usable || !clock.synced) return false;
    final c = (await open(org, sessionId)).copy;
    return c != null && !serverNow().isBefore(c.validUntil);
  }

  /// Whether [code] is a ticket this phone let in by a record the server has
  /// not received yet: asking the server about it could let it in twice.
  Future<bool> hasUnsentOwnEntry(
      String org, String sessionId, String code) async {
    if (!await usable) return false;
    final s = await open(org, sessionId);
    // by its ticket in the copy, or by the read code itself (a yellow code
    // the controller let in has no ticket here)
    return s.hasUnsentOwn(code);
  }

  /// Whether this phone has an entry of [ticketId] that the server has not
  /// received yet (a queued mark or admit): asking the server about it could
  /// let the same ticket in twice.
  Future<bool> hasUnsentOwnTicket(
      String org, String sessionId, String ticketId) async {
    if (!await usable) return false;
    final s = await open(org, sessionId);
    return s.hasUnsentOwnTicket(ticketId);
  }

  /// Adds something to the state of a session and writes the queue file. A
  /// state that was dropped meanwhile is looked up again and [add] runs on
  /// the new one ([undo] takes it back out of the old one). Returns whether
  /// it reached the disk. When it did not, [rollback] runs on the state
  /// BEFORE anything else may write it, so what it takes out never reaches a
  /// later write; what it leaves stays in memory and is written later. When
  /// every state it went into was dropped, [ScanNotConfirmedException] is
  /// thrown ([undo] already took it out).
  Future<bool> _addDurably(
    String org,
    String sessionId,
    void Function(SessionState s) add,
    void Function(SessionState s) undo, {
    required _SessionIdentity identity,
    void Function(SessionState s)? rollback,
  }) {
    if (_queueWritePauses > 0) throw const ScanNotConfirmedException();
    final writing = _writeQueueMutation(org, sessionId, add, undo,
        identity: identity, rollback: rollback);
    _queueWrites.add(writing);
    return writing.whenComplete(() {
      _queueWrites.remove(writing);
    });
  }

  Future<bool> _writeQueueMutation(
    String org,
    String sessionId,
    void Function(SessionState s) add,
    void Function(SessionState s) undo, {
    required _SessionIdentity identity,
    void Function(SessionState s)? rollback,
  }) async {
    for (var attempt = 0; attempt < 3; attempt++) {
      final s = await _open(org, sessionId, identity);
      _requireSessionIdentity(org, identity);
      add(s);
      final saved = await store.persistQueue(s);
      _requireSessionIdentity(org, identity);
      if (saved) {
        store.save(s);
        return true;
      }
      if (!s.dropped) {
        rollback?.call(s);
        store.save(s);
        return false;
      }
      undo(s);
    }
    // Every state it went into was dropped: nothing reached the disk and
    // [undo] took it back out, so nothing may be shown as stored.
    throw const ScanNotConfirmedException();
  }

  /// The phone refused a manual mark itself and wrote nothing, but the
  /// question may still be in flight: a late "admitted" is a disagreement to
  /// tell, and the server's entry must join the phone's.
  void _keepRefusedManual(
      String org, String sessionId, String scanId, String ticketId) {
    final now = _now();
    _rolledBack.removeWhere((_, r) => now.isAfter(r.until));
    _rolledBack[scanId] = _RolledBack(
      org: org,
      sessionId: sessionId,
      kind: 'manual',
      code: '',
      ticketId: ticketId,
      until: now.add(rolledBackKeep),
    );
  }

  /// An answer to a manual mark changed what the phone holds: the ticket's
  /// mark was refused (admitted false) or admitted late by the server.
  void Function(
          String sessionId, String ticketId, String scanId, bool admitted)?
      onManualAnswer;

  void _keepRolledBack(String org, String sessionId, QueuedScan q,
      {String? undoTarget}) {
    final now = _now();
    _rolledBack.removeWhere((_, r) => now.isAfter(r.until));
    _rolledBack[q.scanId] = _RolledBack(
      org: org,
      sessionId: sessionId,
      kind: q.kind,
      code: q.code,
      ticketNumber: q.ticketNumber,
      undoTarget: undoTarget,
      ticketId: q.record['ticket_id'] as String?,
      until: now.add(rolledBackKeep),
    );
  }

  /// The phone decides [code] by the copy and its own entries. Unless
  /// [checkOnly], the decision is queued as [record] with its `offline` block
  /// (the same `scan_id` that was sent as a question), and an admitted entry
  /// joins the overlay — both on disk before this returns. An admitting
  /// decision that could not be written is taken back and answered red
  /// ([RefusalReason.notRecorded]); a late answer of the server to it still
  /// counts ([resolve]).
  Future<ScanResult> decide(
    String org,
    String sessionId,
    Map<String, dynamic> record,
    String code, {
    required bool checkOnly,
  }) async {
    final identity = _sessionIdentity(org);
    final epoch = copyEpoch(org);
    _requireOpenPass(org, identity, epoch);
    // Offline mode off: the phone decides nothing (the scan screen says so).
    if (!await usable) throw const ScanNotConfirmedException();
    await _clockReady();
    final scanId = '${record['scan_id']}';
    var s = await _open(org, sessionId, identity);
    _requireOpenPass(org, identity, epoch);
    OfflineDecision judge(SessionState st) => decideByCopy(
        st.unreadable || _copyIsObsolete(st) ? null : st.copy, code,
        serverNow: serverNow(),
        clockTrusted: clock.synced,
        ownEntryAt: st.ownEntryAtTicket,
        ownEntryForCode: st.ownEntryForCode);
    var d = judge(s);
    var result = resultOf(d, s.copy, code: code, scanId: scanId);
    if (checkOnly) return result;
    QueuedScan? q;
    var rolledBack = false;
    final saved = await _addDurably(
        org,
        sessionId,
        (st) {
          _requireOpenPass(org, identity, epoch);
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
                scanId: scanId,
                ticketId: ticket.ticketId,
                at: serverNow(),
                code: code));
          }
        },
        (st) {
          st.queue.remove(q);
          st.overlay.removeWhere((o) => o.scanId == scanId);
        },
        identity: identity,
        rollback: (st) {
          // Only an admitting decision: a green would be an entry the next start
          // does not know. A record the server already answered (it left the
          // queue meanwhile) is the server's, and stays.
          if (!d.admitted) return;
          if (!st.queue.remove(q)) return;
          st.overlay.removeWhere((o) => o.scanId == scanId);
          rolledBack = true;
        });
    if (d.admitted) {
      _requireOpenPassUnlessStored(org, identity, epoch, saved, q);
    } else {
      _requireOpenPass(org, identity, epoch);
    }
    // The queue reaches the disk BEFORE the decision is shown: a scan that was
    // let in must never be lost with the app.
    if (!saved && q != null) {
      if (rolledBack) {
        _keepRolledBack(org, sessionId, q!);
        return ScanResult(
          verdict: ScanVerdict.refused,
          reason: RefusalReason.notRecorded,
          guest: result.guest,
          code: code,
          scanId: scanId,
          ticketNumber: result.ticketNumber,
          decidedByPhone: true,
        );
      }
      if (!d.admitted) _saveFailed(q!);
    }
    return result;
  }

  /// A manual mark decided by the phone (no answer from the server): the same
  /// rules as a scan of that ticket (decideManualByCopy). Only an admitting
  /// decision is queued, together with the phone's own entry, both on disk
  /// before this returns; a refusal or a yellow writes nothing and is
  /// returned for the caller to report. An admit that could not be written
  /// is taken back and EntryNotRecordedException is thrown.
  Future<OfflineDecision> decideManual(
    String org,
    String sessionId,
    Map<String, dynamic> record,
    String ticketId,
  ) async {
    final identity = _sessionIdentity(org);
    final epoch = copyEpoch(org);
    _requireOpenPass(org, identity, epoch);
    if (!await usable) throw const ScanNotConfirmedException();
    await _clockReady();
    final scanId = '${record['scan_id']}';
    var s = await _open(org, sessionId, identity);
    _requireOpenPass(org, identity, epoch);
    OfflineDecision judge(SessionState st) => decideManualByCopy(
        st.unreadable || _copyIsObsolete(st) ? null : st.copy, ticketId,
        serverNow: serverNow(),
        clockTrusted: clock.synced,
        ownEntryAt: st.ownEntryAtTicket);
    var d = judge(s);
    if (!d.admitted) {
      _keepRefusedManual(org, sessionId, scanId, ticketId);
      return d;
    }
    QueuedScan? q;
    var rolledBack = false;
    final saved = await _addDurably(
        org,
        sessionId,
        (st) {
          _requireOpenPass(org, identity, epoch);
          if (!identical(st, s)) {
            s = st;
            d = judge(st);
          }
          if (!d.admitted) return;
          q = QueuedScan(
            seq: st.nextSeq++,
            record: {
              ...record,
              'offline': {'verdict': 'admitted'},
            },
            sessionId: sessionId,
            phoneAdmitted: true,
            ticketId: ticketId,
            ticketNumber: d.ticket?.number,
          );
          st.queue.add(q!);
          st.addOwn(OwnEntry(
              scanId: scanId,
              ticketId: ticketId,
              at: serverNow(),
              manual: true));
        },
        (st) {
          st.queue.remove(q);
          st.overlay.removeWhere((o) => o.scanId == scanId);
        },
        identity: identity,
        rollback: (st) {
          if (!d.admitted) return;
          if (!st.queue.remove(q)) return;
          st.overlay.removeWhere((o) => o.scanId == scanId);
          rolledBack = true;
        });
    if (d.admitted) {
      _requireOpenPassUnlessStored(org, identity, epoch, saved, q);
    } else {
      _requireOpenPass(org, identity, epoch);
    }
    if (!d.admitted) {
      _keepRefusedManual(org, sessionId, scanId, ticketId);
      return d;
    }
    if (!saved && q != null && rolledBack) {
      _keepRolledBack(org, sessionId, q!);
      throw const EntryNotRecordedException();
    }
    return d;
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
  /// [admitsCode]: the record lets the person with this read code in (an
  /// "admit" on a yellow) — an own entry by that code, so the same code is
  /// refused on this phone afterwards. [undoes]: the record is an undo of
  /// this entry's `scan_id` — the entry stays (red) until the server
  /// accepts the undo, and a queued entry is marked undone with it.
  ///
  /// An admit or an undo that could not be written is taken back out of
  /// memory and [EntryNotRecordedException] is thrown: the screen must not
  /// act as if it were stored. Any other record that could not be written
  /// stays in memory (written later) with a notice.
  Future<void> enqueue(
    String org,
    String sessionId,
    Map<String, dynamic> record, {
    required String verdict,
    String? reason,
    String? admitsCode,
    String? undoes,
    String? admitsTicketId,
    bool manual = false,
    String? ticketNumber,
  }) async {
    final identity = _sessionIdentity(org);
    final epoch = copyEpoch(org);
    final admits = admitsCode != null || admitsTicketId != null;
    if (admits) _requireOpenPass(org, identity, epoch);
    if (!await usable) {
      if (admits) throw const ScanNotConfirmedException();
      return;
    }
    QueuedScan? q;
    final scanId = '${record['scan_id']}';
    final undoneBefore = <QueuedScan, bool>{};
    void takeBack(SessionState s) {
      s.queue.remove(q);
      s.overlay.removeWhere((o) => o.scanId == scanId);
      for (final o in s.overlay) {
        if (o.undoScanId == scanId) o.undoScanId = null;
      }
      for (final e in undoneBefore.entries) {
        e.key.undone = e.value;
      }
      undoneBefore.clear();
    }

    var rolledBack = false;
    final saved = await _addDurably(
        org,
        sessionId,
        (s) {
          if (admits) _requireOpenPass(org, identity, epoch);
          q = QueuedScan(
            seq: s.nextSeq++,
            record: {
              ...record,
              'offline': {
                'verdict': verdict,
                if (reason != null) 'reason': reason
              },
            },
            sessionId: sessionId,
            phoneAdmitted: false,
            code: admitsCode ?? '',
            ticketNumber: ticketNumber,
          );
          s.queue.add(q!);
          if (admitsCode != null || admitsTicketId != null) {
            s.addOwn(OwnEntry(
                scanId: scanId,
                ticketId: admitsTicketId,
                at: serverNow(),
                code: admitsCode,
                manual: manual));
          }
          if (undoes != null) {
            for (final o in s.overlay) {
              if (o.scanId == undoes) o.undoScanId = scanId;
            }
            for (final x in s.queue) {
              if (x.scanId != undoes) continue;
              undoneBefore[x] = x.undone;
              x.undone = true;
            }
          }
        },
        takeBack,
        identity: identity,
        rollback: (s) {
          if (admitsCode == null && admitsTicketId == null && undoes == null) {
            return;
          }
          // answered by the server meanwhile: it is the server's, and stays
          if (!s.queue.contains(q)) return;
          takeBack(s);
          rolledBack = true;
        });
    if (admits) _requireOpenPassUnlessStored(org, identity, epoch, saved, q);
    if (saved || q == null) return;
    if (rolledBack) {
      _keepRolledBack(org, sessionId, q!, undoTarget: undoes);
      throw const EntryNotRecordedException();
    }
    if (admitsCode == null && admitsTicketId == null && undoes == null) {
      _saveFailed(q!);
    }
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

  /// An entry is undone while it still waits in the queue. The undo record
  /// goes behind it ([enqueue] with `undoes`); the entry itself keeps
  /// counting until the server accepts the undo (a pass's undo can come too
  /// late, and then the person is still inside).
  void undoQueued(String org, String scanId) {
    for (final s in store.loaded(org)) {
      for (final q in s.queue) {
        if (q.scanId != scanId) continue;
        q.undone = true;
        store.save(s);
        return;
      }
    }
  }

  /// A server verdict of an entry that went through the network: it joins
  /// the overlay, so the phone refuses the ticket offline at once.
  Future<void> markLocal(
      String org, String sessionId, String ticketId, bool entered,
      {String? scanId, String? code, bool manual = false}) async {
    final identity = _sessionIdentity(org);
    try {
      if (!await usable) return;
      _requireSessionIdentity(org, identity);
      if (entered) {
        await _addDurably(org, sessionId, (s) {
          s.addOwn(OwnEntry(
              scanId:
                  scanId ?? 'server:$ticketId:${serverNow().toIso8601String()}',
              ticketId: ticketId,
              at: serverNow(),
              code: code,
              manual: manual));
        }, (s) {}, identity: identity);
        return;
      }
      await undoAccepted(org, sessionId, ticketId: ticketId);
    } catch (_) {
      // best effort: the copy's own data still decides
    }
  }

  // An exit keeps the first admission and removes only confirmed local marks.
  // Never discard an unsent record, even if a refresh races the exit.
  Future<void> exitConfirmed(
      String org, String sessionId, String ticketId, String code) async {
    final identity = _sessionIdentity(org);
    try {
      if (!await usable) return;
      final s = await _open(org, sessionId, identity);
      _requireSessionIdentity(org, identity);
      final copy = s.copy;
      final t = copy?.tickets[ticketId];
      final own = s.ownEntryAtTicket(ticketId);
      s.overlay.removeWhere((o) =>
          (o.ticketId == ticketId || (o.ticketId == null && o.code == code)) &&
          !s.isQueued(o.scanId));
      if (copy != null && t != null && copy.session.exitEnabled) {
        copy.upsert(t.copyWith(
            inside: false, enteredAt: t.enteredAt ?? t.firstEntry?.at ?? own));
      }
      store.save(s);
    } catch (_) {
      // The confirmed server response remains authoritative. Sync follows.
    }
  }

  /// The server ACCEPTED the undo of the entry [targetScanId] (or of the
  /// own entries of [ticketId]): they leave the overlay, and the copy's
  /// entry is taken back only when it is this phone's own one (its time is
  /// that of the entry) — never another device's.
  Future<void> undoAccepted(String org, String sessionId,
      {String? targetScanId, String? ticketId}) async {
    final identity = _sessionIdentity(org);
    if (!await usable) return;
    final s = await _open(org, sessionId, identity);
    _requireSessionIdentity(org, identity);
    _takeBack(s, targetScanId: targetScanId, ticketId: ticketId);
    store.save(s);
  }

  void _takeBack(SessionState s, {String? targetScanId, String? ticketId}) {
    final gone = s.overlay
        .where((o) =>
            (targetScanId != null && o.scanId == targetScanId) ||
            (ticketId != null && o.ticketId == ticketId))
        .toList();
    s.overlay.removeWhere(gone.contains);
    final c = s.copy;
    if (c == null) return;
    for (final o in gone) {
      final id = o.ticketId;
      final t = id == null ? null : c.tickets[id];
      final first = t?.enteredAt;
      if (first != null &&
          (first.difference(o.at)).abs() <= kOwnEntryTolerance) {
        c.unmarkEntered(id!);
      }
    }
  }

  // ---- queue --------------------------------------------------------------

  /// Scans not uploaded yet, over all sessions of [org].
  Future<int> unsynced(String org) async {
    if (!await usable) return 0;
    final erasing = _erasing[org];
    if (erasing != null) await erasing;
    var n = 0;
    for (final s in await store.allOf(org)) {
      n += s.queue.length;
    }
    return n;
  }

  /// Saved queue files of [org] that could not be opened and were put aside.
  Future<int> setAsideQueues(String org) async {
    if (!await usable) return 0;
    final erasing = _erasing[org];
    if (erasing != null) await erasing;
    return store.setAsideQueues(org);
  }

  /// Counts pending, rejected and unreadable scans from the same complete
  /// listing. A failed check is an error so the caller can warn the person.
  Future<UnpairScans> scansBeforeErasing(String org) async =>
      (await inspectBeforeErasing(org)).scans;

  Future<({UnpairScans scans, Set<(bool, String)> entries})>
      inspectBeforeErasing(String org) async {
    if (!await usable) {
      final unreadable = await store.queueFilesOnDisk(org);
      return (
        scans: (unsent: 0, kept: KeptScans(unreadable: unreadable)),
        entries: <(bool, String)>{},
      );
    }
    final erasing = _erasing[org];
    if (erasing != null) await erasing;
    final (:states, :setAside) = await store.requireCompleteListing(org);
    var unsent = 0;
    var notAccepted = 0;
    var unreadable = setAside;
    final entries = <(bool, String)>{};
    for (final s in states) {
      unsent += s.queue.length;
      notAccepted += s.rejected.length;
      entries.addAll(s.queue.map((q) => (false, q.scanId)));
      entries.addAll(s.rejected.map((q) => (true, q.scanId)));
      if (s.unreadable) unreadable++;
    }
    return (
      scans: (
        unsent: unsent,
        kept: KeptScans(notAccepted: notAccepted, unreadable: unreadable),
      ),
      entries: entries,
    );
  }

  /// Stops new queue mutations and lets any that already started settle.
  Future<void> pauseQueueWrites() async {
    _queueWritePauses++;
    await Future.wait([
      for (final writing in _queueWrites)
        writing.then<void>((_) {}, onError: (Object _) {}),
      for (final flight in _flights.entries)
        if (flight.key.startsWith('up|')) flight.value,
    ]);
  }

  void resumeQueueWrites() => _queueWritePauses--;

  Future<Set<String>> localOrganizationIds() => store.localOrganizationIds();

  Future<bool> hasUnattributedScannerData(Set<String> organizations) =>
      store.hasUnattributedScannerData(organizations);

  Future<void> eraseRemainingScannerData() => store.eraseRemainingScannerData();

  // ---- kept after a revocation -------------------------------------------

  /// Called whenever what is kept after a revocation may have changed (a
  /// revocation's erase ended, the person cleared it).
  void Function()? onKeptChanged;

  void _keptChanged() {
    try {
      onKeptChanged?.call();
    } catch (_) {}
  }

  Future<void> _afterAllErasing() async {
    for (final erasing in _erasing.values.toList()) {
      try {
        await erasing;
      } catch (_) {
        // what is on disk now is what is shown
      }
    }
  }

  /// Whether any kept store holds anything (asked before the PIN of a phone
  /// with no organization is let go). True when that cannot be checked.
  Future<bool> hasKeptRecords() => store.hasKeptFiles();

  /// The records of scans kept on this phone after a revocation, per
  /// organization ([keptStoreId]): never uploaded, never decided by, shown
  /// until the person clears them. Throws when the storage cannot be listed.
  Future<List<KeptAfterRevocation>> keptAfterRevocation() async {
    if (client.phoneWipePending) return const [];
    await _afterAllErasing();
    final out = <KeptAfterRevocation>[];
    for (final kid in await store.keptStoreIds()) {
      final kept = await _keptOf(kid);
      if (kept.any) out.add(kept);
    }
    return out;
  }

  Future<KeptAfterRevocation> _keptOf(String kid) async {
    final org = orgOfKeptStoreId(kid);
    if (!await usable) {
      return KeptAfterRevocation(
          orgId: org, unreadable: await store.queueFilesOnDisk(kid));
    }
    final (:states, :setAside) = await store.requireCompleteListing(kid);
    var unsent = 0;
    var notAccepted = 0;
    var unreadable = setAside;
    var name = '';
    for (final s in states) {
      unsent += s.queue.length;
      notAccepted += s.rejected.length;
      if (s.unreadable) unreadable++;
      if (name.isEmpty) name = s.keptOrgName ?? '';
    }
    return KeptAfterRevocation(
        orgId: org,
        orgName: name,
        unsent: unsent,
        notAccepted: notAccepted,
        unreadable: unreadable);
  }

  /// The records kept for [org] after its revocation as plain text for the
  /// share sheet: one line per record with the time of the scan, the ticket
  /// number or code, the kind, the phone's decision and the session. Never a
  /// name. Null when nothing is kept for [org].
  Future<String?> exportKept(String org) async {
    if (client.phoneWipePending) return null;
    await _afterAllErasing();
    final kid = keptStoreId(org);
    final rows = <(DateTime, String)>[];
    var unreadable = 0;
    var unsent = 0;
    var notAccepted = 0;
    var name = '';
    String cell(Object? v) =>
        '${v ?? ''}'.replaceAll(RegExp(r'[;\r\n]'), ' ').trim();
    String row(Map<String, dynamic> record, String ticket, String code,
        String sessionId, String status) {
      final o = record['offline'];
      final verdict = o is Map ? o['verdict'] : null;
      final ticketCell = ticket.isNotEmpty ? ticket : record['ticket_id'];
      return [
        record['scanned_at'],
        record['kind'],
        ticketCell,
        code.isNotEmpty ? code : record['code'],
        verdict,
        sessionId,
        status,
        record['target_scan_id'],
        record['scan_id'],
      ].map(cell).join(';');
    }

    if (await usable) {
      final (:states, :setAside) = await store.requireCompleteListing(kid);
      unreadable = setAside;
      for (final s in states) {
        if (s.unreadable) unreadable++;
        if (name.isEmpty) name = s.keptOrgName ?? '';
        for (final q in s.queue) {
          unsent++;
          rows.add((
            q.scannedAt,
            row(q.record, q.ticketNumber ?? '', q.code, s.sessionId, 'unsent')
          ));
        }
        for (final r in s.rejected) {
          notAccepted++;
          rows.add((
            DateTime.tryParse('${r.record['scanned_at']}') ?? r.at,
            row(r.record, r.ticketNumber ?? '', r.code, s.sessionId,
                'not_accepted:${r.reason}')
          ));
        }
      }
    } else {
      unreadable = await store.queueFilesOnDisk(kid);
    }
    if (unsent + notAccepted + unreadable == 0) return null;
    rows.sort((a, b) => a.$1.compareTo(b.$1));
    return [
      'Arena scanner: records of entries not delivered to the server',
      'organization: ${cell(name)} ($org)',
      'device revoked; records: ${unsent + notAccepted} '
          '(unsent $unsent, not accepted $notAccepted); '
          'unreadable files: $unreadable',
      'scanned_at;kind;ticket;code;phone_decision;session;status;'
          'target_scan_id;scan_id',
      for (final r in rows) r.$2,
    ].join('\n');
  }

  /// The person cleared what was kept for [org] after its revocation (the
  /// caller asked for the confirmation and the PIN): the kept store's files
  /// and key go. A pairing of [org] is not touched. Afterwards a phone with
  /// no organization and nothing kept lets its PIN go.
  ///
  /// With [expected] (what the person confirmed) only exactly that is
  /// cleared: when the records changed meanwhile (the same organization was
  /// revoked again during the question) nothing is deleted and
  /// [KeptRecordsChanged] says what is kept now.
  Future<bool> clearKept(String org, {KeptAfterRevocation? expected}) async {
    if (client.phoneWipePending) return false;
    final kid = keptStoreId(org);
    await _afterAllErasing();
    try {
      await store.inKeptStore(kid, () async {
        if (expected != null) {
          final now = await _keptOf(kid);
          if (now.unsent != expected.unsent ||
              now.notAccepted != expected.notAccepted ||
              now.unreadable != expected.unreadable) {
            throw KeptRecordsChanged(now);
          }
        }
        await store.eraseOrg(kid, strict: true);
      });
    } finally {
      _keptChanged();
    }
    await client.dropPinIfUnused();
    return true;
  }

  /// Records the server did not accept, over all sessions of [org].
  Future<int> notAccepted(String org) async {
    if (!await usable) return 0;
    final erasing = _erasing[org];
    if (erasing != null) await erasing;
    var n = 0;
    for (final s in await store.allOf(org)) {
      n += s.rejected.length;
    }
    return n;
  }

  /// The records the server did not accept, over all sessions of [org],
  /// oldest scan first: for the person to see before anything is deleted.
  Future<List<NotAcceptedScan>> notAcceptedList(String org) async {
    if (!await usable) return const [];
    final erasing = _erasing[org];
    if (erasing != null) await erasing;
    final out = <NotAcceptedScan>[];
    for (final s in await store.allOf(org)) {
      for (final r in s.rejected) {
        final o = r.record['offline'];
        final verdict = o is Map ? o['verdict'] : null;
        final number = r.ticketNumber;
        out.add(NotAcceptedScan(
          scanId: r.scanId,
          at: DateTime.tryParse('${r.record['scanned_at']}') ?? r.at,
          phoneVerdict: switch (verdict) {
            'admitted' => PhoneVerdict.admitted,
            'refused' => PhoneVerdict.refused,
            'needs_decision' => PhoneVerdict.needsDecision,
            _ => PhoneVerdict.other,
          },
          reason: r.reason,
          ticketNumber: number == null || number.isEmpty ? null : number,
          code: r.code.isNotEmpty ? r.code : '${r.record['code'] ?? ''}',
        ));
      }
    }
    out.sort((a, b) => a.at.compareTo(b.at));
    return out;
  }

  /// The person deleted the records the server did not accept that were
  /// SHOWN to them ([scanIds]); one refused after the screen was read stays.
  /// With [closePass], or when a closed pass waited for them, the close is
  /// tried again: it finishes (the tokens and files of [org] go, V.1) only
  /// when nothing is left.
  Future<void> retryRejected(String org, Iterable<String> scanIds) async {
    final identity = _sessionIdentity(org);
    if (!await usable || _erasing.containsKey(org)) return;
    final ids = scanIds.toSet();
    for (final s in await store.allOf(org)) {
      _requireSessionIdentity(org, identity);
      if (s.revoked || s.discardPending || s.unreadable) continue;
      final moved = <RejectedScan>[];
      final known = {for (final q in s.queue) q.scanId};
      for (final r in s.rejected) {
        if (!ids.contains(r.scanId) ||
            r.record['scan_id'] is! String ||
            r.scanId.isEmpty ||
            !known.add(r.scanId) ||
            r.record['kind'] == 'exit') continue;
        // Submit the exact original payload and idempotency key.
        s.queue.add(QueuedScan(
            seq: s.nextSeq++,
            record: r.record,
            sessionId: s.sessionId,
            phoneAdmitted: r.phoneAdmitted,
            code: r.code,
            ticketNumber: r.ticketNumber,
            ticketId: r.record['ticket_id'] as String?));
        moved.add(r);
      }
      if (moved.isEmpty) continue;
      s.rejected.removeWhere(moved.contains);
      if (!await store.persistQueue(s)) throw StateError('queue not saved');
    }
    _requireSessionIdentity(org, identity);
    await uploadOrg(org);
  }

  Future<void> clearNotAccepted(String org,
      {required Iterable<String> scanIds, bool closePass = false}) async {
    final identity = _sessionIdentity(org);
    if (!await usable) return;
    _requireSessionIdentity(org, identity);
    final erasing = _erasing[org];
    if (erasing != null) await erasing;
    final ids = scanIds.toSet();
    for (final s in await store.allOf(org)) {
      _requireSessionIdentity(org, identity);
      final before = s.rejected.length;
      s.rejected.removeWhere((r) => ids.contains(r.scanId));
      if (s.rejected.length == before) continue;
      if (s.isEmpty && !s.unreadable) {
        await store.dropSession(s);
      } else {
        await store.persistQueue(s);
        _requireSessionIdentity(org, identity);
        store.save(s);
      }
    }
    _requireSessionIdentity(org, identity);
    final waiting = _closeWaiting.remove(org);
    if (closePass || waiting) await closeOrg(org);
  }

  /// Saved records of [org] the phone cannot read: queue files of an earlier
  /// run while offline mode is off, or sessions whose files could not be
  /// read. Disconnecting or re-pairing deletes them. Throws when that cannot
  /// be checked.
  Future<int> unreadableFiles(String org) async {
    if (!await usable) return store.queueFilesOnDisk(org);
    final erasing = _erasing[org];
    if (erasing != null) await erasing;
    var n = 0;
    for (final s in await store.allOf(org)) {
      if (s.unreadable) n++;
    }
    return n;
  }

  /// Counts from the copy itself (with this phone's own entries), for a
  /// screen that has no number from the server.
  Future<ScanCounters?> copyCounters(String org, String sessionId) async {
    if (!await usable) return null;
    final s = await open(org, sessionId);
    final c = s.copy;
    if (c == null) return null;
    final entries = s.indexedEntries();
    final visits = {for (final v in VisitStatus.values) v: 0};
    for (final t in c.tickets.values) {
      final status = switch (t.state) {
        'refunded' => VisitStatus.refunded,
        'cancelled' => VisitStatus.cancelled,
        _ => entries.containsKey(t.ticketId) ||
                t.usedWith(exitEnabled: c.session.exitEnabled)
            ? VisitStatus.inside
            : t.enteredAt != null
                ? VisitStatus.exited
                : VisitStatus.notEntered,
      };
      visits[status] = visits[status]! + 1;
    }
    final entered = visits[VisitStatus.inside]! + visits[VisitStatus.exited]!;
    return ScanCounters(
        sessionId, entered + visits[VisitStatus.notEntered]!, entered,
        visits: visits);
  }

  bool uploading(String org) => _uploading.contains(org);

  /// The tickets of a session as the offline decision sees them (the copy
  /// with this phone's own entries on top), for the guest list. Null when
  /// the phone holds no readable copy.
  Future<GuestCopyView?> guestCopy(String org, String sessionId) async {
    final identity = _sessionIdentity(org);
    final epoch = copyEpoch(org);
    if (!_maySyncCopy(org, identity, epoch)) return null;
    if (!await usable) return null;
    final s = await _open(org, sessionId, identity);
    if (!_maySyncCopy(org, identity, epoch)) return null;
    final c = s.copy;
    if (s.unreadable || c == null || _copyIsObsolete(s)) return null;
    final exit = c.session.exitEnabled;
    final entries = s.indexedEntries();
    final ownById = <String, List<OwnEntry>>{};
    for (final o in s.overlay) {
      if (o.ticketId != null) (ownById[o.ticketId!] ??= []).add(o);
    }
    final out = <GuestCopyTicket>[];
    for (final id in c.tickets.keys) {
      final mine = ownById[id] ?? const <OwnEntry>[];
      // an entry whose undo still waits for the server counts: the person
      // is inside until the server accepts the undo
      final t = s.effectiveTicket(id, index: entries);
      if (t == null) continue;
      final undoable = mine.any((o) => o.manual && o.undoScanId == null);
      out.add(GuestCopyTicket(
        ticket: t,
        category: t.tierId == null ? '' : (c.categories[t.tierId] ?? ''),
        undoable: undoable,
      ));
    }
    // own entries the copy knows no ticket for (a yellow code let in)
    final strays = <StrayEntry>[
      for (final o in s.overlay)
        if ((o.ticketId == null || !c.tickets.containsKey(o.ticketId)) &&
            (o.code == null || c.index.find(o.code!) == null))
          StrayEntry(at: o.at, code: o.code ?? ''),
    ];
    return GuestCopyView(
      tickets: out,
      namesIncluded: c.namesIncluded,
      exitEnabled: exit,
      syncedAt: c.syncedAt,
      strayEntries: strays,
    );
  }

  /// The scan id of this phone's own manual mark of [ticketId] that is still
  /// standing, or null.
  Future<String?> manualMarkOf(
      String org, String sessionId, String ticketId) async {
    if (!await usable) return null;
    final s = await open(org, sessionId);
    for (final o in s.overlay) {
      if (o.ticketId == ticketId && o.manual && o.undoScanId == null) {
        return o.scanId;
      }
    }
    return null;
  }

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
      if (q.kind == 'undo' && !a.admitted) {
        // The undo was refused (too late, not this phone's...): the person
        // is still inside, and the controller is told.
        final target = '${q.record['target_scan_id']}';
        String? number;
        String code = q.code;
        for (final o in s.overlay) {
          if (o.scanId != target) continue;
          o.undoScanId = null;
          code = o.code ?? code;
          final t = o.ticketId == null ? null : s.copy?.tickets[o.ticketId];
          number = t == null || t.number.isEmpty ? null : t.number;
        }
        _notify(
            s,
            SyncNotice(
              scanId: q.scanId,
              at: _now(),
              code: code,
              phoneAdmitted: true,
              serverAdmitted: true,
              ticketNumber: a.ticketNumber ?? number,
              serverReason: a.reason,
              undoRefused: true,
            ));
      }
      if (q.kind == 'manual' && !a.admitted) {
        // The server did not take the mark: the phone's own entry goes, and
        // the person is told what the phone showed was wrong.
        if (!a.marked) s.overlay.removeWhere((o) => o.scanId == q.scanId);
        onManualAnswer?.call(
            q.sessionId, '${q.record['ticket_id']}', q.scanId, a.marked);
        _notify(
            s,
            SyncNotice(
              scanId: q.scanId,
              at: _now(),
              code: q.code,
              phoneAdmitted: true,
              serverAdmitted: false,
              ticketNumber: ticketNumber,
              serverReason: a.reason,
            ));
      }
      if (q.kind == 'entry') {
        final phoneRefused = q.phoneVerdict == 'refused';
        // A yellow the server answered later with a pass: the person is in.
        final yellowLetIn =
            q.phoneVerdict == 'needs_decision' && a.admitted && a.marked;
        final differs = a.conflict ||
            (!a.admitted && a.marked) ||
            (q.phoneAdmitted && !a.admitted) ||
            (phoneRefused && a.admitted) ||
            yellowLetIn;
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
          code: q.code.isEmpty ? null : q.code,
          undoneTarget:
              q.kind == 'undo' ? '${q.record['target_scan_id']}' : null);
      final c = a.counters;
      if (c != null) onCounters?.call(c);
      store.save(s);
      return;
    }
    _lateForRolledBack(org, a);
  }

  /// A late answer to a scan whose record was taken back (it could not be
  /// written): the phone showed no entry, but the server may have made one.
  /// A server "admitted" becomes a notice and joins the overlay; an accepted
  /// undo takes its entry out.
  void _lateForRolledBack(String org, ScanAnswer a) {
    final r = _rolledBack.remove(a.scanId);
    if (r == null || r.org != org || _now().isAfter(r.until)) return;
    final s = store.peek(org, r.sessionId);
    if (s == null || s.dropped) return;
    if (r.kind == 'undo') {
      if (a.admitted && r.undoTarget != null) {
        _takeBack(s, targetScanId: r.undoTarget);
        store.save(s);
      }
      return;
    }
    final override = r.kind == 'override';
    if (!a.marked && (!override || !a.admitted)) return;
    final tid = a.ticket?['ticket_id'];
    s.addOwn(OwnEntry(
      scanId: a.scanId,
      ticketId: tid is String && tid.isNotEmpty ? tid : r.ticketId,
      at: serverNow(),
      code: r.code.isEmpty ? null : r.code,
      manual: r.kind == 'manual',
    ));
    if (r.kind == 'manual' && r.ticketId != null) {
      onManualAnswer?.call(r.sessionId, r.ticketId!, a.scanId, true);
    }
    _notify(
        s,
        SyncNotice(
          scanId: a.scanId,
          at: _now(),
          code: r.code,
          phoneAdmitted: false,
          serverAdmitted: true,
          ticketNumber: a.ticketNumber ??
              (r.ticketNumber == null || r.ticketNumber!.isEmpty
                  ? null
                  : r.ticketNumber),
          serverReason: a.reason,
        ));
    final c = a.counters;
    if (c != null) onCounters?.call(c);
    store.save(s);
  }

  /// The server let a ticket in for this phone (a mark that changed the
  /// ticket): it joins the overlay. An admitted undo takes its target out.
  void _ownFromAnswer(SessionState s, String kind, ScanAnswer a,
      {String? undoneTarget, String? code}) {
    if (kind == 'undo') {
      if (a.admitted && undoneTarget != null) {
        _takeBack(s, targetScanId: undoneTarget);
      }
      return;
    }
    if (kind != 'entry' && kind != 'manual' && kind != 'override') return;
    final tid = a.ticket?['ticket_id'];
    if (!a.marked || tid is! String || tid.isEmpty) return;
    s.addOwn(OwnEntry(
        scanId: a.scanId,
        ticketId: tid,
        at: serverNow(),
        code: code,
        manual: kind == 'manual'));
  }

  /// Uploads the queue of [org] in batches of up to [batchSize], oldest
  /// `scanned_at` first. A batch without an answer is sent again whole; a
  /// record leaves the queue only when its result came back.
  Future<void> uploadOrg(String org) => _single('up|$org', () => _upload(org));

  /// Uploads the queue of every paired organization.
  Future<void> uploadAll() async {
    for (final org in client.state.orgs.keys.toList()) {
      await uploadOrg(org);
    }
  }

  Future<void> _upload(String org) async {
    final identity = _sessionIdentity(org);
    if (_queueWritePauses > 0 || client.pendingErasure.contains(org)) return;
    if (_closed || _held('up|$org') || !await usable) return;
    _requireSessionIdentity(org, identity);
    final gen = identity.generation;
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
        _requireSessionIdentity(org, identity);
        if (all.isEmpty) break;
        final batch = all.take(batchSize).toList();
        final answered = await _sendBatch(org, batch, gen);
        if (answered == null) break;
        if (answered == 0) break;
      }
      _requireSessionIdentity(org, identity);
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
      body = await client
          .authed('POST', '/v1/scanner-app/scans', orgId: org, body: {
        'scans': [for (final e in batch) e.$2.record],
      });
    } on NetworkException {
      onLink?.call(false);
      return null;
    } on ApiException catch (e) {
      if (e.isUnconfirmed && e.status != 429) {
        onLink?.call(false);
        return null;
      }
      if (e.status == 429) {
        _holdUntil['up|$org'] = clock.elapsed + (e.retryAfter ?? defaultRetry);
      } else if (e.isServerError) {
        onLink?.call(false);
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
      } else if (e.status == 400 || e.status == 403 || e.status == 404) {
        // Refused, and it would be every time: sending it again would block
        // the queue for ever. Set aside, counted and shown, never dropped.
        if (store.generation(org) != gen) return null;
        for (final one in batch) {
          _rejected(one, e.code);
        }
        return batch.length;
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
    final answers = <ScanAnswer>[];
    for (final e in batch) {
      try {
        final a = ScanAnswer.fromBody(body, e.$2.scanId, kind: e.$2.kind);
        answers.add(a);
      } on FormatException {
        // Ambiguous 200 answers leave the original record queued for replay.
      }
    }
    final st = DateTime.tryParse('${body['server_time']}');
    if (answers.length == batch.length && st != null) _observe(st);
    for (final answer in answers) {
      resolve(org, answer);
    }
    return answers.length;
  }

  /// The server explicitly rejected this record: it moves to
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
  Future<List<SyncNotice>> log(String org) async {
    if (!await usable) return const [];
    return [
      for (final s in await store.allOf(org)) ...s.log,
    ]..sort((a, b) => a.at.compareTo(b.at));
  }
}

/// A scan whose record was taken back because it could not be written.
class _RolledBack {
  const _RolledBack({
    required this.org,
    required this.sessionId,
    required this.kind,
    required this.code,
    required this.until,
    this.ticketNumber,
    this.undoTarget,
    this.ticketId,
  });
  final String org;
  final String? ticketId;
  final String sessionId;
  final String kind;
  final String code;
  final String? ticketNumber;

  /// For an undo: the entry it was about.
  final String? undoTarget;
  final DateTime until;
}

/// One ticket of the guest list: the record, its category name and whether
/// this phone's manual mark of it can be taken back.
class GuestCopyTicket {
  const GuestCopyTicket(
      {required this.ticket, required this.category, required this.undoable});
  final CopyTicket ticket;
  final String category;
  final bool undoable;
}

/// What the guest list reads out of a session's copy.
class GuestCopyView {
  const GuestCopyView({
    required this.tickets,
    required this.namesIncluded,
    required this.exitEnabled,
    this.syncedAt,
    this.strayEntries = const [],
  });
  final List<GuestCopyTicket> tickets;
  final bool namesIncluded;
  final bool exitEnabled;

  /// When the copy was last brought up to date (null for a copy kept before
  /// the phone noted it).
  final DateTime? syncedAt;

  /// Entries of this phone that name no ticket of the copy.
  final List<StrayEntry> strayEntries;
}

/// An entry this phone made for a code the copy does not know.
class StrayEntry {
  const StrayEntry({required this.at, required this.code});
  final DateTime at;
  final String code;
}
