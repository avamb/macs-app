import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../data/memory_repositories.dart';
import '../../data/providers.dart';
import '../../domain/models.dart';
import '../../l10n/app_localizations.dart';
import '../../theme/app_theme.dart';

/// Stand-in for the camera, only in a build made with `--dart-define=DEMO=true`:
/// a "no connection" switch and one button per verdict and per refusal reason.
class DemoPanel extends ConsumerWidget {
  const DemoPanel({super.key, required this.sessionId, required this.onCode});
  final String sessionId;
  final Future<void> Function(String code) onCode;

  Future<void> _pick(WidgetRef ref, bool Function(Guest) pick,
      {String? session}) async {
    final guests =
        await ref.read(guestsRepositoryProvider).list(session ?? sessionId);
    await onCode(guests.where(pick).firstOrNull?.code ?? '0000000000000');
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l = AppLocalizations.of(context);
    final store = ref.watch(memoryStoreProvider);
    final other = sessionId == 's2' ? 's1' : 's2';

    Widget button(String key, String label, VoidCallback onPressed) =>
        OutlinedButton(
          style: OutlinedButton.styleFrom(minimumSize: Tokens.minTouch),
          key: ValueKey(key),
          onPressed: onPressed,
          child: Text(label),
        );

    bool plain(Guest g) =>
        !g.entered && g.isActive && g.allowedGate == null && g.opensAt == null;

    return SafeArea(
      top: false,
      child: ConstrainedBox(
        constraints:
            BoxConstraints(maxHeight: MediaQuery.sizeOf(context).height * 0.4),
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(l.demoSectionTitle,
                  style: Theme.of(context).textTheme.labelLarge),
              StatefulBuilder(
                builder: (context, setState) => SwitchListTile(
                  key: const ValueKey('demo-offline'),
                  contentPadding: EdgeInsets.zero,
                  title: Text(l.demoOffline),
                  value: store.offline,
                  onChanged: (v) {
                    store.setOffline(v);
                    setState(() {});
                    ref.invalidate(scanStatusProvider(sessionId));
                  },
                ),
              ),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  button('demo-valid', l.demoValid,
                      () => _pick(ref, (g) => plain(g) && !g.vip)),
                  button('demo-vip', l.demoVip,
                      () => _pick(ref, (g) => plain(g) && g.vip)),
                  button('demo-used', l.demoUsed,
                      () => _pick(ref, (g) => g.entered)),
                  button(
                      'demo-refunded',
                      l.demoRefunded,
                      () =>
                          _pick(ref, (g) => g.status == GuestStatus.refunded)),
                  button(
                      'demo-cancelled',
                      l.demoCancelled,
                      () =>
                          _pick(ref, (g) => g.status == GuestStatus.cancelled)),
                  button('demo-wrong-session', l.demoWrongSession,
                      () => _pick(ref, (g) => true, session: other)),
                  button('demo-wrong-gate', l.demoWrongGate,
                      () => _pick(ref, (g) => g.allowedGate != null)),
                  button('demo-not-open', l.demoNotOpen,
                      () => _pick(ref, (g) => g.opensAt != null)),
                  button('demo-sample', l.demoSample,
                      () => onCode(MemoryStore.sampleCode)),
                  button('demo-unknown', l.demoInvalid,
                      () => onCode('0000000000000')),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}
