import 'dart:async';

import 'package:arenasoldout_macs/data/providers.dart';
import 'package:arenasoldout_macs/security/organizer_pin.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'helpers.dart';

class BrokenPinStore implements OrganizerPinStore {
  @override
  String? get cachedPin => null;
  @override
  Future<String?> readPin() async => throw StateError('unavailable');
  @override
  Future<void> writePin(String? previous, String encoded) async =>
      throw StateError('unavailable');
}

void main() {
  testWidgets('direction authorization without configured PIN is one-use',
      (tester) async {
    final pin = OrganizerPin(MemoryOrganizerPinStore(), iterations: 2);
    final container = await pumpApp(tester, device: organizer, overrides: [
      organizerPinProvider.overrideWithValue(pin),
    ]);
    var prompts = 0;
    final permission = await container
        .read(deviceProvider.notifier)
        .authorizeDirectionChange(() async {
      prompts++;
      return true;
    }, contextIsCurrent: () => true, contextEpoch: () => 1);
    expect(prompts, 0);
    expect(permission?.consume(), isTrue);
    expect(permission?.consume(), isFalse);
  });
  testWidgets('direction authorization fails closed if PIN storage fails',
      (tester) async {
    final pin = OrganizerPin(BrokenPinStore(), iterations: 2);
    final container = await pumpApp(tester, device: organizer, overrides: [
      organizerPinProvider.overrideWithValue(pin),
    ]);
    final device = container.read(deviceProvider.notifier);
    expect(
        await device.authorizeDirectionChange(() async => true,
            contextIsCurrent: () => true, contextEpoch: () => 1),
        isNull);
  });
  testWidgets('direction authorization is bound to PIN and current context',
      (tester) async {
    final pin = OrganizerPin(MemoryOrganizerPinStore(), iterations: 2);
    expect(await pin.set('123456'), isTrue);
    final container = await pumpApp(tester, device: organizer, overrides: [
      organizerPinProvider.overrideWithValue(pin),
    ]);
    final device = container.read(deviceProvider.notifier);
    var sameContext = true;
    var epoch = 0;
    expect(
        await device.authorizeDirectionChange(() async => false,
            contextIsCurrent: () => sameContext, contextEpoch: () => epoch),
        isNull);
    final pending = Completer<bool>();
    final request = device.authorizeDirectionChange(() => pending.future,
        contextIsCurrent: () => sameContext, contextEpoch: () => epoch);
    await tester.pump();
    sameContext = false;
    pending.complete(true);
    expect(await request, isNull);
    sameContext = true;
    final permission = await device.authorizeDirectionChange(() async => true,
        contextIsCurrent: () => sameContext, contextEpoch: () => epoch);
    expect(permission?.consume(), isTrue);
    expect(permission?.consume(), isFalse);
    final stale = await device.authorizeDirectionChange(() async => true,
        contextIsCurrent: () => sameContext, contextEpoch: () => epoch);
    epoch += 2; // The context changed away and back.
    expect(stale?.consume(), isFalse);
    final oldPin = await device.authorizeDirectionChange(() async => true,
        contextIsCurrent: () => sameContext, contextEpoch: () => epoch);
    expect(await pin.set('654321', current: '123456'), isTrue);
    expect(oldPin?.consume(), isFalse);
  });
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
