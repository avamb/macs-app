import 'package:arenasoldout_macs/data/api_repositories.dart';
import 'package:arenasoldout_macs/data/providers.dart';
import 'package:arenasoldout_macs/data/repositories.dart';
import 'package:arenasoldout_macs/domain/models.dart';
import 'package:arenasoldout_macs/features/guests/guests_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'helpers.dart';
import 'offline_test.dart' show Rig, tk;

/// The guest list of the real repository over the offline copy (G.9).
void main() {
  group('guest list from the offline copy', () {
    Map<String, dynamic> vipOf(Map<String, dynamic> t) => {...t, 'vip': true};

    Future<(Rig, ApiGuestsRepository)> rig({bool names = true}) async {
      final r = Rig();
      r.server.namesIncluded = names;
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
      expect(ids(filterGuests(all, onlyVip: true, onlyNotEntered: true)),
          ['t2']);
      await r.close();
    });

    test('a copy without names has no names in the list', () async {
      final (r, g) = await rig(names: false);
      final l = await g.listing('s1');
      expect(l.namesIncluded, isFalse);
      expect(l.guests.every((x) => x.name.isEmpty), isTrue);
      // a controller pass does not get the list then, an organizer does
      expect(guestListVisible(controllerWithGuests, l), isFalse);
      expect(guestListVisible(organizer, l), isTrue);
      // search still finds the ticket by its number
      expect(filterGuests(l.guests, query: 'N-t2'), hasLength(1));
      await r.close();
    });

    test('a controller pass sees the list only with names, and only if '
        'allowed', () async {
      final (r, g) = await rig();
      final l = await g.listing('s1');
      expect(guestListVisible(controllerWithGuests, l), isTrue);
      expect(guestListVisible(controller, l), isFalse);
      expect(guestListVisible(null, l), isFalse);
      expect(guestListVisible(controllerWithGuests, null), isFalse);
      await r.close();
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

    test('a manual mark offline is a queued `manual` scan, shown at once, '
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
      expect(() => g.markEntered('s1', 't1'),
          throwsA(isA<MarkRefusedException>()));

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

    test('undo of an offline manual mark rides behind it, and the list '
        'shows the guest as not entered', () async {
      final (r, g) = await rig();
      r.server.offline = true;
      await g.markEntered('s1', 't1');
      await g.undoMark('s1', 't1');

      final l = await g.listing('s1');
      final t1 = l.guests.firstWhere((x) => x.ticketId == 't1');
      expect(t1.entered, isFalse);
      expect(t1.undoable, isFalse);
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
      var t1 = (await g.listing('s1'))
          .guests
          .firstWhere((x) => x.ticketId == 't1');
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

    test('the server refusing a manual mark: refused online, taken back when '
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
      r.server.offline = false;
      await r.engine.uploadOrg('o1');
      final l = await g.listing('s1');
      expect(l.guests.firstWhere((x) => x.ticketId == 't1').entered, isFalse,
          reason: 'the phone\'s own mark is gone once the server said no');
      await r.close();
    });

    test('a cancelled or entered ticket is not marked at all', () async {
      final (r, g) = await rig();
      await expectLater(g.markEntered('s1', 't4'),
          throwsA(isA<MarkRefusedException>()));
      await expectLater(g.markEntered('s1', 't3'),
          throwsA(isA<MarkRefusedException>()));
      expect(r.server.scanBatches, isEmpty);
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

    testWidgets('a controller pass without names in the copy gets no list',
        (tester) async {
      final repo = _FakeGuests([guest('a', '')], names: false);
      await pumpApp(tester,
          device: controllerWithGuests,
          go: '/session/s1/guests',
          overrides: [guestsRepositoryProvider.overrideWithValue(repo)]);
      expect(find.text('Ticket N-a'), findsNothing);
      expect(find.byType(TextField), findsNothing);
      expect(find.text('Mark as entered'), findsNothing);
      expect(find.textContaining('no guest names'), findsOneWidget);
    });

    testWidgets('a controller pass with names gets the list', (tester) async {
      final repo = _FakeGuests([guest('a', 'Anna Novak')]);
      await pumpApp(tester,
          device: controllerWithGuests,
          go: '/session/s1/guests',
          overrides: [guestsRepositoryProvider.overrideWithValue(repo)]);
      expect(find.text('Anna Novak'), findsOneWidget);
    });

    testWidgets('the scan screen offers the list only when it is available',
        (tester) async {
      final noNames = _FakeGuests([guest('a', '')], names: false);
      await pumpApp(tester,
          device: controllerWithGuests,
          go: '/session/s1/scan',
          overrides: [guestsRepositoryProvider.overrideWithValue(noNames)]);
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
  final bool names;
  final marked = <String>[];
  final unmarked = <String>[];

  @override
  Future<List<Guest>> list(String sessionId) async => guests;

  @override
  Future<GuestListing> listing(String sessionId) async =>
      GuestListing(guests, namesIncluded: names);

  @override
  Future<void> markEntered(String sessionId, String ticketId) async {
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
