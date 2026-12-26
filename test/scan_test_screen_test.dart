import 'dart:async';

import 'package:arenasoldout_macs/scanner/scan_logic.dart';
import 'package:arenasoldout_macs/features/scantest/scan_test_screen.dart';
import 'package:arenasoldout_macs/l10n/app_localizations.dart';
import 'package:arenasoldout_macs/scanner/scan_engine.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

class FakeEngine implements ScanEngine {
  FakeEngine(this.id);
  @override
  Stream<DateTime> get previewStarts => const Stream.empty();
  @override
  final String id;
  final controller = StreamController<CodeRead>.broadcast();
  int torch = 0;
  int starts = 0;
  int stops = 0;

  @override
  Stream<CodeRead> get reads => controller.stream;
  @override
  Stream<String> get errors => const Stream.empty();
  @override
  Widget buildPreview(BuildContext context) =>
      const ColoredBox(color: Colors.black);
  @override
  ValueListenable<TorchStatus> get torchStatus =>
      ValueNotifier(TorchStatus.off);
  @override
  Future<void> toggleTorch() async => torch++;
  @override
  Future<void> start() async => starts++;
  @override
  Future<void> stop() async => stops++;
  @override
  Future<void> dispose() async => controller.close();
}

void main() {
  testWidgets('counts accepted reads, drops repeats, resets', (tester) async {
    final engines = <FakeEngine>[];
    await tester.pumpWidget(MaterialApp(
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      home: ScanTestScreen(
          engineIds: const ['mobile_scanner', 'flutter_zxing'],
          engineFactory: (id) {
            final e = FakeEngine(id);
            engines.add(e);
            return e;
          }),
    ));
    final t0 = DateTime(2026, 11, 28, 12);
    final e = engines.single;
    e.controller.add(CodeRead('4006381333931', ScanFormat.ean13, t0));
    e.controller.add(CodeRead('4006381333931', ScanFormat.ean13,
        t0.add(const Duration(milliseconds: 500))));
    e.controller.add(CodeRead(
        '4006381333932', ScanFormat.ean13, t0.add(const Duration(seconds: 3))));
    await tester.pump();
    expect(find.byKey(const Key('scantest-count')), findsOneWidget);
    expect(
        tester.widget<Text>(find.byKey(const Key('scantest-count'))).data, '2');
    expect(find.text('Valid EAN-13'), findsOneWidget);
    expect(find.text('Wrong check digit'), findsOneWidget);

    await tester.tap(find.text('Torch'));
    expect(e.torch, 1);

    await tester.tap(find.text('Reset'));
    await tester.pump();
    expect(
        tester.widget<Text>(find.byKey(const Key('scantest-count'))).data, '0');

    await tester.tap(find.text('flutter_zxing'));
    await tester
        .runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
    await tester.pump();
    expect(engines.map((x) => x.id), ['mobile_scanner', 'flutter_zxing']);
  });

  Future<FakeEngine> pumpScreen(WidgetTester tester) async {
    final engines = <FakeEngine>[];
    await tester.pumpWidget(MaterialApp(
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      home: ScanTestScreen(
        engineIds: const ['mobile_scanner'],
        engineFactory: (id) {
          final e = FakeEngine(id);
          engines.add(e);
          return e;
        },
      ),
    ));
    await tester.pump();
    return engines.single;
  }

  testWidgets('camera stops on background and starts on resume',
      (tester) async {
    final e = await pumpScreen(tester);
    expect(e.stops, 0);

    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
    await tester.pump();
    expect(e.stops, 1);
    expect(e.starts, 0);

    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pump();
    expect(e.starts, 1);
  });

  testWidgets('median and p95 show a dash until there are reads to measure',
      (tester) async {
    final e = await pumpScreen(tester);
    expect(find.textContaining('median — ms'), findsOneWidget);
    expect(find.textContaining('p95 — ms'), findsOneWidget);

    // A single read has no gap yet, so the dash stays.
    e.controller
        .add(CodeRead('4006381333931', ScanFormat.ean13, DateTime(2026)));
    await tester.pump();
    expect(find.textContaining('median — ms'), findsOneWidget);
  });

  testWidgets('shows the accepted caption and the last-reads header',
      (tester) async {
    await pumpScreen(tester);
    expect(find.text('Reads'), findsOneWidget);
    expect(find.text('Last reads'), findsOneWidget);
  });
}
