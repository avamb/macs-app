import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../data/providers.dart';
import '../../domain/models.dart';
import '../../l10n/app_localizations.dart';
import '../../theme/app_theme.dart';
import '../common/error_view.dart';

List<Guest> filterGuests(
  List<Guest> all, {
  String query = '',
  bool onlyNotEntered = false,
  bool onlyVip = false,
}) {
  final q = query.trim().toLowerCase();
  return all.where((g) {
    if (onlyNotEntered && g.entered) return false;
    if (onlyVip && !g.vip) return false;
    if (q.isEmpty) return true;
    return g.name.toLowerCase().contains(q) ||
        g.orderNo.toLowerCase().contains(q) ||
        g.ticketId.toLowerCase().contains(q);
  }).toList();
}

class GuestsScreen extends ConsumerStatefulWidget {
  const GuestsScreen({super.key, required this.sessionId});
  final String sessionId;

  @override
  ConsumerState<GuestsScreen> createState() => _GuestsScreenState();
}

class _GuestsScreenState extends ConsumerState<GuestsScreen> {
  String _query = '';
  bool _notEntered = false;
  bool _vip = false;

  Future<void> _mark(Guest g) async {
    await ref
        .read(guestsRepositoryProvider)
        .markEntered(widget.sessionId, g.ticketId);
    ref.invalidate(guestsProvider(widget.sessionId));
    ref.invalidate(sessionsProvider);
    ref.invalidate(scanStatusProvider(widget.sessionId));
    if (!mounted) return;
    final l = AppLocalizations.of(context);
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(l.markedSnack(g.name))));
  }

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    final guests = ref.watch(guestsProvider(widget.sessionId));
    return Scaffold(
      appBar: AppBar(title: Text(l.guestsTitle)),
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 8, 12, 4),
            child: TextField(
              onChanged: (v) => setState(() => _query = v),
              decoration: InputDecoration(
                prefixIcon: const Icon(Icons.search),
                hintText: l.guestsSearchHint,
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
                  FilterChip(
                    label: Text(l.filterNotEntered),
                    selected: _notEntered,
                    onSelected: (v) => setState(() => _notEntered = v),
                  ),
                  FilterChip(
                    label: Text(l.filterVip),
                    selected: _vip,
                    onSelected: (v) => setState(() => _vip = v),
                  ),
                ],
              ),
            ),
          ),
          Expanded(
            child: guests.when(
              loading: () => const Center(child: CircularProgressIndicator()),
              error: (e, _) => ErrorView(
                  error: e,
                  onRetry: () =>
                      ref.invalidate(guestsProvider(widget.sessionId))),
              data: (all) {
                final shown = filterGuests(all,
                    query: _query, onlyNotEntered: _notEntered, onlyVip: _vip);
                if (shown.isEmpty) return Center(child: Text(l.guestsEmpty));
                return ListView.builder(
                  padding: const EdgeInsets.all(12),
                  itemCount: shown.length,
                  itemBuilder: (_, i) => _GuestTile(
                    guest: shown[i],
                    onMark: () => _mark(shown[i]),
                  ),
                );
              },
            ),
          ),
        ],
      ),
    );
  }
}

class _GuestTile extends StatelessWidget {
  const _GuestTile({required this.guest, required this.onMark});
  final Guest guest;
  final VoidCallback onMark;

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    final revoked = !guest.isActive;
    final (statusText, statusIcon, statusColor) = revoked
        ? (l.guestCancelled, Icons.cancel, Tokens.resultRed)
        : guest.entered
            ? (l.guestEntered, Icons.check_circle, Tokens.resultGreen)
            : (
                l.guestNotEntered,
                Icons.radio_button_unchecked,
                Theme.of(context).colorScheme.onSurfaceVariant
              );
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
                Text(guest.name,
                    style: Theme.of(context).textTheme.titleMedium),
                if (guest.vip)
                  Chip(
                    label: Text(l.vipBadge),
                    avatar: const Icon(Icons.star, size: 16),
                    visualDensity: VisualDensity.compact,
                  ),
              ],
            ),
            Text([guest.category, if (guest.seat != null) guest.seat!]
                .join(' · ')),
            Text(
              '${l.orderLabel(guest.orderNo)} · ${l.ticketLabel(guest.ticketId)}',
              style: Theme.of(context).textTheme.bodySmall,
            ),
            const SizedBox(height: 4),
            Wrap(
              spacing: 4,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                Icon(statusIcon, size: 18, color: statusColor),
                Text(statusText),
              ],
            ),
            if (!guest.entered && !revoked) ...[
              const SizedBox(height: 8),
              FilledButton.tonal(
                  style: FilledButton.styleFrom(minimumSize: Tokens.minTouch),
                  onPressed: onMark,
                  child: Text(l.markEntered)),
            ],
          ],
        ),
      ),
    );
  }
}
