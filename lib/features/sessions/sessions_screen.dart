import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../api/scanner_socket.dart';
import '../../data/providers.dart';
import '../../domain/models.dart';
import '../../l10n/app_localizations.dart';
import '../../theme/app_theme.dart';
import '../../util/format.dart';
import '../../util/venue_time.dart';
import '../common/error_view.dart';
import '../common/organization_switcher.dart';
import '../scan/not_accepted_screen.dart';

/// How often the list is asked for again while the screen is in front.
const kSessionsRefreshEvery = Duration(minutes: 1);

class SessionsScreen extends ConsumerStatefulWidget {
  const SessionsScreen({super.key});

  @override
  ConsumerState<SessionsScreen> createState() => _SessionsScreenState();
}

class _SessionsScreenState extends ConsumerState<SessionsScreen> {
  String _query = '';
  final _search = TextEditingController();
  Timer? _timer;
  late final AppLifecycleListener _lifecycle;
  bool _resumed = true;

  @override
  void initState() {
    super.initState();
    _resumed =
        (WidgetsBinding.instance.lifecycleState ?? AppLifecycleState.resumed) ==
            AppLifecycleState.resumed;
    _lifecycle = AppLifecycleListener(
      onStateChange: (s) => _resumed = s == AppLifecycleState.resumed,
      onResume: () {
        _resumed = true;
        // back in front: the list is asked for at once
        _refreshIfCurrent();
      },
    );
    _timer = Timer.periodic(kSessionsRefreshEvery, (_) => _refreshIfCurrent());
    // hints of the server socket; the periodic refresh stays as fallback
    _socket = ref.read(scannerSocketProvider)?..retain();
  }

  ScannerSocketClient? _socket;

  /// Refreshes only in the foreground and only while this screen is the
  /// current route (not while another screen is on top of it).
  void _refreshIfCurrent() {
    if (!mounted || !_resumed) return;
    if (ModalRoute.of(context)?.isCurrent == false) return;
    ref.invalidate(sessionsSnapshotProvider);
  }

  @override
  void dispose() {
    _socket?.release();
    _timer?.cancel();
    _search.dispose();
    _lifecycle.dispose();
    super.dispose();
  }

  Future<void> _pull() async {
    ref.invalidate(sessionsSnapshotProvider);
    try {
      await ref.read(sessionsSnapshotProvider.future);
    } catch (_) {
      // the list shows the error itself
    }
  }

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    final snapshot = ref.watch(sessionsSnapshotProvider);
    final now = ref.watch(sessionsClockProvider)();
    final passClosed = ref.watch(deviceProvider)?.passClosed ?? false;
    final isOrganizer = ref.watch(deviceProvider)?.canSeeSummary ?? false;
    // Nothing of the previous organization stays: not even its search text.
    ref.listen(currentOrganizationProvider.select((o) => o?.id), (prev, next) {
      if (prev != next && _query.isNotEmpty) {
        _search.clear();
        setState(() => _query = '');
      }
    });

    return DefaultTabController(
      length: 3,
      child: Scaffold(
        appBar: AppBar(
          title: OrganizationTitle(fallback: l.sessionsTitle),
          bottom: TabBar(tabs: [
            Tab(text: l.tabToday),
            Tab(text: l.tabUpcoming),
            Tab(text: l.tabPast),
          ]),
        ),
        body: Column(
          children: [
            if (passClosed) const _PassClosedBanner(),
            if (passClosed) const NotAcceptedLink(),
            Padding(
              padding: const EdgeInsets.all(12),
              child: TextField(
                controller: _search,
                onChanged: (v) =>
                    setState(() => _query = v.trim().toLowerCase()),
                decoration: InputDecoration(
                  prefixIcon: const Icon(Icons.search),
                  hintText: l.searchSessionsHint,
                ),
              ),
            ),
            Expanded(
              child: snapshot.when(
                loading: () => const Center(child: CircularProgressIndicator()),
                error: (e, _) => ErrorView(
                    error: e,
                    onRetry: () => ref.invalidate(sessionsSnapshotProvider)),
                data: (snap) {
                  final matching = snap.sessions
                      .where((s) =>
                          _query.isEmpty ||
                          s.name.toLowerCase().contains(_query) ||
                          s.venue.toLowerCase().contains(_query))
                      .toList()
                    ..sort((a, b) => a.startsAt.compareTo(b.startsAt));
                  List<EventSession> of(SessionBucket b) =>
                      matching.where((s) => bucketOf(s, now) == b).toList();
                  final notes = <String>[
                    if (snap.fromCache && snap.receivedAt != null)
                      l.sessionsReceivedAt(
                          formatTime(context, snap.receivedAt!.toLocal())),
                    if (snap.hasMore) l.sessionsHasMore,
                  ];
                  return Column(children: [
                    for (final n in notes)
                      Padding(
                        padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
                        child: Text(n,
                            style: Theme.of(context).textTheme.bodySmall),
                      ),
                    Expanded(
                      child: TabBarView(children: [
                        _SessionList(of(SessionBucket.today), _pull,
                            organizer: isOrganizer),
                        _SessionList(of(SessionBucket.upcoming), _pull,
                            organizer: isOrganizer),
                        _SessionList(
                            of(SessionBucket.past).reversed.toList(), _pull,
                            organizer: isOrganizer),
                      ]),
                    ),
                  ]);
                },
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// The pass of this device is closed: sessions can be read, not scanned.
class _PassClosedBanner extends StatelessWidget {
  const _PassClosedBanner();

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    final scheme = Theme.of(context).colorScheme;
    return Container(
      key: const ValueKey('pass-closed-banner'),
      width: double.infinity,
      color: scheme.errorContainer,
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
      child: Row(
        children: [
          Icon(Icons.lock_outline, color: scheme.onErrorContainer),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              l.passClosedBanner,
              style: Theme.of(context).textTheme.titleMedium?.copyWith(
                  color: scheme.onErrorContainer, fontWeight: FontWeight.w700),
            ),
          ),
        ],
      ),
    );
  }
}

class _SessionList extends StatelessWidget {
  const _SessionList(this.items, this.onRefresh, {this.organizer = false});
  final List<EventSession> items;
  final bool organizer;
  final Future<void> Function() onRefresh;

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    return RefreshIndicator(
      onRefresh: onRefresh,
      child: items.isEmpty
          ? ListView(
              physics: const AlwaysScrollableScrollPhysics(),
              children: [
                const SizedBox(height: 120),
                Center(child: Text(l.sessionsEmpty)),
              ],
            )
          : ListView.builder(
              physics: const AlwaysScrollableScrollPhysics(),
              padding: const EdgeInsets.symmetric(horizontal: 12),
              itemCount: items.length,
              itemBuilder: (context, i) {
                final s = items[i];
                final opening = venueWall(
                    s.doorsOpenAt ??
                        s.startsAt.subtract(const Duration(hours: 1)),
                    s.venueTimezone);
                final openingLabel =
                    s.doorsOpenAt == null ? l.entryDefault : l.entryScheduled;
                final when = formatDateTime(
                    context, venueWall(s.startsAt, s.venueTimezone));
                return Card(
                  child: ListTile(
                    contentPadding:
                        const EdgeInsetsDirectional.fromSTEB(16, 8, 12, 8),
                    title: Text(s.name),
                    subtitle: Text(
                      '$when · ${s.venue}\n'
                      '${s.isCancelled ? l.sessionCancelled : l.sessionEnteredOfTotal(s.entered, s.total)}'
                      '${s.isCancelled ? "" : "\n$openingLabel · ${formatDateTime(context, opening)}"}'
                      '${s.exitEnabled && !s.isCancelled ? "\n${l.entryExitHint}" : ""}',
                      style: s.isCancelled
                          ? TextStyle(
                              color: Theme.of(context).colorScheme.error)
                          : null,
                    ),
                    isThreeLine: true,
                    trailing: organizer
                        ? IconButton(
                            constraints: BoxConstraints.tight(Tokens.minTouch),
                            tooltip: l.openSummary,
                            icon: const Icon(Icons.bar_chart),
                            onPressed: () =>
                                context.push('/session/${s.id}/summary'),
                          )
                        : const Icon(Icons.chevron_right),
                    onTap: () => context.push('/session/${s.id}/scan'),
                  ),
                );
              },
            ),
    );
  }
}
