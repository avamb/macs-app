import 'package:arenasoldout_macs/data/providers.dart';
import 'package:arenasoldout_macs/data/repositories.dart';
import 'package:arenasoldout_macs/domain/models.dart';
import 'package:arenasoldout_macs/features/common/error_view.dart';
import 'package:arenasoldout_macs/features/scan/scan_result_view.dart';
import 'package:arenasoldout_macs/scanner/scan_engine.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'fake_scan_engine.dart';
import 'helpers.dart';

void main() {
  const screens = <String, String>{
    'sessions': '/sessions',
    'scan': '/session/s1/scan',
    'guests': '/session/s1/guests',
    'summary': '/session/s1/summary',
    'conflicts': '/session/s1/conflicts',
    'controllers': '/controllers',
    'settings': '/settings',
  };

  for (final lang in ['en', 'he']) {
    for (final scale in [1.0, 1.6]) {
      testWidgets('pairing renders on $lang x$scale without overflow',
          (tester) async {
        await pumpApp(tester, locale: Locale(lang), textScale: scale);
        expect(tester.takeException(), isNull);
        expect(find.byType(TextField), findsNWidgets(2));
      });

      for (final e in screens.entries) {
        testWidgets('${e.key} renders on $lang x$scale without overflow',
            (tester) async {
          await pumpApp(tester,
              device: organizer,
              demo: true,
              locale: Locale(lang),
              textScale: scale,
              go: e.value);
          expect(tester.takeException(), isNull);
        });
      }

      testWidgets('scan result overlay on $lang x$scale without overflow',
          (tester) async {
        await pumpApp(tester,
            demo: true,
            device: organizer,
            locale: Locale(lang),
            textScale: scale,
            go: '/session/s1/scan');
        final unknown = find.byKey(const ValueKey('demo-unknown'));
        await tester.ensureVisible(unknown);
        await tester.tap(unknown);
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        expect(find.byIcon(Icons.cancel), findsOneWidget);
      });
    }
  }

  // The camera screen's own states: modes, check-only results, camera
  // problem, manual entry.
  for (final lang in ['en', 'he']) {
    for (final scale in [1.0, 1.6]) {
      testWidgets('camera screen states on $lang x$scale without overflow',
          (tester) async {
        final engine = FakeScanEngine(torch: TorchStatus.off);
        await pumpApp(tester,
            demo: true,
            device: organizer,
            locale: Locale(lang),
            textScale: scale,
            engine: engine,
            go: '/session/s1/scan');
        expect(tester.takeException(), isNull);

        // Mode sheet.
        final modeBtn = find.byKey(const ValueKey('mode-button'));
        await tester.ensureVisible(modeBtn);
        await tester.tap(modeBtn);
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        await tester.tap(find.byKey(const ValueKey('mode-checkOnly')));
        await tester.pumpAndSettle();
        expect(find.byKey(const ValueKey('check-only-strip')), findsOneWidget);
        expect(tester.takeException(), isNull);

        // Check-only results: green, red, yellow.
        for (final k in ['valid', 'refunded']) {
          final b = find.byKey(ValueKey('demo-$k'));
          await tester.ensureVisible(b);
          await tester.tap(b);
          await tester.pump(const Duration(milliseconds: 100));
          await tester.pump(const Duration(milliseconds: 100));
          expect(
              find.byKey(const ValueKey('check-only-banner')), findsOneWidget);
          expect(tester.takeException(), isNull);
          await tester.tap(find.byType(ScanResultView));
          await tester.pump();
        }

        // Camera problem, with every action.
        engine.errorStream.add('permissionDenied');
        await tester.pump();
        await tester.pump();
        expect(find.byKey(const ValueKey('camera-problem')), findsOneWidget);
        expect(tester.takeException(), isNull);

        // Manual entry sheet with the keyboard up.
        final manual = find.byKey(const ValueKey('manual-entry'));
        await tester.ensureVisible(manual);
        await tester.tap(manual);
        await tester.pumpAndSettle();
        expect(find.byKey(const ValueKey('manual-field')), findsOneWidget);
        expect(tester.takeException(), isNull);
      });
    }
  }

  // Every verdict and every refusal reason, plus the offline states.
  const results = [
    'valid', 'vip', 'used', 'refunded', 'cancelled', 'wrong-session',
    'wrong-gate', 'not-open', 'sample', 'unknown', 'yellow', //
  ];
  for (final lang in ['en', 'he']) {
    for (final scale in [1.0, 1.6]) {
      for (final r in results) {
        testWidgets('result $r on $lang x$scale without overflow',
            (tester) async {
          await pumpApp(tester,
              demo: true,
              device: organizer,
              locale: Locale(lang),
              textScale: scale,
              go: '/session/s1/scan');
          if (r == 'yellow') {
            final sw = find.byKey(const ValueKey('demo-offline'));
            await tester.ensureVisible(sw);
            await tester.tap(sw);
            await tester.pumpAndSettle();
          }
          final b =
              find.byKey(ValueKey(r == 'yellow' ? 'demo-unknown' : 'demo-$r'));
          await tester.ensureVisible(b);
          await tester.tap(b);
          await tester.pump(const Duration(milliseconds: 100));
          await tester.pump(const Duration(milliseconds: 100));
          expect(tester.takeException(), isNull);
          expect(find.byType(ScanResultView), findsOneWidget);
          await tester.pumpAndSettle(); // lets a green result close by itself
          expect(tester.takeException(), isNull);
        });
      }

      testWidgets('offline banner and queue on $lang x$scale without overflow',
          (tester) async {
        await pumpApp(tester,
            demo: true,
            device: organizer,
            locale: Locale(lang),
            textScale: scale,
            go: '/session/s1/scan');
        final sw = find.byKey(const ValueKey('demo-offline'));
        await tester.ensureVisible(sw);
        await tester.tap(sw);
        await tester.pumpAndSettle();
        final b = find.byKey(const ValueKey('demo-valid'));
        await tester.ensureVisible(b);
        await tester.tap(b);
        await tester.pumpAndSettle();
        expect(find.byKey(const ValueKey('offline-banner')), findsOneWidget);
        expect(find.byIcon(Icons.cloud_upload), findsOneWidget);
        expect(tester.takeException(), isNull);
      });

      testWidgets('load error on $lang x$scale without overflow',
          (tester) async {
        await pumpApp(tester,
            device: organizer,
            locale: Locale(lang),
            textScale: scale,
            overrides: [
              sessionsRepositoryProvider.overrideWithValue(_Failing()),
            ]);
        expect(find.byType(ErrorView), findsOneWidget);
        expect(tester.takeException(), isNull);
      });
    }
  }

  testWidgets('Hebrew is laid out right to left', (tester) async {
    await pumpApp(tester, device: organizer, locale: const Locale('he'));
    final dir = Directionality.of(tester.element(find.byType(NavigationBar)));
    expect(dir, TextDirection.rtl);
  });
}

class _Failing implements SessionsRepository {
  @override
  Future<List<EventSession>> list() async => throw Exception('boom');
  @override
  Future<EventSession?> byId(String id) async => null;
  @override
  Future<SessionSummary> summary(String sessionId) =>
      throw UnimplementedError();
}
