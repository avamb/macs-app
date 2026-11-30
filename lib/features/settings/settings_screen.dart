import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../data/providers.dart';
import '../../diagnostics/diag_log.dart';
import '../../diagnostics/support_actions.dart';
import '../../domain/models.dart';
import '../../l10n/app_localizations.dart';
import '../../theme/app_theme.dart';
import '../../util/format.dart';
import '../common/kept_scans_dialog.dart';

/// Language names are shown in their own language on purpose.
const _languageNames = {
  'en': 'English',
  'ru': 'Русский',
  'es': 'Español',
  'he': 'עברית',
  'cs': 'Čeština',
};

class SettingsScreen extends ConsumerWidget {
  const SettingsScreen({super.key});

  Future<void> _unpair(BuildContext context, WidgetRef ref) async {
    final l = AppLocalizations.of(context);
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(l.unpairConfirmTitle),
        content: Text(l.unpairConfirmBody),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: Text(l.cancel)),
          TextButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: Text(l.confirm)),
        ],
      ),
    );
    if (ok != true || !context.mounted) return;
    final notifier = ref.read(deviceProvider.notifier);
    // The scans still waiting on this phone go up first (bounded); only what
    // could not be sent is a loss, and the person confirms it with its count.
    unawaited(showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (_) => const PopScope(
        canPop: false,
        child: Center(
          key: ValueKey('unpair-uploading'),
          child: CircularProgressIndicator(),
        ),
      ),
    ));
    int left;
    try {
      left = await notifier.uploadBeforeUnpair();
    } finally {
      if (context.mounted) Navigator.of(context, rootNavigator: true).pop();
    }
    if (left > 0) {
      if (!context.mounted) return;
      final really = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          key: const ValueKey('unpair-unsent'),
          title: Text(l.leaveQueueTitle),
          content: Text(l.unpairUnsentBody(left)),
          actions: [
            TextButton(
                onPressed: () => Navigator.pop(ctx, false),
                child: Text(l.cancel)),
            TextButton(
                key: const ValueKey('unpair-anyway'),
                onPressed: () => Navigator.pop(ctx, true),
                child: Text(l.confirm)),
          ],
        ),
      );
      if (really != true) return;
    }
    // Records the server did not accept, records that cannot be read (or
    // that could not be counted) are deleted with the organization: said
    // with their count, and only "continue" goes on.
    final kept = await notifier.keptBeforeUnpair();
    if (kept.any) {
      if (!context.mounted) return;
      if (!await confirmKeptScans(context, kept)) return;
    }
    DiagLog.instance.add('flow', 'unpair: every organization');
    await notifier.unpair();
    // the phone keeps nothing, the log included
    DiagLog.instance.clear();
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l = AppLocalizations.of(context);
    final device = ref.watch(deviceProvider);
    final locale = ref.watch(localeProvider);
    final themeMode = ref.watch(themeModeProvider);
    final devices = ref.watch(myDevicesProvider).valueOrNull ?? const [];
    final text = Theme.of(context).textTheme;

    return Scaffold(
      appBar: AppBar(title: Text(l.settingsTitle)),
      body: Align(
        alignment: Alignment.topCenter,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 640),
          child: ListView(
            children: [
              if (device != null)
                ListTile(
                  title: Text(l.settingsSignedInAs),
                  subtitle: Text(
                      '${device.name} · ${device.role == DeviceRole.organizer ? l.roleOrganizer : l.roleController}'),
                ),
              SwitchListTile.adaptive(
                title: Text(l.settingsSound),
                value: ref.watch(soundProvider),
                onChanged: ref.read(soundProvider.notifier).set,
              ),
              ListTile(
                title: Text(l.settingsLanguage),
                subtitle: Semantics(
                  label: l.settingsLanguage,
                  child: DropdownButton<String>(
                    isExpanded: true,
                    value: locale?.languageCode ?? 'system',
                    onChanged: (v) => ref
                        .read(localeProvider.notifier)
                        .set(v == null || v == 'system' ? null : Locale(v)),
                    items: [
                      DropdownMenuItem(
                          value: 'system', child: Text(l.languageSystem)),
                      for (final e in _languageNames.entries)
                        DropdownMenuItem(value: e.key, child: Text(e.value)),
                    ],
                  ),
                ),
              ),
              ListTile(
                title: Text(l.settingsAppearance),
                subtitle: Semantics(
                  label: l.settingsAppearance,
                  child: DropdownButton<ThemeMode>(
                    key: const ValueKey('theme-mode'),
                    isExpanded: true,
                    value: themeMode,
                    onChanged: (v) {
                      if (v != null)
                        ref.read(themeModeProvider.notifier).set(v);
                    },
                    items: [
                      DropdownMenuItem(
                          value: ThemeMode.system, child: Text(l.themeSystem)),
                      DropdownMenuItem(
                          value: ThemeMode.light, child: Text(l.themeLight)),
                      DropdownMenuItem(
                          value: ThemeMode.dark, child: Text(l.themeDark)),
                    ],
                  ),
                ),
              ),
              if (ref.watch(pairedOrganizationsProvider).isNotEmpty)
                ListTile(
                  key: const ValueKey('settings-connect-another'),
                  leading: const Icon(Icons.add_business),
                  title: Text(l.orgConnectAnother),
                  trailing: const Icon(Icons.chevron_right),
                  onTap: () => context.push('/add-organization'),
                ),
              if (ref.watch(demoModeProvider))
                ListTile(
                  leading: const Icon(Icons.qr_code_scanner),
                  title: Text(l.settingsScanTest),
                  trailing: const Icon(Icons.chevron_right),
                  onTap: () => context.push('/scan-test'),
                ),
              Padding(
                padding: const EdgeInsetsDirectional.fromSTEB(16, 16, 16, 4),
                child: Text(l.settingsMyDevices, style: text.titleMedium),
              ),
              if (devices.isEmpty)
                ListTile(title: Text(l.devicesNone))
              else
                for (final d in devices)
                  ListTile(
                    leading: const Icon(Icons.smartphone),
                    title: Text(d.name),
                    subtitle: Text(
                        l.deviceLastSeen(formatDateTime(context, d.lastSeen))),
                  ),
              Padding(
                padding: const EdgeInsetsDirectional.fromSTEB(16, 16, 16, 4),
                child: Text(l.settingsHelp, style: text.titleMedium),
              ),
              const Padding(
                padding: EdgeInsets.symmetric(horizontal: 16, vertical: 4),
                child: SupportButtons(),
              ),
              Padding(
                padding:
                    const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
                child: Text(l.settingsLogHint, style: text.bodySmall),
              ),
              const SizedBox(height: 16),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 16),
                child: OutlinedButton(
                  style: OutlinedButton.styleFrom(minimumSize: Tokens.minTouch),
                  onPressed: () => _unpair(context, ref),
                  child: Text(l.settingsUnpair),
                ),
              ),
              const SizedBox(height: 24),
            ],
          ),
        ),
      ),
    );
  }
}
