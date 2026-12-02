import 'package:arenasoldout_macs/data/providers.dart';
import 'package:arenasoldout_macs/security/organizer_pin.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'helpers.dart';

void main() {
  testWidgets('the organizer sets a confirmed, obscured PIN in Settings',
      (tester) async {
    final pin = OrganizerPin(MemoryOrganizerPinStore(), iterations: 2);
    await pumpApp(tester, device: organizer, go: '/settings', overrides: [
      organizerPinProvider.overrideWithValue(pin),
    ]);
    await tester.tap(find.byKey(const ValueKey('organizer-pin-settings')));
    await tester.pumpAndSettle();
    final first = find.byKey(const ValueKey('organizer-pin-new'));
    final repeat = find.byKey(const ValueKey('organizer-pin-repeat'));
    expect(tester.widget<TextField>(first).obscureText, isTrue);
    expect(tester.widget<TextField>(repeat).obscureText, isTrue);
    await tester.enterText(first, '123456');
    await tester.enterText(repeat, '654321');
    final confirm = find.byKey(const ValueKey('organizer-pin-submit'));
    await tester.tap(confirm);
    await tester.pumpAndSettle();
    expect(await pin.isConfigured(), isFalse);
    expect(find.text('The new PINs do not match.'), findsOneWidget);
    await tester.enterText(repeat, '123456');
    await tester.tap(confirm);
    await tester.pumpAndSettle();
    expect(await pin.verify('123456'), PinResult.verified);
  });

  test('the PIN is salted and only its digest is stored', () async {
    final first = MemoryOrganizerPinStore();
    final second = MemoryOrganizerPinStore();
    final pin = OrganizerPin(first, iterations: 2);
    final other = OrganizerPin(second, iterations: 2);
    expect(await pin.set('123456'), true);
    expect(await other.set('123456'), true);
    expect(await first.readPin(), isNot(contains('123456')));
    expect(await first.readPin(), isNot(await second.readPin()));
    expect(await pin.verify('123456'), PinResult.verified);
    expect(await pin.set('654321'), false);
    expect(await pin.set('654321', current: '123456'), true);
    expect(await pin.verify('654321'), PinResult.verified);
  });

  test('attempt throttling survives reconstructing the PIN service', () async {
    final storage = MemoryOrganizerPinStore();
    var elapsed = Duration.zero;
    OrganizerPin open() =>
        OrganizerPin(storage, iterations: 2, elapsed: () => elapsed);
    await open().set('123456');
    for (var attempt = 0; attempt < 5; attempt++) {
      expect(await open().verify('000000'), PinResult.incorrect);
    }
    final restarted = open();
    expect(await restarted.verify('123456'), PinResult.locked);
    elapsed += const Duration(minutes: 1);
    for (var attempt = 0; attempt < 5; attempt++) {
      expect(await restarted.verify('000000'), PinResult.incorrect);
    }
    elapsed += const Duration(minutes: 1);
    expect(await restarted.verify('123456'), PinResult.locked);
    elapsed += const Duration(minutes: 1);
    expect(await restarted.verify('123456'), PinResult.verified);
  });
}
