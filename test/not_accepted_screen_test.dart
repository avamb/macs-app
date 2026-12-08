// The records the server did not accept are shown to the person, who alone
// deletes them (C13 P1-2), and the scan screen says when offline mode is off
// (C13 P2-2).
import 'dart:async';

import 'package:arenasoldout_macs/data/providers.dart';
import 'package:arenasoldout_macs/data/repositories.dart';
import 'package:arenasoldout_macs/domain/models.dart';
import 'package:arenasoldout_macs/features/scan/not_accepted_screen.dart';
import 'package:arenasoldout_macs/features/scan/scan_screen.dart';
import 'package:arenasoldout_macs/security/organizer_pin.dart';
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
  ScanResult result = const ScanResult(verdict: ScanVerdict.admitted);
  Object? decideError;
  final clearedIds = <List<String>>[];

  @override
  Future<List<NotAcceptedScan>> notAcceptedScans() async => records;
  @override
  Future<void> clearNotAccepted(Iterable<String> scanIds,
      {required bool passClosed}) async {
    cleared.add(passClosed);
    clearedIds.add(scanIds.toList());
    records = [
      for (final r in records)
        if (!scanIds.contains(r.scanId)) r
    ];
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
      result;
  @override
  Future<void> decide(String sessionId, String code,
      {required bool admit}) async {
    final e = decideError;
    if (e != null) throw e;
  }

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
  _Device(this.current, {this.kept = const KeptScans(), this.keptError});
  final KeptScans kept;
  final Object? keptError;
  int unpairs = 0;

  @override
  Future<UnpairScans> uploadBeforeUnpair() async {
    final e = keptError;
    if (e != null) throw e;
    return (unsent: 0, kept: kept);
  }

  @override
  DeviceInfo? current;
  final _changes = StreamController<DeviceChange>.broadcast();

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
  testWidgets(
      'from the status bar: the list says what each record was, and '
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
    expect(
        find.text('Delete 1 scan? It is not sent to the server and cannot '
            'be restored.'),
        findsOneWidget);
    await tester.tap(key('not-accepted-delete-yes'));
    await tester.pumpAndSettle();
    expect(scan.cleared, [false], reason: 'an open pass is not closed');
    expect(
        scan.clearedIds,
        [
          ['a']
        ],
        reason: 'exactly the records shown');
    expect(find.byType(ScanScreen), findsOneWidget);
    expect(key('not-accepted'), findsNothing);
  });

  testWidgets('with an organizer PIN set, nothing is deleted without it',
      (tester) async {
    final pin = OrganizerPin(MemoryOrganizerPinStore(), iterations: 2);
    await pin.set('123456');
    final scan = _Scan(List.of(_records));
    final c = await pumpApp(tester,
        device: organizer,
        go: '/sessions',
        engine: FakeScanEngine(),
        overrides: [
          scanRepositoryProvider.overrideWithValue(scan),
          organizerPinProvider.overrideWithValue(pin),
        ]);
    unawaited(routerOf(c).push('/session/s1/scan'));
    await tester.pumpAndSettle();
    await tester.tap(key('not-accepted-open'));
    await tester.pumpAndSettle();
    Future<void> toPin() async {
      await tester.tap(key('not-accepted-delete'));
      await tester.pumpAndSettle();
      await tester.tap(key('not-accepted-delete-yes'));
      await tester.pumpAndSettle();
      expect(key('organizer-pin-dialog'), findsOneWidget);
    }

    await toPin();
    await tester.tap(key('organizer-pin-forgot'));
    await tester.pumpAndSettle();
    expect(key('organizer-pin-forgot-help'), findsOneWidget);
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(scan.cleared, isEmpty);
    expect(find.byType(NotAcceptedScreen), findsOneWidget);

    await toPin();
    await tester.enterText(key('organizer-pin-current'), '123456');
    await tester.tap(key('organizer-pin-submit'));
    await tester.pumpAndSettle();
    expect(scan.clearedIds, [
      ['a']
    ]);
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

  testWidgets(
      'an admit on a yellow that could not be recorded turns red, '
      'never cleared as if done', (tester) async {
    final scan = _Scan(const [])
      ..result = const ScanResult(
          verdict: ScanVerdict.needsDecision,
          scanId: 'y1',
          code: 'NOPE',
          decidedByPhone: true)
      ..decideError = const EntryNotRecordedException();
    await _openScan(tester, scan);
    await tester.tap(key('manual-entry'));
    await tester.pumpAndSettle();
    await tester.enterText(key('manual-field'), 'NOPE');
    await tester.tap(key('manual-submit'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Let in'));
    await tester.pumpAndSettle();
    expect(find.text('Let in'), findsNothing);
    expect(
        find.text('This phone could not record the entry. Scan again or '
            'check on another phone.'),
        findsOneWidget);
    expect(find.text('DENIED'), findsOneWidget);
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

  Future<_Device> startUnpair(WidgetTester tester, _Device d) async {
    await pumpApp(tester, device: organizer, go: '/settings', overrides: [
      deviceRepositoryProvider.overrideWithValue(d),
    ]);
    final button = find.text('Delete data and unpair this phone');
    await tester.scrollUntilVisible(button, 200);
    await tester.tap(button);
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(TextButton, 'Disconnect'));
    await tester.pumpAndSettle();
    return d;
  }

  testWidgets(
      '"Disconnect" warns with the count of records the server did '
      'not accept and of records that cannot be read', (tester) async {
    final d = await startUnpair(
        tester,
        _Device(organizer,
            kept: const KeptScans(notAccepted: 2, unreadable: 1)));
    expect(key('kept-scans'), findsOneWidget);
    expect(find.textContaining('2 scans were not accepted by the server.'),
        findsOneWidget);
    expect(
        find.textContaining('1 saved scan file cannot be read on this phone.'),
        findsOneWidget);
    expect(d.unpairs, 0, reason: 'not before the confirmation');
    await tester.tap(key('kept-scans-anyway'));
    await tester.pumpAndSettle();
    expect(d.unpairs, 1);
  });

  testWidgets(
      '"Disconnect": counting fails -> the person is warned, "no" '
      'keeps everything', (tester) async {
    final d = await startUnpair(
        tester, _Device(organizer, keptError: StateError('storage')));
    expect(key('kept-scans'), findsOneWidget);
    expect(
        find.textContaining('could not check its saved scans'), findsOneWidget);
    await tester.tap(key('kept-scans-keep'));
    await tester.pumpAndSettle();
    expect(d.unpairs, 0);
  });
}
