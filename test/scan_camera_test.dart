import 'dart:async';

import 'package:arenasoldout_macs/diagnostics/diag_log.dart';

import 'package:arenasoldout_macs/data/providers.dart';
import 'package:arenasoldout_macs/data/repositories.dart';
import 'package:arenasoldout_macs/domain/models.dart';
import 'package:arenasoldout_macs/features/scan/scan_result_view.dart';
import 'package:arenasoldout_macs/scanner/scan_engine.dart';
import 'package:arenasoldout_macs/scanner/scan_logic.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'fake_scan_engine.dart';
import 'helpers.dart';

String ean(String body12) {
  for (var d = 0; d < 10; d++) {
    if (isValidEan13('$body12$d')) return '$body12$d';
  }
  throw StateError('unreachable');
}

/// Records every submit and answers green (or what [answer] says).
class RecordingScan implements ScanRepository, OnlineExitRepository {
  final exits = <String>[];
  @override
  Future<ScanResult> recordExit(String sessionId, String code) async {
    exits.add(code);
    return ScanResult(verdict: ScanVerdict.admitted, code: code);
  }

  RecordingScan({this.answer});
  final ScanResult Function(String code)? answer;
  final submits = <({String code, bool checkOnly})>[];
  Completer<void>? hold;

  @override
  Future<ScanResult> submit(String sessionId, String code,
      {bool checkOnly = false}) async {
    submits.add((code: code, checkOnly: checkOnly));
    if (hold != null) await hold!.future;
    return answer?.call(code) ??
        ScanResult(verdict: ScanVerdict.admitted, code: code);
  }

  @override
  Future<void> decide(String sessionId, String code,
      {required bool admit}) async {}
  @override
  Future<ScanStatus> status(String sessionId) async =>
      ScanStatus(entered: 0, total: 1, connection: connection, unsynced: 0);
  LinkState connection = LinkState.online;
  @override
  Future<void> syncNow() async {}
  @override
  LastAdmission? lastAdmission(String sessionId) => last;
  LastAdmission? last;
  @override
  Future<void> undoLast(String sessionId, String scanId) async {}
  @override
  Future<void> refreshCounters(String sessionId) async {}
  List<String> get codes => [for (final s in submits) s.code];
}

final a = ean('210000100001');
final b = ean('210000100002');
final t0 = fixedNow;

Future<ProviderContainer> open(
  WidgetTester tester, {
  required FakeScanEngine engine,
  RecordingScan? scan,
  bool enableExit = false,
  FakeAwake? awake,
  FakeSettings? settings,
  Locale locale = const Locale('en'),
  double textScale = 1.0,
}) =>
    pumpApp(tester,
        device: organizer,
        go: '/session/s1/scan',
        engine: engine,
        awake: awake,
        settings: settings,
        locale: locale,
        textScale: textScale,
        overrides: [
          if (enableExit)
            sessionProvider('s1').overrideWith((ref) async => EventSession(
                id: 's1',
                name: 'Gate',
                venue: 'Hall',
                startsAt: fixedNow,
                entered: 1,
                total: 1,
                exitEnabled: true)),
          if (scan != null) scanRepositoryProvider.overrideWithValue(scan),
        ]);

Future<void> settle(WidgetTester tester) async {
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 50));
}

Future<void> typeWedge(WidgetTester tester, String code,
    {bool enter = true}) async {
  for (final ch in code.split('')) {
    await tester.sendKeyDownEvent(LogicalKeyboardKey.digit1, character: ch);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.digit1);
  }
  if (enter) {
    await tester.sendKeyDownEvent(LogicalKeyboardKey.enter);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.enter);
  }
  await settle(tester);
}

Future<void> chooseMode(WidgetTester tester, String key) async {
  await tester.tap(find.byKey(const ValueKey('mode-button')));
  await tester.pumpAndSettle();
  await tester.tap(find.byKey(ValueKey('mode-$key')));
  await tester.pumpAndSettle();
}

Future<void> manualEntry(WidgetTester tester, String code) async {
  await tester.tap(find.byKey(const ValueKey('manual-entry')));
  await tester.pumpAndSettle();
  await tester.enterText(find.byKey(const ValueKey('manual-field')), code);
  await tester.tap(find.byKey(const ValueKey('manual-submit')));
  await tester.pumpAndSettle();
}

void main() {
  for (final red in [false, true]) {
    testWidgets(
        'instant reset after red=$red keeps preview and requires a fresh streak',
        (tester) async {
      final e = FakeScanEngine();
      final scan = RecordingScan(
          answer: (code) => red
              ? ScanResult(
                  verdict: ScanVerdict.refused,
                  reason: RefusalReason.alreadyUsed,
                  code: code)
              : ScanResult(verdict: ScanVerdict.admitted, code: code));
      await open(tester, engine: e, scan: scan);
      final starts = e.starts;
      e.read(a, times: 3, at: t0);
      await settle(tester);
      e.read(a, times: 3, at: t0.add(const Duration(milliseconds: 650)));
      await tester.pump(ScanResultView.autoCloseDelay);
      if (red) await tester.tap(find.byType(ScanResultView));
      await settle(tester);
      expect(find.byKey(const ValueKey('ready-next')), findsOneWidget);
      e.read(a, times: 15, at: t0.add(const Duration(milliseconds: 1250)));
      await settle(tester);
      expect(find.byKey(const ValueKey('held-ticket')), findsOneWidget);
      expect(scan.codes, [a]);
      await tester.pump(const Duration(milliseconds: 500));
      expect(find.byKey(const ValueKey('ready-next')), findsOneWidget);
      expect(scan.codes, [a]);
      for (final ms in [5250, 5450, 5699]) {
        e.read(a, at: t0.add(Duration(milliseconds: ms)));
      }
      await settle(tester);
      expect(scan.codes, [a]);
      e.read(a, at: t0.add(const Duration(milliseconds: 5700)));
      await settle(tester);
      expect(scan.codes, [a, a]);
      expect(e.starts, starts);
      expect(e.stops, 0);
      await tester.pump(ScanResultView.autoCloseDelay);
    });
  }

  testWidgets('another ticket can start while removal hint is visible',
      (tester) async {
    final e = FakeScanEngine();
    final scan = RecordingScan();
    await open(tester, engine: e, scan: scan);
    e.read(a, times: 3, at: t0);
    await settle(tester);
    await tester.pump(ScanResultView.autoCloseDelay);
    await settle(tester);
    e.read(a, at: t0.add(const Duration(milliseconds: 800)));
    await settle(tester);
    expect(find.byKey(const ValueKey('held-ticket')), findsOneWidget);
    e.read(b, times: 3, at: t0.add(const Duration(milliseconds: 880)));
    await settle(tester);
    expect(scan.codes, [a, b]);
    await tester.pump(ScanResultView.autoCloseDelay);
  });

  testWidgets('after reset a held code interrupting another code is a conflict',
      (tester) async {
    final e = FakeScanEngine();
    final scan = RecordingScan();
    await open(tester, engine: e, scan: scan);
    e.read(a, times: 3, at: t0);
    await settle(tester);
    await tester.pump(ScanResultView.autoCloseDelay);
    await settle(tester);
    e.read(b, at: t0.add(const Duration(milliseconds: 800)));
    e.read(a, at: t0.add(const Duration(milliseconds: 880)));
    e.read(b, times: 5, at: t0.add(const Duration(milliseconds: 960)));
    await settle(tester);
    expect(scan.codes, [a]);
    expect(find.byKey(const ValueKey('checking-ticket')), findsNothing);
    expect(find.byKey(const ValueKey('held-ticket')), findsNothing);
  });

  testWidgets('80 ms reads show progress but never submit before 450 ms',
      (tester) async {
    final engine = FakeScanEngine();
    final scan = RecordingScan()..hold = Completer<void>();
    await open(tester, engine: engine, scan: scan);
    final hint = find.text('Checking ticket…');
    for (var ms = 0; ms <= 400; ms += 80) {
      engine.read(a, at: t0.add(Duration(milliseconds: ms)));
      await tester.pump();
      await tester.pump();
      expect(hint, findsOneWidget);
      expect(scan.codes, isEmpty);
    }
    engine.read(a, at: t0.add(const Duration(milliseconds: 480)));
    await tester.pump();
    expect(scan.codes, [a]);
    expect(hint, findsOneWidget);
    scan.hold!.complete();
    await settle(tester);
    expect(hint, findsNothing);
    expect(find.byType(ScanResultView), findsOneWidget);
    await tester.pump(ScanResultView.autoCloseDelay);
  });

  testWidgets('a lost code clears progress without admitting anyone',
      (tester) async {
    final engine = FakeScanEngine();
    final scan = RecordingScan();
    await open(tester, engine: engine, scan: scan);
    engine.read(a, at: t0);
    await settle(tester);
    expect(find.byKey(const ValueKey('checking-ticket')), findsOneWidget);
    await tester.pump(const Duration(milliseconds: 810));
    expect(find.byKey(const ValueKey('checking-ticket')), findsNothing);
    expect(scan.codes, isEmpty);
  });
  for (final exit in [false, true]) {
    testWidgets('adjacent mixed frames stop before submission, exit=$exit',
        (tester) async {
      final engine = FakeScanEngine();
      final scan = RecordingScan();
      await open(tester, engine: engine, scan: scan, enableExit: true);
      if (exit) await chooseMode(tester, 'exit');
      engine.read(a, times: 2, format: ScanFormat.qr, at: t0);
      engine.read(b,
          times: 4,
          format: ScanFormat.code128,
          at: t0.add(const Duration(milliseconds: 500)));
      await settle(tester);
      expect(scan.codes, isEmpty);
      expect(scan.exits, isEmpty);
      final retry = find.byKey(const ValueKey('retry-single-code'));
      expect(retry, findsOneWidget);
      expect(find.byKey(const ValueKey('checking-ticket')), findsNothing);
      await tester.tap(retry);
      await settle(tester);
      engine.read(b, times: 3, at: t0.add(const Duration(seconds: 2)));
      await settle(tester);
      expect(exit ? scan.exits : scan.codes, [b]);
    });
    testWidgets('ambiguous capture stays blocked until retry, exit=$exit',
        (tester) async {
      final engine = FakeScanEngine();
      final scan = RecordingScan();
      await open(tester, engine: engine, scan: scan, enableExit: true);
      if (exit) await chooseMode(tester, 'exit');
      engine.read(a, at: t0);
      for (var i = 0; i < 3; i++) {
        engine.readController.add(CodeRead.fromFrame([
          CodeRead(a, ScanFormat.qr, t0),
          CodeRead(b, ScanFormat.ean13, t0)
        ])!);
        engine.read(a, times: 3, at: t0);
      }
      await settle(tester);
      final retry = find.byKey(const ValueKey('retry-single-code'));
      expect(retry, findsOneWidget);
      expect(scan.codes, isEmpty);
      expect(scan.exits, isEmpty);
      await tester.tap(retry);
      await settle(tester);
      engine.read(a, at: t0);
      await settle(tester);
      expect(scan.codes, isEmpty);
      expect(scan.exits, isEmpty);
      engine.read(a, times: 2, at: t0.add(const Duration(milliseconds: 250)));
      await settle(tester);
      expect(exit ? scan.exits : scan.codes, [a]);
    });
  }

  for (final exit in [true, false]) {
    testWidgets('held QR cannot reverse a scan until removed, exit=$exit',
        (tester) async {
      final scan = RecordingScan();
      final engine = FakeScanEngine();
      await open(tester, engine: engine, scan: scan, enableExit: true);
      if (!exit) await chooseMode(tester, 'exit');
      final now = DateTime.now();
      engine.read(a,
          times: 3, at: now.subtract(const Duration(milliseconds: 500)));
      await settle(tester);
      await tester.tap(find.byType(ScanResultView));
      await settle(tester);
      await tester.tap(
          find.byKey(ValueKey(exit ? 'direction-exit' : 'direction-entry')));
      await settle(tester);
      final start = DateTime.now();
      engine.read(a, format: ScanFormat.qr, times: 16, at: start);
      await settle(tester);
      expect(find.textContaining('Direction changed'), findsOneWidget);
      expect(exit ? scan.exits : scan.codes, isEmpty);
      await tester.pump(const Duration(milliseconds: 500));
      expect(find.byKey(const ValueKey('held-ticket')), findsNothing);
      for (final ms in [4250, 4450, 4699]) {
        engine.read(a, at: start.add(Duration(milliseconds: ms)));
      }
      await settle(tester);
      expect(exit ? scan.exits : scan.codes, isEmpty);
      engine.read(a, at: start.add(const Duration(milliseconds: 4700)));
      await settle(tester);
      expect(scan.codes, [a]);
      expect(scan.exits, [a]);
      await tester.pump(ScanResultView.autoCloseDelay);
    });
  }

  testWidgets(
      'menu protects partial read but another ticket starts immediately',
      (tester) async {
    final scan = RecordingScan();
    final engine = FakeScanEngine();
    await open(tester, engine: engine, scan: scan, enableExit: true);
    engine.read(a, at: DateTime.now());
    await settle(tester);
    await chooseMode(tester, 'exit');
    final start = DateTime.now();
    engine.read(a, times: 4, at: start);
    await settle(tester);
    expect(scan.exits, isEmpty);
    expect(find.textContaining('Direction changed'), findsOneWidget);
    engine.read(b, times: 3, at: start.add(const Duration(milliseconds: 830)));
    await settle(tester);
    expect(scan.exits, [b]);
    expect(scan.codes, isEmpty);
  });

  testWidgets('red result followed by rapid double switch keeps ticket blocked',
      (tester) async {
    final scan = RecordingScan(
        answer: (code) => ScanResult(
            verdict: ScanVerdict.refused,
            reason: RefusalReason.alreadyUsed,
            code: code));
    final engine = FakeScanEngine();
    await open(tester, engine: engine, scan: scan, enableExit: true);
    engine.read(a,
        times: 3,
        at: DateTime.now().subtract(const Duration(milliseconds: 500)));
    await settle(tester);
    engine.read(a, at: DateTime.now());
    await settle(tester);
    await tester.tap(find.byType(ScanResultView));
    await settle(tester);
    for (final direction in ['exit', 'entry']) {
      await tester.tap(find.byKey(ValueKey('direction-$direction')));
      await settle(tester);
    }
    engine.read(a, times: 5, at: DateTime.now());
    await settle(tester);
    expect(scan.codes, [a]);
    expect(scan.exits, isEmpty);
    expect(find.textContaining('Direction changed'), findsOneWidget);
    await tester.pump(const Duration(milliseconds: 500));
  });

  testWidgets('camera preview survives switching to exit after admission',
      (tester) async {
    final scan = RecordingScan()..last = LastAdmission(label: '180', at: t0);
    await open(tester, engine: FakeScanEngine(), scan: scan, enableExit: true);
    final preview = find.byKey(const ValueKey('fake-preview'));
    final original = tester.element(preview);
    expect(find.text('Undo'), findsNothing);
    for (final direction in ['exit', 'entry', 'exit']) {
      await tester.tap(find.byKey(ValueKey('direction-$direction')));
      await settle(tester);
      expect(tester.element(preview), same(original));
    }
  });

  testWidgets('exit requires session opt-in', (tester) async {
    await open(tester, engine: FakeScanEngine());
    await tester.tap(find.byKey(const ValueKey('mode-button')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('mode-exit')), findsNothing);
    expect(find.byKey(const ValueKey('direction-exit')), findsNothing);
  });
  testWidgets('exit warning appears only in offline exit mode', (tester) async {
    final scan = RecordingScan()..connection = LinkState.offline;
    await open(tester, engine: FakeScanEngine(), scan: scan, enableExit: true);
    expect(find.text('Exit · Online only'), findsNothing);
    await chooseMode(tester, 'exit');
    expect(find.text('Exit · Online only'), findsOneWidget);
  });

  testWidgets('online exit stays visible and never submits an entry',
      (tester) async {
    final scan = RecordingScan();
    await open(tester, engine: FakeScanEngine(), scan: scan, enableExit: true);
    await chooseMode(tester, 'exit');
    expect(find.text('Exit · Online only'), findsNothing);
    await manualEntry(tester, a);
    expect(scan.exits, [a]);
    expect(scan.submits, isEmpty);
    expect(find.text('Exit recorded. Re-entry allowed'), findsOneWidget);
  });

  group('camera reads', () {
    testWidgets('the preview fills the available camera area', (tester) async {
      final e = FakeScanEngine();
      await open(tester, engine: e);
      expect(find.byKey(const ValueKey('fake-preview')), findsOneWidget);
      expect(find.byKey(const ValueKey('camera-problem')), findsNothing);
      final size = tester.getSize(find.byKey(const ValueKey('fake-preview')));
      expect(size.width, 360);
      expect(size.height, greaterThan(400));
    });

    testWidgets('one read is not a scan; the same code N times is exactly one',
        (tester) async {
      final e = FakeScanEngine();
      final scan = RecordingScan();
      await open(tester, engine: e, scan: scan);
      e.read(a, at: t0);
      await settle(tester);
      expect(scan.submits, isEmpty);
      e.read(a, times: 6, at: t0.add(const Duration(milliseconds: 250)));
      await settle(tester);
      expect(scan.codes, [a]);
      expect(find.byType(ScanResultView), findsOneWidget);
      expect(find.text('ENTRY OK'), findsOneWidget);
    });

    testWidgets('a code with a wrong check digit is never submitted',
        (tester) async {
      final e = FakeScanEngine();
      final scan = RecordingScan();
      await open(tester, engine: e, scan: scan);
      final bad = '${a.substring(0, 12)}${(int.parse(a[12]) + 1) % 10}';
      e.read(bad, times: 6, at: t0);
      await settle(tester);
      expect(scan.submits, isEmpty);
      expect(find.byType(ScanResultView), findsNothing);
    });

    testWidgets('a different code after the result closes gives the next scan',
        (tester) async {
      final e = FakeScanEngine();
      final scan = RecordingScan();
      await open(tester, engine: e, scan: scan);
      e.read(a, times: 3, at: t0);
      await settle(tester);
      await tester.tap(find.byType(ScanResultView));
      await settle(tester);
      expect(find.byType(ScanResultView), findsNothing);
      e.read(b, times: 3, at: t0.add(const Duration(seconds: 1)));
      await settle(tester);
      expect(scan.codes, [a, b]);
      await tester.pump(ScanResultView.autoCloseDelay);
    });

    testWidgets('reads during a visible result are ignored', (tester) async {
      final e = FakeScanEngine();
      final scan = RecordingScan();
      await open(tester, engine: e, scan: scan);
      e.read(a, times: 3, at: t0);
      await settle(tester);
      expect(find.byType(ScanResultView), findsOneWidget);
      e.read(b, times: 6, at: t0.add(const Duration(seconds: 1)));
      await settle(tester);
      expect(scan.codes, [a]);
      await tester.tap(find.byType(ScanResultView));
      await settle(tester);
      expect(scan.codes, [a]);
      // The ignored ticket reads normally once the screen is free again.
      e.read(b, times: 3, at: t0.add(const Duration(seconds: 2)));
      await settle(tester);
      expect(scan.codes, [a, b]);
      await tester.pump(ScanResultView.autoCloseDelay);
    });

    testWidgets('reads while a request is in flight are ignored',
        (tester) async {
      final e = FakeScanEngine();
      final scan = RecordingScan()..hold = Completer<void>();
      await open(tester, engine: e, scan: scan);
      e.read(a, times: 3, at: t0);
      await settle(tester);
      e.read(b, times: 4, at: t0.add(const Duration(seconds: 1)));
      await settle(tester);
      expect(scan.codes, [a]);
      scan.hold!.complete();
      await settle(tester);
      expect(find.byType(ScanResultView), findsOneWidget);
      await tester.pump(ScanResultView.autoCloseDelay);
    });

    testWidgets('the same code again inside the window is ignored',
        (tester) async {
      final e = FakeScanEngine();
      final scan = RecordingScan();
      await open(tester, engine: e, scan: scan);
      e.read(a, times: 3, at: t0);
      await settle(tester);
      await tester.tap(find.byType(ScanResultView));
      await settle(tester);
      e.read(a, times: 4, at: t0.add(const Duration(milliseconds: 999)));
      await settle(tester);
      expect(scan.codes, [a]);
      expect(find.byType(ScanResultView), findsNothing);
      // Gone from the camera for longer than the window, then shown again.
      e.read(a, times: 3, at: t0.add(const Duration(seconds: 20)));
      await settle(tester);
      expect(scan.codes, [a, a]);
      await tester.pump(ScanResultView.autoCloseDelay);
    });
  });

  group('manual and keyboard input', () {
    testWidgets('manual entry opens a sheet and submits like a camera read',
        (tester) async {
      final e = FakeScanEngine();
      final scan = RecordingScan();
      await open(tester, engine: e, scan: scan);
      await manualEntry(tester, ' 12345 ');
      expect(scan.codes, ['12345']);
      expect(find.byType(ScanResultView), findsOneWidget);
      // The sheet is gone and so is its field.
      expect(find.byKey(const ValueKey('manual-field')), findsNothing);
      await tester.pump(ScanResultView.autoCloseDelay);
    });

    testWidgets('an empty manual entry submits nothing', (tester) async {
      final scan = RecordingScan();
      await open(tester, engine: FakeScanEngine(), scan: scan);
      await manualEntry(tester, '   ');
      expect(scan.submits, isEmpty);
    });

    testWidgets('keyboard-wedge characters ended by Enter are one scan',
        (tester) async {
      final scan = RecordingScan();
      await open(tester, engine: FakeScanEngine(), scan: scan);
      await typeWedge(tester, a);
      expect(scan.codes, [a]);
      expect(find.byType(ScanResultView), findsOneWidget);
      // No text field took focus: the soft keyboard has nothing to show for.
      expect(find.byType(EditableText), findsNothing);
      await tester.pump(ScanResultView.autoCloseDelay);
    });

    testWidgets('Enter without characters and characters without Enter do not',
        (tester) async {
      final scan = RecordingScan();
      await open(tester, engine: FakeScanEngine(), scan: scan);
      await typeWedge(tester, '');
      await typeWedge(tester, a, enter: false);
      expect(scan.submits, isEmpty);
    });

    testWidgets('wedge input is ignored while a result is on screen',
        (tester) async {
      final scan = RecordingScan();
      await open(tester, engine: FakeScanEngine(), scan: scan);
      await typeWedge(tester, a);
      await typeWedge(tester, b);
      expect(scan.codes, [a]);
      await tester.pump(ScanResultView.autoCloseDelay);
    });
  });

  group('modes', () {
    testWidgets('instant is the default: green closes by itself',
        (tester) async {
      final e = FakeScanEngine();
      await open(tester, engine: e, scan: RecordingScan());
      expect(find.text('Mode: Instant'), findsOneWidget);
      e.read(a, times: 3, at: t0);
      await settle(tester);
      expect(find.text('ENTRY OK'), findsOneWidget);
      await tester.pump(
          ScanResultView.autoCloseDelay + const Duration(milliseconds: 100));
      expect(find.text('ENTRY OK'), findsNothing);
    });

    testWidgets('with confirmation: green stays until tapped', (tester) async {
      final e = FakeScanEngine();
      await open(tester, engine: e, scan: RecordingScan());
      await chooseMode(tester, 'confirm');
      expect(find.text('Mode: With confirmation'), findsOneWidget);
      e.read(a, times: 3, at: t0);
      await settle(tester);
      expect(find.text('ENTRY OK'), findsOneWidget);
      await tester.pump(const Duration(seconds: 30));
      expect(find.text('ENTRY OK'), findsOneWidget);
      await tester.tap(find.byType(ScanResultView));
      await settle(tester);
      expect(find.text('ENTRY OK'), findsNothing);
    });

    testWidgets('the mode is remembered when the screen is left and reopened',
        (tester) async {
      final e = FakeScanEngine();
      final c = await open(tester, engine: e, scan: RecordingScan());
      await chooseMode(tester, 'confirm');
      routerOf(c).go('/sessions');
      await tester.pumpAndSettle();
      routerOf(c).go('/session/s1/scan');
      await tester.pumpAndSettle();
      expect(find.text('Mode: With confirmation'), findsOneWidget);
    });

    testWidgets('check only: says so on the screen and on every result',
        (tester) async {
      final e = FakeScanEngine();
      final scan = RecordingScan();
      await open(tester, engine: e, scan: scan);
      await chooseMode(tester, 'checkOnly');
      expect(find.byKey(const ValueKey('check-only-strip')), findsOneWidget);
      e.read(a, times: 3, at: t0);
      await settle(tester);
      expect(scan.submits.single.checkOnly, isTrue);
      expect(find.byKey(const ValueKey('check-only-banner')), findsOneWidget);
      expect(find.text('TICKET VALID'), findsOneWidget);
      expect(find.text('ENTRY OK'), findsNothing);
      await tester.tap(find.byType(ScanResultView));
      await settle(tester);
    });

    testWidgets('check only leaves guests, counters and the queue untouched',
        (tester) async {
      final e = FakeScanEngine();
      final c = await open(tester, engine: e);
      final store = c.read(memoryStoreProvider);
      final guest = store.guests('s1').firstWhere((g) =>
          !g.entered &&
          g.isActive &&
          g.allowedGate == null &&
          g.opensAt == null);
      final before = await c.read(scanStatusProvider('s1').future);
      await chooseMode(tester, 'checkOnly');

      await manualEntry(tester, guest.code);
      expect(find.text('TICKET VALID'), findsOneWidget);
      expect(find.byKey(const ValueKey('check-only-banner')), findsOneWidget);
      await tester.tap(find.byType(ScanResultView));
      await settle(tester);

      expect(
          store
              .guests('s1')
              .firstWhere((g) => g.ticketId == guest.ticketId)
              .entered,
          isFalse);
      final after = await c.read(scanStatusProvider('s1').future);
      expect(after.entered, before.entered);
      expect(after.unsynced, before.unsynced);
      expect(store.queue, isEmpty);

      // Offline a refusal is normally queued; check only queues nothing.
      store.setOffline(true);
      await manualEntry(
          tester, store.guests('s1').firstWhere((g) => g.entered).code);
      expect(find.text('DENIED'), findsOneWidget);
      expect(find.byKey(const ValueKey('check-only-banner')), findsOneWidget);
      expect(store.queue, isEmpty);
      await tester.tap(find.byType(ScanResultView));
      await settle(tester);

      // A yellow result has no buttons to store anything.
      await manualEntry(tester, '0000000000000');
      expect(find.text('NOT IN THE LIST'), findsOneWidget);
      expect(find.text('Let in'), findsNothing);
      expect(find.text('Refuse'), findsNothing);
      await tester.tap(find.byType(ScanResultView));
      await settle(tester);
      expect(find.text('NOT IN THE LIST'), findsNothing);
      expect(store.queue, isEmpty);
    });

    testWidgets(
        'check only, not in the list while offline: the word, no buttons',
        (tester) async {
      final c = await open(tester, engine: FakeScanEngine());
      c.read(memoryStoreProvider).setOffline(true);
      await chooseMode(tester, 'checkOnly');
      await manualEntry(tester, '0000000000000');
      expect(find.text('NOT IN THE LIST'), findsOneWidget);
      expect(find.text('NOT IN LIST'), findsNothing);
      expect(find.text('Let in'), findsNothing);
      expect(find.text('Refuse'), findsNothing);
      await tester.tap(find.byType(ScanResultView));
      await settle(tester);
    });

    testWidgets('instant mode still marks the ticket (control)',
        (tester) async {
      final e = FakeScanEngine();
      final c = await open(tester, engine: e);
      final store = c.read(memoryStoreProvider);
      final guest = store.guests('s1').firstWhere((g) =>
          !g.entered &&
          g.isActive &&
          g.allowedGate == null &&
          g.opensAt == null);
      await manualEntry(tester, guest.code);
      expect(find.text('ENTRY OK'), findsOneWidget);
      expect(
          store
              .guests('s1')
              .firstWhere((g) => g.ticketId == guest.ticketId)
              .entered,
          isTrue);
      await tester.pump(ScanResultView.autoCloseDelay);
    });
  });

  group('camera problems', () {
    testWidgets('permission refused: reason, settings action, manual entry',
        (tester) async {
      final e = FakeScanEngine();
      final scan = RecordingScan();
      final settings = FakeSettings();
      await open(tester, engine: e, scan: scan, settings: settings);
      e.errorStream.add('permissionDenied');
      await settle(tester);
      expect(find.byKey(const ValueKey('camera-problem')), findsOneWidget);
      expect(find.text('The camera is not available'), findsOneWidget);
      expect(find.textContaining('Camera access was refused'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('open-settings')));
      expect(settings.opened, 1);

      await manualEntry(tester, '777');
      expect(scan.codes, ['777']);
      expect(find.byType(ScanResultView), findsOneWidget);
      await tester.pump(ScanResultView.autoCloseDelay);
    });

    testWidgets('no settings page on this platform: no settings button',
        (tester) async {
      final e = FakeScanEngine();
      await open(tester, engine: e, settings: FakeSettings(available: false));
      e.errorStream.add('permissionDenied');
      await settle(tester);
      expect(find.byKey(const ValueKey('camera-problem')), findsOneWidget);
      expect(find.byKey(const ValueKey('open-settings')), findsNothing);
      expect(find.byKey(const ValueKey('manual-entry')), findsOneWidget);
    });

    testWidgets('another failure names its reason; retry starts the camera',
        (tester) async {
      final e = FakeScanEngine();
      await open(tester, engine: e);
      e.errorStream.add('genericError');
      await settle(tester);
      expect(find.textContaining('genericError'), findsOneWidget);
      expect(find.byKey(const ValueKey('open-settings')), findsNothing);
      await tester.tap(find.byKey(const ValueKey('camera-retry')));
      await settle(tester);
      expect(e.starts, 1);
      expect(find.byKey(const ValueKey('camera-problem')), findsNothing);
    });

    testWidgets('a camera that fails to start shows the state too',
        (tester) async {
      final e = FakeScanEngine()..startError = Exception('no camera');
      await open(tester, engine: e);
      e.errorStream.add('genericError');
      await settle(tester);
      await tester.tap(find.byKey(const ValueKey('camera-retry')));
      await settle(tester);
      expect(find.byKey(const ValueKey('camera-problem')), findsOneWidget);
      expect(find.textContaining('no camera'), findsOneWidget);
    });
  });

  group('torch', () {
    testWidgets('hidden when the engine has none', (tester) async {
      await open(tester, engine: FakeScanEngine());
      expect(find.byKey(const ValueKey('torch')), findsNothing);
    });

    testWidgets('shown and working when the engine reports one',
        (tester) async {
      final e = FakeScanEngine(torch: TorchStatus.off);
      await open(tester, engine: e);
      await tester.tap(find.byKey(const ValueKey('torch')));
      await settle(tester);
      expect(e.torchToggles, 1);
      e.torch.value = TorchStatus.unavailable;
      await tester.pump();
      expect(find.byKey(const ValueKey('torch')), findsNothing);
    });
  });

  group('lifecycle and wakelock', () {
    testWidgets('exit then reopening the scanner cannot admit a held ticket',
        (tester) async {
      final e = FakeScanEngine();
      final scan = RecordingScan();
      final c = await open(tester, engine: e, scan: scan, enableExit: true);
      await chooseMode(tester, 'exit');
      e.read(a, times: 3, at: t0);
      await settle(tester);
      expect(scan.exits, [a]);
      await tester.tap(find.byType(ScanResultView));
      await settle(tester);
      routerOf(c).go('/sessions');
      await tester.pumpAndSettle();
      routerOf(c).go('/session/s1/scan');
      await tester.pumpAndSettle();
      final start = t0.add(const Duration(seconds: 20));
      e.previewEvents.add(start);
      e.read(a, format: ScanFormat.qr, times: 17, at: start);
      await settle(tester);
      expect(scan.codes, isEmpty);
      expect(find.textContaining('Camera restarted'), findsOneWidget);
      await tester.pump(const Duration(milliseconds: 500));
      expect(find.byKey(const ValueKey('held-ticket')), findsNothing);
      for (final ms in [4500, 4700, 4949]) {
        e.read(a, at: start.add(Duration(milliseconds: ms)));
      }
      await settle(tester);
      expect(scan.codes, isEmpty);
      e.read(a, at: start.add(const Duration(milliseconds: 4950)));
      await settle(tester);
      expect(scan.codes, [a]);
      expect(scan.exits, [a]);
      await tester.pump(ScanResultView.autoCloseDelay);
    });

    testWidgets(
        'resume blocks a partial read and lets a different ticket through',
        (tester) async {
      final e = FakeScanEngine();
      final scan = RecordingScan();
      await open(tester, engine: e, scan: scan);
      e.read(a, at: t0);
      await settle(tester);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      await settle(tester);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await settle(tester);
      final start = DateTime.now();
      e.read(a, times: 5, at: start);
      await settle(tester);
      expect(scan.codes, isEmpty);
      expect(find.textContaining('Camera restarted'), findsOneWidget);
      e.read(b, times: 3, at: start.add(const Duration(milliseconds: 1080)));
      await settle(tester);
      expect(scan.codes, [b]);
      await tester.pump(ScanResultView.autoCloseDelay);
    });

    for (final restart in [true, false]) {
      testWidgets(
          'cancel manual input protects held code, restart button=$restart',
          (tester) async {
        final e = FakeScanEngine();
        final scan = RecordingScan();
        await open(tester, engine: e, scan: scan);
        e.read(a, at: t0);
        await settle(tester);
        await tester.tap(find.byKey(const ValueKey('manual-entry')));
        await tester.pumpAndSettle();
        await tester.tapAt(const Offset(10, 10));
        await tester.pumpAndSettle();
        if (restart) {
          await tester.tap(find.byKey(const ValueKey('restart-preview')));
          await tester.pumpAndSettle();
        }
        e.read(a, times: 5, at: DateTime.now());
        await settle(tester);
        expect(scan.codes, isEmpty);
        expect(find.textContaining('Camera restarted'), findsOneWidget);
        await tester.pump(const Duration(milliseconds: 500));
      });
    }

    testWidgets('the camera stops on pause and restarts on resume',
        (tester) async {
      final e = FakeScanEngine();
      final scan = RecordingScan();
      await open(tester, engine: e, scan: scan);
      expect(e.stops, 0);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
      await settle(tester);
      expect(e.stops, 1);
      // A read that slips in while paused is dropped.
      e.read(a, times: 4, at: t0);
      await settle(tester);
      expect(scan.submits, isEmpty);

      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await settle(tester);
      expect(e.starts, 1);
      e.read(a, times: 3, at: t0.add(const Duration(seconds: 5)));
      await settle(tester);
      expect(scan.codes, [a]);
      await tester.pump(ScanResultView.autoCloseDelay);
    });

    testWidgets('the camera stops when another screen covers this one',
        (tester) async {
      final e = FakeScanEngine();
      final awake = FakeAwake();
      final c = await open(tester, engine: e, awake: awake);
      expect(awake.on, isTrue);
      routerOf(c).push('/session/s1/guests');
      await tester.pumpAndSettle();
      expect(e.stops, 1);
      expect(awake.on, isFalse);
      routerOf(c).pop();
      await tester.pumpAndSettle();
      expect(e.starts, 1);
      expect(awake.on, isTrue);
    });

    testWidgets(
        'cancel waits for camera stop, then scanning works without typing',
        (tester) async {
      final e = FakeScanEngine()..holdStop = Completer<void>();
      final scan = RecordingScan();
      await open(tester, engine: e, scan: scan);
      await tester.tap(find.byKey(const ValueKey('manual-entry')));
      e.read(a, times: 3, at: t0); // before the sheet's first frame
      await tester.idle();
      expect(scan.codes, isEmpty);
      await tester.pumpAndSettle();
      e.read(a, times: 3, at: t0);
      await tester.tapAt(const Offset(10, 10));
      await tester.pumpAndSettle();
      expect(e.starts, 0);
      expect(scan.codes, isEmpty);
      e.holdStop!.complete();
      await tester.pumpAndSettle();
      expect(e.starts, 1);
      await tester.tap(find.byKey(const ValueKey('restart-preview')));
      await tester.pumpAndSettle();
      expect(e.starts, 2);
      e.read(b, times: 3, at: t0.add(const Duration(seconds: 2)));
      await settle(tester);
      expect(scan.codes, [b]);
      expect(find.byKey(const ValueKey('restart-preview')), findsNothing);
    });

    testWidgets('discarding typed text twice resumes scanning automatically',
        (tester) async {
      final e = FakeScanEngine();
      final scan = RecordingScan();
      await open(tester, engine: e, scan: scan);
      for (var cycle = 1; cycle <= 2; cycle++) {
        await tester.tap(find.byKey(const ValueKey('manual-entry')));
        await tester.pumpAndSettle();
        await tester.enterText(find.byKey(const ValueKey('manual-field')), b);
        await tester.tapAt(const Offset(10, 10));
        await tester.pumpAndSettle();
        expect(e.stops, cycle);
        expect(e.starts, cycle);
        expect(scan.codes, isEmpty);
      }
      e.read(a, times: 3, at: t0);
      await settle(tester);
      expect(scan.codes, [a]);
    });

    testWidgets('manual cancel and camera timings contain no ticket data',
        (tester) async {
      final e = FakeScanEngine();
      final log = DiagLog.instance;
      log.clear();
      addTearDown(log.clear);
      await open(tester, engine: e, scan: RecordingScan());
      await tester.tap(find.byKey(const ValueKey('manual-entry')));
      await tester.pumpAndSettle();
      await tester.tapAt(const Offset(10, 10));
      await tester.pumpAndSettle();
      e.read(a, times: 3, at: t0);
      await settle(tester);
      final report = log.export();
      expect(report, contains('manual_cancel'));
      expect(report, contains('first_detection_ms='));
      expect(report, contains('confirm_ms=500'));
      expect(report, contains('decision_ms='));
      expect(report, contains('render_ms='));
      expect(report, contains('total_ms='));
      expect(report, isNot(contains(a)));
    });

    testWidgets('the camera stops while the manual-entry sheet is open',
        (tester) async {
      final e = FakeScanEngine();
      final scan = RecordingScan();
      await open(tester, engine: e, scan: scan);
      await tester.tap(find.byKey(const ValueKey('manual-entry')));
      await tester.pumpAndSettle();
      expect(e.stops, 1);
      await tester.tapAt(const Offset(10, 10)); // barrier: close the sheet
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));
      expect(e.starts, 0, reason: 'sheet is still closing');
      e.read(b, times: 3, at: t0);
      await tester.pumpAndSettle();
      expect(scan.codes, isEmpty);
      expect(e.starts, 1);
      e.read(a, times: 3, at: t0);
      await settle(tester);
      expect(scan.codes, [a]);
    });

    testWidgets(
        'the wakelock is taken on open and released on leave; '
        'the engine is disposed', (tester) async {
      final e = FakeScanEngine();
      final awake = FakeAwake();
      final c = await open(tester, engine: e, awake: awake);
      expect(awake.enables, 1);
      expect(awake.on, isTrue);
      expect(e.disposed, isFalse);
      routerOf(c).go('/sessions');
      await tester.pumpAndSettle();
      expect(awake.on, isFalse);
      expect(awake.disables, greaterThanOrEqualTo(1));
      expect(e.disposed, isTrue);
    });

    testWidgets('the wakelock follows the app lifecycle', (tester) async {
      final awake = FakeAwake();
      await open(tester, engine: FakeScanEngine(), awake: awake);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
      await settle(tester);
      expect(awake.on, isFalse);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await settle(tester);
      expect(awake.on, isTrue);
    });
  });

  group('review fixes', () {
    testWidgets(
        'a manual code is held: after the result closes the camera '
        'does not read it again inside the window', (tester) async {
      final e = FakeScanEngine();
      final scan = RecordingScan();
      await open(tester, engine: e, scan: scan);
      await manualEntry(tester, a);
      expect(scan.codes, [a]);
      await tester.tap(find.byType(ScanResultView));
      await settle(tester);
      e.read(a, times: 4, at: DateTime.now());
      await settle(tester);
      expect(scan.codes, [a]);
      expect(find.byType(ScanResultView), findsNothing);
      // Gone from the camera for longer than the window, then read again.
      e.read(a, times: 3, at: DateTime.now().add(const Duration(seconds: 20)));
      await settle(tester);
      expect(scan.codes, [a, a]);
      await tester.pump(ScanResultView.autoCloseDelay);
    });

    testWidgets('manual entry itself is never suppressed by the window',
        (tester) async {
      final scan = RecordingScan();
      await open(tester, engine: FakeScanEngine(), scan: scan);
      await manualEntry(tester, a);
      await tester.tap(find.byType(ScanResultView));
      await settle(tester);
      await manualEntry(tester, a);
      expect(scan.codes, [a, a]);
      await tester.pump(ScanResultView.autoCloseDelay);
    });

    testWidgets('a wedge code twice inside the window is one scan',
        (tester) async {
      final scan = RecordingScan();
      await open(tester, engine: FakeScanEngine(), scan: scan);
      await typeWedge(tester, a);
      expect(scan.codes, [a]);
      await tester.tap(find.byType(ScanResultView));
      await settle(tester);
      await typeWedge(tester, a);
      expect(scan.codes, [a]);
      expect(find.byType(ScanResultView), findsNothing);
    });

    testWidgets(
        'the enter-code button is disabled while a request is in '
        'flight and while a result is shown', (tester) async {
      final e = FakeScanEngine();
      final scan = RecordingScan()..hold = Completer<void>();
      await open(tester, engine: e, scan: scan);
      FilledButton manual() => tester
          .widget<FilledButton>(find.byKey(const ValueKey('manual-entry')));
      expect(manual().onPressed, isNotNull);
      e.read(a, times: 3, at: t0);
      await settle(tester);
      expect(scan.codes, [a]);
      expect(manual().onPressed, isNull);
      scan.hold!.complete();
      await settle(tester);
      expect(find.byType(ScanResultView), findsOneWidget);
      expect(manual().onPressed, isNull);
      await tester.tap(find.byType(ScanResultView));
      await settle(tester);
      expect(manual().onPressed, isNotNull);
    });

    testWidgets(
        'check only: a green result stays after 5 seconds, until tapped',
        (tester) async {
      final e = FakeScanEngine();
      await open(tester, engine: e, scan: RecordingScan());
      await chooseMode(tester, 'checkOnly');
      e.read(a, times: 3, at: t0);
      await settle(tester);
      expect(find.text('TICKET VALID'), findsOneWidget);
      await tester.pump(const Duration(seconds: 5));
      expect(find.text('TICKET VALID'), findsOneWidget);
      await tester.tap(find.byType(ScanResultView));
      await settle(tester);
      expect(find.text('TICKET VALID'), findsNothing);
    });

    testWidgets(
        'a camera failure shows the localized sentence; the plugin '
        'code is only secondary text', (tester) async {
      final e = FakeScanEngine();
      await open(tester, engine: e);
      e.errorStream.add('genericError');
      await settle(tester);
      expect(
          find.text(
              'The camera could not start. You can still enter codes by hand.'),
          findsOneWidget);
      expect(
          tester
              .widget<Text>(find.byKey(const ValueKey('camera-error-code')))
              .data,
          'genericError');
    });
  });

  group('demo panel', () {
    testWidgets('keeps working on top of the camera', (tester) async {
      await pumpApp(tester,
          demo: true,
          device: organizer,
          go: '/session/s1/scan',
          engine: FakeScanEngine());
      expect(find.byKey(const ValueKey('fake-preview')), findsOneWidget);
      final b = find.byKey(const ValueKey('demo-valid'));
      await tester.ensureVisible(b);
      await tester.tap(b);
      await tester.pump(const Duration(milliseconds: 100));
      await tester.pump(const Duration(milliseconds: 100));
      expect(find.text('ENTRY OK'), findsOneWidget);
      await tester.pump(ScanResultView.autoCloseDelay);
    });
  });
}
