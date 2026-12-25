import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../data/providers.dart';
import '../../data/repositories.dart';
import '../../domain/models.dart';
import '../../l10n/app_localizations.dart';
import '../../theme/app_theme.dart';
import '../../util/format.dart';
import '../common/organizer_pin_dialog.dart';

/// The route of [NotAcceptedScreen].
const notAcceptedRoute = '/not-accepted';

String phoneVerdictWord(AppLocalizations l, PhoneVerdict v) => switch (v) {
      PhoneVerdict.admitted => l.phoneVerdictAdmitted,
      PhoneVerdict.refused => l.phoneVerdictRefused,
      PhoneVerdict.needsDecision => l.phoneVerdictNeedsDecision,
      PhoneVerdict.other => l.phoneVerdictOther,
    };

/// The scans the server did not accept (spec 69, V.3): what each was and why
/// the server refused it. They are deleted only here, by the person; a
/// closed pass keeps the phone connected to its organization until then.
class NotAcceptedScreen extends ConsumerWidget {
  const NotAcceptedScreen({super.key});

  /// Deletes exactly the records shown ([shown]): one refused after the
  /// screen was read is not deleted with them.
  Future<void> _delete(
      BuildContext context, WidgetRef ref, List<NotAcceptedScan> shown) async {
    final count = shown.length;
    final l = AppLocalizations.of(context);
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        key: const ValueKey('not-accepted-delete-dialog'),
        title: Text(l.notAcceptedTitle),
        content: Text(l.notAcceptedDeleteBody(count)),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: Text(l.cancel)),
          TextButton(
              key: const ValueKey('not-accepted-delete-yes'),
              onPressed: () => Navigator.pop(ctx, true),
              child: Text(l.notAcceptedDeleteYes)),
        ],
      ),
    );
    if (ok != true || !context.mounted) return;
    // deleted only with the organizer PIN, when one is set
    if (!await ref.read(deviceProvider.notifier).confirmPinForDeletingRecords(
            () => confirmOrganizerPin(context, ref, allowForgot: true)) ||
        !context.mounted) {
      return;
    }
    final scan = ref.read(scanRepositoryProvider);
    if (scan is NotAcceptedSource) {
      final closed = ref.read(deviceProvider)?.passClosed ?? false;
      await (scan as NotAcceptedSource).clearNotAccepted(
          [for (final r in shown) r.scanId],
          passClosed: closed);
    }
    ref.invalidate(notAcceptedProvider);
    if (context.mounted && context.canPop()) context.pop();
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l = AppLocalizations.of(context);
    final text = Theme.of(context).textTheme;
    final list = ref.watch(notAcceptedProvider).valueOrNull;
    return Scaffold(
      appBar: AppBar(title: Text(l.notAcceptedTitle)),
      body: list == null
          ? const Center(child: CircularProgressIndicator())
          : ListView(
              key: const ValueKey('not-accepted-list'),
              children: [
                Padding(
                  padding: const EdgeInsets.all(16),
                  child: Text(l.notAcceptedIntro, style: text.titleMedium),
                ),
                if (list.isEmpty)
                  ListTile(title: Text(l.notAcceptedEmpty))
                else ...[
                  for (final r in list)
                    ListTile(
                      key: ValueKey('not-accepted-${r.scanId}'),
                      leading: const Icon(Icons.report_problem),
                      title: Text(r.ticketNumber ??
                          (r.code.isEmpty ? r.scanId : r.code)),
                      subtitle: Text([
                        formatDateTime(context, r.at.toLocal()),
                        l.notAcceptedPhone(phoneVerdictWord(l, r.phoneVerdict)),
                        l.notAcceptedServer(r.reason),
                      ].join('\n')),
                      isThreeLine: true,
                    ),
                  if (ref.watch(scanRepositoryProvider) is RejectedRetry &&
                      ref.watch(deviceProvider)?.passClosed == false)
                    Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 16),
                        child: OutlinedButton.icon(
                          key: const ValueKey('not-accepted-retry'),
                          icon: const Icon(Icons.refresh),
                          label: Text(l.retryRejected),
                          onPressed: () async {
                            final repo = ref.read(scanRepositoryProvider)
                                as RejectedRetry;
                            try {
                              await repo
                                  .retryRejected(list.map((r) => r.scanId));
                            } catch (_) {
                              if (context.mounted)
                                ScaffoldMessenger.of(context).showSnackBar(
                                    SnackBar(
                                        content: Text(l.scanNotConfirmedBody)));
                            }
                            if (context.mounted)
                              ref.invalidate(notAcceptedProvider);
                          },
                        )),
                  Padding(
                    padding: const EdgeInsets.all(16),
                    child: FilledButton.icon(
                      key: const ValueKey('not-accepted-delete'),
                      style:
                          FilledButton.styleFrom(minimumSize: Tokens.minTouch),
                      onPressed: () => _delete(context, ref, list),
                      icon: const Icon(Icons.delete_outline),
                      label: Text(l.notAcceptedDelete),
                    ),
                  ),
                ],
              ],
            ),
    );
  }
}

/// "N scans were not accepted - Show", for the closed-pass state: nothing
/// while there are none.
class NotAcceptedLink extends ConsumerWidget {
  const NotAcceptedLink({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l = AppLocalizations.of(context);
    final n = ref.watch(notAcceptedProvider).valueOrNull?.length ?? 0;
    if (n == 0) return const SizedBox.shrink();
    return Semantics(
      container: true,
      child: Container(
        key: const ValueKey('not-accepted-link'),
        color: Tokens.resultYellow,
        padding: const EdgeInsetsDirectional.fromSTEB(16, 6, 8, 6),
        child: Row(
          children: [
            const Icon(Icons.report_problem, color: Tokens.onResultDark),
            const SizedBox(width: 8),
            Expanded(
              child: Text(l.notAcceptedNotice(n),
                  style: Theme.of(context).textTheme.titleMedium?.copyWith(
                      color: Tokens.onResultDark, fontWeight: FontWeight.w700)),
            ),
            TextButton(
              key: const ValueKey('not-accepted-open'),
              style: TextButton.styleFrom(
                  minimumSize: Tokens.minTouch,
                  foregroundColor: Tokens.onResultDark),
              onPressed: () => context.push(notAcceptedRoute),
              child: Text(l.notAcceptedShow),
            ),
          ],
        ),
      ),
    );
  }
}
