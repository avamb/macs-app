import 'dart:async';

import 'package:arenasoldout_macs/data/providers.dart';
import 'package:arenasoldout_macs/data/repositories.dart';
import 'package:arenasoldout_macs/domain/models.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'helpers.dart';

class _Device implements DeviceRepository {
  _Device(this.left);
  int left;
  int unpairs = 0;
  int uploads = 0;
  @override
  DeviceInfo? current = organizer;
  final _changes = StreamController<DeviceChange>.broadcast();

  @override
  Future<int> uploadBeforeUnpair() async {
    uploads++;
    return left;
  }

  @override
  Future<void> unpair() async {
    unpairs++;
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
    expect(find.text('3 scans were not sent. Disconnect anyway?'), findsOneWidget);
    expect(d.unpairs, 0, reason: 'not before the confirmation');
    await tester.tap(find.byKey(const ValueKey('unpair-anyway')));
    await tester.pumpAndSettle();
    expect(d.unpairs, 1);
  });

  testWidgets('scans left and the person says no: nothing is erased',
      (tester) async {
    final d = _Device(1);
    await _startUnpair(tester, d);
    expect(find.text('1 scan was not sent. Disconnect anyway?'), findsOneWidget);
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(d.unpairs, 0);
  });
}
