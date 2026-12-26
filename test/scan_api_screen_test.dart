import 'package:arenasoldout_macs/data/memory_repositories.dart';
import 'package:arenasoldout_macs/data/providers.dart';
import 'package:arenasoldout_macs/data/repositories.dart';
import 'package:arenasoldout_macs/domain/models.dart';
import 'package:arenasoldout_macs/features/scan/scan_result_view.dart';
import 'package:arenasoldout_macs/features/scan/scan_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'fake_scan_engine.dart';
import 'helpers.dart';

/// A scan repository that does what the test says.
class ScriptedScan implements ScanRepository {
  ScriptedScan({this.last});

  /// Thrown by the next submits (the first one is used, then dropped).
  final List<Object> submitErrors = [];
  Object? decideError;
  ScanResult result = const ScanResult(verdict: ScanVerdict.admitted);
  LastAdmission? last;
  final submits = <String>[];
  final undoIds = <String>[];
  int counterReads = 0;

  @override
  Future<ScanResult> submit(String sessionId, String code,
      {bool checkOnly = false}) async {
    submits.add(code);
    if (submitErrors.isNotEmpty) throw submitErrors.removeAt(0);
    return result;
  }

  @override
  Future<void> decide(String sessionId, String code,
      {required bool admit}) async {
    if (decideError != null) throw decideError!;
  }

  @override
  Future<ScanStatus> status(String sessionId) async => const ScanStatus(
      entered: 1, total: 9, connection: LinkState.online, unsynced: 0);

  @override
  Future<void> syncNow() async {}

  @override
  LastAdmission? lastAdmission(String sessionId) => last;

  @override
  Future<void> undoLast(String sessionId, String scanId) async {
    undoIds.add(scanId);
  }

  @override
  Future<void> refreshCounters(String sessionId) async => counterReads++;
}

const _closedPass =
    DeviceInfo(name: 'Door 1', role: DeviceRole.controller, passClosed: true);

Future<void> open(
  WidgetTester tester,
  ScriptedScan scan, {
  Locale locale = const Locale('en'),
  double textScale = 1.0,
  DeviceInfo device = organizer,
  String go = '/session/s1/scan',
}) async {
  await pumpApp(tester,
      device: device,
      go: go,
      engine: FakeScanEngine(),
      locale: locale,
      textScale: textScale,
      overrides: [scanRepositoryProvider.overrideWithValue(scan)]);
}

Future<void> manual(WidgetTester tester, String code) async {
  await tester.tap(find.byKey(const ValueKey('manual-entry')));
  await tester.pumpAndSettle();
  await tester.enterText(find.byKey(const ValueKey('manual-field')), code);
  await tester.tap(find.byKey(const ValueKey('manual-submit')));
  await tester.pumpAndSettle();
}

Finder key(String k) => find.byKey(ValueKey(k));

bool manualEnabled(WidgetTester tester) =>
    tester.widget<FilledButton>(key('manual-entry')).onPressed != null;

void main() {
  group('no answer', () {
    testWidgets('"not confirmed": no result colour, scan again works',
        (tester) async {
      final scan = ScriptedScan()
        ..submitErrors.add(const ScanNotConfirmedException());
      await open(tester, scan);
      await manual(tester, 'ABC');
      expect(key('scan-not-confirmed'), findsOneWidget);
      expect(find.text('NOT CONFIRMED'), findsOneWidget);
      expect(find.textContaining('Scan again'), findsWidgets);
      expect(find.byType(ScanResultView), findsNothing);
      expect(find.text('ENTRY OK'), findsNothing);
      expect(find.text('DENIED'), findsNothing);

      await tester.tap(key('not-confirmed-dismiss'));
      await tester.pumpAndSettle();
      expect(key('scan-not-confirmed'), findsNothing);
      expect(manualEnabled(tester), isTrue);

      await manual(tester, 'ABC');
      expect(scan.submits, ['ABC', 'ABC']);
      expect(find.text('ENTRY OK'), findsOneWidget);
    });

    testWidgets('a replayed admission shows green', (tester) async {
      final scan = ScriptedScan()
        ..result = const ScanResult(
            verdict: ScanVerdict.admitted, replayed: true, scanId: 'x');
      await open(tester, scan);
      await manual(tester, 'ABC');
      expect(find.text('ENTRY OK'), findsOneWidget);
      expect(find.byIcon(Icons.check_circle), findsOneWidget);
    });
  });

  group('last admission', () {
    LastAdmission last() => LastAdmission(label: 'A-1001', at: fixedNow);

    testWidgets('last admission is read only',
        (tester) async {
      final scan = ScriptedScan(last: last());
      await open(tester, scan);
      expect(key('last-admission'), findsOneWidget);
      expect(find.text('Last: A-1001 admitted'), findsOneWidget);

      expect(key('undo-button'), findsNothing);
      expect(scan.undoIds, isEmpty);
    });

    testWidgets('a scan made on this phone brings the strip', (tester) async {
      final scan = ScriptedScan();
      await open(tester, scan);
      expect(key('last-admission'), findsNothing);
      scan.last = last();
      await manual(tester, 'ABC');
      expect(key('last-admission'), findsOneWidget);
      expect(key('undo-button'), findsNothing);
    });
  });

  group('decision', () {
    testWidgets('override_not_allowed is shown as a message', (tester) async {
      final scan = ScriptedScan()
        ..result =
            const ScanResult(verdict: ScanVerdict.needsDecision, code: 'ZZ')
        ..decideError = const OverrideNotAllowedException();
      await open(tester, scan);
      await manual(tester, 'ZZ');
      await tester.tap(find.text('Let in'));
      await tester.pumpAndSettle();
      expect(find.text('This device may not decide on this ticket.'),
          findsOneWidget);
      expect(find.byType(ScanResultView), findsNothing);
    });
  });

  group('closed pass', () {
    testWidgets('a 403 pass_closed from the server closes the screen',
        (tester) async {
      final scan = ScriptedScan()
        ..submitErrors.add(const PassClosedException());
      await open(tester, scan);
      await manual(tester, 'ABC');
      expect(key('pass-closed'), findsOneWidget);
      expect(find.text('This pass is closed'), findsOneWidget);
      expect(key('manual-entry'), findsNothing);
      expect(find.byType(ScanResultView), findsNothing);
    });

    testWidgets('pass.state closed in me: the same state from the start',
        (tester) async {
      final scan = ScriptedScan();
      await open(tester, scan, device: _closedPass);
      expect(key('pass-closed'), findsOneWidget);
      expect(key('manual-entry'), findsNothing);
      expect(scan.submits, isEmpty);
    });

    testWidgets('the sessions screen shows a banner', (tester) async {
      await pumpApp(tester, device: _closedPass, go: '/sessions');
      expect(key('pass-closed-banner'), findsOneWidget);
      expect(find.textContaining('Ask the organizer to extend it'),
          findsOneWidget);
    });

    testWidgets('an open pass has no banner', (tester) async {
      await pumpApp(tester, device: controller, go: '/sessions');
      expect(key('pass-closed-banner'), findsNothing);
    });
  });

  for (final locale in [const Locale('en'), const Locale('he')]) {
    group('no overflow on ${locale.languageCode} at text scale 1.6', () {
      testWidgets('not confirmed', (tester) async {
        final scan = ScriptedScan()
          ..submitErrors.add(const ScanNotConfirmedException());
        await open(tester, scan, locale: locale, textScale: 1.6);
        await manual(tester, 'ABC');
        expect(key('scan-not-confirmed'), findsOneWidget);
        expect(tester.takeException(), isNull);
      });

      testWidgets('closed pass on the scan screen', (tester) async {
        await open(tester, ScriptedScan(),
            device: _closedPass, locale: locale, textScale: 1.6);
        expect(key('pass-closed'), findsOneWidget);
        expect(tester.takeException(), isNull);
      });

      testWidgets('closed pass banner on the sessions screen', (tester) async {
        await pumpApp(tester,
            device: _closedPass,
            go: '/sessions',
            locale: locale,
            textScale: 1.6);
        expect(key('pass-closed-banner'), findsOneWidget);
        expect(tester.takeException(), isNull);
      });

      testWidgets('read only admission label', (tester) async {
        final scan = ScriptedScan(
            last: LastAdmission(label: 'A-1001-LONG-NUMBER', at: fixedNow));
        await open(tester, scan, locale: locale, textScale: 1.6);
        expect(key('last-admission'), findsOneWidget);
        expect(tester.takeException(), isNull);
        expect(key('undo-button'), findsNothing);
      });

      testWidgets('override message', (tester) async {
        final scan = ScriptedScan()
          ..result =
              const ScanResult(verdict: ScanVerdict.needsDecision, code: 'ZZ')
          ..decideError = const OverrideNotAllowedException();
        await open(tester, scan, locale: locale, textScale: 1.6);
        await manual(tester, 'ZZ');
        await tester.ensureVisible(find.byIcon(Icons.check));
        await tester.tap(find.byIcon(Icons.check));
        await tester.pumpAndSettle();
        expect(key('override-message'), findsOneWidget);
        expect(tester.takeException(), isNull);
      });

      for (final r in [
        RefusalReason.exitDisabled,
        RefusalReason.notInside,
        RefusalReason.other,
      ]) {
        testWidgets('refusal ${r.name}', (tester) async {
          final scan = ScriptedScan()
            ..result = ScanResult(verdict: ScanVerdict.refused, reason: r);
          await open(tester, scan, locale: locale, textScale: 1.6);
          await manual(tester, 'ZZ');
          expect(find.byType(ScanResultView), findsOneWidget);
          expect(tester.takeException(), isNull);
        });
      }
    });
  }

  test('demo build: the memory repository undoes the last entry', () async {
    var now = fixedNow;
    final store = MemoryStore(now: () => now, pairedAs: controller);
    final repo = MemoryScanRepository(store);
    final code =
        store.guests('s1').firstWhere((g) => g.isActive && !g.entered).code;
    final before = (await repo.status('s1')).entered;
    expect(repo.lastAdmission('s1'), isNull);
    await expectLater(
        repo.undoLast('s1', 'x'), throwsA(isA<UndoRefusedException>()));
    await repo.submit('s1', code);
    expect(repo.lastAdmission('s1')?.label, code);
    expect((await repo.status('s1')).entered, before + 1);
    await repo.undoLast('s1', repo.lastAdmission('s1')!.scanId);
    expect((await repo.status('s1')).entered, before);
    expect(repo.lastAdmission('s1'), isNull);

    await repo.submit('s1', code);
    final id = (repo.lastAdmission('s1') ?? (throw 'no last')).scanId;
    now = now.add(const Duration(minutes: 16));
    expect(repo.lastAdmission('s1'), isNull);
    await expectLater(
        repo.undoLast('s1', id),
        throwsA(isA<UndoRefusedException>()
            .having((e) => e.refusal, 'refusal', UndoRefusal.tooLate)));
  });

  test('ScanScreen is what these tests drive', () {
    expect(const ScanScreen(sessionId: 's1').sessionId, 's1');
  });
}
