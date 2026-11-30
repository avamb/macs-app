import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../api/scanner_socket.dart';
import '../../data/providers.dart';
import '../../data/repositories.dart';
import '../../domain/models.dart';
import '../../l10n/app_localizations.dart';
import '../../util/format.dart';
import '../../util/venue_time.dart';
import '../common/error_view.dart';

/// Tickets that went in twice (spec 69, appendix B.6), organizer devices only.
/// Refreshed on open, by pull-to-refresh and on the socket's hint.
class ConflictsScreen extends ConsumerStatefulWidget {
  const ConflictsScreen({super.key, required this.sessionId});
  final String sessionId;

  @override
  ConsumerState<ConflictsScreen> createState() => _ConflictsScreenState();
}

class _ConflictsScreenState extends ConsumerState<ConflictsScreen> {
  ScannerSocketClient? _socket;

  @override
  void initState() {
    super.initState();
    _socket = ref.read(scannerSocketProvider)?..retain();
    // read again on every open, whatever an earlier screen left behind
    Future.microtask(() {
      if (mounted) ref.invalidate(conflictsProvider(widget.sessionId));
    });
  }

  @override
  void dispose() {
    _socket?.release();
    super.dispose();
  }

  Future<void> _pull() async {
    ref.invalidate(conflictsProvider(widget.sessionId));
    try {
      await ref.read(conflictsProvider(widget.sessionId).future);
    } catch (_) {
      // the screen shows the error itself
    }
  }

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    final id = widget.sessionId;
    final state = ref.watch(conflictsProvider(id));
    final zone = ref.watch(sessionZoneProvider(id));
    return Scaffold(
      appBar: AppBar(title: Text(l.conflictsTitle)),
      body: state.when(
        loading: () => const Center(child: CircularProgressIndicator()),
        error: (e, _) {
          if (e is ConflictsHiddenException) {
            return _Message(l.conflictsUnavailable);
          }
          if (e is SessionGoneException) {
            return _Message(l.conflictsSessionGone);
          }
          return ErrorView(error: e, onRetry: _pull);
        },
        data: (snap) {
          final at = formatTime(context, venueWall(snap.loadedAt, zone));
          final notes = [
            snap.fromCache ? l.conflictsOfflineAt(at) : l.conflictsLoadedAt(at),
            if (snap.hasMore) l.conflictsCut(snap.conflicts.length),
          ];
          return RefreshIndicator(
            onRefresh: _pull,
            child: ListView(
              physics: const AlwaysScrollableScrollPhysics(),
              padding: const EdgeInsets.all(12),
              children: [
                for (final n in notes)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 8),
                    child:
                        Text(n, style: Theme.of(context).textTheme.bodySmall),
                  ),
                if (snap.conflicts.isEmpty)
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 48),
                    child: Center(child: Text(l.summaryConflicts(0))),
                  ),
                for (final c in snap.conflicts)
                  _ConflictCard(
                      key: ValueKey('conflict-${c.scanRecordId}'),
                      conflict: c,
                      zone: zone),
              ],
            ),
          );
        },
      ),
    );
  }
}

class _Message extends StatelessWidget {
  const _Message(this.text);
  final String text;

  @override
  Widget build(BuildContext context) => Center(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const ExcludeSemantics(
                  child: Icon(Icons.warning_amber_rounded, size: 48)),
              const SizedBox(height: 12),
              Text(text, textAlign: TextAlign.center),
            ],
          ),
        ),
      );
}

class _ConflictCard extends StatelessWidget {
  const _ConflictCard({super.key, required this.conflict, required this.zone});
  final ScanConflict conflict;
  final String zone;

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    final text = Theme.of(context).textTheme;
    final title = conflict.holderName != null
        ? '${conflict.holderName} · ${l.ticketLabel(conflict.ticketNumber)}'
        : l.ticketLabel(conflict.ticketNumber);
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Semantics(
          container: true,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(title, style: text.titleMedium),
              const SizedBox(height: 8),
              _PassBlock(
                  heading: l.conflictsFirst, pass: conflict.first, zone: zone),
              const SizedBox(height: 8),
              _PassBlock(
                  heading: l.conflictsSecond,
                  pass: conflict.second,
                  zone: zone),
            ],
          ),
        ),
      ),
    );
  }
}

class _PassBlock extends StatelessWidget {
  const _PassBlock(
      {required this.heading, required this.pass, required this.zone});
  final String heading;
  final ConflictPass pass;
  final String zone;

  String _source(AppLocalizations l, String s) => switch (s) {
        'arena_app' => l.conflictsSourceArenaApp,
        'macs' => l.conflictsSourceMacs,
        'arena_scanner' => l.conflictsSourceArenaScanner,
        'legacy' => l.conflictsSourceLegacy,
        _ => s,
      };

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    final text = Theme.of(context).textTheme;
    final line = [
      formatTime(context, venueWall(pass.at, zone)),
      if (pass.gate != null) pass.gate!,
      if (pass.controllerName != null) pass.controllerName!,
      if (pass.source.isNotEmpty) _source(l, pass.source),
    ].join(' · ');
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(heading, style: text.labelLarge),
        Text(line),
        if (pass.offline || pass.timeSuspect)
          Wrap(
            spacing: 8,
            children: [
              if (pass.offline)
                Chip(
                  label: Text(l.conflictsMarkOffline),
                  avatar: const Icon(Icons.cloud_off, size: 16),
                  visualDensity: VisualDensity.compact,
                ),
              if (pass.timeSuspect)
                Chip(
                  label: Text(l.conflictsMarkTimeSuspect),
                  avatar: const Icon(Icons.schedule, size: 16),
                  visualDensity: VisualDensity.compact,
                ),
            ],
          ),
      ],
    );
  }
}
