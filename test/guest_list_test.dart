import 'dart:async';

import 'package:arenasoldout_macs/data/api_repositories.dart';
import 'package:arenasoldout_macs/data/providers.dart';
import 'package:arenasoldout_macs/data/repositories.dart';
import 'package:arenasoldout_macs/domain/models.dart';
import 'package:arenasoldout_macs/features/guests/guests_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'helpers.dart';
import 'offline_test.dart' show Rig, code, tk;

/// The guest list of the real repository over the offline copy (G.9).
void main() {
  group('guest list from the offline copy', () {
    Map<String, dynamic> vipOf(Map<String, dynamic> t) => {...t, 'vip': true};

    Future<(Rig, ApiGuestsRepository)> rig({bool names = true}) async {
      final r = Rig();
      r.server
        ..namesIncluded = names
        ..namesEraseAt = DateTime.utc(2026, 12, 6);
      await r.ready(tickets: [
        tk('t1', holder: 'Anna Novak'),
        vipOf(tk('t2', holder: 'Hana Levi')),
        tk('t3',
            holder: 'Eva Svobodova',
            enteredAt: DateTime.utc(2026, 12, 5, 17, 30),
            inside: true,
            firstEntry: {
              'at': '2026-12-05T17:30:00Z',
              'gate': 'Door A',
              'controller_name': 'Eva'
            }),
        tk('t4', holder: 'Pavel Kral', state: 'cancelled'),
      ]);
      return (r, ApiGuestsRepository(r.client, r.engine, r.repo));
    }

    test(
        'separates inside, exited, unused and refunded without inflating attendance',
        () async {
      final r = Rig();
      r.server.session['exit_enabled'] = true;
      await r.ready(tickets: [
        tk('one', enteredAt: r.phone, inside: true),
        tk('two', enteredAt: r.phone, inside: false),
        tk('three'),
        tk('four', state: 'refunded', enteredAt: r.phone, inside: true)
          ..['refunded_at'] = r.phone.toUtc().toIso8601String(),
        tk('five', state: 'cancelled'),
      ]);
      addTearDown(r.close);
      final g = ApiGuestsRepository(r.client, r.engine, r.repo);
      final list = (await g.listing('s1')).guests;
      for (final item in {
        'one': VisitStatus.inside,
        'two': VisitStatus.exited,
        'three': VisitStatus.notEntered,
        'four': VisitStatus.refunded,
        'five': VisitStatus.cancelled
      }.entries) {
        expect(filterGuests(list, visit: item.value).single.ticketId, item.key);
      }
      expect(list.firstWhere((g) => g.ticketId == "four").refundedAt,
          r.phone.toUtc());
      final counts = (await r.engine.copyCounters('o1', 's1'))!;
      expect(counts.visits.values, everyElement(1));
      expect(counts.total, 3);
      expect(counts.entered, 2);
      final summary = await ApiSessionsRepository(
              r.client, MemorySessionsCacheStore(),
              offline: r.engine)
          .summary('s1');
      expect(summary.visits, counts.visits);
      expect(summary.total, 3);
      expect(summary.entered, 2);
    });

    test(
        'an online exit clears the local mark without undoing admission history',
        () async {
      final r = Rig();
      r.server.session['exit_enabled'] = true;
      await r.ready(tickets: [tk('t1')]);
      addTearDown(r.close);
      final g = ApiGuestsRepository(r.client, r.engine, r.repo);
      await r.repo.submit('s1', 'CODE-t1');
      expect((await g.listing('s1')).guests.single.visitStatus,
          VisitStatus.inside);
      await r.repo.recordExit('s1', 'CODE-t1');
      await r.engine.idle;
      expect((await g.listing('s1')).guests.single.visitStatus,
          VisitStatus.exited);
      await r.repo.submit('s1', 'CODE-t1');
      expect((await g.listing('s1')).guests.single.visitStatus,
          VisitStatus.inside);
    });

    test('every ticket: numbers, category, seat, VIP, entered with time/gate',
        () async {
      final (r, g) = await rig();
      final l = await g.listing('s1');
      expect(l.hasCopy, isTrue);
      expect(l.namesIncluded, isTrue);
      expect(l.guests, hasLength(4));
      final t1 = l.guests.firstWhere((x) => x.ticketId == 't1');
      expect(t1.displayNumber, 'N-t1');
      expect(t1.orderNo, 'O-t1');
      expect(t1.category, 'Stalls');
      expect(t1.seat, 'Row 1, seat 2');
      expect(t1.name, 'Anna Novak');
      expect(t1.entered, isFalse);
      expect(l.guests.firstWhere((x) => x.ticketId == 't2').vip, isTrue);
      final t3 = l.guests.firstWhere((x) => x.ticketId == 't3');
      expect(t3.entered, isTrue);
      expect(t3.enteredAt, DateTime.utc(2026, 12, 5, 17, 30));
      expect(t3.enteredGate, 'Door A');
      expect(t3.enteredBy, 'Eva');
      expect(l.guests.firstWhere((x) => x.ticketId == 't4').status,
          GuestStatus.cancelled);
      await r.close();
    });

    test('search by name, order number and ticket number; both filters',
        () async {
      final (r, g) = await rig();
      final all = (await g.listing('s1')).guests;
      List<String> ids(List<Guest> l) => [for (final x in l) x.ticketId];
      expect(ids(filterGuests(all, query: 'hana')), ['t2']);
      expect(ids(filterGuests(all, query: 'O-t3')), ['t3']);
      expect(ids(filterGuests(all, query: 'n-t1')), ['t1']);
      expect(ids(filterGuests(all, query: 'nobody')), isEmpty);
      expect(ids(filterGuests(all, onlyNotEntered: true)),
          unorderedEquals(['t1', 't2', 't4']));
      expect(ids(filterGuests(all, onlyVip: true)), ['t2']);
      expect(
          ids(filterGuests(all, onlyVip: true, onlyNotEntered: true)), ['t2']);
      await r.close();
    });

    test('a copy without names has no names in the list', () async {
      final (r, g) = await rig(names: false);
      final l = await g.listing('s1');
      expect(l.namesIncluded, isFalse);
      expect(l.guests.every((x) => x.name.isEmpty), isTrue);
      // past the names' time the list stays for whoever may open it
      expect(guestListVisible(controllerWithGuests), isTrue);
      expect(guestListVisible(organizer), isTrue);
      // search still finds the ticket by its number
      expect(filterGuests(l.guests, query: 'N-t2'), hasLength(1));
      await r.close();
    });

    test('a controller pass sees the list only when the pass allows it',
        () async {
      expect(guestListVisible(controllerWithGuests), isTrue);
      expect(guestListVisible(controller), isFalse);
      expect(guestListVisible(null), isFalse);
    });

    test('no copy and no connection: the list says so', () async {
      final r = Rig();
      await r.client.init();
      r.server.offline = true;
      final g = ApiGuestsRepository(r.client, r.engine, r.repo);
      final l = await g.listing('s1');
      expect(l.hasCopy, isFalse);
      expect(l.guests, isEmpty);
      await r.close();
    });

    test(
        'a manual mark offline is a queued `manual` scan, shown at once, '
        'uploaded later', () async {
      final (r, g) = await rig();
      r.server.offline = true;
      await g.markEntered('s1', 't1');

      var l = await g.listing('s1');
      final t1 = l.guests.firstWhere((x) => x.ticketId == 't1');
      expect(t1.entered, isTrue);
      expect(t1.undoable, isTrue);
      final queue = r.store.peek('o1', 's1')!.queue;
      expect(queue, hasLength(1));
      final rec = queue.single.record;
      expect(rec['kind'], 'manual');
      expect(rec['ticket_id'], 't1');
      expect(rec['session_ids'], ['s1']);
      expect((rec['offline'] as Map)['verdict'], 'admitted');
      expect(rec.containsKey('code'), isFalse);
      expect(await r.engine.unsynced('o1'), 1);

      // the same ticket cannot be marked twice on this phone
      await expectLater(
          g.markEntered('s1', 't1'), throwsA(isA<MarkRefusedException>()));

      r.server.offline = false;
      await r.engine.uploadOrg('o1');
      expect(await r.engine.unsynced('o1'), 0);
      final sent = r.server.scanBatches.expand((b) => b).toList();
      expect(sent.single['kind'], 'manual');
      expect(sent.single['ticket_id'], 't1');
      expect(sent.single['scan_id'], rec['scan_id']);
      l = await g.listing('s1');
      expect(l.guests.firstWhere((x) => x.ticketId == 't1').entered, isTrue);
      await r.close();
    });

    test(
        'undo of an offline manual mark rides behind it; the guest stays '
        'entered until the server accepts the undo, and cannot be marked '
        'again meanwhile', () async {
      final (r, g) = await rig();
      r.server.offline = true;
      await g.markEntered('s1', 't1');
      await g.undoMark('s1', 't1');

      final l = await g.listing('s1');
      final t1 = l.guests.firstWhere((x) => x.ticketId == 't1');
      expect(t1.entered, isTrue);
      expect(t1.undoable, isFalse);
      await expectLater(
          g.markEntered('s1', 't1'),
          throwsA(isA<MarkRefusedException>()
              .having((e) => e.reason, 'reason', 'already_used')));
      final queue = r.store.peek('o1', 's1')!.queue;
      expect([for (final q in queue) q.kind], ['manual', 'undo']);

      r.server.offline = false;
      await r.engine.uploadOrg('o1');
      final sent = r.server.scanBatches.expand((b) => b).toList();
      expect([for (final s in sent) s['kind']], ['manual', 'undo']);
      expect(sent[1]['target_scan_id'], sent[0]['scan_id']);
      await r.close();
    });

    test('online: manual then undo are two records, the list follows',
        () async {
      final (r, g) = await rig();
      await g.markEntered('s1', 't1');
      var sent = r.server.scanBatches.expand((b) => b).toList();
      expect(sent.single['kind'], 'manual');
      expect(sent.single['ticket_id'], 't1');
      expect(sent.single.containsKey('offline'), isFalse);
      var t1 =
          (await g.listing('s1')).guests.firstWhere((x) => x.ticketId == 't1');
      expect(t1.entered, isTrue);
      expect(t1.undoable, isTrue);

      await g.undoMark('s1', 't1');
      sent = r.server.scanBatches.expand((b) => b).toList();
      expect([for (final s in sent) s['kind']], ['manual', 'undo']);
      expect(sent[1]['target_scan_id'], sent[0]['scan_id']);
      t1 = (await g.listing('s1')).guests.firstWhere((x) => x.ticketId == 't1');
      expect(t1.entered, isFalse);
      await r.close();
    });

    test(
        'the server refusing a manual mark: refused online, taken back when '
        'it was queued', () async {
      final (r, g) = await rig();
      r.server.scanResult = (rec) => {
            'scan_id': rec['scan_id'],
            'kind': rec['kind'],
            'verdict': 'refused',
            'reason': 'already_used',
            'marked': false,
            'replayed': false,
            'conflict': false,
          };
      await expectLater(
          g.markEntered('s1', 't2'),
          throwsA(isA<MarkRefusedException>()
              .having((e) => e.reason, 'reason', 'already_used')));

      r.server.offline = true;
      await g.markEntered('s1', 't1');
      expect(r.repo.manualMarkId('s1', 't1'), isNotNull);
      r.server.offline = false;
      await r.engine.uploadOrg('o1');
      final l = await g.listing('s1');
      expect(l.guests.firstWhere((x) => x.ticketId == 't1').entered, isFalse,
          reason: 'the phone\'s own mark is gone once the server said no');
      expect(r.repo.manualMarkId('s1', 't1'), isNull,
          reason: 'no undo for a mark the server rejected');
      expect(l.guests.firstWhere((x) => x.ticketId == 't1').undoable, isFalse);
      await r.close();
    });

    group('offline manual mark is decided like a scan', () {
      Future<void> refused(
          ApiGuestsRepository g, Rig r, String id, String reason) async {
        r.server.offline = true;
        await expectLater(
            g.markEntered('s1', id),
            throwsA(isA<MarkRefusedException>()
                .having((e) => e.reason, 'reason', reason)));
        expect(r.store.peek('o1', 's1')!.queue, isEmpty,
            reason: 'a refusal queues nothing');
      }

      test('a: own entry with its undo pending still refuses', () async {
        final (r, g) = await rig();
        r.server.offline = true;
        await g.markEntered('s1', 't1');
        await g.undoMark('s1', 't1');
        await expectLater(
            g.markEntered('s1', 't1'), throwsA(isA<MarkRefusedException>()));
        expect(r.store.peek('o1', 's1')!.queue, hasLength(2));
        await r.close();
      });

      test('b: a copy past valid_until decides nothing', () async {
        final (r, g) = await rig();
        r.phone = r.phone.add(const Duration(hours: 13));
        await refused(g, r, 't1', 'copy_expired');
        await r.close();
      });

      test('c: a cancelled session admits nobody', () async {
        final r = Rig();
        r.server.session = {...r.server.session, 'status': 'cancelled'};
        await r.ready(tickets: [tk('t1')]);
        final g = ApiGuestsRepository(r.client, r.engine, r.repo);
        await refused(g, r, 't1', 'cancelled');
        await r.close();
      });

      test('d: doors not open', () async {
        final r = Rig();
        r.server.session = {
          ...r.server.session,
          'doors_open_at': '2026-12-05T18:00:00Z'
        };
        await r.ready(tickets: [tk('t1')]);
        final g = ApiGuestsRepository(r.client, r.engine, r.repo);
        await refused(g, r, 't1', 'doors_not_open');
        await r.close();
      });

      test('e: a ticket the copy does not hold', () async {
        final (r, g) = await rig();
        await refused(g, r, 'ghost', 'not_found');
        await r.close();
      });

      test('cancelled and already entered tickets', () async {
        final (r, g) = await rig();
        await refused(g, r, 't4', 'cancelled');
        await refused(g, r, 't3', 'already_used');
        await r.close();
      });
    });

    test(
        'an override on a yellow code C and a later sync that makes C '
        'ticket X: X counts as entered and cannot be marked', () async {
      final (r, g) = await rig();
      r.server.offline = true;
      final yellow = await r.repo.submit('s1', 'CX');
      expect(yellow.verdict, ScanVerdict.needsDecision);
      await r.repo.decide('s1', 'CX', admit: true);
      r.server.offline = false;
      r.server.changes.add({
        'tickets': [
          tk('tx', holder: 'Xavier', codes: [code('CX')])
        ],
      });
      await r.engine.syncSession('o1', 's1');
      final tx =
          (await g.listing('s1')).guests.firstWhere((x) => x.ticketId == 'tx');
      expect(tx.entered, isTrue, reason: 'this phone let code CX in');
      await expectLater(
          g.markEntered('s1', 'tx'),
          throwsA(isA<MarkRefusedException>()
              .having((e) => e.reason, 'reason', 'already_used')));
      await r.engine.idle;
      final kinds = [
        for (final b in r.server.scanBatches) ...b.map((x) => x['kind'])
      ];
      expect(kinds, isNot(contains('manual')),
          reason: 'the server is never asked about the ticket');
      await r.close();
    });

    test(
        'a typed human code admitted offline, later a ticket of that code: '
        'barcode scan, manual mark and list all see it entered', () async {
      final (r, g) = await rig();
      r.server.offline = true;
      final yellow = await r.repo.submit('s1', 'k7m2-pq8x');
      expect(yellow.verdict, ScanVerdict.needsDecision);
      await r.repo.decide('s1', 'k7m2-pq8x', admit: true);
      r.server.changes.add({
        'tickets': [
          tk('tx',
              holder: 'Xavier',
              codes: [code('2000000000001'), code('K7M2PQ8X', source: 'human')])
        ],
      });
      r.server.offline = false;
      await r.engine.syncSession('o1', 's1');
      r.server.offline = true;
      final scan = await r.repo.submit('s1', '2000000000001');
      expect(scan.verdict, ScanVerdict.refused);
      expect(scan.reason, RefusalReason.alreadyUsed);
      await expectLater(
          g.markEntered('s1', 'tx'),
          throwsA(isA<MarkRefusedException>()
              .having((e) => e.reason, 'reason', 'already_used')));
      final tx =
          (await g.listing('s1')).guests.firstWhere((x) => x.ticketId == 'tx');
      expect(tx.entered, isTrue);
      await r.close();
    });

    test('a late server answer to a mark the phone refused is not lost',
        () async {
      final r = Rig(decisionTimeout: const Duration(milliseconds: 50));
      r.server.scanDelay = const Duration(milliseconds: 300);
      await r.ready(tickets: [tk('t4', holder: 'Pavel', state: 'cancelled')]);
      final g = ApiGuestsRepository(r.client, r.engine, r.repo);
      await expectLater(
          g.markEntered('s1', 't4'),
          throwsA(isA<MarkRefusedException>()
              .having((e) => e.reason, 'reason', 'cancelled')));
      for (var i = 0; i < 100; i++) {
        if ((await r.engine.log('o1')).isNotEmpty) break;
        await Future<void>.delayed(const Duration(milliseconds: 20));
      }
      final log = await r.engine.log('o1');
      expect(log, hasLength(1));
      expect(log.single.serverAdmitted, isTrue);
      expect(log.single.phoneAdmitted, isFalse);
      expect(r.repo.manualMarkId('s1', 't4'), isNotNull);
      final own = r.store.peek('o1', 's1')!.overlay;
      expect(own.single.ticketId, 't4');
      expect(own.single.manual, isTrue);
      await r.close();
    });

    test(
        'M1: the undo of a mark survives the changes sync that drops the '
        'overlay entry', () async {
      final (r, g) = await rig();
      await g.markEntered('s1', 't1');
      final markId = r.server.scanBatches.expand((b) => b).single['scan_id'];
      // the server's journal now shows the entry: the overlay entry goes
      r.server.changes.add({
        'tickets': [
          tk('t1',
              holder: 'Anna Novak',
              enteredAt: r.phone,
              inside: true,
              firstEntry: {'at': r.phone.toIso8601String()})
        ],
      });
      await r.engine.syncSession('o1', 's1');
      expect(r.store.peek('o1', 's1')!.overlay, isEmpty);
      var t1 =
          (await g.listing('s1')).guests.firstWhere((x) => x.ticketId == 't1');
      expect(t1.entered, isTrue);
      expect(t1.undoable, isTrue);

      r.server.changes.add({
        'tickets': [tk('t1', holder: 'Anna Novak')],
      });
      await g.undoMark('s1', 't1');
      await r.engine.syncSession('o1', 's1');
      final sent = r.server.scanBatches.expand((b) => b).toList();
      expect(sent.last['kind'], 'undo');
      expect(sent.last['target_scan_id'], markId);
      t1 = (await g.listing('s1')).guests.firstWhere((x) => x.ticketId == 't1');
      expect(t1.entered, isFalse);
      await r.close();
    });
  });

  group('guest list screen', () {
    Guest guest(String id, String name,
            {bool vip = false, bool entered = false, bool undoable = false}) =>
        Guest(
          ticketId: id,
          number: 'N-$id',
          code: '',
          orderNo: 'O-$id',
          name: name,
          category: 'Stalls',
          seat: 'Row 1',
          vip: vip,
          entered: entered,
          undoable: undoable,
          enteredAt: entered ? DateTime(2026, 11, 28, 11, 30) : null,
          enteredGate: entered ? 'Door A' : null,
        );

    testWidgets('manual refusal explains when the doors open', (tester) async {
      final repo = _FakeGuests([guest('a', 'Anna Novak')])
        ..refusal = MarkRefusedException('doors_not_open',
            opensAt: DateTime(2027, 3, 20, 18));
      await pumpApp(tester,
          device: organizer,
          size: const Size(360, 4000),
          go: '/session/s1/guests',
          overrides: [guestsRepositoryProvider.overrideWithValue(repo)]);
      await tester.tap(find.text('Mark as entered'));
      await tester.pumpAndSettle();
      expect(find.textContaining('Entrance is not open yet'), findsOneWidget);
      expect(find.textContaining('2027'), findsOneWidget);
      expect(repo.marked, isEmpty);
    });

    testWidgets('search, filters, manual mark and undo', (tester) async {
      final repo = _FakeGuests([
        guest('a', 'Anna Novak'),
        guest('b', 'Hana Levi', vip: true),
        guest('c', 'Eva Svobodova', entered: true),
      ]);
      await pumpApp(tester,
          device: organizer,
          size: const Size(360, 4000),
          go: '/session/s1/guests',
          overrides: [guestsRepositoryProvider.overrideWithValue(repo)]);
      expect(find.text('Anna Novak'), findsOneWidget);
      expect(find.textContaining('Entered at 11:30 · Door A'), findsOneWidget);

      await tester.enterText(find.byType(TextField), 'O-b');
      await tester.pumpAndSettle();
      expect(find.text('Hana Levi'), findsOneWidget);
      expect(find.text('Anna Novak'), findsNothing);

      await tester.enterText(find.byType(TextField), '');
      await tester.tap(find.text('VIP').first);
      await tester.pumpAndSettle();
      expect(find.text('Anna Novak'), findsNothing);
      expect(find.text('Hana Levi'), findsOneWidget);
      await tester.tap(find.text('VIP').first);
      await tester.tap(find.text('Not entered').first);
      await tester.pumpAndSettle();
      expect(find.text('Eva Svobodova'), findsNothing);

      // mark: 48 dp target, then the snack and the undo button
      final mark = find.widgetWithText(FilledButton, 'Mark as entered').first;
      expect(tester.getSize(mark).height, greaterThanOrEqualTo(48));
      await tester.tap(mark);
      await tester.pumpAndSettle();
      expect(repo.marked, ['a']);
      expect(find.text('Anna Novak marked as entered'), findsOneWidget);

      await tester.tap(find.text('Not entered').first); // filter off
      await tester.pumpAndSettle();
      final undo = find.widgetWithText(OutlinedButton, 'Undo mark');
      expect(undo, findsOneWidget);
      expect(tester.getSize(undo).height, greaterThanOrEqualTo(48));
      await tester.tap(undo);
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('undo-mark-yes')));
      await tester.pumpAndSettle();
      expect(repo.unmarked, ['a']);
      expect(find.widgetWithText(OutlinedButton, 'Undo mark'), findsNothing);
    });

    testWidgets('tickets without names show the ticket number as title',
        (tester) async {
      final repo = _FakeGuests([guest('a', '')], names: false);
      await pumpApp(tester,
          device: organizer,
          go: '/session/s1/guests',
          overrides: [guestsRepositoryProvider.overrideWithValue(repo)]);
      expect(find.text('Ticket N-a'), findsOneWidget);
      await tester.enterText(find.byType(TextField), 'N-a');
      await tester.pumpAndSettle();
      expect(find.text('Ticket N-a'), findsOneWidget);
    });

    testWidgets('erasure hides an open list and dialog while reloading',
        (tester) async {
      final repo = _FakeGuests([
        guest('a', 'Anna Novak', entered: true, undoable: true),
      ]);
      final container = await pumpApp(tester,
          device: organizer,
          go: '/session/s1/guests',
          overrides: [guestsRepositoryProvider.overrideWithValue(repo)]);
      await tester.tap(find.widgetWithText(OutlinedButton, 'Undo mark'));
      await tester.pumpAndSettle();
      expect(find.textContaining('Anna Novak'), findsWidgets);

      final cleaned = Completer<GuestListing>();
      repo.delayedListing = cleaned.future;
      container.read(guestNamesRevisionProvider('s1').notifier).state++;
      await tester.pump();
      expect(
          find.textContaining('Anna Novak', skipOffstage: false), findsNothing);
      expect(find.textContaining('Ticket N-a'), findsOneWidget);

      cleaned.complete(GuestListing([
        guest('a', '', entered: true, undoable: true),
      ], namesIncluded: false));
      await tester.tap(find.byKey(const ValueKey('undo-mark-yes')));
      await tester.pumpAndSettle();
      expect(find.text('Ticket N-a'), findsOneWidget);
      expect(repo.unmarked, ['a']);
    });

    testWidgets(
        'a controller pass past the names time keeps the list, '
        'without names', (tester) async {
      final repo = _FakeGuests([guest('a', '')], names: false);
      await pumpApp(tester,
          device: controllerWithGuests,
          go: '/session/s1/guests',
          overrides: [guestsRepositoryProvider.overrideWithValue(repo)]);
      expect(find.text('Ticket N-a'), findsOneWidget);
      await tester.enterText(find.byType(TextField), 'N-a');
      await tester.pumpAndSettle();
      expect(find.text('Ticket N-a'), findsOneWidget);
    });

    testWidgets('a controller without the pass switch gets no list',
        (tester) async {
      final repo = _FakeGuests([guest('a', 'Anna Novak')]);
      await pumpApp(tester,
          device: controller,
          go: '/session/s1/guests',
          overrides: [guestsRepositoryProvider.overrideWithValue(repo)]);
      expect(find.text('Anna Novak'), findsNothing);
    });

    testWidgets('a controller pass with names gets the list', (tester) async {
      final repo = _FakeGuests([guest('a', 'Anna Novak')]);
      await pumpApp(tester,
          device: controllerWithGuests,
          go: '/session/s1/guests',
          overrides: [guestsRepositoryProvider.overrideWithValue(repo)]);
      expect(find.text('Anna Novak'), findsOneWidget);
    });

    testWidgets('the scan screen hides the list from a controller without it',
        (tester) async {
      await pumpApp(tester, device: controller, go: '/session/s1/scan');
      expect(find.byTooltip('Guest list'), findsNothing);
    });

    testWidgets('the scan screen shows the list button with names',
        (tester) async {
      final withNames = _FakeGuests([guest('a', 'Anna Novak')]);
      await pumpApp(tester,
          device: controllerWithGuests,
          go: '/session/s1/scan',
          overrides: [guestsRepositoryProvider.overrideWithValue(withNames)]);
      expect(find.byTooltip('Guest list'), findsOneWidget);
    });

    for (final loc in const ['ru', 'cs', 'es', 'he']) {
      testWidgets('lays out on $loc at x1.6 without overflow', (tester) async {
        final repo = _FakeGuests([
          guest('a', 'Anna Novak'),
          guest('b', 'Hana Levi', vip: true, entered: true, undoable: true),
        ]);
        await pumpApp(tester,
            device: organizer,
            locale: Locale(loc),
            textScale: 1.6,
            go: '/session/s1/guests',
            overrides: [guestsRepositoryProvider.overrideWithValue(repo)]);
        expect(tester.takeException(), isNull);
        expect(find.text('Anna Novak'), findsOneWidget);
      });
    }
  });
}

class _FakeGuests implements GuestsRepository {
  _FakeGuests(this.guests, {this.names = true});
  List<Guest> guests;
  Future<GuestListing>? delayedListing;
  final bool names;
  MarkRefusedException? refusal;
  final marked = <String>[];
  final unmarked = <String>[];

  @override
  Future<List<Guest>> list(String sessionId) async => guests;

  @override
  Future<GuestListing> listing(String sessionId) =>
      delayedListing ??
      Future.value(GuestListing(guests, namesIncluded: names));

  @override
  Future<void> markEntered(String sessionId, String ticketId) async {
    if (refusal != null) throw refusal!;
    marked.add(ticketId);
    guests = [
      for (final g in guests)
        g.ticketId == ticketId
            ? g.copyWith(
                entered: true,
                enteredAt: DateTime(2026, 11, 28, 12),
                undoable: true)
            : g
    ];
  }

  @override
  Future<void> undoMark(String sessionId, String ticketId) async {
    unmarked.add(ticketId);
    guests = [
      for (final g in guests) g.ticketId == ticketId ? g.notEntered() : g
    ];
  }
}
