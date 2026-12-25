import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../api/scanner_socket.dart';
import '../../data/api_repositories.dart';
import '../../data/providers.dart';
import '../../data/repositories.dart';
import '../../domain/models.dart';
import '../../l10n/app_localizations.dart';
import '../../theme/app_theme.dart';
import '../../util/format.dart';
import '../../util/venue_time.dart';
import '../common/error_view.dart';

/// The session summary of an organizer's device (spec 69, section 6 screen 4).
/// Built on the phone from the offline copy, so it works without a
/// connection and says how old the copy is.
class SummaryScreen extends ConsumerStatefulWidget {
  const SummaryScreen({super.key, required this.sessionId});
  final String sessionId;

  @override
  ConsumerState<SummaryScreen> createState() => _SummaryScreenState();
}

class _SummaryScreenState extends ConsumerState<SummaryScreen> {
  final _search = TextEditingController();
  ScannerSocketClient? _socket;
  ScanRepository? _scans;
  bool _disposed = false;

  @override
  void initState() {
    super.initState();
    // hints of the server socket bring the changes of this session
    _socket = ref.read(scannerSocketProvider)?..retain();
    _scans = ref.read(scanRepositoryProvider);
    final scans = _scans;
    if (scans is SessionDetach) {
      (scans as SessionDetach).retainSession(widget.sessionId);
    }
    unawaited(_follow());
  }

  /// Brings the copy up to date once (a no-op without a connection), then the
  /// numbers are read again.
  Future<void> _follow() async {
    final repo = ref.read(sessionsRepositoryProvider);
    if (repo is! ApiSessionsRepository) return;
    await repo.followSession(widget.sessionId);
    if (!_disposed && mounted)
      ref.invalidate(summaryProvider(widget.sessionId));
  }

  @override
  void dispose() {
    _disposed = true;
    final scans = _scans;
    if (scans is SessionDetach) {
      (scans as SessionDetach).detachSession(widget.sessionId);
    }
    _socket?.release();
    _search.dispose();
    super.dispose();
  }

  Future<void> _pull() async {
    ref.invalidate(conflictsProvider(widget.sessionId));
    await _follow();
    ref.invalidate(summaryProvider(widget.sessionId));
    try {
      await ref.read(summaryProvider(widget.sessionId).future);
    } catch (_) {
      // the screen shows the error itself
    }
  }

  void _openGuests() {
    final q = _search.text.trim();
    final base = '/session/${widget.sessionId}/guests';
    context.push(q.isEmpty ? base : '$base?q=${Uri.encodeQueryComponent(q)}');
  }

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    final id = widget.sessionId;
    final summary = ref.watch(summaryProvider(id));
    final session = ref.watch(sessionProvider(id)).valueOrNull;
    final zone = ref.watch(sessionZoneProvider(id));
    final conflicts = ref.watch(conflictsProvider(id));
    final text = Theme.of(context).textTheme;

    return Scaffold(
      appBar: AppBar(title: Text(l.summaryTitle)),
      body: summary.when(
        // Never paint a previous snapshot while reloading after name erasure.
        skipLoadingOnRefresh: false,
        loading: () => const Center(child: CircularProgressIndicator()),
        error: (e, _) => ErrorView(
            error: e, onRetry: () => ref.invalidate(summaryProvider(id))),
        data: (s) => RefreshIndicator(
          onRefresh: _pull,
          child: ListView(
            physics: const AlwaysScrollableScrollPhysics(),
            padding: const EdgeInsets.all(16),
            children: [
              if (session != null)
                Text(session.name, style: text.headlineSmall),
              if (!s.hasCopy) ...[
                const SizedBox(height: 24),
                Center(
                  child: Column(
                    children: [
                      const ExcludeSemantics(
                          child: Icon(Icons.cloud_download_outlined, size: 48)),
                      const SizedBox(height: 12),
                      Text(l.summaryNoCopy, textAlign: TextAlign.center),
                      const SizedBox(height: 16),
                      FilledButton(
                          style: FilledButton.styleFrom(
                              minimumSize: Tokens.minTouch),
                          onPressed: _pull,
                          child: Text(l.retry)),
                    ],
                  ),
                ),
              ] else ...[
                Semantics(
                  container: true,
                  child: Text(l.sessionEnteredOfTotal(s.entered, s.total),
                      style: text.titleLarge),
                ),
                if (s.visits.isNotEmpty)
                  Wrap(spacing: 14, runSpacing: 4, children: [
                    for (final item in {
                      VisitStatus.notEntered: l.guestNotEntered,
                      VisitStatus.inside: l.guestInside,
                      VisitStatus.exited: l.guestExited,
                      VisitStatus.refunded: l.guestRefunded,
                      if ((s.visits[VisitStatus.cancelled] ?? 0) > 0)
                        VisitStatus.cancelled: l.guestCancelled,
                    }.entries)
                      Text('${item.value} · ${s.visits[item.key] ?? 0}')
                  ]),
                if (s.updatedAt != null)
                  Text(
                    l.summaryUpdatedAt(
                        formatTime(context, venueWall(s.updatedAt!, zone))),
                    style: text.bodySmall,
                  ),
                const SizedBox(height: 12),
                _ConflictsCard(sessionId: id, state: conflicts),
                const SizedBox(height: 8),
                TextField(
                  controller: _search,
                  textInputAction: TextInputAction.search,
                  onSubmitted: (_) => _openGuests(),
                  decoration: InputDecoration(
                    prefixIcon: const Icon(Icons.search),
                    hintText: l.summarySearchHint,
                    suffixIcon: IconButton(
                      constraints: BoxConstraints.tight(Tokens.minTouch),
                      tooltip: l.summarySearchAction,
                      icon: const Icon(Icons.people),
                      onPressed: _openGuests,
                    ),
                  ),
                ),
                const SizedBox(height: 16),
                Text(l.summaryByCategory, style: text.titleMedium),
                for (final r in s.byCategory)
                  _RowTile(
                      label: r.label.isEmpty ? l.summaryNoCategory : r.label,
                      entered: r.entered,
                      total: r.total),
                const SizedBox(height: 16),
                Text(l.summaryByGate, style: text.titleMedium),
                for (final g in s.byGate)
                  _GateTile(
                      label: g.label.isEmpty ? l.summaryGateUnknown : g.label,
                      entered: g.entered),
                const SizedBox(height: 16),
                Text(l.summaryRecent, style: text.titleMedium),
                if (s.recent.isEmpty)
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 8),
                    child: Text(l.summaryRecentEmpty),
                  ),
                for (final r in s.recent) _RecentTile(scan: r, zone: zone),
              ],
              const SizedBox(height: 16),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  OutlinedButton.icon(
                    style:
                        OutlinedButton.styleFrom(minimumSize: Tokens.minTouch),
                    icon: const Icon(Icons.people),
                    label: Text(l.openGuests),
                    onPressed: () => context.push('/session/$id/guests'),
                  ),
                  OutlinedButton.icon(
                    style:
                        OutlinedButton.styleFrom(minimumSize: Tokens.minTouch),
                    icon: const Icon(Icons.qr_code_scanner),
                    label: Text(l.openScan),
                    onPressed: () => context.pop(),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// The way into the conflicts screen with the count of conflicts. Hidden when
/// the server says this device may not see them.
class _ConflictsCard extends StatelessWidget {
  const _ConflictsCard({required this.sessionId, required this.state});
  final String sessionId;
  final AsyncValue<ConflictsSnapshot> state;

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    if (state.error is ConflictsHiddenException) return const SizedBox.shrink();
    final snap = state.valueOrNull;
    final count = snap?.conflicts.length ?? 0;
    final label = snap == null
        ? l.conflictsTitle
        : snap.hasMore
            ? l.conflictsMore(count)
            : l.summaryConflicts(count);
    return Card(
      key: const ValueKey('conflicts-card'),
      child: ListTile(
        minTileHeight: Tokens.minTouch.height,
        leading: ExcludeSemantics(
          child: Badge(
            key: const ValueKey('conflicts-badge'),
            isLabelVisible: count > 0,
            label: Text(snap != null && snap.hasMore ? '$count+' : '$count'),
            child: const Icon(Icons.warning_amber_rounded),
          ),
        ),
        title: Text(label),
        subtitle: Text(l.summaryConflictsOpenHint),
        trailing: const ExcludeSemantics(child: Icon(Icons.chevron_right)),
        onTap: () => context.push('/session/$sessionId/conflicts'),
      ),
    );
  }
}

class _RowTile extends StatelessWidget {
  const _RowTile(
      {required this.label, required this.entered, required this.total});
  final String label;
  final int entered;
  final int total;

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    return MergeSemantics(
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 6),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(child: Text(label)),
                const SizedBox(width: 8),
                Text(l.sessionEnteredOfTotal(entered, total)),
              ],
            ),
            const SizedBox(height: 4),
            ExcludeSemantics(
              child: LinearProgressIndicator(
                value: total == 0 ? 0 : entered / total,
                minHeight: 8,
                borderRadius: BorderRadius.circular(4),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _GateTile extends StatelessWidget {
  const _GateTile({required this.label, required this.entered});
  final String label;
  final int entered;

  @override
  Widget build(BuildContext context) {
    return MergeSemantics(
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 6),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(child: Text(label)),
            const SizedBox(width: 8),
            Text('$entered'),
          ],
        ),
      ),
    );
  }
}

class _RecentTile extends StatelessWidget {
  const _RecentTile({required this.scan, required this.zone});
  final RecentScan scan;
  final String zone;

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    final hasName = scan.guestName.isNotEmpty;
    final title = hasName
        ? scan.guestName
        : scan.ticketNumber.isNotEmpty
            ? l.ticketLabel(scan.ticketNumber)
            : l.summaryGateUnknown;
    final sub = [
      formatTime(context, venueWall(scan.at, zone)),
      if (scan.gate.isNotEmpty) scan.gate,
      if (hasName && scan.ticketNumber.isNotEmpty)
        l.ticketLabel(scan.ticketNumber),
    ].join(' · ');
    return MergeSemantics(
      child: ListTile(
        contentPadding: EdgeInsets.zero,
        leading: ExcludeSemantics(
          child: Icon(scan.verdict == ScanVerdict.admitted
              ? Icons.check_circle
              : Icons.warning_amber_rounded),
        ),
        title: Text(title),
        subtitle: Text(sub),
      ),
    );
  }
}
