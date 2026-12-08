import 'dart:async';
import 'dart:convert';

import 'package:arenasoldout_macs/api/api_exception.dart';
import 'package:arenasoldout_macs/domain/models.dart';
import 'package:arenasoldout_macs/data/api_repositories.dart';
import 'package:arenasoldout_macs/data/providers.dart';
import 'package:arenasoldout_macs/data/repositories.dart';
import 'package:arenasoldout_macs/features/guests/guests_screen.dart';
import 'package:arenasoldout_macs/router.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;

import 'helpers.dart';
import 'offline_test.dart' show Rig, tk;

Map<String, dynamic> conflictJson(String id, {String? holder}) => {
      'scan_record_id': 'rec-$id',
      'ticket_id': id,
      'ticket_number': 'N-$id',
      'holder_name': holder,
      'first': {
        'at': '2026-12-05T17:30:00Z',
        'gate': 'Door A',
        'controller_name': 'Eva',
        'device_id': 'd1',
        'device_label': 'Phone 1',
        'source': 'arena_app',
        'offline': false,
        'time_suspect': false,
      },
      'second': {
        'at': '2026-12-05T17:45:00Z',
        'gate': null,
        'controller_name': null,
        'device_id': null,
        'device_label': null,
        'source': 'macs',
        'offline': true,
        'time_suspect': true,
      },
    };

void main() {
  group('summary from the offline copy', () {
    test('numbers by category, gate and latest entries, own entry included',
        () async {
      final r = Rig();
      r.server
        ..namesIncluded = true
        ..namesEraseAt = DateTime.utc(2026, 12, 6);
      await r.ready(tickets: [
        tk('t1',
            enteredAt: DateTime.utc(2026, 12, 5, 17, 30),
            inside: true,
            holder: 'Anna Novak',
            firstEntry: {
              'at': '2026-12-05T17:30:00Z',
              'gate': 'Door A',
              'controller_name': 'Eva'
            }),
        tk('t2',
            enteredAt: DateTime.utc(2026, 12, 5, 17, 40),
            inside: true,
            firstEntry: {
              'at': '2026-12-05T17:40:00Z',
              'gate': 'Door B',
              'controller_name': 'Eva'
            }),
        tk('t3', holder: 'Hana Levi'),
        tk('t4', tier: null, enteredAt: DateTime.utc(2026, 12, 5, 17, 10)),
        tk('t5'),
      ]);
      final sessions = ApiSessionsRepository(
          r.client, MemorySessionsCacheStore(),
          offline: r.engine);

      var s = await sessions.summary('s1');
      expect(s.hasCopy, isTrue);
      // the same numbers the scan screen's counters come from
      final counters = (await r.engine.copyCounters('o1', 's1'))!;
      expect(s.entered, counters.entered);
      expect(s.total, counters.total);
      expect(s.updatedAt, isNotNull);
      final cats = {
        for (final c in s.byCategory) c.label: (c.entered, c.total)
      };
      expect(cats, {'Stalls': (2, 4), '': (1, 1)});
      expect(s.byCategory.last.label, '', reason: 'no category goes last');
      final gates = {for (final g in s.byGate) g.label: g.entered};
      expect(gates, {'Door A': 1, 'Door B': 1, '': 1});
      expect(
          [for (final x in s.recent) x.ticketNumber], ['N-t2', 'N-t1', 'N-t4']);
      expect(s.recent[1].guestName, 'Anna Novak');

      // this phone's own mark joins at once, newest first
      r.phone = DateTime.utc(2026, 12, 5, 18);
      final guests = ApiGuestsRepository(r.client, r.engine, r.repo);
      r.server.offline = true;
      await guests.markEntered('s1', 't3');
      s = await sessions.summary('s1');
      final after = (await r.engine.copyCounters('o1', 's1'))!;
      expect(s.entered, after.entered);
      expect(after.entered, counters.entered + 1);
      expect(s.recent.first.ticketNumber, 'N-t3');
      expect(s.recent.first.at, DateTime.utc(2026, 12, 5, 18));
      expect(s.byCategory.firstWhere((c) => c.label == 'Stalls').entered, 3);
      sessions.dispose();
      await r.close();
    });

    test('an entry for a code the copy does not know is in the latest list',
        () async {
      final r = Rig();
      await r.ready(tickets: [tk('t1'), tk('t2')]);
      final sessions = ApiSessionsRepository(
          r.client, MemorySessionsCacheStore(),
          offline: r.engine);
      r.server.offline = true;
      final yellow = await r.repo.submit('s1', 'STRAY-1');
      expect(yellow.verdict, ScanVerdict.needsDecision);
      await r.repo.decide('s1', 'STRAY-1', admit: true);
      final s = await sessions.summary('s1');
      expect(s.recent.single.ticketNumber, 'STRAY-1');
      expect(s.recent.single.verdict, ScanVerdict.admitted);
      sessions.dispose();
      await r.close();
    });

    test('no copy and no connection: says there is no copy', () async {
      final r = Rig();
      await r.client.init();
      r.server.offline = true;
      final sessions = ApiSessionsRepository(
          r.client, MemorySessionsCacheStore(),
          offline: r.engine);
      final s = await sessions.summary('s1');
      expect(s.hasCopy, isFalse);
      sessions.dispose();
      await r.close();
    });
  });

  group('conflicts', () {
    test('parsed, then the last list is kept when the connection drops',
        () async {
      final r = Rig();
      await r.client.init();
      r.server.extra = (req) async {
        if (!req.url.path.endsWith('/conflicts')) return null;
        return http.Response(
            jsonEncode({
              'server_time': '2026-12-05T18:00:00Z',
              'session_id': 's1',
              'has_more': true,
              'conflicts': [conflictJson('t1', holder: 'Anna Novak')],
            }),
            200,
            headers: {'content-type': 'application/json'});
      };
      final repo = ApiConflictsRepository(r.client, now: () => r.phone);
      var snap = await repo.load('s1');
      expect(snap.fromCache, isFalse);
      expect(snap.hasMore, isTrue);
      final c = snap.conflicts.single;
      expect(c.ticketNumber, 'N-t1');
      expect(c.holderName, 'Anna Novak');
      expect(c.first.gate, 'Door A');
      expect(c.first.controllerName, 'Eva');
      expect(c.first.source, 'arena_app');
      expect(c.second.gate, isNull);
      expect(c.second.source, 'macs');
      expect(c.second.offline, isTrue);
      expect(c.second.timeSuspect, isTrue);

      r.server.offline = true;
      snap = await repo.load('s1');
      expect(snap.fromCache, isTrue);
      expect(snap.conflicts, hasLength(1));
      expect(snap.loadedAt, r.phone);
      repo.dispose();
      await r.close();
    });

    test(
        '403 organizer_only hides, 404 means the session is gone, '
        'no connection and no list rethrows', () async {
      final r = Rig();
      await r.client.init();
      final repo = ApiConflictsRepository(r.client);
      r.server.extra = (req) async => req.url.path.endsWith('/conflicts')
          ? r.server.error(403, 'scanner_app.organizer_only')
          : null;
      await expectLater(
          repo.load('s1'), throwsA(isA<ConflictsHiddenException>()));
      r.server.extra = (req) async => req.url.path.endsWith('/conflicts')
          ? r.server.error(404, 'scanner_app.session_not_found')
          : null;
      await expectLater(repo.load('s1'), throwsA(isA<SessionGoneException>()));
      r.server.extra = null;
      r.server.offline = true;
      await expectLater(repo.load('s1'), throwsA(isA<NetworkException>()));
      repo.dispose();
      await r.close();
    });
  });

  group('screens', () {
    test('a pass device is sent away from the conflicts route', () {
      expect(redirectFor(controller, '/session/s1/conflicts'), '/sessions');
      expect(redirectFor(controllerWithGuests, '/session/s1/summary'),
          '/sessions');
      expect(redirectFor(organizer, '/session/s1/conflicts'), isNull);
    });

    testWidgets('a pass device never asks for conflicts', (tester) async {
      final repo = _CountingConflicts();
      final c = await pumpApp(tester,
          device: controller,
          demo: true,
          overrides: [conflictsRepositoryProvider.overrideWithValue(repo)]);
      await expectLater(c.read(conflictsProvider('s1').future),
          throwsA(isA<ConflictsHiddenException>()));
      expect(repo.loads, 0, reason: 'no request reaches the server');
    });

    testWidgets('an organizer device does ask', (tester) async {
      final repo = _CountingConflicts();
      final c = await pumpApp(tester,
          device: organizer,
          demo: true,
          overrides: [conflictsRepositoryProvider.overrideWithValue(repo)]);
      await c.read(conflictsProvider('s1').future);
      expect(repo.loads, 1);
    });

    testWidgets('a pass device has no summary button in the sessions list',
        (tester) async {
      await pumpApp(tester, device: controllerWithGuests, demo: true);
      expect(find.byIcon(Icons.bar_chart), findsNothing);
    });

    testWidgets('a pass device has no summary button on the scan screen',
        (tester) async {
      await pumpApp(tester,
          device: controllerWithGuests, demo: true, go: '/session/s1/scan');
      expect(find.byIcon(Icons.bar_chart), findsNothing);
    });

    testWidgets('summary shows the badge with the count and opens conflicts',
        (tester) async {
      await pumpApp(tester,
          device: organizer, demo: true, go: '/session/s1/summary');
      expect(find.byKey(const ValueKey('conflicts-badge')), findsOneWidget);
      expect(
          find.descendant(
              of: find.byKey(const ValueKey('conflicts-badge')),
              matching: find.text('1')),
          findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('conflicts-card')));
      await tester.pumpAndSettle();
      expect(find.text('Anna Novak · Ticket D-1001'), findsOneWidget);
      expect(find.text('Offline'), findsOneWidget);
    });

    testWidgets('summary search opens the guest list filtered', (tester) async {
      final c = await pumpApp(tester,
          device: organizer, demo: true, go: '/session/s1/summary');
      await tester.enterText(find.byType(TextField).first, 'zzzz-nobody');
      await tester.testTextInput.receiveAction(TextInputAction.search);
      await tester.pumpAndSettle();
      expect(c, isNotNull);
      final g = tester.widget<GuestsScreen>(find.byType(GuestsScreen));
      expect(g.initialQuery, 'zzzz-nobody');
    });

    testWidgets('summary hides names before the erased copy is reloaded',
        (tester) async {
      SessionSummary withName(String name) => SessionSummary(
            byCategory: const [],
            byGate: const [],
            recent: [
              RecentScan(
                at: fixedNow,
                guestName: name,
                verdict: ScanVerdict.admitted,
                gate: '',
                ticketNumber: 'N-1',
              ),
            ],
            namesIncluded: name.isNotEmpty,
          );
      final repo = _SummarySessions(Future.value(withName('Anna Novak')));
      final container = await pumpApp(tester,
          device: organizer,
          size: const Size(360, 1100),
          go: '/session/s1/summary',
          overrides: [sessionsRepositoryProvider.overrideWithValue(repo)]);
      expect(find.text('Anna Novak'), findsOneWidget);

      final cleaned = Completer<SessionSummary>();
      repo.result = cleaned.future;
      container.read(guestNamesRevisionProvider('s1').notifier).state++;
      await tester.pump();
      expect(find.text('Anna Novak'), findsNothing);

      cleaned.complete(withName(''));
      await tester.pumpAndSettle();
      expect(find.text('Ticket N-1'), findsOneWidget);
    });

    testWidgets('sessions list offers the summary to an organizer',
        (tester) async {
      await pumpApp(tester, device: organizer, demo: true);
      expect(find.byIcon(Icons.bar_chart), findsWidgets);
    });

    testWidgets('hebrew conflicts screen is right to left', (tester) async {
      await pumpApp(tester,
          device: organizer,
          demo: true,
          locale: const Locale('he'),
          textScale: 1.6,
          go: '/session/s1/conflicts');
      expect(tester.takeException(), isNull);
      final ctx = tester.element(find.byType(Scaffold).last);
      expect(Directionality.of(ctx), TextDirection.rtl);
      expect(find.text('כניסה ראשונה'), findsOneWidget);
    });
  });
}

class _SummarySessions implements SessionsRepository {
  _SummarySessions(this.result);
  Future<SessionSummary> result;

  @override
  Future<List<EventSession>> list() async => const [];

  @override
  Future<EventSession?> byId(String id) async => null;

  @override
  Future<SessionSummary> summary(String sessionId) => result;
}

class _CountingConflicts implements ConflictsRepository {
  int loads = 0;

  @override
  Future<ConflictsSnapshot> load(String sessionId) async {
    loads++;
    return ConflictsSnapshot(const [], loadedAt: fixedNow);
  }
}
