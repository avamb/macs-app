import 'dart:async';

import 'package:flutter/material.dart';
import '../common/entry_help.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../api/scanner_models.dart';
import '../../api/scanner_socket.dart';
import '../../data/providers.dart';
import '../../diagnostics/diag_log.dart';
import '../../diagnostics/scan_guard_log.dart';
import '../../data/repositories.dart';
import '../../domain/models.dart';
import '../../l10n/app_localizations.dart';
import '../../scanner/read_filter.dart';
import '../../scanner/scan_engine.dart';
import '../../scanner/scan_logic.dart';
import '../../theme/app_theme.dart';
import '../../util/format.dart';
import 'demo_panel.dart';
import 'not_accepted_screen.dart';
import 'scan_result_view.dart';
import 'scan_services.dart';

// Only the latest camera value, in memory, scoped to this repository.
// A route can be destroyed and recreated while a ticket stays in view.
class _PreviewMemory {
  String? session;
  String? value;
}

final _previewMemoryProvider = Provider<_PreviewMemory>((ref) {
  ref.watch(scanRepositoryProvider);
  return _PreviewMemory();
});

class ScanScreen extends ConsumerStatefulWidget {
  const ScanScreen({super.key, required this.sessionId});
  final String sessionId;

  @override
  ConsumerState<ScanScreen> createState() => _ScanScreenState();
}

class _ScanScreenState extends ConsumerState<ScanScreen>
    with WidgetsBindingObserver {
  /// Characters typed with no field focused (a keyboard-wedge scanner) are
  /// one code when Enter ends them; a pause longer than this starts over.
  static const _wedgeGap = Duration(milliseconds: 1500);

  late final ScanEngine _engine;
  late final ScreenAwake _awake;
  late final SettingsOpener _settings;
  late final _PreviewMemory _previous;
  StreamSubscription<DateTime>? _startsSub;
  StreamSubscription<CodeRead>? _readsSub;
  StreamSubscription<String>? _errorsSub;
  late final _filter = ReadFilter(
    confirmations: 3,
    stability: const Duration(milliseconds: 450),
    maxGap: const Duration(milliseconds: 800),
    onConflict: (sameFrame) {
      logScanGuard(
          sameFrame: sameFrame,
          mode: _exitMode ? 'exit' : ref.read(scanModeProvider).name);
      setState(() => _multipleCodes = true);
    },
  );

  ScanResult? _result;
  int _resultNamesRevision = 0;
  bool _resultFromCopy = false;
  bool _resultCheckOnly = false;
  bool _submitting = false;
  bool _deciding = false;

  /// The last request got no answer: "not confirmed - scan again".
  bool _exitMode = false;
  bool _choosingMode = false;
  bool _notConfirmed = false;

  /// The device's pass is closed: follows the device state (`me`, or a route
  /// that said so with 403), and goes back when the pass is back.
  bool _deviceClosed = false;

  /// The last entry admitted on this phone, shown for reference.
  LastAdmission? _last;
  Timer? _lastTimer;

  /// Counters re-read while the screen is visible and the pass open.
  Timer? _countersTimer;

  /// `me` re-read while the closed state is shown.
  Timer? _meTimer;

  /// The server's late answer differed from this phone's decision.
  StreamSubscription<SyncNotice>? _noticeSub;
  SyncNotice? _notice;

  /// Scans waiting on this phone, from the latest status.
  int _unsynced = 0;

  /// Saved records the phone cannot read now, from the latest status.
  int _unreadable = 0;
  static const _countersEvery = Duration(seconds: 30);
  static const _meEvery = Duration(minutes: 1);

  /// A typed code that could not be submitted because a request or a result
  /// was open; offered again instead of being dropped.
  String? _heldManual;

  bool _resumed = true;
  bool _routeCurrent = true;
  bool? _active;
  bool _manualOpen = false;
  Stopwatch? _untilFirstRead;
  bool _offerRestart = false;
  bool _restarting = false;
  Future<void> _cameraQueue = Future<void>.value();
  String? _cameraError;

  final StringBuffer _wedge = StringBuffer();
  DateTime? _wedgeAt;

  @override
  void initState() {
    super.initState();
    _awake = ref.read(screenAwakeProvider);
    _settings = ref.read(settingsOpenerProvider);
    _engine = ref.read(scanEngineFactoryProvider)();
    _previous = ref.read(_previewMemoryProvider);
    _startsSub = _engine.previewStarts.listen((now) {
      if (!mounted || _active != true) return;
      final previous =
          _previous.session == widget.sessionId ? _previous.value : null;
      _filter.previewStarted(now, previous: previous);
      if (previous != null) DiagLog.instance.add('camera', 'armed restart');
    });
    _readsSub = _engine.reads.listen(_onRead);
    _errorsSub = _engine.errors.listen((m) {
      if (mounted) setState(() => _cameraError = m);
    });
    WidgetsBinding.instance.addObserver(this);
    HardwareKeyboard.instance.addHandler(_onKey);
    _deviceClosed = ref.read(deviceProvider)?.passClosed ?? false;
    final repo = ref.read(scanRepositoryProvider);
    if (repo is ScanNoticeSource) {
      _noticeSub = (repo as ScanNoticeSource).notices.listen((n) {
        if (!mounted) return;
        setState(() {
          _notice = n;
          // The server let in the person this phone answered yellow for: the
          // yellow and its admit / don't-admit buttons give way to the
          // server's green, so no contradicting choice is offered.
          final r = _result;
          if (r != null &&
              r.scanId == n.scanId &&
              r.verdict == ScanVerdict.needsDecision &&
              !n.phoneAdmitted &&
              n.serverAdmitted &&
              !n.undoRefused) {
            _result = ScanResult(
              verdict: ScanVerdict.admitted,
              code: r.code,
              scanId: r.scanId,
              guest: r.guest,
              ticketNumber: n.ticketNumber ?? r.ticketNumber,
            );
          }
        });
      });
    }
    _refreshLast();
    _syncActive();
    // hints of the server socket; the 30-second poll stays as fallback
    _socket = ref.read(scannerSocketProvider)?..retain();
    final scans = ref.read(scanRepositoryProvider);
    _scans = scans;
    if (scans is SessionDetach) {
      (scans as SessionDetach).retainSession(widget.sessionId);
    }
  }

  ScanRepository? _scans;

  ScannerSocketClient? _socket;

  bool get _closed => _deviceClosed;

  /// Reads the repository's last admission and keeps the strip's expiry.
  void _refreshLast() {
    _lastTimer?.cancel();
    _lastTimer = null;
    final last =
        ref.read(scanRepositoryProvider).lastAdmission(widget.sessionId);
    _last = last;
    if (last == null) return;
    final left =
        last.at.add(LastAdmission.window).difference(ref.read(clockProvider)());
    _lastTimer = Timer(left > Duration.zero ? left : Duration.zero, () {
      if (mounted) setState(_refreshLast);
    });
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _routeCurrent = ModalRoute.of(context)?.isCurrent ?? true;
    _syncActive();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _resumed = state == AppLifecycleState.resumed;
    _syncActive();
    if (_resumed && _routeCurrent && !_closed) {
      ref.invalidate(scanStatusProvider(widget.sessionId));
    }
    // Back in the foreground with the closed state shown: ask at once.
    if (_resumed && _routeCurrent && _closed) unawaited(_rereadMe());
  }

  /// Timers run only while the screen is visible and the app resumed: the
  /// counters while the pass is open, `me` while the closed state is shown.
  void _syncTimers() {
    final visible = _resumed && _routeCurrent;
    if (visible && !_closed) {
      _countersTimer ??=
          Timer.periodic(_countersEvery, (_) => unawaited(_rereadCounters()));
    } else {
      _countersTimer?.cancel();
      _countersTimer = null;
    }
    if (visible && _closed) {
      _meTimer ??= Timer.periodic(_meEvery, (_) => unawaited(_rereadMe()));
    } else {
      _meTimer?.cancel();
      _meTimer = null;
    }
  }

  Future<void> _rereadCounters() async {
    if (!mounted || _closed || !_resumed || !_routeCurrent) return;
    try {
      await ref.read(scanRepositoryProvider).refreshCounters(widget.sessionId);
    } catch (_) {
      // best effort
    }
    if (!mounted) return;
    ref.invalidate(scanStatusProvider(widget.sessionId));
  }

  Future<void> _rereadMe() async {
    if (!mounted) return;
    try {
      await ref.read(deviceRepositoryProvider).refresh();
    } catch (_) {
      // the device state stays as it is
    }
  }

  /// The camera runs, and the screen stays awake, only while this route is
  /// the current one and the app is in the foreground.
  void _syncActive() {
    _syncTimers();
    final want = _resumed && _routeCurrent && !_closed && !_manualOpen;
    if (_active == want) return;
    final first = _active == null;
    _hideChecking();
    _cancelHeld();
    _active = want;
    _untilFirstRead = want ? (Stopwatch()..start()) : null;
    DiagLog.instance.add('camera', want ? 'activate' : 'deactivate');
    _filter.resetCandidate();
    if (want) {
      unawaited(_awake.enable());
      // The preview starts the camera itself the first time.
      if (!first) unawaited(_cameraCall(_startIfVisible));
    } else {
      unawaited(_awake.disable());
      unawaited(_cameraCall(_engine.stop));
      _wedge.clear();
    }
  }

  Future<void> _startIfVisible() async {
    if (mounted && _active == true) {
      await _engine.start();
    }
  }

  Future<void> _restartPreview() async {
    if (_restarting || _active != true || _busy) return;
    _hideChecking();
    _cancelHeld();
    DiagLog.instance.add('camera', 'restart_button');
    _untilFirstRead = Stopwatch()..start();
    setState(() => _restarting = true);
    _filter.resetCandidate();
    await _cameraCall(() async {
      await _engine.stop();
      await _startIfVisible();
    });
    if (mounted) setState(() => _restarting = false);
  }

  // Never start while the previous native camera operation is unfinished.
  Future<void> _cameraCall(Future<void> Function() call) {
    return _cameraQueue = _cameraQueue.then((_) async {
      if (!mounted) return;
      try {
        await call();
        if (mounted && _cameraError != null) {
          setState(() => _cameraError = null);
        }
      } catch (e) {
        DiagLog.instance.error('camera', e);
        if (mounted) setState(() => _cameraError = '$e');
      }
    });
  }

  @override
  void dispose() {
    _socket?.release();
    final scans = _scans;
    if (scans is SessionDetach)
      (scans as SessionDetach).detachSession(widget.sessionId);
    WidgetsBinding.instance.removeObserver(this);
    HardwareKeyboard.instance.removeHandler(_onKey);
    unawaited(_startsSub?.cancel());
    unawaited(_readsSub?.cancel());
    unawaited(_errorsSub?.cancel());
    unawaited(_noticeSub?.cancel());
    _lastTimer?.cancel();
    _countersTimer?.cancel();
    _meTimer?.cancel();
    unawaited(_awake.disable());
    unawaited(_cameraQueue.whenComplete(_engine.dispose));
    _hideChecking();
    _cancelHeld();
    super.dispose();
  }

  bool _multipleCodes = false;
  Timer? _checkingHint;
  Timer? _heldHint;
  bool _ready = false;

  void _cancelHeld() {
    _heldHint?.cancel();
    _heldHint = null;
  }

  void _dismissResult() {
    final instant = !_exitMode && !_resultCheckOnly &&
        ref.read(scanModeProvider) == ScanMode.instant;
    _filter.finishResult(instant: instant);
    _hideChecking();
    _cancelHeld();
    setState(() {
      _result = null;
      _ready = instant;
    });
    if (instant) DiagLog.instance.add('camera', 'ready');
  }

  void _updateHeld() {
    final showing = _heldHint != null;
    _cancelHeld();
    if (_filter.suppressed && !_busy) {
      if (!showing) {
        DiagLog.instance.add('camera', _filter.restartHeld
            ? 'held restart'
            : _filter.directionHeld
                ? 'held switch ${_exitMode ? "exit" : "entry"}'
                : 'held');
      }
      _heldHint = Timer(ReadFilter.absence, () {
        if (!mounted) return;
        setState(_cancelHeld);
        DiagLog.instance.add('camera', 'ready');
      });
    }
    if (showing != (_heldHint != null)) setState(() {});
  }

  // This timer only hides the hint. Only a fresh read can submit a code.
  void _hideChecking() {
    _checkingHint?.cancel();
    _checkingHint = null;
  }

  void _updateChecking() {
    final wasVisible = _checkingHint != null;
    _hideChecking();
    if (_filter.hasCandidate && !_busy) {
      _checkingHint = Timer(_filter.maxGap, () {
        if (mounted) setState(_hideChecking);
      });
    }
    if (wasVisible != (_checkingHint != null)) setState(() {});
  }

  bool get _busy =>
      _multipleCodes ||
      _choosingMode ||
      _submitting ||
      _result != null ||
      _notConfirmed ||
      _closed;

  void _onRead(CodeRead read) {
    if (_active != true || _restarting) return;
    final waiting = _untilFirstRead;
    if (waiting != null) {
      _untilFirstRead = null;
      DiagLog.instance
          .add('camera', 'first_detection_ms=${waiting.elapsedMilliseconds}');
    }
    if (_offerRestart) setState(() => _offerRestart = false);
    final code = _filter.accept(read, busy: _busy);
    if (!read.ambiguous && _filter.lastVisible != null) {
      _previous.session = widget.sessionId;
      _previous.value = _filter.lastVisible;
    }
    if (code != null) {
      unawaited(_submit(code, confirmation: _filter.acceptedAfter));
    } else {
      _updateHeld();
      _updateChecking();
    }
  }

  /// Keyboard-wedge scanner: a hardware keyboard types the code and presses
  /// Enter. Ignored while a field has focus (manual entry) or the screen is
  /// not the one in front.
  bool _onKey(KeyEvent event) {
    if (_active != true || event is! KeyDownEvent) return false;
    final focus = FocusManager.instance.primaryFocus?.context;
    if (focus != null &&
        (focus.widget is EditableText ||
            focus.findAncestorWidgetOfExactType<EditableText>() != null)) {
      return false;
    }
    final now = DateTime.now();
    if (_wedgeAt != null && now.difference(_wedgeAt!) > _wedgeGap) {
      _wedge.clear();
    }
    final key = event.logicalKey;
    if (key == LogicalKeyboardKey.enter ||
        key == LogicalKeyboardKey.numpadEnter) {
      final code = normalizeCode(_wedge.toString().trim());
      _wedge.clear();
      if (code.isEmpty) return false;
      // The same wedge code inside the repeat window is ignored.
      if (!_busy && !_filter.isRecentlyHeld(code, at: now)) {
        unawaited(_submit(code, typed: true));
      }
      return true;
    }
    final ch = event.character;
    if (ch != null && ch.length == 1 && ch.codeUnitAt(0) >= 0x20) {
      _wedge.write(ch);
      _wedgeAt = now;
    }
    return false;
  }

  /// [typed] is a code from manual entry, the keyboard wedge or the demo
  /// panel: the camera must not read it again while it is in front of the
  /// lens. A camera read was already held by [ReadFilter.accept].
  Future<void> _submit(String code,
      {bool typed = false, Duration? confirmation}) async {
    final elapsed = Stopwatch()..start();
    if (_busy) return;
    _hideChecking();
    _cancelHeld();
    if (typed) _filter.markHeld(code, at: DateTime.now());
    final checkOnly =
        !_exitMode && ref.read(scanModeProvider) == ScanMode.checkOnly;
    final namesRevision =
        ref.read(guestNamesRevisionProvider(widget.sessionId));
    setState(() => _submitting = true);
    final ScanResult r;
    try {
      final repo = ref.read(scanRepositoryProvider);
      if (_exitMode) {
        if (repo is! OnlineExitRepository)
          throw const ScanNotConfirmedException();
        r = await (repo as OnlineExitRepository)
            .recordExit(widget.sessionId, code);
        if (mounted) ref.invalidate(guestListingProvider(widget.sessionId));
      } else {
        r = await repo.submit(widget.sessionId, code, checkOnly: checkOnly);
      }
    } on ScanNotConfirmedException {
      if (!mounted) return;
      setState(() {
        _submitting = false;
        _notConfirmed = true;
      });
      ref.invalidate(scanStatusProvider(widget.sessionId));
      return;
    } on PassClosedException {
      _onPassClosed(() => _submitting = false);
      return;
    } catch (_) {
      if (!mounted) return;
      setState(() => _submitting = false);
      _showFailure();
      return;
    }
    if (!mounted) return;
    if (confirmation != null) {
      final decision = elapsed.elapsed;
      final mode = _exitMode ? 'exit' : (checkOnly ? 'check' : 'entry');
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted || !identical(_result, r)) return;
        final frame = elapsed.elapsed;
        DiagLog.instance.add(
            'timing',
            '$mode ${r.verdict.name} confirm_ms=${confirmation.inMilliseconds} '
                'decision_ms=${decision.inMilliseconds} '
                'render_ms=${(frame - decision).inMilliseconds} '
                'total_ms=${(confirmation + frame).inMilliseconds}');
      });
    }
    if (ref.read(soundProvider)) {
      unawaited(
          SystemSound.play(SystemSoundType.click).catchError((Object _) {}));
    }
    if (!checkOnly) ref.invalidate(scanStatusProvider(widget.sessionId));
    DiagLog.instance.add('scan',
        'result ${r.verdict.name}${r.reason == null ? '' : ' ${r.reason!.name}'}${checkOnly ? ' check-only' : ''}');
    setState(() {
      _submitting = false;
      _result = r;
      _resultNamesRevision = namesRevision;
      _resultFromCopy = r.decidedByPhone;
      _resultCheckOnly = checkOnly;
      _refreshLast();
    });
  }

  /// A route said the pass is closed: scanning stops, nothing is erased.
  void _onPassClosed([void Function()? also]) {
    if (!mounted) return;
    setState(() {
      also?.call();
      _deviceClosed = true;
      _result = null;
    });
    // The device state is the truth: it closes now and opens again when a
    // later read of `me` says the pass is back.
    ref.read(deviceProvider.notifier).markPassClosed();
    _syncActive();
  }

  void _message(String text, {Key? key}) {
    ScaffoldMessenger.of(context)
      ..clearSnackBars()
      ..showSnackBar(SnackBar(key: key, content: Text(text)));
  }

  Future<void> _decide(bool admit) async {
    final code = _result?.code;
    if (code == null || _deciding) return;
    _deciding = true;
    // The yellow result stays on screen until the decision is stored.
    try {
      await ref
          .read(scanRepositoryProvider)
          .decide(widget.sessionId, code, admit: admit);
    } on EntryNotRecordedException {
      // nothing was stored: the yellow gives way to the red "could not
      // record", never cleared as if decided
      if (!mounted) return;
      final r = _result;
      setState(() => _result = ScanResult(
            verdict: ScanVerdict.refused,
            reason: RefusalReason.notRecorded,
            code: code,
            scanId: r?.scanId,
            guest: r?.guest,
            ticketNumber: r?.ticketNumber,
            decidedByPhone: true,
          ));
      return;
    } on OverrideNotAllowedException {
      if (!mounted) return;
      setState(() => _result = null);
      _message(AppLocalizations.of(context).overrideNotAllowed,
          key: const ValueKey('override-message'));
      return;
    } on ScanNotConfirmedException {
      if (!mounted) return;
      setState(() => _notConfirmed = true);
      return;
    } on PassClosedException {
      _onPassClosed();
      return;
    } catch (_) {
      if (!mounted) return;
      _showFailure();
      return;
    } finally {
      _deciding = false;
    }
    if (!mounted) return;
    ref.invalidate(scanStatusProvider(widget.sessionId));
    setState(() {
      _result = null;
      _refreshLast();
    });
  }

  void _showFailure() {
    final l = AppLocalizations.of(context);
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text(l.loadError)));
  }

  /// Leaving with scans still on the phone asks first: they are safe, but
  /// the organizer does not see them until the phone uploads them.
  Future<void> _confirmLeave() async {
    final l = AppLocalizations.of(context);
    final leave = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        key: const ValueKey('leave-queue-dialog'),
        title: Text(l.leaveQueueTitle),
        content: Text([
          if (_unsynced > 0) l.leaveQueueBody(_unsynced),
          if (_unreadable > 0) l.keptUnreadable(_unreadable),
        ].join('\n\n')),
        actions: [
          TextButton(
            key: const ValueKey('leave-stay'),
            onPressed: () => Navigator.of(ctx).pop(false),
            child: Text(l.leaveStay),
          ),
          FilledButton(
            key: const ValueKey('leave-anyway'),
            onPressed: () => Navigator.of(ctx).pop(true),
            child: Text(l.leaveAnyway),
          ),
        ],
      ),
    );
    if (leave == true && mounted && context.canPop()) context.pop();
  }

  Future<void> _syncNow() async {
    try {
      await ref.read(scanRepositoryProvider).syncNow();
    } finally {
      if (mounted) ref.invalidate(scanStatusProvider(widget.sessionId));
    }
  }

  /// The scans the server did not accept; the counts are read again after.
  Future<void> _showNotAccepted() async {
    await context.push(notAcceptedRoute);
    if (!mounted) return;
    ref.invalidate(scanStatusProvider(widget.sessionId));
  }

  Future<void> _toggleTorch() async {
    try {
      await _engine.toggleTorch();
    } catch (_) {
      if (mounted) _showFailure();
    }
  }

  Future<void> _manualEntry({String? initial}) async {
    if (_manualOpen) return;
    DiagLog.instance.add('camera', 'manual_open');
    _manualOpen = true;
    _syncActive();
    String? text;
    ModalRoute<String>? sheet;
    try {
      text = await showModalBottomSheet<String>(
        context: context,
        isScrollControlled: true,
        useSafeArea: true,
        builder: (sheetContext) {
          sheet = ModalRoute.of<String>(sheetContext);
          return _ManualEntrySheet(initial: initial ?? _heldManual ?? '');
        },
      );
      // pop returns before the keyboard sheet has left the overlay.
      // Keep input gated until the reverse transition has finished.
      await sheet?.completed;
    } finally {
      DiagLog.instance
          .add('camera', text == null ? 'manual_cancel' : 'manual_submit');
      _manualOpen = false;
      if (mounted) {
        _routeCurrent = ModalRoute.of(context)?.isCurrent ?? true;
        _syncActive();
        setState(() => _offerRestart = text == null || text.trim().isEmpty);
      }
    }
    final code = text == null ? '' : normalizeCode(text);
    if (code.isEmpty || !mounted) return;
    if (_busy) {
      // A request or a result opened while the sheet was up: say so and keep
      // the code, ready to be entered again.
      _heldManual = code;
      final l = AppLocalizations.of(context);
      ScaffoldMessenger.of(context)
        ..clearSnackBars()
        ..showSnackBar(SnackBar(
          key: const ValueKey('manual-busy'),
          duration: const Duration(seconds: 15),
          content: Text(l.scanManualBusy(code)),
          action: SnackBarAction(
            label: l.scanManualBusyAgain,
            onPressed: () => _manualEntry(initial: code),
          ),
        ));
      return;
    }
    _heldManual = null;
    await _submit(code, typed: true);
  }

  void _switchDirection(bool exiting, {bool fromMenu = false}) {
    if (_exitMode == exiting) return;
    _hideChecking();
    _cancelHeld();
    _ready = false;
    _filter.changeDirection(DateTime.now(), fromMenu: fromMenu);
    DiagLog.instance.add('camera', exiting ? 'switch exit' : 'switch entry');
    _wedge.clear();
    _wedgeAt = null;
    _exitMode = exiting;
  }

  void _chooseDirection(bool exiting) {
    if (_busy) return;
    setState(() => _switchDirection(exiting));
    if (!exiting && ref.read(scanModeProvider) == ScanMode.checkOnly) {
      ref.read(scanModeProvider.notifier).set(ScanMode.instant);
    }
  }

  Future<void> _pickMode() async {
    if (_busy) return;
    _choosingMode = true;
    final enabled =
        ref.read(sessionProvider(widget.sessionId)).valueOrNull?.exitEnabled ==
            true;
    final picked = await showModalBottomSheet<ScanMode>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (_) => _ModeSheet(
          enabled: enabled,
          current: _exitMode ? ScanMode.exit : ref.read(scanModeProvider)),
    );
    if (!mounted) return;
    setState(() {
      _choosingMode = false;
      if (picked != null) {
        _switchDirection(picked == ScanMode.exit, fromMenu: true);
      }
    });
    if (picked != null && !_exitMode)
      ref.read(scanModeProvider.notifier).set(picked);
  }

  static String modeName(AppLocalizations l, ScanMode m) => switch (m) {
        ScanMode.exit => l.exitMode,
        ScanMode.instant => l.scanModeInstant,
        ScanMode.confirm => l.scanModeConfirm,
        ScanMode.checkOnly => l.scanModeCheckOnly,
      };

  static final _bigButton = FilledButton.styleFrom(
    minimumSize: const Size(148, 64),
  );

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    final device = ref.watch(deviceProvider);
    final session = ref.watch(sessionProvider(widget.sessionId)).valueOrNull;
    final status = ref.watch(scanStatusProvider(widget.sessionId)).valueOrNull;
    final mode = _exitMode ? ScanMode.exit : ref.watch(scanModeProvider);
    final surface = Theme.of(context).colorScheme.surface;
    ref.listen<bool>(deviceProvider.select((d) => d?.passClosed ?? false),
        (_, closed) {
      _deviceClosed = closed;
      _syncActive();
    });
    // Outside the demo the server controls names. An offline result also
    // loses its name when the copy that supplied it erases names.
    final demoData = ref.watch(dataSourceProvider) == DataSource.demo;
    final namesRevision =
        ref.watch(guestNamesRevisionProvider(widget.sessionId));
    if (_closed) {
      return Scaffold(
        appBar: AppBar(title: Text(session?.name ?? l.scanTitle)),
        body: const _PassClosedView(),
      );
    }
    final guestsOpen = guestListVisible(device);
    final now = ref.watch(clockProvider)();
    final last = _last;
    final showLast = !_exitMode &&
        last != null &&
        now.difference(last.at) < LastAdmission.window;

    // A yellow result must be answered with its buttons: back does not leave.
    final mustDecide =
        _result?.verdict == ScanVerdict.needsDecision && !_resultCheckOnly;
    if (status != null) {
      _unsynced = status.unsynced;
      _unreadable = status.unreadable;
    }
    final kept = _unsynced + _unreadable;
    return PopScope(
      canPop: !mustDecide && kept == 0,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop && !mustDecide && kept > 0) unawaited(_confirmLeave());
      },
      child: Scaffold(
        appBar: AppBar(
          title: Text(session?.name ?? l.scanTitle),
          actions: [
            if (guestsOpen)
              IconButton(
                tooltip: l.openGuests,
                icon: const Icon(Icons.people),
                onPressed: () =>
                    context.push('/session/${widget.sessionId}/guests'),
              ),
            if (device?.canSeeSummary ?? false)
              IconButton(
                tooltip: l.conflictsTitle,
                icon: const Icon(Icons.warning_amber_rounded),
                onPressed: () =>
                    context.push('/session/${widget.sessionId}/conflicts'),
              ),
            if (device?.canSeeSummary ?? false)
              IconButton(
                tooltip: l.openSummary,
                icon: const Icon(Icons.bar_chart),
                onPressed: () =>
                    context.push('/session/${widget.sessionId}/summary'),
              ),
          ],
        ),
        body: Stack(
          children: [
            // Portrait: the camera takes what the strips leave. Landscape
            // (a phone on its side, a tablet): the strips and buttons move to
            // a side panel and the camera keeps the whole height.
            LayoutBuilder(
              builder: (context, box) {
                final landscape = box.maxWidth > box.maxHeight;
                final top = <Widget>[
                  if (session?.exitEnabled == true || _exitMode)
                    Material(
                        color: surface,
                        child: Padding(
                          padding: const EdgeInsets.fromLTRB(12, 4, 12, 4),
                          child: Column(children: [
                            Row(children: [
                              for (final exiting in [false, true])
                                Expanded(
                                    child: Padding(
                                  padding:
                                      const EdgeInsets.symmetric(horizontal: 3),
                                  child: ChoiceChip(
                                    key: ValueKey(exiting
                                        ? 'direction-exit'
                                        : 'direction-entry'),
                                    selected: exiting
                                        ? _exitMode
                                        : mode != ScanMode.checkOnly &&
                                            !_exitMode,
                                    showCheckmark: true,
                                    label: Center(
                                        child: Text(
                                            exiting ? l.exitMode : l.entryMode,
                                            style: const TextStyle(
                                                fontWeight: FontWeight.bold))),
                                    onSelected: _busy
                                        ? null
                                        : (_) => _chooseDirection(exiting),
                                  ),
                                )),
                            ]),
                            Text(l.uniqueEntriesHint,
                                textAlign: TextAlign.center,
                                style: Theme.of(context).textTheme.bodySmall),
                          ]),
                        )),
                  if (status != null && status.visits.isNotEmpty)
                    Material(
                        color: surface,
                        child: Padding(
                            padding: const EdgeInsets.symmetric(
                                horizontal: 10, vertical: 3),
                            child: Wrap(
                                alignment: WrapAlignment.center,
                                spacing: 14,
                                runSpacing: 3,
                                children: [
                                  for (final item in {
                                    VisitStatus.inside: l.guestInside,
                                    if (session?.exitEnabled == true ||
                                        (status.visits[VisitStatus.exited] ??
                                                0) >
                                            0)
                                      VisitStatus.exited: l.guestExited,
                                    VisitStatus.notEntered: l.guestNotEntered,
                                    VisitStatus.refunded: l.guestRefunded,
                                    if ((status.visits[VisitStatus.cancelled] ??
                                            0) >
                                        0)
                                      VisitStatus.cancelled: l.guestCancelled,
                                  }.entries)
                                    Text(
                                        '${item.value} · ${status.visits[item.key] ?? 0}',
                                        style: Theme.of(context)
                                            .textTheme
                                            .labelLarge),
                                ]))),
                  if (status != null)
                    Material(
                      color: surface,
                      child: _StatusBar(
                          status: status,
                          onSync: _syncNow,
                          onShowNotAccepted: _showNotAccepted),
                    ),
                  if (_notice != null)
                    Material(
                      color: Tokens.resultYellow,
                      child: _NoticeStrip(
                          notice: _notice!,
                          onDismiss: () => setState(() => _notice = null)),
                    ),
                  if (_exitMode && status?.connection == LinkState.offline)
                    Material(
                        color: Tokens.resultYellow,
                        child: Padding(
                            padding: const EdgeInsets.all(8),
                            child: Center(
                                child: Text(l.exitOnline,
                                    textAlign: TextAlign.center,
                                    style: const TextStyle(
                                        color: Colors.black,
                                        fontWeight: FontWeight.bold))))),
                  if (mode == ScanMode.checkOnly) const _CheckOnlyStrip(),
                ];
                final preview = _cameraError == null
                    ? ColoredBox(
                        color: Colors.black,
                        child: SizedBox.expand(
                          child: ExcludeSemantics(
                              child: _engine.buildPreview(context)),
                        ),
                      )
                    : _CameraProblem(
                        error: _cameraError!,
                        canOpenSettings: _settings.available,
                        onOpenSettings: _settings.open,
                        onRetry: () => _cameraCall(_startIfVisible),
                      );
                final camera = Stack(fit: StackFit.expand, children: [
                  preview,
                  if (_offerRestart && _cameraError == null && !_busy)
                    PositionedDirectional(
                      bottom: 8,
                      end: 8,
                      child: IconButton.filledTonal(
                        key: const ValueKey('restart-preview'),
                        tooltip: l.scanCameraRetry,
                        icon: const Icon(Icons.restart_alt),
                        onPressed: _restarting ? null : _restartPreview,
                      ),
                    ),
                  if (session != null &&
                      !session.isCancelled &&
                      _cameraError == null)
                    PositionedDirectional(
                      top: 0,
                      start: 0,
                      end: 0,
                      child: EntryHelp(session: session),
                    ),
                  if (_active == true &&
                      _cameraError == null &&
                      (_submitting || (!_busy &&
                          (_checkingHint != null || _heldHint != null ||
                              (_ready && mode == ScanMode.instant && !_offerRestart)))))
                    PositionedDirectional(
                      start: 8,
                      end: 8,
                      bottom: 12,
                      child: IgnorePointer(
                        child: Center(
                          child: Material(
                            color: const Color(0xED142942),
                            borderRadius: BorderRadius.circular(20),
                            child: Padding(
                              padding: const EdgeInsets.symmetric(
                                  horizontal: 16, vertical: 8),
                              child: Text(
                                  _submitting || _checkingHint != null
                                      ? l.scanCheckingTicket
                                      : _heldHint != null
                                          ? (_filter.restartHeld
                                              ? l.scanRestartHeld
                                              : _filter.directionHeld
                                                  ? l.scanDirectionHeld
                                                  : l.scanRemoveTicket)
                                          : l.scanReadyNext,
                                  key: ValueKey(_submitting || _checkingHint != null
                                      ? 'checking-ticket'
                                      : _heldHint != null ? 'held-ticket' : 'ready-next'),
                                  textAlign: TextAlign.center,
                                  style: const TextStyle(
                                      color: Colors.white,
                                      fontWeight: FontWeight.w600)),
                            ),
                          ),
                        ),
                      ),
                    ),
                ]);
                final bottom = <Widget>[
                  if (showLast)
                    Material(
                      color: surface,
                      child: _LastAdmissionStrip(label: last.label),
                    ),
                  Material(
                    color: surface,
                    child: SafeArea(
                      top: false,
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Padding(
                            padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
                            child: Wrap(
                              alignment: WrapAlignment.center,
                              spacing: 12,
                              runSpacing: 8,
                              children: [
                                FilledButton.icon(
                                  key: const ValueKey('manual-entry'),
                                  style: _bigButton,
                                  // Disabled while a request or a result is
                                  // open, so a typed code is never dropped.
                                  onPressed:
                                      _busy ? null : () => _manualEntry(),
                                  icon: const Icon(Icons.keyboard),
                                  label: Text(l.scanManualButton),
                                ),
                                ValueListenableBuilder<TorchStatus>(
                                  valueListenable: _engine.torchStatus,
                                  builder: (context, t, _) =>
                                      t == TorchStatus.unavailable
                                          ? const SizedBox.shrink()
                                          : FilledButton.tonalIcon(
                                              key: const ValueKey('torch'),
                                              style: _bigButton,
                                              onPressed: _toggleTorch,
                                              icon: Icon(t == TorchStatus.on
                                                  ? Icons.flashlight_off
                                                  : Icons.flashlight_on),
                                              label: Text(l.scanTorch),
                                            ),
                                ),
                                OutlinedButton.icon(
                                  key: const ValueKey('mode-button'),
                                  style: _bigButton,
                                  onPressed: _busy ? null : _pickMode,
                                  icon: const Icon(Icons.tune),
                                  label:
                                      Text(l.scanModeButton(modeName(l, mode))),
                                ),
                              ],
                            ),
                          ),
                          if (ref.watch(demoModeProvider))
                            DemoPanel(
                                sessionId: widget.sessionId,
                                onCode: (c) => _submit(c, typed: true)),
                        ],
                      ),
                    ),
                  ),
                ];
                if (landscape) {
                  final panelWidth = (box.maxWidth * 0.4).clamp(300.0, 420.0);
                  return Row(
                    children: [
                      Expanded(child: camera),
                      SizedBox(
                        key: const ValueKey('scan-side-panel'),
                        width: panelWidth,
                        child: Material(
                          color: surface,
                          child: SafeArea(
                            left: false,
                            child: SingleChildScrollView(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.stretch,
                                children: [...top, ...bottom],
                              ),
                            ),
                          ),
                        ),
                      ),
                    ],
                  );
                }
                // Scrolls only when text is so large that the controls do not
                // fit; otherwise the camera area takes what is left.
                return SingleChildScrollView(
                  child: ConstrainedBox(
                    constraints: BoxConstraints(minHeight: box.maxHeight),
                    child: IntrinsicHeight(
                      child: Column(
                        children: [
                          ...top,
                          // Keep the scanner mounted across direction changes.
                          Expanded(
                              key: const ValueKey('camera-column-slot'),
                              child: ConstrainedBox(
                                  constraints: BoxConstraints(
                                      minHeight: box.maxHeight * 0.36),
                                  child: camera)),
                          ...bottom,
                        ],
                      ),
                    ),
                  ),
                );
              },
            ),
            if (_multipleCodes)
              Positioned.fill(
                child: Material(
                  color: Colors.black54,
                  child: Center(
                      child: SingleChildScrollView(
                    padding: const EdgeInsets.all(20),
                    child: Card(
                      color: Tokens.resultYellow,
                      child: Padding(
                          padding: const EdgeInsets.all(20),
                          child:
                              Column(mainAxisSize: MainAxisSize.min, children: [
                            const Icon(Icons.qr_code_scanner,
                                size: 44, color: Colors.black),
                            const SizedBox(height: 12),
                            Semantics(
                                liveRegion: true,
                                child: Text(l.multipleCodes,
                                    textAlign: TextAlign.center,
                                    style: const TextStyle(
                                        fontSize: 20,
                                        fontWeight: FontWeight.w700,
                                        color: Colors.black))),
                            const SizedBox(height: 16),
                            FilledButton(
                                key: const ValueKey('retry-single-code'),
                                style: FilledButton.styleFrom(
                                    backgroundColor: Colors.black,
                                    foregroundColor: Colors.white,
                                    minimumSize: const Size(160, 56)),
                                onPressed: () =>
                                    setState(() => _multipleCodes = false),
                                child: Text(l.retry)),
                          ])),
                    ),
                  )),
                ),
              ),
            if (_result != null)
              Positioned.fill(
                child: ScanResultView(
                  key: ObjectKey(_result),
                  result: _result!, exitMode: _exitMode,
                  onDismiss: _dismissResult,
                  onDecide: _decide,
                  canSeeGuestName:
                      (!demoData || (device?.canSeeGuestNames ?? false)) &&
                          (!_resultFromCopy ||
                              namesRevision == _resultNamesRevision),
                  // Only instant mode closes by itself; check only keeps
                  // every result, green included, until the controller taps.
                  autoClose: mode == ScanMode.instant && !_resultCheckOnly,
                  checkOnly: _resultCheckOnly,
                  venueTimezone: session?.venueTimezone ?? '',
                ),
              ),
            if (_notConfirmed)
              Positioned.fill(
                child: ScanNotConfirmedView(
                  exitMode: _exitMode,
                  key: const ValueKey('scan-not-confirmed'),
                  onDismiss: () => setState(() => _notConfirmed = false),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

/// The scanner's pass is closed: nothing can be scanned or typed.
class _PassClosedView extends StatelessWidget {
  const _PassClosedView();

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    final text = Theme.of(context).textTheme;
    return Center(
      key: const ValueKey('pass-closed'),
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(Icons.lock_outline, size: 96),
            const SizedBox(height: 16),
            Text(l.passClosedTitle,
                textAlign: TextAlign.center,
                style:
                    text.headlineMedium?.copyWith(fontWeight: FontWeight.w900)),
            const SizedBox(height: 12),
            Text(l.passClosedBody,
                textAlign: TextAlign.center, style: text.titleMedium),
            // Scans the server did not accept keep the pass's connection
            // until the person has seen and deleted them.
            const SizedBox(height: 16),
            const NotAcceptedLink(),
          ],
        ),
      ),
    );
  }
}

class _LastAdmissionStrip extends StatelessWidget {
  const _LastAdmissionStrip({required this.label});
  final String label;

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    return Padding(
      key: const ValueKey('last-admission'),
      padding: const EdgeInsetsDirectional.fromSTEB(16, 4, 8, 0),
      child: Text(l.undoLast(label),
          style: Theme.of(context).textTheme.titleMedium),
    );
  }
}

/// The server answered a scan differently from what this phone decided.
class _NoticeStrip extends StatelessWidget {
  const _NoticeStrip({required this.notice, required this.onDismiss});
  final SyncNotice notice;
  final VoidCallback onDismiss;

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    final ticket = notice.ticketNumber ?? notice.code;
    final String text;
    if (notice.saveFailed) {
      text = l.scanNotSavedNotice;
    } else if (notice.undoRefused) {
      text = l.syncNoticeUndoRefused(ticket);
    } else if (notice.phoneAdmitted && !notice.serverAdmitted) {
      final reason = ScanResultView.reasonFor(
          context,
          l,
          ScanResult(
              verdict: ScanVerdict.refused,
              reason: ScanAnswer.reasonOf(notice.serverReason)));
      text = l.syncNoticeRefused(ticket, reason);
    } else if (!notice.phoneAdmitted && notice.serverAdmitted) {
      text = l.syncNoticeAdmittedByServer(ticket);
    } else {
      text = l.syncNoticeConflict(ticket);
    }
    return Padding(
      key: const ValueKey('sync-notice'),
      padding: const EdgeInsetsDirectional.fromSTEB(16, 6, 8, 6),
      child: Row(
        children: [
          const Icon(Icons.sync_problem, color: Tokens.onResultDark),
          const SizedBox(width: 8),
          Expanded(
            child: Text(text,
                style: Theme.of(context).textTheme.titleMedium?.copyWith(
                    color: Tokens.onResultDark, fontWeight: FontWeight.w700)),
          ),
          TextButton(
            key: const ValueKey('sync-notice-ok'),
            onPressed: onDismiss,
            child: Text(l.syncNoticeOk,
                style: const TextStyle(color: Tokens.onResultDark)),
          ),
        ],
      ),
    );
  }
}

/// Always visible in "check only" mode, so nobody forgets that nothing is
/// being marked.
class _CheckOnlyStrip extends StatelessWidget {
  const _CheckOnlyStrip();

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    return Container(
      key: const ValueKey('check-only-strip'),
      color: Tokens.resultYellow,
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
      child: Row(
        children: [
          const Icon(Icons.visibility, color: Tokens.onResultDark),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              l.checkOnlyBanner,
              style: Theme.of(context).textTheme.titleMedium?.copyWith(
                  color: Tokens.onResultDark, fontWeight: FontWeight.w800),
            ),
          ),
        ],
      ),
    );
  }
}

class _CameraProblem extends StatelessWidget {
  const _CameraProblem({
    required this.error,
    required this.canOpenSettings,
    required this.onOpenSettings,
    required this.onRetry,
  });
  final String error;
  final bool canOpenSettings;
  final VoidCallback onOpenSettings;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    final text = Theme.of(context).textTheme;
    final denied = error == 'permissionDenied';
    return Container(
      key: const ValueKey('camera-problem'),
      color: Theme.of(context).colorScheme.surfaceContainerHighest,
      width: double.infinity,
      child: Center(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(16),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(Icons.no_photography, size: 56),
              const SizedBox(height: 8),
              Text(l.scanCameraErrorTitle,
                  textAlign: TextAlign.center,
                  style:
                      text.titleLarge?.copyWith(fontWeight: FontWeight.w800)),
              const SizedBox(height: 8),
              Text(
                denied ? l.scanCameraDenied : l.scanCameraFailed,
                textAlign: TextAlign.center,
                style: text.bodyLarge,
              ),
              // The technical code is secondary: never the sentence itself.
              const SizedBox(height: 8),
              Text(
                error,
                key: const ValueKey('camera-error-code'),
                textAlign: TextAlign.center,
                style: text.bodySmall?.copyWith(
                    color: Theme.of(context).colorScheme.onSurfaceVariant),
              ),
              const SizedBox(height: 16),
              Wrap(
                alignment: WrapAlignment.center,
                spacing: 12,
                runSpacing: 8,
                children: [
                  if (denied && canOpenSettings)
                    FilledButton.icon(
                      key: const ValueKey('open-settings'),
                      style: FilledButton.styleFrom(
                          minimumSize: const Size(148, 64)),
                      onPressed: onOpenSettings,
                      icon: const Icon(Icons.settings),
                      label: Text(l.scanOpenSettings),
                    ),
                  OutlinedButton.icon(
                    key: const ValueKey('camera-retry'),
                    style: OutlinedButton.styleFrom(
                        minimumSize: const Size(148, 64)),
                    onPressed: onRetry,
                    icon: const Icon(Icons.refresh),
                    label: Text(l.scanCameraRetry),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _ManualEntrySheet extends StatefulWidget {
  const _ManualEntrySheet({this.initial = ''});
  final String initial;

  @override
  State<_ManualEntrySheet> createState() => _ManualEntrySheetState();
}

class _ManualEntrySheetState extends State<_ManualEntrySheet> {
  late final _controller = TextEditingController(text: widget.initial);

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _done() => Navigator.of(context).pop(_controller.text.trim());

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    return Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(16),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(l.scanManualTitle,
                style: Theme.of(context)
                    .textTheme
                    .titleLarge
                    ?.copyWith(fontWeight: FontWeight.w800)),
            const SizedBox(height: 12),
            TextField(
              key: const ValueKey('manual-field'),
              controller: _controller,
              autofocus: true,
              textInputAction: TextInputAction.done,
              onSubmitted: (_) => _done(),
              decoration: InputDecoration(
                labelText: l.scanManualField,
                border: const OutlineInputBorder(),
              ),
            ),
            const SizedBox(height: 12),
            FilledButton.icon(
              key: const ValueKey('manual-submit'),
              style: FilledButton.styleFrom(minimumSize: const Size(148, 64)),
              onPressed: _done,
              icon: const Icon(Icons.check),
              label: Text(l.scanManualSubmit),
            ),
          ],
        ),
      ),
    );
  }
}

class _ModeSheet extends StatelessWidget {
  const _ModeSheet({required this.current, required this.enabled});
  final bool enabled;
  final ScanMode current;

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    final items = [
      if (enabled) (ScanMode.exit, Icons.logout, l.exitMode, l.exitHint),
      (ScanMode.instant, Icons.bolt, l.scanModeInstant, l.scanModeInstantHint),
      (
        ScanMode.confirm,
        Icons.touch_app,
        l.scanModeConfirm,
        l.scanModeConfirmHint
      ),
      (
        ScanMode.checkOnly,
        Icons.visibility,
        l.scanModeCheckOnly,
        l.scanModeCheckOnlyHint
      ),
    ];
    return SingleChildScrollView(
      padding: const EdgeInsets.symmetric(vertical: 16),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: Text(l.scanModeTitle,
                style: Theme.of(context)
                    .textTheme
                    .titleLarge
                    ?.copyWith(fontWeight: FontWeight.w800)),
          ),
          for (final (mode, icon, title, hint) in items)
            ListTile(
              key: ValueKey('mode-${mode.name}'),
              minVerticalPadding: 12,
              selected: mode == current,
              leading: Icon(icon),
              title: Text(title),
              subtitle: Text(hint),
              trailing: mode == current ? const Icon(Icons.check) : null,
              onTap: () => Navigator.of(context).pop(mode),
            ),
        ],
      ),
    );
  }
}

class _StatusBar extends StatelessWidget {
  const _StatusBar(
      {required this.status,
      required this.onSync,
      required this.onShowNotAccepted});
  final ScanStatus status;
  final VoidCallback onSync;
  final VoidCallback onShowNotAccepted;

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    final text = Theme.of(context).textTheme;
    final offline = status.connection == LinkState.offline;
    final (label, icon, color) = switch (status.connection) {
      LinkState.online => (l.connOnline, Icons.cloud_done, Tokens.resultGreen),
      LinkState.offline => (l.connOffline, Icons.cloud_off, Tokens.resultRed),
      LinkState.syncing => (
          l.connSyncing,
          Icons.sync,
          Theme.of(context).colorScheme.primary
        ),
    };
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (offline)
          Semantics(
            liveRegion: true,
            container: true,
            child: Container(
              key: const ValueKey('offline-banner'),
              color: Tokens.resultRed,
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
              child: Row(
                children: [
                  const Icon(Icons.cloud_off, color: Colors.white),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      status.offlineSince == null
                          ? l.connOffline
                          : l.offlineSince(
                              formatTime(context, status.offlineSince!)),
                      style: text.titleLarge?.copyWith(
                          color: Colors.white, fontWeight: FontWeight.w800),
                    ),
                  ),
                ],
              ),
            ),
          ),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 4, 16, 0),
          child: Wrap(
            spacing: 16,
            runSpacing: 4,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              Text(
                l.scanEnteredOfTotal(status.entered, status.total),
                style: text.titleLarge?.copyWith(fontWeight: FontWeight.w700),
              ),
              if (!offline)
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(icon, color: color, size: 20),
                    const SizedBox(width: 4),
                    Text(label),
                  ],
                ),
              Text(l.unsyncedScans(status.unsynced),
                  key: const ValueKey('unsynced')),
              if (status.unsynced > 0)
                OutlinedButton.icon(
                  style: OutlinedButton.styleFrom(minimumSize: Tokens.minTouch),
                  onPressed: onSync,
                  icon: const Icon(Icons.cloud_upload),
                  label: Text(l.syncNow),
                ),
            ],
          ),
        ),
        if (status.setAside > 0)
          Semantics(
            liveRegion: true,
            container: true,
            child: Container(
              key: const ValueKey('set-aside'),
              color: Tokens.resultYellow,
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
              margin: const EdgeInsets.only(top: 4),
              child: Row(
                children: [
                  const Icon(Icons.report_problem, color: Tokens.onResultDark),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(l.setAsideNotice(status.setAside),
                        style: text.titleMedium?.copyWith(
                            color: Tokens.onResultDark,
                            fontWeight: FontWeight.w700)),
                  ),
                ],
              ),
            ),
          ),
        if (status.notAccepted > 0)
          Semantics(
            liveRegion: true,
            container: true,
            child: Container(
              key: const ValueKey('not-accepted'),
              color: Tokens.resultYellow,
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
              margin: const EdgeInsets.only(top: 4),
              child: Row(
                children: [
                  const Icon(Icons.report_problem, color: Tokens.onResultDark),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(l.notAcceptedNotice(status.notAccepted),
                        style: text.titleMedium?.copyWith(
                            color: Tokens.onResultDark,
                            fontWeight: FontWeight.w700)),
                  ),
                  TextButton(
                    key: const ValueKey('not-accepted-open'),
                    style: TextButton.styleFrom(
                        minimumSize: Tokens.minTouch,
                        foregroundColor: Tokens.onResultDark),
                    onPressed: onShowNotAccepted,
                    child: Text(l.notAcceptedShow),
                  ),
                ],
              ),
            ),
          ),
        if (!status.offlineOff && (status.copyExpired || status.clockUntrusted))
          Semantics(
            liveRegion: true,
            container: true,
            child: Container(
              color: Tokens.resultYellow,
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
              margin: const EdgeInsets.only(top: 4),
              child: Row(
                children: [
                  const Icon(Icons.warning_amber, color: Tokens.onResultDark),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        if (status.copyExpired)
                          Text(l.scanCopyExpired,
                              style:
                                  const TextStyle(color: Tokens.onResultDark),
                              key: const ValueKey('scan-copy-expired')),
                        if (status.clockUntrusted)
                          Text(l.scanClockUntrusted,
                              style:
                                  const TextStyle(color: Tokens.onResultDark),
                              key: const ValueKey('scan-clock-untrusted')),
                      ],
                    ),
                  ),
                  TextButton(
                    key: const ValueKey('scan-refresh-copy'),
                    style: TextButton.styleFrom(
                        minimumSize: Tokens.minTouch,
                        foregroundColor: Tokens.onResultDark),
                    onPressed: onSync,
                    child: Text(l.scanRefreshCopy),
                  ),
                ],
              ),
            ),
          ),
        if (status.offlineOff)
          Semantics(
            liveRegion: true,
            container: true,
            child: Container(
              key: const ValueKey('offline-off'),
              color: Tokens.resultYellow,
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
              margin: const EdgeInsets.only(top: 4),
              child: Row(
                children: [
                  const Icon(Icons.cloud_off, color: Tokens.onResultDark),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(l.offlineOffBackup,
                        style: text.titleMedium?.copyWith(
                            color: Tokens.onResultDark,
                            fontWeight: FontWeight.w700)),
                  ),
                ],
              ),
            ),
          ),
      ],
    );
  }
}
