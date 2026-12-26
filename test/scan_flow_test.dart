import 'package:arenasoldout_macs/data/memory_repositories.dart';
import 'package:arenasoldout_macs/data/providers.dart';
import 'package:arenasoldout_macs/data/repositories.dart';
import 'package:arenasoldout_macs/domain/models.dart';
import 'package:arenasoldout_macs/features/scan/scan_result_view.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'helpers.dart';

Finder demo(String key) => find.byKey(ValueKey('demo-$key'));

Future<void> press(WidgetTester tester, Finder f) async {
  await tester.ensureVisible(f);
  await tester.tap(f);
  await tester.pump(const Duration(milliseconds: 50));
  await tester.pump(const Duration(milliseconds: 50));
}

class _FlakySessions implements SessionsRepository {
  int calls = 0;
  @override
  Future<List<EventSession>> list() async {
    calls++;
    if (calls == 1) throw Exception('boom-secret-detail');
    return [
      EventSession(
        id: 's1',
        name: 'Evening concert',
        venue: 'Hall',
        startsAt: fixedNow,
        entered: 0,
        total: 1,
      ),
    ];
  }

  @override
  Future<EventSession?> byId(String id) async => null;
  @override
  Future<SessionSummary> summary(String sessionId) =>
      throw UnimplementedError();
}

/// Delegates to the in-memory repository but fails on request.
class _FailingScan implements ScanRepository {
  _FailingScan(this.inner, {this.failSubmit = false, this.failDecide = false});
  final ScanRepository inner;
  final bool failSubmit;
  final bool failDecide;

  @override
  Future<ScanResult> submit(String sessionId, String code,
      {bool checkOnly = false}) async {
    if (failSubmit) throw Exception('boom-submit-secret');
    return inner.submit(sessionId, code, checkOnly: checkOnly);
  }

  @override
  Future<void> decide(String sessionId, String code,
      {required bool admit}) async {
    if (failDecide) throw Exception('boom-decide-secret');
    return inner.decide(sessionId, code, admit: admit);
  }

  @override
  Future<void> syncNow() => inner.syncNow();

  @override
  Future<ScanStatus> status(String sessionId) => inner.status(sessionId);

  @override
  LastAdmission? lastAdmission(String sessionId) =>
      inner.lastAdmission(sessionId);

  @override
  Future<void> undoLast(String sessionId, String scanId) =>
      inner.undoLast(sessionId, scanId);

  @override
  Future<void> refreshCounters(String sessionId) =>
      inner.refreshCounters(sessionId);
}

const _loadErrorText = 'Could not load. Check the connection and try again.';

void main() {
  testWidgets('language before connecting', (tester) async {
    final c = await pumpApp(tester);
    await tester.tap(find.byKey(const ValueKey('pair-language')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Русский').last);
    await tester.pumpAndSettle();
    expect(c.read(localeProvider), const Locale('ru'));
    expect(find.text('Привяжите телефон'), findsOneWidget);
  });

  testWidgets('demo codes are hidden on the pairing screen without DEMO',
      (tester) async {
    await pumpApp(tester);
    expect(find.text('Connect this phone'), findsOneWidget);
    expect(find.textContaining('ORG00001'), findsNothing);
  });

  testWidgets('demo scan elements are hidden without DEMO', (tester) async {
    await pumpApp(tester, device: organizer, go: '/session/s1/scan');
    expect(demo('valid'), findsNothing);
    expect(demo('offline'), findsNothing);
    expect(find.byType(SwitchListTile), findsNothing);
    expect(find.text('Demo scans (no camera)'), findsNothing);
  });

  testWidgets('demo codes show on the pairing screen with DEMO',
      (tester) async {
    await pumpApp(tester, demo: true);
    expect(find.textContaining('ORG00001'), findsOneWidget);
  });

  testWidgets('demo scan elements show with DEMO', (tester) async {
    await pumpApp(tester,
        demo: true, device: organizer, go: '/session/s1/scan');
    expect(demo('offline'), findsOneWidget);
    for (final k in [
      'valid', 'vip', 'used', 'refunded', 'cancelled', 'wrong-session',
      'wrong-gate', 'not-open', 'sample', 'unknown', //
    ]) {
      expect(demo(k), findsOneWidget, reason: k);
    }
  });

  testWidgets('green appears, then closes by itself', (tester) async {
    await pumpApp(tester,
        demo: true, device: organizer, go: '/session/s1/scan');
    await press(tester, demo('valid'));
    expect(find.text('ENTRY OK'), findsOneWidget);
    await tester.pump(
        ScanResultView.autoCloseDelay + const Duration(milliseconds: 100));
    expect(find.text('ENTRY OK'), findsNothing);
  });

  testWidgets('red stays until touched', (tester) async {
    await pumpApp(tester,
        demo: true, device: organizer, go: '/session/s1/scan');
    await press(tester, demo('refunded'));
    expect(find.text('DENIED'), findsOneWidget);
    expect(find.text('Ticket was refunded'), findsOneWidget);
    await tester.pump(const Duration(seconds: 20));
    expect(find.text('DENIED'), findsOneWidget);
    await tester.tap(find.byType(ScanResultView));
    await tester.pump();
    expect(find.text('DENIED'), findsNothing);
  });

  testWidgets('every demo button gives its reason on screen', (tester) async {
    await pumpApp(tester,
        demo: true, device: organizer, go: '/session/s1/scan');
    const expected = {
      'used': 'Already entered',
      'refunded': 'Ticket was refunded',
      'cancelled': 'Ticket was cancelled',
      'wrong-session': 'Ticket is for another session',
      'wrong-gate': 'Wrong entrance. Use: Side door',
      'not-open': 'Entrance opens at 14:00',
      'sample': 'Sample ticket, not valid',
      'unknown': 'Unknown code',
    };
    for (final e in expected.entries) {
      await press(tester, demo(e.key));
      expect(
          find.descendant(
              of: find.byType(ScanResultView), matching: find.text(e.value)),
          findsOneWidget,
          reason: e.key);
      await tester.tap(find.byType(ScanResultView));
      await tester.pump();
    }
  });

  testWidgets('offline: banner, queue counter, upload; online sends the queue',
      (tester) async {
    final c = await pumpApp(tester,
        demo: true, device: organizer, go: '/session/s1/scan');
    expect(find.byKey(const ValueKey('offline-banner')), findsNothing);
    expect(find.text('All scans synced'), findsOneWidget);
    expect(find.text('Upload now'), findsNothing);

    await tester.tap(demo('offline'));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('offline-banner')), findsOneWidget);
    expect(find.text('No connection since 12:00'), findsOneWidget);

    await press(tester, demo('valid'));
    await tester.pump(
        ScanResultView.autoCloseDelay + const Duration(milliseconds: 100));
    await tester.pumpAndSettle();
    expect(find.text('1 scan not synced'), findsOneWidget);
    expect(find.text('Upload now'), findsOneWidget);
    // Still no connection: the button changes nothing.
    await tester.tap(find.text('Upload now'));
    await tester.pumpAndSettle();
    expect(find.text('1 scan not synced'), findsOneWidget);

    await tester.ensureVisible(demo('offline'));
    await tester.tap(demo('offline'));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('offline-banner')), findsNothing);
    expect(find.text('All scans synced'), findsOneWidget);
    expect(c.read(memoryStoreProvider).queue, isEmpty);
  });

  testWidgets('Upload now sends the queue when the connection is there',
      (tester) async {
    final c = await pumpApp(tester,
        demo: true, device: organizer, go: '/session/s1/scan');
    c
        .read(memoryStoreProvider)
        .queue
        .add((code: '1', at: fixedNow, admit: true));
    c.invalidate(scanStatusProvider('s1'));
    await tester.pumpAndSettle();
    expect(find.text('1 scan not synced'), findsOneWidget);
    await tester.tap(find.text('Upload now'));
    await tester.pumpAndSettle();
    expect(find.text('All scans synced'), findsOneWidget);
    expect(find.text('Upload now'), findsNothing);
  });

  for (final admit in [true, false]) {
    testWidgets('yellow: "${admit ? 'Let in' : 'Refuse'}" records the decision',
        (tester) async {
      final c = await pumpApp(tester,
          demo: true, device: organizer, go: '/session/s1/scan');
      await tester.tap(demo('offline'));
      await tester.pumpAndSettle();
      await press(tester, demo('unknown'));
      expect(find.text('NOT IN LIST'), findsOneWidget);
      await tester.pump(const Duration(seconds: 20));
      expect(find.text('NOT IN LIST'), findsOneWidget);

      await tester.tap(find.text(admit ? 'Let in' : 'Refuse'));
      await tester.pumpAndSettle();
      expect(find.text('NOT IN LIST'), findsNothing);
      final queue = c.read(memoryStoreProvider).queue;
      expect(queue.length, 1);
      expect(queue.single.admit, admit);
      expect(queue.single.code, '0000000000000');
      expect(find.text('1 scan not synced'), findsOneWidget);
    });
  }

  testWidgets(
      'a failed load shows translated text and Retry, never the raw error',
      (tester) async {
    final repo = _FlakySessions();
    await pumpApp(tester,
        device: organizer,
        overrides: [sessionsRepositoryProvider.overrideWithValue(repo)]);
    expect(find.text('Retry'), findsOneWidget);
    expect(find.text('Could not load. Check the connection and try again.'),
        findsOneWidget);
    expect(find.textContaining('boom'), findsNothing);
    expect(find.textContaining('Exception'), findsNothing);
    await tester.tap(find.text('Retry'));
    await tester.pumpAndSettle();
    expect(find.text('Retry'), findsNothing);
    expect(find.text('Evening concert'), findsOneWidget);
  });

  testWidgets(
      'a failed scan shows the translated error, no result, no raw text',
      (tester) async {
    await pumpApp(tester,
        demo: true,
        device: organizer,
        go: '/session/s1/scan',
        overrides: [
          scanRepositoryProvider.overrideWith((ref) => _FailingScan(
              MemoryScanRepository(ref.watch(memoryStoreProvider)),
              failSubmit: true)),
        ]);
    await press(tester, demo('valid'));
    await tester.pump();
    expect(find.text(_loadErrorText), findsOneWidget);
    expect(find.byType(ScanResultView), findsNothing);
    expect(find.textContaining('boom'), findsNothing);
  });

  testWidgets('a failed decision keeps the yellow result until it is stored',
      (tester) async {
    await pumpApp(tester,
        demo: true,
        device: organizer,
        go: '/session/s1/scan',
        overrides: [
          scanRepositoryProvider.overrideWith((ref) => _FailingScan(
              MemoryScanRepository(ref.watch(memoryStoreProvider)),
              failDecide: true)),
        ]);
    await tester.tap(demo('offline'));
    await tester.pumpAndSettle();
    await press(tester, demo('unknown'));
    expect(find.text('NOT IN LIST'), findsOneWidget);

    await tester.tap(find.text('Let in'));
    await tester.pumpAndSettle();
    expect(find.text('NOT IN LIST'), findsOneWidget);
    expect(find.text(_loadErrorText), findsOneWidget);
    expect(find.textContaining('boom'), findsNothing);
  });

  testWidgets('system back does not leave a yellow result; the buttons do',
      (tester) async {
    await pumpApp(tester,
        demo: true, device: organizer, go: '/session/s1/scan');
    await tester.tap(demo('offline'));
    await tester.pumpAndSettle();
    await press(tester, demo('unknown'));
    expect(find.text('NOT IN LIST'), findsOneWidget);

    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.text('NOT IN LIST'), findsOneWidget);

    await tester.tap(find.text('Refuse'));
    await tester.pumpAndSettle();
    expect(find.text('NOT IN LIST'), findsNothing);
  });
}
