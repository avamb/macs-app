import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../data/providers.dart';
import '../../domain/models.dart';
import '../../l10n/app_localizations.dart';
import '../../util/format.dart';
import '../common/error_view.dart';

class SummaryScreen extends ConsumerWidget {
  const SummaryScreen({super.key, required this.sessionId});
  final String sessionId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l = AppLocalizations.of(context);
    final summary = ref.watch(summaryProvider(sessionId));
    final session = ref.watch(sessionProvider(sessionId)).valueOrNull;
    final text = Theme.of(context).textTheme;

    return Scaffold(
      appBar: AppBar(title: Text(l.summaryTitle)),
      body: summary.when(
        loading: () => const Center(child: CircularProgressIndicator()),
        error: (e, _) => ErrorView(
            error: e,
            onRetry: () => ref.invalidate(summaryProvider(sessionId))),
        data: (s) => ListView(
          padding: const EdgeInsets.all(16),
          children: [
            if (session != null) ...[
              Text(session.name, style: text.headlineSmall),
              Text(l.sessionEnteredOfTotal(session.entered, session.total)),
              const SizedBox(height: 8),
            ],
            Text(l.summaryConflicts(s.conflicts), style: text.titleMedium),
            const SizedBox(height: 16),
            Text(l.summaryByCategory, style: text.titleMedium),
            for (final r in s.byCategory) _RowTile(r),
            const SizedBox(height: 16),
            Text(l.summaryByGate, style: text.titleMedium),
            for (final r in s.byGate) _RowTile(r),
            const SizedBox(height: 16),
            Text(l.summaryRecent, style: text.titleMedium),
            for (final r in s.recent)
              ListTile(
                contentPadding: EdgeInsets.zero,
                leading: Icon(r.verdict == ScanVerdict.admitted
                    ? Icons.check_circle
                    : Icons.warning_amber_rounded),
                title: Text(r.guestName),
                subtitle: Text('${formatTime(context, r.at)} · ${r.gate}'),
              ),
            const SizedBox(height: 16),
            Wrap(
              spacing: 8,
              children: [
                OutlinedButton.icon(
                  icon: const Icon(Icons.people),
                  label: Text(l.openGuests),
                  onPressed: () => context.push('/session/$sessionId/guests'),
                ),
                OutlinedButton.icon(
                  icon: const Icon(Icons.qr_code_scanner),
                  label: Text(l.openScan),
                  onPressed: () => context.pop(),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class _RowTile extends StatelessWidget {
  const _RowTile(this.row);
  final SummaryRow row;

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(child: Text(row.label)),
              Text(l.sessionEnteredOfTotal(row.entered, row.total)),
            ],
          ),
          const SizedBox(height: 4),
          LinearProgressIndicator(
            value: row.total == 0 ? 0 : row.entered / row.total,
            minHeight: 8,
            borderRadius: BorderRadius.circular(4),
          ),
        ],
      ),
    );
  }
}
