import 'package:arenasoldout_macs/data/providers.dart';
import 'package:arenasoldout_macs/data/repositories.dart';
import 'package:arenasoldout_macs/domain/models.dart';
import 'package:arenasoldout_macs/features/common/error_view.dart';
import 'package:arenasoldout_macs/features/scan/scan_result_view.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'helpers.dart';

void main() {
  const screens = <String, String>{
    'sessions': '/sessions',
    'scan': '/session/s1/scan',
    'guests': '/session/s1/guests',
    'summary': '/session/s1/summary',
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
