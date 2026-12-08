import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../data/providers.dart';
import '../../data/repositories.dart';
import '../../diagnostics/diag_log.dart';
import '../../diagnostics/diagnostic_cache.dart';
import '../../diagnostics/support_actions.dart';
import '../../domain/models.dart';
import '../../l10n/app_localizations.dart';
import '../../theme/app_theme.dart';
import '../../util/format.dart';
import '../common/kept_after_revocation_panel.dart';
import '../common/kept_scans_dialog.dart';
import '../common/organizer_pin_dialog.dart';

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
    final notifier = ref.read(deviceProvider.notifier);
    final permission = await notifier.authorizeUnpair(
        () => confirmOrganizerPin(context, ref, allowForgot: true));
    if (permission == null || !context.mounted) return;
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
    // Try uploading first, then check what would be lost on disconnect.
    var scans = await _withProgress(
        context, 'unpair-uploading', notifier.uploadBeforeUnpair);
    while (context.mounted && await _confirmScans(context, scans)) {
      if (!context.mounted) return;
      // Records on the phone go only with the PIN, when one is set.
      final (unsent: left, :kept) = scans;
      if ((left > 0 || kept.any) &&
          !await notifier.confirmPinForErasing(permission,
              () => confirmOrganizerPin(context, ref, allowForgot: true))) {
        return;
      }
      if (!context.mounted) return;
      final messenger = ScaffoldMessenger.maybeOf(context);
      final clearShareCache = ref.read(diagnosticCacheCleanupProvider);
      try {
        await _withProgress(context, 'unpair-erasing', () async {
          await clearShareCache();
          await notifier.unpair(permission: permission);
          DiagLog.instance.clear();
        });
        return;
      } on UnpairScansChanged catch (change) {
        scans = change.scans;
      } catch (error) {
        DiagLog.instance.error('unpair', error);
        if (messenger?.mounted ?? false) {
          messenger!.showSnackBar(SnackBar(content: Text(l.unpairEraseFailed)));
        }
        return;
      }
    }
  }

  Future<bool> _confirmScans(BuildContext context, UnpairScans scans) async {
    final l = AppLocalizations.of(context);
    final (unsent: left, :kept) = scans;
    if (left > 0) {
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
      if (really != true || !context.mounted) return false;
    }
    // Records the server did not accept, records that cannot be read (or
    // that could not be counted) are deleted with the organization: said
    // with their count, and only "continue" goes on.
    return !kept.any || await confirmKeptScans(context, kept);
  }

  Future<T> _withProgress<T>(
      BuildContext context, String key, Future<T> Function() operation) async {
    final navigator = Navigator.of(context, rootNavigator: true);
    final route = DialogRoute<void>(
      context: context,
      barrierDismissible: false,
      builder: (_) => PopScope(
        canPop: false,
        child: Center(
          key: ValueKey(key),
          child: const CircularProgressIndicator(),
        ),
      ),
    );
    unawaited(navigator.push(route));
    try {
      return await operation();
    } finally {
      if (route.isActive) navigator.removeRoute(route);
    }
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
              const Padding(
                padding: EdgeInsets.symmetric(horizontal: 16),
                child: KeptAfterRevocationPanel(),
              ),
              if (device?.isOrganizer == true)
                ListTile(
                  key: const ValueKey('organizer-pin-settings'),
                  leading: const Icon(Icons.lock_outline),
                  title: Text(l.organizerPinTitle),
                  onTap: () => showOrganizerPinSettings(context, ref),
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
