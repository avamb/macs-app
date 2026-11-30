import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:wakelock_plus/wakelock_plus.dart';

import '../../l10n/app_localizations.dart';
import '../../theme/app_theme.dart';
import '../../scanner/mobile_scanner_engine.dart';
import '../../scanner/scan_engine.dart';
import '../../scanner/scan_logic.dart';

/// Engines that can be compared on this screen. A second package is added
/// here and in [createScanEngine] (flutter_zxing was tried and left out, see
/// the MA-2T report: its native-assets hook needs a host C++ compiler, which
/// breaks `flutter test`).
const scanEngineIds = [MobileScannerEngine.engineId];

ScanEngine createScanEngine(String id) => MobileScannerEngine();

/// Field test of the barcode-reading packages (demo builds only).
class ScanTestScreen extends StatefulWidget {
  const ScanTestScreen({
    super.key,
    this.engineFactory = createScanEngine,
    this.engineIds = scanEngineIds,
  });

  final ScanEngineFactory engineFactory;
  final List<String> engineIds;

  @override
  State<ScanTestScreen> createState() => _ScanTestScreenState();
}

class _ScanTestScreenState extends State<ScanTestScreen>
    with WidgetsBindingObserver {
  late String _engineId = widget.engineIds.first;
  ScanEngine? _engine;
  StreamSubscription<CodeRead>? _readsSub;
  StreamSubscription<String>? _errorsSub;
  final _suppressor = RepeatSuppressor();
  var _stats = ScanStats();
  final List<AcceptedRead> _last = [];
  DateTime _startedAt = DateTime.now();
  String? _error;
  bool _switching = false;

  /// Ticks once a second so the duration and reads-per-minute keep moving
  /// while no code is read.
  Timer? _ticker;
  final _statsTick = ValueNotifier<int>(0);

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _ticker = Timer.periodic(const Duration(seconds: 1), (_) {
      _statsTick.value++;
    });
    if (kIsWeb) return;
    unawaited(_wake(true));
    _engine = widget.engineFactory(_engineId);
    _listen();
  }

  /// Camera and screen wakelock go off in the background and come back on
  /// resume, so the scanner neither holds the camera nor keeps the screen on
  /// while the app is not in front.
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (kIsWeb) return;
    final e = _engine;
    switch (state) {
      case AppLifecycleState.resumed:
        unawaited(_wake(true));
        if (e != null) unawaited(_cameraCall(e.start));
      case AppLifecycleState.paused:
      case AppLifecycleState.inactive:
      case AppLifecycleState.hidden:
        unawaited(_wake(false));
        if (e != null) unawaited(_cameraCall(e.stop));
      case AppLifecycleState.detached:
        break;
    }
  }

  Future<void> _cameraCall(Future<void> Function() call) async {
    try {
      await call();
    } catch (e) {
      if (mounted) setState(() => _error = '$e');
    }
  }

  Future<void> _toggleTorch() async {
    final l = AppLocalizations.of(context);
    final messenger = ScaffoldMessenger.of(context);
    try {
      await _engine?.toggleTorch();
    } catch (e) {
      messenger.showSnackBar(
          SnackBar(content: Text(l.scanTestCameraError('$e'))));
    }
  }

  Future<void> _wake(bool on) async {
    try {
      await (on ? WakelockPlus.enable() : WakelockPlus.disable());
    } catch (_) {
      // No platform channel (tests, unsupported platform): the screen test
      // still works, the screen just may dim.
    }
  }

  void _listen() {
    final e = _engine!;
    _readsSub = e.reads.listen(_onRead);
    _errorsSub = e.errors.listen((m) {
      if (mounted) setState(() => _error = m);
    });
  }

  void _onRead(CodeRead r) {
    final value = normalizeCode(r.value);
    if (!_suppressor.accept(value, r.at)) {
      _stats.addSuppressed();
      return;
    }
    final cls = classifyRead(value, r.format);
    _stats.add(value, cls, r.at);
    HapticFeedback.vibrate();
    if (!mounted) return;
    setState(() {
      _last.insert(0, AcceptedRead(value, r.format, cls, r.at));
      if (_last.length > 5) _last.removeLast();
    });
  }

  Future<void> _closeEngine() async {
    await _readsSub?.cancel();
    await _errorsSub?.cancel();
    final e = _engine;
    _engine = null;
    await e?.dispose();
  }

  Future<void> _switchEngine(String id) async {
    if (id == _engineId || _switching) return;
    setState(() => _switching = true);
    await _closeEngine();
    if (!mounted) return;
    _engineId = id;
    _reset();
    _engine = widget.engineFactory(id);
    _listen();
    setState(() => _switching = false);
  }

  void _reset() {
    _suppressor.clear();
    _stats = ScanStats();
    _last.clear();
    _startedAt = DateTime.now();
    _error = null;
  }

  Future<void> _copyReport() async {
    final l = AppLocalizations.of(context);
    final messenger = ScaffoldMessenger.of(context);
    final text = buildScanReport(
      engine: _engineId,
      startedAt: _startedAt,
      duration: DateTime.now().difference(_startedAt),
      stats: _stats,
    );
    await Clipboard.setData(ClipboardData(text: text));
    messenger.showSnackBar(SnackBar(content: Text(l.scanTestReportCopied)));
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _ticker?.cancel();
    _statsTick.dispose();
    if (!kIsWeb) {
      unawaited(_wake(false));
      unawaited(_closeEngine());
    }
    super.dispose();
  }

  String _className(AppLocalizations l, ReadClass c) {
    switch (c) {
      case ReadClass.validEan13:
        return l.scanTestClassValid;
      case ReadClass.badChecksum:
        return l.scanTestClassBadChecksum;
      case ReadClass.truncated:
        return l.scanTestClassTruncated;
      case ReadClass.other:
        return l.scanTestClassOther;
    }
  }

  Color _classColor(ReadClass c) {
    switch (c) {
      case ReadClass.validEan13:
        return Colors.green.shade700;
      case ReadClass.badChecksum:
        return Colors.red.shade700;
      case ReadClass.truncated:
        return Colors.orange.shade800;
      case ReadClass.other:
        return Colors.blueGrey;
    }
  }

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    final text = Theme.of(context).textTheme;
    if (kIsWeb) {
      return Scaffold(
        appBar: AppBar(title: Text(l.scanTestTitle)),
        body: Center(
          child: Padding(
            padding: const EdgeInsets.all(24),
            child: Text(l.scanTestUnavailable, textAlign: TextAlign.center),
          ),
        ),
      );
    }
    return Scaffold(
      appBar: AppBar(title: Text(l.scanTestTitle)),
      body: Column(
        children: [
          if (widget.engineIds.length > 1)
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
              child: SegmentedButton<String>(
                segments: [
                  for (final id in widget.engineIds)
                    ButtonSegment(value: id, label: Text(id)),
                ],
                selected: {_engineId},
                onSelectionChanged: (s) => _switchEngine(s.first),
              ),
            ),
          Expanded(
            flex: 5,
            child: Padding(
              padding: const EdgeInsets.all(8),
              child: ClipRRect(
                borderRadius: BorderRadius.circular(12),
                child: _switching || _engine == null
                    ? const ColoredBox(
                        color: Colors.black,
                        child: Center(child: CircularProgressIndicator()))
                    : Stack(
                        fit: StackFit.expand,
                        children: [
                          _engine!.buildPreview(context),
                          if (_error != null)
                            Positioned(
                              left: 8,
                              right: 8,
                              bottom: 8,
                              child: ColoredBox(
                                color: Colors.black54,
                                child: Text(l.scanTestCameraError(_error!),
                                    style:
                                        const TextStyle(color: Colors.white)),
                              ),
                            ),
                        ],
                      ),
              ),
            ),
          ),
          ValueListenableBuilder<int>(
            valueListenable: _statsTick,
            builder: (context, _, __) {
              final elapsed = DateTime.now().difference(_startedAt);
              // Median and p95 of the read gaps are not shown yet, so they
              // print as a dash until there are two reads to measure.
              final median = _stats.medianIntervalMs;
              final p95 = _stats.p95IntervalMs;
              return Column(
                children: [
                  Text('${_stats.total}',
                      key: const Key('scantest-count'),
                      style: text.displayLarge
                          ?.copyWith(fontWeight: FontWeight.bold)),
                  Text(l.scanTestAccepted, style: text.labelLarge),
                  Text(
                    l.scanTestStats(
                      '${_stats.unique}',
                      _stats.readsPerMinute(elapsed).toStringAsFixed(1),
                      median == null ? '—' : '$median',
                      p95 == null ? '—' : '$p95',
                    ),
                    style: text.bodySmall,
                    textAlign: TextAlign.center,
                  ),
                ],
              );
            },
          ),
          Expanded(
            flex: 3,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 4, 16, 0),
                  child: Text(l.scanTestLast, style: text.titleSmall),
                ),
                Expanded(
                  child: _last.isEmpty
                      ? Center(child: Text(l.scanTestNothing))
                      : ListView(
                          children: [
                            for (final r in _last)
                              ListTile(
                                dense: true,
                                title: Text(r.value,
                                    style: const TextStyle(
                                        fontFeatures: [
                                          FontFeature.tabularFigures()
                                        ])),
                                trailing: Text(_className(l, r.readClass),
                                    style: TextStyle(
                                        color: _classColor(r.readClass),
                                        fontWeight: FontWeight.w600)),
                              ),
                          ],
                        ),
                ),
              ],
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(8, 0, 8, 12),
            child: Wrap(
              alignment: WrapAlignment.center,
              spacing: 8,
              runSpacing: 4,
              children: [
                OutlinedButton.icon(
                  style: OutlinedButton.styleFrom(minimumSize: Tokens.minTouch),
                  onPressed: () => setState(_reset),
                  icon: const Icon(Icons.restart_alt),
                  label: Text(l.scanTestReset),
                ),
                OutlinedButton.icon(
                  style: OutlinedButton.styleFrom(minimumSize: Tokens.minTouch),
                  onPressed: _toggleTorch,
                  icon: const Icon(Icons.flashlight_on),
                  label: Text(l.scanTestTorch),
                ),
                FilledButton.icon(
                  style: FilledButton.styleFrom(minimumSize: Tokens.minTouch),
                  onPressed: _copyReport,
                  icon: const Icon(Icons.copy),
                  label: Text(l.scanTestCopyReport),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
