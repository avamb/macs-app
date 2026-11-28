import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../data/providers.dart';
import '../../domain/models.dart';
import '../../l10n/app_localizations.dart';
import '../../theme/app_theme.dart';
import '../../util/format.dart';
import 'demo_panel.dart';
import 'scan_result_view.dart';

class ScanScreen extends ConsumerStatefulWidget {
  const ScanScreen({super.key, required this.sessionId});
  final String sessionId;

  @override
  ConsumerState<ScanScreen> createState() => _ScanScreenState();
}

class _ScanScreenState extends ConsumerState<ScanScreen> {
  ScanResult? _result;
  bool _deciding = false;

  Future<void> _submit(String code) async {
    final ScanResult r;
    try {
      r = await ref.read(scanRepositoryProvider).submit(widget.sessionId, code);
    } catch (_) {
      if (!mounted) return;
      _showFailure();
      return;
    }
    if (!mounted) return;
    ref.invalidate(scanStatusProvider(widget.sessionId));
    setState(() => _result = r);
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
    } catch (_) {
      if (!mounted) return;
      _showFailure();
      return;
    } finally {
      _deciding = false;
    }
    if (!mounted) return;
    ref.invalidate(scanStatusProvider(widget.sessionId));
    setState(() => _result = null);
  }

  void _showFailure() {
    final l = AppLocalizations.of(context);
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text(l.loadError)));
  }

  Future<void> _syncNow() async {
    await ref.read(scanRepositoryProvider).syncNow();
    ref.invalidate(scanStatusProvider(widget.sessionId));
  }

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    final device = ref.watch(deviceProvider);
    final session = ref.watch(sessionProvider(widget.sessionId)).valueOrNull;
    final status = ref.watch(scanStatusProvider(widget.sessionId)).valueOrNull;

    // A yellow result must be answered with its buttons: back does not leave.
    return PopScope(
      canPop: _result?.verdict != ScanVerdict.needsDecision,
      child: Scaffold(
        appBar: AppBar(
          title: Text(session?.name ?? l.scanTitle),
          actions: [
            if (device?.canSeeGuests ?? false)
              IconButton(
                tooltip: l.openGuests,
                icon: const Icon(Icons.people),
                onPressed: () =>
                    context.push('/session/${widget.sessionId}/guests'),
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
            LayoutBuilder(
                builder: (context, box) => SingleChildScrollView(
                    child: ConstrainedBox(
                        constraints: BoxConstraints(minHeight: box.maxHeight),
                        child: IntrinsicHeight(
                            child: Column(
                          children: [
                            if (status != null)
                              _StatusBar(status: status, onSync: _syncNow),
                            Expanded(
                              child: Container(
                                margin: const EdgeInsets.all(16),
                                padding: const EdgeInsets.all(24),
                                decoration: BoxDecoration(
                                  color: Theme.of(context)
                                      .colorScheme
                                      .surfaceContainerHighest,
                                  borderRadius: BorderRadius.circular(16),
                                ),
                                child: Center(
                                  child: SingleChildScrollView(
                                    child: Column(
                                      mainAxisSize: MainAxisSize.min,
                                      children: [
                                        const Icon(Icons.qr_code_scanner,
                                            size: 72),
                                        const SizedBox(height: 12),
                                        Text(l.scanCameraPlaceholder,
                                            textAlign: TextAlign.center),
                                      ],
                                    ),
                                  ),
                                ),
                              ),
                            ),
                            if (ref.watch(demoModeProvider))
                              DemoPanel(
                                  sessionId: widget.sessionId, onCode: _submit),
                          ],
                        ))))),
            if (_result != null)
              Positioned.fill(
                child: ScanResultView(
                  key: ObjectKey(_result),
                  result: _result!,
                  onDismiss: () => setState(() => _result = null),
                  onDecide: _decide,
                  canSeeGuestName: device?.canSeeGuestNames ?? false,
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class _StatusBar extends StatelessWidget {
  const _StatusBar({required this.status, required this.onSync});
  final ScanStatus status;
  final VoidCallback onSync;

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
          Container(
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
                  onPressed: onSync,
                  icon: const Icon(Icons.cloud_upload),
                  label: Text(l.syncNow),
                ),
            ],
          ),
        ),
      ],
    );
  }
}
