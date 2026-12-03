import 'package:arenasoldout_macs/data/memory_repositories.dart';
import 'package:arenasoldout_macs/domain/models.dart';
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
      for (final p in [
        '/controllers',
        '/session/s1/summary',
        '/session/s1/guests'
      ]) {
        expect(redirectFor(organizer, p), isNull);
      }
    });
  });

  test('guest names: organizer always, controller only when the pass allows',
      () {
    expect(organizer.canSeeGuestNames, isTrue);
    expect(controller.canSeeGuestNames, isFalse);
    // A pass that allows the guest list does not by itself allow the names.
    expect(controllerWithGuests.canSeeGuestNames, isFalse);
    const allowed = DeviceInfo(
        name: 'Door 2', role: DeviceRole.controller, canSeeGuestNames: true);
    expect(allowed.canSeeGuestNames, isTrue);
  });

  test('the CTL00001 stand-in scanner may not see guest names', () async {
    final device = await MemoryDeviceRepository(MemoryStore()).pair('CTL00001');
    expect(device, isNotNull);
    expect(device!.role, DeviceRole.controller);
    expect(device.canSeeGuestNames, isFalse);
  });

  testWidgets('organizer has the Scanners tab', (tester) async {
    await pumpApp(tester, device: organizer);
    expect(
        find.descendant(
            of: find.byType(NavigationBar), matching: find.text('Controllers')),
        findsOneWidget);
  });

  testWidgets('controller has no Scanners tab and is bounced from it',
      (tester) async {
    final c = await pumpApp(tester, device: controller);
    expect(
        find.descendant(
            of: find.byType(NavigationBar), matching: find.text('Controllers')),
        findsNothing);
    routerOf(c).go('/controllers');
    await tester.pumpAndSettle();
    // 'Main door' is a pass name that only the Scanners screen prints.
    expect(find.text('Main door'), findsNothing);
    expect(find.byType(TabBar), findsOneWidget);
  });

  testWidgets('organizer on the Scanners screen sees the passes',
      (tester) async {
    await pumpApp(tester, device: organizer, go: '/controllers');
    expect(find.text('Main door'), findsOneWidget);
    expect(find.byType(TabBar), findsNothing);
  });

  testWidgets('scan screen: summary and guest buttons for the organizer',
      (tester) async {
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
    await tester.enterText(find.byType(TextField).first, 'bad');
    await tester.tap(find.byType(FilledButton));
    await tester.pumpAndSettle();
    expect(find.text('This link or code is not valid.'), findsOneWidget);
    await tester.enterText(
        find.byType(TextField).first, 'https://x.example/p?code=ORG00001');
    await tester.tap(find.byType(FilledButton));
    await tester.pumpAndSettle();
    expect(find.text('Connect this phone'), findsNothing);
    expect(find.byType(NavigationBar), findsOneWidget);
  });
}
