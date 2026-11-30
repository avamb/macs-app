// The records the server did not accept are shown to the person, who alone
// deletes them (C13 P1-2), and the scan screen says when offline mode is off
// (C13 P2-2).
import 'dart:async';

import 'package:arenasoldout_macs/data/providers.dart';
import 'package:arenasoldout_macs/data/repositories.dart';
import 'package:arenasoldout_macs/domain/models.dart';
import 'package:arenasoldout_macs/features/scan/not_accepted_screen.dart';
import 'package:arenasoldout_macs/features/scan/scan_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'fake_scan_engine.dart';
import 'helpers.dart';

/// A scan repository holding records the server did not accept.
class _Scan implements ScanRepository, NotAcceptedSource {
  _Scan(this.records, {this.offlineOff = false});
  List<NotAcceptedScan> records;
  final bool offlineOff;
  final cleared = <bool>[];

  @override
  Future<List<NotAcceptedScan>> notAcceptedScans() async => records;
  @override
  Future<void> clearNotAccepted({required bool passClosed}) async {
    cleared.add(passClosed);
    records = const [];
  }

  @override
  Future<ScanStatus> status(String sessionId) async => ScanStatus(
      entered: 1,
      total: 9,
      connection: LinkState.online,
      unsynced: 0,
      notAccepted: records.length,
      offlineOff: offlineOff);
  @override
  Future<ScanResult> submit(String sessionId, String code,
          {bool checkOnly = false}) async =>
      const ScanResult(verdict: ScanVerdict.admitted);
  @override
  Future<void> decide(String sessionId, String code,
      {required bool admit}) async {}
  @override
  Future<void> syncNow() async {}
  @override
  LastAdmission? lastAdmission(String sessionId) => null;
  @override
  Future<void> undoLast(String sessionId, String scanId) async {}
  @override
  Future<void> refreshCounters(String sessionId) async {}
}

class _Device implements DeviceRepository {
  _Device(this.current);
  int unpairs = 0;
  @override
  DeviceInfo? current;
  final _changes = StreamController<DeviceChange>.broadcast();

  @override
  Future<int> uploadBeforeUnpair() async => 0;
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

final _records = [
  NotAcceptedScan(
    scanId: 'a',
    at: DateTime(2026, 11, 28, 19, 42),
    phoneVerdict: PhoneVerdict.admitted,
    reason: 'scanner_app.session_not_found',
    ticketNumber: 'N-0042',
    code: '2000000000042',
  ),
];

Finder key(String k) => find.byKey(ValueKey(k));

Future<void> _openScan(WidgetTester tester, _Scan scan,
    {DeviceInfo device = organizer}) async {
  final c = await pumpApp(tester,
      device: device,
      go: '/sessions',
      engine: FakeScanEngine(),
      overrides: [scanRepositoryProvider.overrideWithValue(scan)]);
  unawaited(routerOf(c).push('/session/s1/scan'));
  await tester.pumpAndSettle();
  expect(find.byType(ScanScreen), findsOneWidget);
}

void main() {
  testWidgets('from the status bar: the list says what each record was, and '
      'the person deletes them', (tester) async {
    final scan = _Scan(List.of(_records));
    await _openScan(tester, scan);
    expect(key('not-accepted'), findsOneWidget);
    await tester.tap(key('not-accepted-open'));
    await tester.pumpAndSettle();
    expect(find.byType(NotAcceptedScreen), findsOneWidget);
    expect(find.text('N-0042'), findsOneWidget);
    expect(find.textContaining('Phone: let in'), findsOneWidget);
    expect(find.textContaining('Server: scanner_app.session_not_found'),
        findsOneWidget);
    expect(scan.cleared, isEmpty, reason: 'nothing goes without the person');

    await tester.tap(key('not-accepted-delete'));
    await tester.pumpAndSettle();
    expect(find.text('Delete 1 scan? It is not sent to the server and cannot '
        'be restored.'), findsOneWidget);
    await tester.tap(key('not-accepted-delete-yes'));
    await tester.pumpAndSettle();
    expect(scan.cleared, [false], reason: 'an open pass is not closed');
    expect(find.byType(ScanScreen), findsOneWidget);
    expect(key('not-accepted'), findsNothing);
  });

  testWidgets('a closed pass shows them too; deleting finishes the close',
      (tester) async {
    final scan = _Scan(List.of(_records));
    const closed = DeviceInfo(
        name: 'Door 1', role: DeviceRole.controller, passClosed: true);
    await _openScan(tester, scan, device: closed);
    expect(key('pass-closed'), findsOneWidget);
    expect(key('not-accepted-link'), findsOneWidget);
    await tester.tap(key('not-accepted-open'));
    await tester.pumpAndSettle();
    await tester.tap(key('not-accepted-delete'));
    await tester.pumpAndSettle();
    await tester.tap(key('not-accepted-delete-yes'));
    await tester.pumpAndSettle();
    expect(scan.cleared, [true]);
  });

  testWidgets('offline mode off: the scan screen says so and why',
      (tester) async {
    await _openScan(tester, _Scan(const [], offlineOff: true));
    expect(key('offline-off'), findsOneWidget);
    expect(
        find.text('Offline mode is off: this phone could not keep its saved '
            'scans out of backups. Scanning works only with a connection.'),
        findsOneWidget);
  });

  testWidgets('"Disconnect" warns with the count of records the server did '
      'not accept', (tester) async {
    final d = _Device(organizer);
    await pumpApp(tester, device: organizer, go: '/settings', overrides: [
      deviceRepositoryProvider.overrideWithValue(d),
      scanRepositoryProvider
          .overrideWithValue(_Scan([..._records, ..._records])),
    ]);
    final button = find.text('Disconnect this phone');
    await tester.scrollUntilVisible(button, 200);
    await tester.tap(button);
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(TextButton, 'Disconnect'));
    await tester.pumpAndSettle();
    expect(
        find.text('2 scans were not accepted by the server. Disconnecting '
            'deletes them. Disconnect anyway?'),
        findsOneWidget);
    expect(d.unpairs, 0, reason: 'not before the confirmation');
    await tester.tap(key('unpair-not-accepted-anyway'));
    await tester.pumpAndSettle();
    expect(d.unpairs, 1);
  });
}
