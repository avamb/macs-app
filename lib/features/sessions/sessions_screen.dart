import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../data/providers.dart';
import '../../domain/models.dart';
import '../../l10n/app_localizations.dart';
import '../../util/format.dart';
import '../common/error_view.dart';

class SessionsScreen extends ConsumerStatefulWidget {
  const SessionsScreen({super.key});

  @override
  ConsumerState<SessionsScreen> createState() => _SessionsScreenState();
}

class _SessionsScreenState extends ConsumerState<SessionsScreen> {
  String _query = '';

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    final sessions = ref.watch(sessionsProvider);
    final now = ref.watch(clockProvider)();

    return DefaultTabController(
      length: 3,
      child: Scaffold(
        appBar: AppBar(
          title: Text(l.sessionsTitle),
          bottom: TabBar(tabs: [
            Tab(text: l.tabToday),
            Tab(text: l.tabUpcoming),
            Tab(text: l.tabPast),
          ]),
        ),
        body: Column(
          children: [
            Padding(
              padding: const EdgeInsets.all(12),
              child: TextField(
                onChanged: (v) =>
                    setState(() => _query = v.trim().toLowerCase()),
                decoration: InputDecoration(
                  prefixIcon: const Icon(Icons.search),
                  hintText: l.searchSessionsHint,
                ),
              ),
            ),
            Expanded(
              child: sessions.when(
                loading: () => const Center(child: CircularProgressIndicator()),
                error: (e, _) =>
                    ErrorView(
                        error: e,
                        onRetry: () => ref.invalidate(sessionsProvider)),
                data: (all) {
                  final matching = all
                      .where((s) =>
                          _query.isEmpty ||
                          s.name.toLowerCase().contains(_query) ||
                          s.venue.toLowerCase().contains(_query))
                      .toList()
                    ..sort((a, b) => a.startsAt.compareTo(b.startsAt));
                  List<EventSession> of(SessionBucket b) =>
                      matching.where((s) => bucketOf(s, now) == b).toList();
                  return TabBarView(children: [
                    _SessionList(of(SessionBucket.today)),
                    _SessionList(of(SessionBucket.upcoming)),
                    _SessionList(of(SessionBucket.past).reversed.toList()),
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

class _SessionList extends StatelessWidget {
  const _SessionList(this.items);
  final List<EventSession> items;

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    if (items.isEmpty) {
      return Center(child: Text(l.sessionsEmpty));
    }
    return ListView.builder(
      padding: const EdgeInsets.symmetric(horizontal: 12),
      itemCount: items.length,
      itemBuilder: (context, i) {
        final s = items[i];
        return Card(
          child: ListTile(
            contentPadding: const EdgeInsetsDirectional.fromSTEB(16, 8, 12, 8),
            title: Text(s.name),
            subtitle: Text(
              '${formatDateTime(context, s.startsAt)} · ${s.venue}\n'
              '${l.sessionEnteredOfTotal(s.entered, s.total)}',
            ),
            isThreeLine: true,
            trailing: const Icon(Icons.chevron_right),
            onTap: () => context.push('/session/${s.id}/scan'),
          ),
        );
      },
    );
  }
}
