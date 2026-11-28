import 'package:arenasoldout_macs/router.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'helpers.dart';

void main() {
  group('redirectFor', () {
    test('unpaired goes to pairing', () {
      expect(redirectFor(null, '/sessions'), '/pair');
      expect(redirectFor(null, '/pair'), isNull);
    });
    test('paired leaves pairing', () {
      expect(redirectFor(organizer, '/pair'), '/sessions');
    });
    test('controller cannot open organizer screens', () {
      expect(redirectFor(controller, '/controllers'), '/sessions');
      expect(redirectFor(controller, '/session/s1/summary'), '/sessions');
      expect(redirectFor(controller, '/session/s1/guests'), '/sessions');
      expect(redirectFor(controller, '/session/s1/scan'), isNull);
    });
    test('controller sees guests only when the pass allows', () {
      expect(redirectFor(controllerWithGuests, '/session/s1/guests'), isNull);
    });
    test('organizer sees everything', () {
      for (final p in ['/controllers', '/session/s1/summary', '/session/s1/guests']) {
        expect(redirectFor(organizer, p), isNull);
      }
    });
  });

  testWidgets('organizer has the Scanners tab', (tester) async {
    await pumpApp(tester, device: organizer);
    expect(
        find.descendant(of: find.byType(NavigationBar), matching: find.text('Scanners')),
        findsOneWidget);
  });

  testWidgets('controller has no Scanners tab and is bounced from it', (tester) async {
    final c = await pumpApp(tester, device: controller);
    expect(
        find.descendant(of: find.byType(NavigationBar), matching: find.text('Scanners')),
        findsNothing);
    routerOf(c).go('/controllers');
    await tester.pumpAndSettle();
    expect(find.text('Passes'), findsNothing);
    expect(find.byType(TabBar), findsOneWidget);
  });

  testWidgets('scan screen: summary and guest buttons for the organizer', (tester) async {
    await pumpApp(tester, device: organizer, go: '/session/s1/scan');
    expect(find.byIcon(Icons.bar_chart), findsOneWidget);
    expect(find.byIcon(Icons.people), findsOneWidget);
  });

  testWidgets('scanner without guest list sees neither', (tester) async {
    await pumpApp(tester, device: controller, go: '/session/s1/scan');
    expect(find.byIcon(Icons.bar_chart), findsNothing);
    expect(find.byIcon(Icons.people), findsNothing);
  });

  testWidgets('unpaired phone lands on pairing and can pair', (tester) async {
    await pumpApp(tester);
    expect(find.text('Connect this phone'), findsOneWidget);
    await tester.enterText(find.byType(TextField), 'bad');
    await tester.tap(find.byType(FilledButton));
    await tester.pumpAndSettle();
    expect(find.text('This link or code is not valid.'), findsOneWidget);
    await tester.enterText(find.byType(TextField), 'https://x.example/p?code=ORG00001');
    await tester.tap(find.byType(FilledButton));
    await tester.pumpAndSettle();
    expect(find.text('Connect this phone'), findsNothing);
    expect(find.byType(NavigationBar), findsOneWidget);
  });
}
