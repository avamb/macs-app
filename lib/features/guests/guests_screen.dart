import 'dart:async';

import 'package:flutter/material.dart';
import '../common/entry_help.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../data/providers.dart';
import '../../data/repositories.dart';
import '../../domain/models.dart';
import '../../l10n/app_localizations.dart';
import '../../theme/app_theme.dart';
import '../../util/format.dart';
import '../../util/venue_time.dart';
import '../common/error_view.dart';

/// Search by name (only where the copy has names), order number and ticket
/// number; the two filters narrow it further.
List<Guest> filterGuests(
  List<Guest> all, {
  String query = '',
  VisitStatus? visit,
  bool onlyNotEntered = false,
  bool onlyVip = false,
}) {
  final q = query.trim().toLowerCase();
  return all.where((g) {
    if (visit != null && g.visitStatus != visit) return false;
    if (onlyNotEntered && (g.entered || g.exited)) return false;
    if (onlyVip && !g.vip) return false;
    if (q.isEmpty) return true;
    return g.name.toLowerCase().contains(q) ||
        g.code.toLowerCase().contains(q) ||
        g.orderNo.toLowerCase().contains(q) ||
        g.displayNumber.toLowerCase().contains(q);
  }).toList();
}

class GuestsScreen extends ConsumerStatefulWidget {
  const GuestsScreen(
      {super.key, required this.sessionId, this.initialQuery = ''});
  final String sessionId;

  /// The search the list opens with (from the summary's search box).
  final String initialQuery;

  @override
  ConsumerState<GuestsScreen> createState() => _GuestsScreenState();
}

class _GuestsScreenState extends ConsumerState<GuestsScreen> {
  late String _query = widget.initialQuery;
  late final TextEditingController _search =
      TextEditingController(text: widget.initialQuery);
  VisitStatus? _visit;
  bool _vip = false;

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  /// Guests whose mark or undo is on its way: a second tap does nothing.
  final Set<String> _busy = {};

  bool _freshNames = false;

  String _who(AppLocalizations l, Guest g, {required bool allowName}) =>
      allowName && g.name.isNotEmpty ? g.name : l.ticketLabel(g.displayNumber);

  void _refresh() {
    ref.invalidate(guestListingProvider(widget.sessionId));
    ref.invalidate(guestsProvider(widget.sessionId));
    ref.invalidate(sessionsProvider);
    ref.invalidate(scanStatusProvider(widget.sessionId));
  }

  void _say(String text) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(text)));
  }

  Future<void> _mark(Guest g) async {
    if (!_busy.add(g.ticketId)) return;
    final zone = ref.read(sessionZoneProvider(widget.sessionId));
    final l = AppLocalizations.of(context);
    final namesRevision = guestNamesRevisionProvider(widget.sessionId);
    final initialRevision = ref.read(namesRevision);
    String msg;
    try {
      await ref
          .read(guestsRepositoryProvider)
          .markEntered(widget.sessionId, g.ticketId);
      if (!mounted) return;
      msg = l.markedSnack(
          _who(l, g, allowName: ref.read(namesRevision) == initialRevision));
    } on MarkRefusedException catch (e) {
      if (!mounted) return;
      final opens = e.opensAt == null ? null : venueWall(e.opensAt!, zone);
      if (e.reason == 'doors_not_open') {
        _refresh();
        await showDialog<void>(
          context: context,
          builder: (context) => AlertDialog(
            scrollable: true,
            icon: const Icon(Icons.schedule),
            title: Text(l.reasonGateNotOpenNoTime),
            content: Column(mainAxisSize: MainAxisSize.min, children: [
              if (opens != null) ...[
                Text(
                    '${formatDate(context, opens)} · ${formatTime(context, opens)}',
                    style: Theme.of(context).textTheme.titleLarge),
                Text(l.venueClock),
                const SizedBox(height: 16),
              ],
              Text(l.entryWait),
            ]),
            actions: [
              FilledButton(
                  onPressed: () => Navigator.pop(context),
                  child: Text(MaterialLocalizations.of(context).okButtonLabel))
            ],
          ),
        );
        return;
      }
      msg = switch (e.reason) {
        'wrong_session' => l.reasonWrongSession,
        'already_used' => l.markRefusedUsed,
        'cancelled' => l.reasonCancelled,
        'refunded' => l.reasonRefunded,
        'refund_pending' => l.refundPending,
        'copy_expired' || 'not_found' => l.markFailed,
        _ => l.markRefusedOther,
      };
    } on EntryNotRecordedException {
      msg = l.markNotRecorded;
    } catch (_) {
      msg = l.markFailed;
    } finally {
      _busy.remove(g.ticketId);
    }
    if (!mounted) return;
    _refresh();
    _say(msg);
  }

  Future<void> _undo(Guest g) async {
    if (_busy.contains(g.ticketId)) return;
    final l = AppLocalizations.of(context);
    final namesRevision = guestNamesRevisionProvider(widget.sessionId);
    final initialRevision = ref.read(namesRevision);
    _busy.add(g.ticketId);
    try {
      final ok = await showDialog<bool>(
        context: context,
        builder: (ctx) => Consumer(
            builder: (context, ref, _) => AlertDialog(
                  key: const ValueKey('undo-mark-confirm'),
                  title: Text(l.undoConfirmTitle),
                  content: Text(l.undoConfirmBody(_who(l, g,
                      allowName: ref.watch(namesRevision) == initialRevision))),
                  actions: [
                    TextButton(
                      onPressed: () => Navigator.of(ctx).pop(false),
                      child: Text(l.cancel),
                    ),
                    FilledButton(
                      key: const ValueKey('undo-mark-yes'),
                      onPressed: () => Navigator.of(ctx).pop(true),
                      child: Text(l.undoConfirmYes),
                    ),
                  ],
                )),
      );
      if (ok != true || !mounted) return;
      String msg;
      try {
        await ref
            .read(guestsRepositoryProvider)
            .undoMark(widget.sessionId, g.ticketId);
        msg = l.undoDone;
      } on UndoRefusedException catch (e) {
        msg = switch (e.refusal) {
          UndoRefusal.tooLate => l.undoTooLate,
          UndoRefusal.notYours => l.undoNotYours,
          UndoRefusal.nothingToUndo => l.undoNothing,
          UndoRefusal.other => l.undoOther,
        };
      } on EntryNotRecordedException {
        msg = l.undoNotRecorded;
      } catch (_) {
        msg = l.undoOther;
      }
      if (!mounted) return;
      _refresh();
      _say(msg);
    } finally {
      _busy.remove(g.ticketId);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    final device = ref.watch(deviceProvider);
    final zone = ref.watch(sessionZoneProvider(widget.sessionId));
    final listing = ref.watch(guestListingProvider(widget.sessionId));
    ref.listen(guestNamesRevisionProvider(widget.sessionId), (prev, next) {
      _freshNames = true;
      _search.clear();
      _query = "";
      ScaffoldMessenger.maybeOf(context)?.removeCurrentSnackBar();
    });
    return Scaffold(
      appBar: AppBar(title: Text(l.guestsTitle)),
      body: listing.when(
        // A refresh begun before the names were erased can still have old data.
        skipLoadingOnRefresh: !_freshNames,
        loading: () => const Center(child: CircularProgressIndicator()),
        error: (e, _) => ErrorView(error: e, onRetry: _refresh),
        data: (data) {
          if (!listing.isLoading) _freshNames = false;
          if (!guestListVisible(device)) {
            return _Message(text: l.guestsUnavailable);
          }
          if (!data.hasCopy) {
            return _Message(text: l.guestsNoCopy, onRetry: _refresh);
          }
          final session =
              ref.watch(sessionProvider(widget.sessionId)).valueOrNull;
          final counts = <VisitStatus, int>{};
          for (final g in data.guests) {
            counts[g.visitStatus] = (counts[g.visitStatus] ?? 0) + 1;
          }
          final shown = filterGuests(data.guests,
              query: _query, visit: _visit, onlyVip: _vip);
          return Column(
            children: [
              if (session != null && !session.isCancelled)
                EntryHelp(session: session),
              Padding(
                padding: const EdgeInsets.fromLTRB(12, 8, 12, 4),
                child: TextField(
                  controller: _search,
                  onChanged: (v) => setState(() => _query = v),
                  decoration: InputDecoration(
                    prefixIcon: const Icon(Icons.search),
                    hintText: data.namesIncluded
                        ? l.guestsSearchHint
                        : l.privateTicketSearch,
                  ),
                ),
              ),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 12),
                child: Align(
                  alignment: AlignmentDirectional.centerStart,
                  child: Wrap(
                    spacing: 8,
                    children: [
                      for (final item in {
                        VisitStatus.notEntered: l.filterNotEntered,
                        VisitStatus.inside: l.guestInside,
                        if (session?.exitEnabled == true ||
                            counts.containsKey(VisitStatus.exited))
                          VisitStatus.exited: l.guestExited,
                        if (counts.containsKey(VisitStatus.refunded))
                          VisitStatus.refunded: l.guestRefunded,
                        if (counts.containsKey(VisitStatus.cancelled))
                          VisitStatus.cancelled: l.guestCancelled,
                      }.entries)
                        FilterChip(
                          key: ValueKey('visit-${item.key.name}'),
                          materialTapTargetSize: MaterialTapTargetSize.padded,
                          label: Text(item.value),
                          avatar: FittedBox(
                              child: Text('${counts[item.key] ?? 0}')),
                          selected: _visit == item.key,
                          onSelected: (v) =>
                              setState(() => _visit = v ? item.key : null),
                        ),
                      FilterChip(
                        materialTapTargetSize: MaterialTapTargetSize.padded,
                        label: Text(l.filterVip),
                        selected: _vip,
                        onSelected: (v) => setState(() => _vip = v),
                      ),
                    ],
                  ),
                ),
              ),
              Expanded(
                child: shown.isEmpty
                    ? Center(child: Text(l.guestsEmpty))
                    : ListView.builder(
                        padding: const EdgeInsets.all(12),
                        itemCount: shown.length,
                        itemBuilder: (_, i) => _GuestTile(
                          key: ValueKey('guest-${shown[i].ticketId}'),
                          guest: shown[i],
                          zone: zone,
                          onMark: () => unawaited(_mark(shown[i])),
                          onUndo: () => unawaited(_undo(shown[i])),
                        ),
                      ),
              ),
            ],
          );
        },
      ),
    );
  }
}

class _Message extends StatelessWidget {
  const _Message({required this.text, this.onRetry});
  final String text;
  final VoidCallback? onRetry;

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(Icons.groups_outlined, size: 48),
            const SizedBox(height: 12),
            Text(text, textAlign: TextAlign.center),
            if (onRetry != null) ...[
              const SizedBox(height: 16),
              FilledButton(
                  style: FilledButton.styleFrom(minimumSize: Tokens.minTouch),
                  onPressed: onRetry,
                  child: Text(l.retry)),
            ],
          ],
        ),
      ),
    );
  }
}

class _GuestTile extends StatelessWidget {
  const _GuestTile(
      {super.key,
      required this.guest,
      required this.zone,
      required this.onMark,
      required this.onUndo});
  final Guest guest;
  final String zone;
  final VoidCallback onMark;
  final VoidCallback onUndo;

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    final refunded = guest.status == GuestStatus.refunded;
    final cancelled = guest.status == GuestStatus.cancelled;
    final (statusIcon, statusColor) = refunded || cancelled
        ? (Icons.cancel, Tokens.resultRed)
        : guest.exited
            ? (Icons.logout, Theme.of(context).colorScheme.primary)
            : guest.entered
                ? (Icons.check_circle, Tokens.resultGreen)
                : (
                    Icons.radio_button_unchecked,
                    Theme.of(context).colorScheme.onSurfaceVariant
                  );
    String statusText;
    if (refunded) {
      statusText = refundDetails(context, l.reasonRefunded,
          guest.refundedAt == null ? null : venueWall(guest.refundedAt!, zone));
    } else if (cancelled) {
      statusText = l.guestCancelled;
    } else if (guest.exited) {
      statusText = l.guestExited;
    } else if (guest.entered) {
      // "Entered at 19:42 · Door A · Eva"
      final at = guest.enteredAt;
      statusText = [
        l.guestInside,
        at == null
            ? l.guestEntered
            : l.enteredAt(formatTime(context, venueWall(at, zone))),
        if (guest.enteredGate != null) guest.enteredGate!,
        if (guest.enteredBy != null) guest.enteredBy!,
      ].join(' · ');
    } else {
      statusText = l.guestNotEntered;
    }
    final title =
        guest.name.isNotEmpty ? guest.name : l.ticketLabel(guest.displayNumber);
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Wrap(
              spacing: 8,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                Text(title, style: Theme.of(context).textTheme.titleMedium),
                if (guest.vip)
                  Chip(
                    label: Text(l.vipBadge),
                    avatar: const Icon(Icons.star, size: 16),
                    visualDensity: VisualDensity.compact,
                  ),
              ],
            ),
            Text([
              if (guest.category.isNotEmpty) guest.category,
              if (guest.seat != null) guest.seat!,
            ].join(' · ')),
            Text(
              [
                if (guest.name.isEmpty &&
                    guest.code.isNotEmpty &&
                    guest.code != guest.displayNumber)
                  guest.code,
                if (guest.name.isNotEmpty && guest.orderNo.isNotEmpty)
                  l.orderLabel(guest.orderNo),
                // the title already is the ticket when there is no name
                if (guest.name.isNotEmpty) l.ticketLabel(guest.displayNumber),
              ].join(' · '),
              style: Theme.of(context).textTheme.bodySmall,
            ),
            const SizedBox(height: 4),
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                ExcludeSemantics(
                    child: Icon(statusIcon, size: 18, color: statusColor)),
                const SizedBox(width: 4),
                Expanded(child: Text(statusText)),
              ],
            ),
            if (!guest.entered && guest.isActive) ...[
              const SizedBox(height: 8),
              FilledButton.tonal(
                  style: FilledButton.styleFrom(minimumSize: Tokens.minTouch),
                  onPressed: onMark,
                  child: Text(l.markEntered)),
            ],
            if (guest.isActive && guest.entered && guest.undoable) ...[
              const SizedBox(height: 8),
              OutlinedButton(
                  style: OutlinedButton.styleFrom(minimumSize: Tokens.minTouch),
                  onPressed: onUndo,
                  child: Text(l.undoMark)),
            ],
          ],
        ),
      ),
    );
  }
}
