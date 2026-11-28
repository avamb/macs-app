import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../data/providers.dart';
import '../../domain/models.dart';
import '../../l10n/app_localizations.dart';
import '../../theme/app_theme.dart';
import 'scan_result_view.dart';

class ScanScreen extends ConsumerStatefulWidget {
  const ScanScreen({super.key, required this.sessionId});
  final String sessionId;

  @override
  ConsumerState<ScanScreen> createState() => _ScanScreenState();
}

class _ScanScreenState extends ConsumerState<ScanScreen> {
  ScanResult? _result;

  Future<void> _submit(String code) async {
    final r = await ref.read(scanRepositoryProvider).submit(widget.sessionId, code);
    ref.invalidate(scanStatusProvider(widget.sessionId));
    if (!mounted) return;
    setState(() => _result = r);
  }

  /// Stand-in for the camera: picks a ticket that gives the wanted verdict.
  Future<void> _demo(bool Function(Guest) pick) async {
    final guests = await ref.read(guestsRepositoryProvider).list(widget.sessionId);
    final g = guests.where(pick).firstOrNull;
    await _submit(g?.code ?? '0000000000000');
  }

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    final device = ref.watch(deviceProvider);
    final session = ref.watch(sessionProvider(widget.sessionId)).valueOrNull;
    final status = ref.watch(scanStatusProvider(widget.sessionId)).valueOrNull;

    return Scaffold(
      appBar: AppBar(
        title: Text(session?.name ?? l.scanTitle),
        actions: [
          if (device?.canSeeGuests ?? false)
            IconButton(
              tooltip: l.openGuests,
              icon: const Icon(Icons.people),
              onPressed: () => context.push('/session/${widget.sessionId}/guests'),
            ),
          if (device?.canSeeSummary ?? false)
            IconButton(
              tooltip: l.openSummary,
              icon: const Icon(Icons.bar_chart),
              onPressed: () => context.push('/session/${widget.sessionId}/summary'),
            ),
        ],
      ),
      body: Stack(
        children: [
          Column(
            children: [
              if (status != null) _StatusBar(status: status),
              Expanded(
                child: Container(
                  margin: const EdgeInsets.all(16),
                  padding: const EdgeInsets.all(24),
                  decoration: BoxDecoration(
                    color: Theme.of(context).colorScheme.surfaceContainerHighest,
                    borderRadius: BorderRadius.circular(16),
                  ),
                  child: Center(
                    child: SingleChildScrollView(
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          const Icon(Icons.qr_code_scanner, size: 72),
                          const SizedBox(height: 12),
                          Text(l.scanCameraPlaceholder, textAlign: TextAlign.center),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
              SafeArea(
                top: false,
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(l.demoSectionTitle,
                          style: Theme.of(context).textTheme.labelLarge),
                      const SizedBox(height: 8),
                      Wrap(
                        spacing: 8,
                        runSpacing: 8,
                        children: [
                          OutlinedButton(
                            onPressed: () => _demo((g) =>
                                !g.entered &&
                                !g.vip &&
                                g.status == GuestStatus.valid),
                            child: Text(l.demoValid),
                          ),
                          OutlinedButton(
                            onPressed: () => _demo((g) =>
                                !g.entered &&
                                g.vip &&
                                g.status == GuestStatus.valid),
                            child: Text(l.demoVip),
                          ),
                          OutlinedButton(
                            onPressed: () => _demo((g) => g.entered),
                            child: Text(l.demoUsed),
                          ),
                          OutlinedButton(
                            onPressed: () => _submit('0000000000000'),
                            child: Text(l.demoInvalid),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ),
          if (_result != null)
            Positioned.fill(
              child: ScanResultView(
                result: _result!,
                onDismiss: () => setState(() => _result = null),
              ),
            ),
        ],
      ),
    );
  }
}

class _StatusBar extends StatelessWidget {
  const _StatusBar({required this.status});
  final ScanStatus status;

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    final (label, icon, color) = switch (status.connection) {
      LinkState.online => (l.connOnline, Icons.cloud_done, Tokens.resultGreen),
      LinkState.offline => (l.connOffline, Icons.cloud_off, Tokens.resultRed),
      LinkState.syncing => (l.connSyncing, Icons.sync, Theme.of(context).colorScheme.primary),
    };
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 4, 16, 0),
      child: Wrap(
        spacing: 16,
        runSpacing: 4,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          Text(
            l.scanEnteredOfTotal(status.entered, status.total),
            style: Theme.of(context)
                .textTheme
                .titleLarge
                ?.copyWith(fontWeight: FontWeight.w700),
          ),
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(icon, color: color, size: 20),
              const SizedBox(width: 4),
              Text(label),
            ],
          ),
          Text(l.unsyncedScans(status.unsynced)),
        ],
      ),
    );
  }
}
