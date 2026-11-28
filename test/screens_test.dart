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
      testWidgets('pairing renders on $lang x$scale without overflow', (tester) async {
        await pumpApp(tester, locale: Locale(lang), textScale: scale);
        expect(tester.takeException(), isNull);
        expect(find.byType(TextField), findsOneWidget);
      });

      for (final e in screens.entries) {
        testWidgets('${e.key} renders on $lang x$scale without overflow', (tester) async {
          await pumpApp(tester,
              device: organizer, locale: Locale(lang), textScale: scale, go: e.value);
          expect(tester.takeException(), isNull);
        });
      }

      testWidgets('scan result overlay on $lang x$scale without overflow', (tester) async {
        await pumpApp(tester,
            device: organizer,
            locale: Locale(lang),
            textScale: scale,
            go: '/session/s1/scan');
        // The last demo button is the red "unknown code".
        await tester.tap(find.byType(OutlinedButton).last);
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        expect(find.byIcon(Icons.cancel), findsOneWidget);
      });
    }
  }

  testWidgets('Hebrew is laid out right to left', (tester) async {
    await pumpApp(tester, device: organizer, locale: const Locale('he'));
    final dir = Directionality.of(tester.element(find.byType(NavigationBar)));
    expect(dir, TextDirection.rtl);
  });
}
