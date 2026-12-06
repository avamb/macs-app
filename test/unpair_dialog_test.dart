import 'dart:async';

import 'package:arenasoldout_macs/data/providers.dart';
import 'package:arenasoldout_macs/data/repositories.dart';
import 'package:arenasoldout_macs/domain/models.dart';
import 'package:arenasoldout_macs/security/organizer_pin.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'helpers.dart';

class _Device implements DeviceRepository {
  _Device(this.left, {this.current = organizer});
  int left;
  int unpairs = 0;
  int uploads = 0;
  bool failUnpair = false;
  bool queueChanges = false;
  @override
  DeviceInfo? current;
  final _changes = StreamController<DeviceChange>.broadcast();

  @override
  Future<UnpairScans> uploadBeforeUnpair() async {
    uploads++;
    return (unsent: left, kept: const KeptScans());
  }

  @override
  Future<void> unpair() async {
    unpairs++;
    if (queueChanges && unpairs == 1) {
      throw const UnpairScansChanged((unsent: 1, kept: KeptScans()));
    }
    if (failUnpair) throw StateError('local erasure failed');
    current = null;
  }

  @override
  Future<void> refresh() async {}
  @override
  Stream<DeviceChange> get changes => _changes.stream;
  @override
  List<PairedOrganization> get pairedOrganizations => const [];
  @override
  Future<List<ScannerDevice>> myDevices() async => const [];
  @override
  Future<DeviceInfo?> pair(String linkOrCode, {String? controllerName}) =>
      throw UnimplementedError();
  @override
  Future<DeviceInfo?> selectOrganization(String id) async => current;
}

Future<void> _startUnpair(WidgetTester tester, _Device d) async {
  await pumpApp(tester,
      device: organizer,
      go: '/settings',
      overrides: [deviceRepositoryProvider.overrideWithValue(d)]);
  final button = find.text('Delete data and unpair this phone');
  await tester.scrollUntilVisible(button, 200);
  await tester.tap(button);
  await tester.pumpAndSettle();
  // the first, ordinary confirmation
  await tester.tap(find.widgetWithText(TextButton, 'Disconnect'));
  await tester.pumpAndSettle();
}

void main() {
  testWidgets(
      '"Forgot PIN" explains the revocation in the bot and never disconnects',
      (tester) async {
    final store = MemoryOrganizerPinStore();
    final pin = OrganizerPin(store, iterations: 2);
    await pin.set('123456');
    final device = _Device(1, current: controller);
    await pumpApp(tester, device: controller, go: '/settings', overrides: [
      deviceRepositoryProvider.overrideWithValue(device),
      organizerPinProvider.overrideWithValue(pin),
    ]);
    final disconnect = find.text('Delete data and unpair this phone');
    await tester.scrollUntilVisible(disconnect, 200);
    await tester.tap(disconnect);
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('organizer-pin-forgot')));
    await tester.pumpAndSettle();

    // the dialog stays, with the instruction and without a way around it
    expect(find.byKey(const ValueKey('organizer-pin-dialog')), findsOneWidget);
    expect(find.byKey(const ValueKey('organizer-pin-forgot-help')),
        findsOneWidget);
    expect(find.textContaining('“Controllers” → the device'), findsOneWidget);
    expect(find.byKey(const ValueKey('organizer-pin-forgot')), findsNothing);
    expect(find.widgetWithText(TextButton, 'Disconnect'), findsNothing);
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('organizer-pin-dialog')), findsNothing);
    expect(find.widgetWithText(TextButton, 'Disconnect'), findsNothing);
    expect(await pin.isConfigured(), isTrue);
    expect(device.uploads, 0);
    expect(device.unpairs, 0);

    // only the PIN itself opens the way
    await tester.tap(disconnect);
    await tester.pumpAndSettle();
    await tester.enterText(
        find.byKey(const ValueKey('organizer-pin-current')), '123456');
    await tester.tap(find.byKey(const ValueKey('organizer-pin-submit')));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(TextButton, 'Disconnect'));
    await tester.pumpAndSettle();
    expect(device.unpairs, 0);
    await tester.tap(find.byKey(const ValueKey('unpair-anyway')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('organizer-pin-dialog')), findsNothing,
        reason: 'the PIN was already entered for this disconnect');
    expect(device.unpairs, 1);
  });

  testWidgets(
      'an organizer device with a PIN deletes unsent scans only with the PIN',
      (tester) async {
    final pin = OrganizerPin(MemoryOrganizerPinStore(), iterations: 2);
    await pin.set('123456');
    final device = _Device(2);
    await pumpApp(tester, device: organizer, go: '/settings', overrides: [
      deviceRepositoryProvider.overrideWithValue(device),
      organizerPinProvider.overrideWithValue(pin),
    ]);
    final disconnect = find.text('Delete data and unpair this phone');
    await tester.scrollUntilVisible(disconnect, 200);
    Future<void> toPin() async {
      await tester.tap(disconnect);
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(TextButton, 'Disconnect'));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('unpair-anyway')));
      await tester.pumpAndSettle();
      expect(
          find.byKey(const ValueKey('organizer-pin-dialog')), findsOneWidget);
    }

    await toPin();
    await tester.tap(find.byKey(const ValueKey('organizer-pin-forgot')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(device.unpairs, 0);

    await toPin();
    await tester.enterText(
        find.byKey(const ValueKey('organizer-pin-current')), '123456');
    await tester.tap(find.byKey(const ValueKey('organizer-pin-submit')));
    await tester.pumpAndSettle();
    expect(device.unpairs, 1);
  });

  testWidgets('a changed queue asks again before any data is erased',
      (tester) async {
    final d = _Device(0)..queueChanges = true;
    await _startUnpair(tester, d);
    expect(d.unpairs, 1);
    expect(d.current, isNotNull);
    expect(
        find.text('1 scan was not sent. Disconnect anyway?'), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('unpair-anyway')));
    await tester.pumpAndSettle();
    expect(d.unpairs, 2);
    expect(d.current, isNull);
  });

  testWidgets('a failed local deletion reports that it needs a retry',
      (tester) async {
    final d = _Device(0)..failUnpair = true;
    await _startUnpair(tester, d);
    expect(d.unpairs, 1);
    expect(d.current, isNotNull);
    expect(
        find.text('The phone could not delete all local data. '
            'Try deleting it again.'),
        findsOneWidget);
  });

  testWidgets('nothing left to send: disconnects without a second question',
      (tester) async {
    final d = _Device(0);
    await _startUnpair(tester, d);
    expect(d.uploads, 1);
    expect(find.byKey(const ValueKey('unpair-unsent')), findsNothing);
    expect(d.unpairs, 1);
  });

  testWidgets('scans left: asks with the count and erases only after "yes"',
      (tester) async {
    final d = _Device(3);
    await _startUnpair(tester, d);
    expect(
        find.text('3 scans were not sent. Disconnect anyway?'), findsOneWidget);
    expect(d.unpairs, 0, reason: 'not before the confirmation');
    await tester.tap(find.byKey(const ValueKey('unpair-anyway')));
    await tester.pumpAndSettle();
    expect(d.unpairs, 1);
  });

  testWidgets('scans left and the person says no: nothing is erased',
      (tester) async {
    final d = _Device(1);
    await _startUnpair(tester, d);
    expect(
        find.text('1 scan was not sent. Disconnect anyway?'), findsOneWidget);
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(d.unpairs, 0);
  });
}
