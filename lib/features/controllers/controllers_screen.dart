import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../data/providers.dart';
import '../../domain/models.dart';
import '../../l10n/app_localizations.dart';
import '../../util/format.dart';
import '../common/error_view.dart';

class ControllersScreen extends ConsumerWidget {
  const ControllersScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l = AppLocalizations.of(context);
    if (ref.watch(dataSourceProvider) == DataSource.api) {
      return Scaffold(
        appBar: AppBar(title: Text(l.controllersTitle)),
        body: ListView(
          padding: const EdgeInsets.all(24),
          children: [
            Text(l.controllersBotInstructions,
                style: Theme.of(context).textTheme.bodyLarge),
          ],
        ),
      );
    }
    final passes = ref.watch(passesProvider);
    return Scaffold(
      appBar: AppBar(title: Text(l.controllersTitle)),
      body: passes.when(
        loading: () => const Center(child: CircularProgressIndicator()),
        error: (e, _) =>
            ErrorView(error: e, onRetry: () => ref.invalidate(passesProvider)),
        data: (list) => ListView(
          padding: const EdgeInsets.all(12),
          children: [for (final p in list) _PassCard(pass: p)],
        ),
      ),
    );
  }
}

class _PassCard extends ConsumerWidget {
  const _PassCard({required this.pass});
  final ScannerPass pass;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l = AppLocalizations.of(context);
    final repo = ref.read(passesRepositoryProvider);
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(8),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            SwitchListTile.adaptive(
              title: Text(pass.name),
              subtitle: Text([
                l.passValidUntil(formatDate(context, pass.validUntil)),
                if (pass.guestListAllowed) l.passGuestList,
                pass.active ? l.passEnabled : l.passDisabled,
              ].join('\n')),
              isThreeLine: pass.guestListAllowed,
              value: pass.active,
              onChanged: (v) async {
                await repo.setPassActive(pass.id, v);
                ref.invalidate(passesProvider);
              },
            ),
            Padding(
              padding: const EdgeInsetsDirectional.only(start: 16, top: 4),
              child: Text(l.devicesSection,
                  style: Theme.of(context).textTheme.labelLarge),
            ),
            if (pass.devices.isEmpty)
              Padding(
                padding: const EdgeInsetsDirectional.fromSTEB(16, 4, 16, 8),
                child: Text(l.devicesNone),
              ),
            for (final d in pass.devices)
              SwitchListTile.adaptive(
                title: Text(d.name),
                subtitle:
                    Text(l.deviceLastSeen(formatDateTime(context, d.lastSeen))),
                value: d.active,
                onChanged: (v) async {
                  await repo.setDeviceActive(pass.id, d.id, v);
                  ref.invalidate(passesProvider);
                },
              ),
          ],
        ),
      ),
    );
  }
}
