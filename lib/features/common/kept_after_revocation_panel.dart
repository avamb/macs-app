import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../data/providers.dart';
import '../../diagnostics/support_actions.dart';
import '../../domain/models.dart';
import '../../l10n/app_localizations.dart';
import 'organizer_pin_dialog.dart';

/// Records of entries left on this phone by an organization that revoked it
/// (A.3): they can no longer be uploaded, so the phone says so honestly and
/// offers to send them out ("Send export", "Send log") or to clear them,
/// only after a confirmation with their count and the PIN when one is set.
/// Shown on the pairing screen and in Settings; nothing when none are kept.
class KeptAfterRevocationPanel extends ConsumerWidget {
  const KeptAfterRevocationPanel({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final kept = ref.watch(keptAfterRevocationProvider).valueOrNull ?? const [];
    if (kept.isEmpty) return const SizedBox.shrink();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [for (final k in kept) _KeptCard(kept: k)],
    );
  }
}

class _KeptCard extends ConsumerStatefulWidget {
  const _KeptCard({required this.kept});
  final KeptAfterRevocation kept;

  @override
  ConsumerState<_KeptCard> createState() => _KeptCardState();
}

class _KeptCardState extends ConsumerState<_KeptCard> {
  bool _busy = false;

  String get _org => widget.kept.orgName.trim().isEmpty
      ? widget.kept.orgId
      : widget.kept.orgName.trim();

  Future<void> _export(BuildContext buttonContext) async {
    final l = AppLocalizations.of(context);
    final messenger = ScaffoldMessenger.maybeOf(context);
    final box = buttonContext.findRenderObject();
    final origin = box is RenderBox && box.hasSize
        ? box.localToGlobal(Offset.zero) & box.size
        : null;
    final text = await ref
        .read(deviceProvider.notifier)
        .exportKeptAfterRevocation(widget.kept.orgId);
    var ok = false;
    if (text != null) {
      ok = await ref.read(supportActionsProvider).shareLog(
            text: text,
            subject: l.keptRevokedExportSubject,
            origin: origin,
          );
    }
    if (!ok) messenger?.showSnackBar(SnackBar(content: Text(l.logShareFailed)));
  }

  Future<void> _clear() async {
    if (_busy) return;
    final l = AppLocalizations.of(context);
    var kept = widget.kept;
    while (mounted) {
      final lines = [
        if (kept.records > 0) l.keptRevokedClearBody(kept.records),
        if (kept.unreadable > 0) l.keptUnreadable(kept.unreadable),
      ];
      final yes = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          key: const ValueKey('kept-revoked-clear-dialog'),
          title: Text(l.keptRevokedClearTitle),
          content: Text(lines.join('\n\n')),
          actions: [
            TextButton(
                key: const ValueKey('kept-revoked-clear-cancel'),
                onPressed: () => Navigator.pop(ctx, false),
                child: Text(l.cancel)),
            TextButton(
                key: const ValueKey('kept-revoked-clear-yes'),
                onPressed: () => Navigator.pop(ctx, true),
                child: Text(l.keptRevokedClearConfirm)),
          ],
        ),
      );
      if (yes != true || !mounted) return;
      final messenger = ScaffoldMessenger.maybeOf(context);
      setState(() => _busy = true);
      var cleared = false;
      try {
        // Only what was confirmed is deleted: when it changed meanwhile the
        // question is asked again with the new count.
        cleared = await ref
            .read(deviceProvider.notifier)
            .clearKeptAfterRevocation(kept.orgId,
                () => confirmOrganizerPin(context, ref, allowForgot: true),
                expected: kept);
      } on KeptRecordsChanged catch (changed) {
        kept = changed.now;
        if (kept.any) continue;
        return;
      } finally {
        if (mounted) setState(() => _busy = false);
      }
      if (!cleared) {
        messenger
            ?.showSnackBar(SnackBar(content: Text(l.keptRevokedClearFailed)));
      }
      return;
    }
  }

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    final kept = widget.kept;
    final scheme = Theme.of(context).colorScheme;
    final id = kept.orgId;
    return Card(
      key: ValueKey('kept-revoked-$id'),
      margin: const EdgeInsets.symmetric(vertical: 8, horizontal: 0),
      color: scheme.errorContainer,
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              kept.records > 0
                  ? l.keptRevokedRecords(kept.records, _org)
                  : l.keptRevokedFilesOnly(_org),
              key: ValueKey('kept-revoked-text-$id'),
              style: TextStyle(color: scheme.onErrorContainer),
            ),
            if (kept.unreadable > 0) ...[
              const SizedBox(height: 8),
              Text(
                l.keptUnreadable(kept.unreadable),
                key: ValueKey('kept-revoked-unreadable-$id'),
                style: TextStyle(color: scheme.onErrorContainer),
              ),
            ],
            const SizedBox(height: 8),
            Text(l.keptRevokedHint,
                style: TextStyle(color: scheme.onErrorContainer)),
            const SizedBox(height: 12),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                Builder(
                  builder: (ctx) => OutlinedButton.icon(
                    key: ValueKey('kept-revoked-export-$id'),
                    style: OutlinedButton.styleFrom(
                        minimumSize: const Size(48, 48)),
                    onPressed: _busy ? null : () => _export(ctx),
                    icon: const Icon(Icons.ios_share),
                    label: Text(l.keptRevokedExport),
                  ),
                ),
                Builder(
                  builder: (ctx) => OutlinedButton.icon(
                    key: ValueKey('kept-revoked-log-$id'),
                    style: OutlinedButton.styleFrom(
                        minimumSize: const Size(48, 48)),
                    onPressed: _busy ? null : () => sendDiagnosticLog(ctx, ref),
                    icon: const Icon(Icons.bug_report_outlined),
                    label: Text(l.settingsSendLog),
                  ),
                ),
                OutlinedButton.icon(
                  key: ValueKey('kept-revoked-clear-$id'),
                  style:
                      OutlinedButton.styleFrom(minimumSize: const Size(48, 48)),
                  onPressed: _busy ? null : _clear,
                  icon: const Icon(Icons.delete_outline),
                  label: Text(l.keptRevokedClear),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
