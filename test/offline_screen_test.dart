import 'dart:async';

import 'package:arenasoldout_macs/data/providers.dart';
import 'package:arenasoldout_macs/data/repositories.dart';
import 'package:arenasoldout_macs/domain/models.dart';
import 'package:arenasoldout_macs/features/scan/scan_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'fake_scan_engine.dart';
import 'helpers.dart';

/// A scan repository with a queue and a stream of late disagreements.
class QueuedScan
    implements ScanRepository, ScanNoticeSource, ExitNoticeAcknowledger {
  QueuedScan(this.unsynced);
  int unsynced;
  int synced = 0;
  int notAccepted = 0;
  int setAside = 0;
  bool clockUntrusted = false;
  bool copyExpired = false;
  ScanResult result = const ScanResult(verdict: ScanVerdict.admitted);
  final notice = StreamController<SyncNotice>.broadcast();
  final savedNotices = <SyncNotice>[];
  bool acknowledgementSucceeds = true;

  @override
  Stream<SyncNotice> get notices => notice.stream;
  @override
  Future<List<SyncNotice>> noticeLog() async => [...savedNotices];

  @override
  Future<bool> acknowledgeExitNotice(String sessionId, String scanId,
      {required bool identityMismatch}) async {
    if (!acknowledgementSucceeds) return false;
    savedNotices.removeWhere((n) =>
        n.sessionId == sessionId &&
        n.scanId == scanId &&
        n.identityMismatch == identityMismatch);
    return true;
  }

  @override
  Future<ScanResult> submit(String sessionId, String code,
          {bool checkOnly = false}) async =>
      result;
  @override
  Future<void> decide(String sessionId, String code,
      {required bool admit}) async {}
  @override
  Future<ScanStatus> status(String sessionId) async => ScanStatus(
      entered: 1,
      total: 9,
      connection: LinkState.offline,
      unsynced: unsynced,
      offlineSince: fixedNow,
      notAccepted: notAccepted,
      setAside: setAside,
      clockUntrusted: clockUntrusted,
      copyExpired: copyExpired);
  @override
  Future<void> syncNow() async {
    synced++;
    unsynced = 0;
    clockUntrusted = false;
    copyExpired = false;
  }

  @override
  LastAdmission? lastAdmission(String sessionId) => null;
  @override
  Future<void> undoLast(String sessionId, String scanId) async {}
  @override
  Future<void> refreshCounters(String sessionId) async {}
}

Finder key(String k) => find.byKey(ValueKey(k));

Future<void> openScan(WidgetTester tester, QueuedScan scan) async {
  final c = await pumpApp(tester,
      device: organizer,
      go: '/sessions',
      engine: FakeScanEngine(),
      overrides: [scanRepositoryProvider.overrideWithValue(scan)]);
  unawaited(routerOf(c).push('/session/s1/scan'));
  await tester.pumpAndSettle();
  expect(find.byType(ScanScreen), findsOneWidget);
}

void main() {
  testWidgets('closed sessions shows newly received exit notice',
      (tester) async {
    final scan = QueuedScan(0);
    await pumpApp(tester,
        device: controller.copyWith(passClosed: true),
        go: '/sessions',
        engine: FakeScanEngine(),
        overrides: [scanRepositoryProvider.overrideWithValue(scan)]);
    await tester.pumpAndSettle();
    expect(key('review-exit-notices'), findsNothing);
    final n = SyncNotice(
        scanId: 'late',
        at: fixedNow,
        code: 'CODE-LATE',
        sessionId: 's1',
        kind: 'exit',
        phoneAdmitted: true,
        serverAdmitted: false);
    scan.savedNotices.add(n);
    scan.notice.add(n);
    await tester.pumpAndSettle();
    expect(key('review-exit-notices'), findsOneWidget);
  });
  testWidgets('closed pass can reopen saved exit notices from sessions',
      (tester) async {
    final scan = QueuedScan(0);
    scan.savedNotices.add(SyncNotice(
        scanId: 'closed',
        at: fixedNow,
        code: 'CODE-CLOSED',
        sessionId: 's1',
        kind: 'exit',
        phoneAdmitted: true,
        serverAdmitted: false));
    await pumpApp(tester,
        device: controller.copyWith(passClosed: true),
        go: '/sessions',
        engine: FakeScanEngine(),
        overrides: [scanRepositoryProvider.overrideWithValue(scan)]);
    await tester.pumpAndSettle();
    expect(key('review-exit-notices'), findsOneWidget);
    await tester.tap(key('review-exit-notices'));
    await tester.pumpAndSettle();
    expect(key('pass-closed'), findsOneWidget);
    expect(find.textContaining('CODE-CLOSED'), findsOneWidget);
    await tester.tap(key('sync-notice-ok'));
    await tester.pumpAndSettle();
    expect(scan.savedNotices, isEmpty);
  });
  testWidgets('restored exit notices are shown in order and require saving',
      (tester) async {
    final scan = QueuedScan(0)..acknowledgementSucceeds = false;
    scan.savedNotices.addAll([
      SyncNotice(
          scanId: 'one',
          at: fixedNow,
          code: 'CODE-ONE',
          sessionId: 's1',
          kind: 'exit',
          phoneAdmitted: true,
          serverAdmitted: false),
      SyncNotice(
          scanId: 'two',
          at: fixedNow,
          code: 'CODE-TWO',
          sessionId: 's1',
          kind: 'exit',
          phoneAdmitted: false,
          serverAdmitted: true),
    ]);
    await openScan(tester, scan);
    expect(find.textContaining('CODE-ONE'), findsOneWidget);
    await tester.tap(key('sync-notice-ok'));
    await tester.pumpAndSettle();
    expect(find.textContaining('CODE-ONE'), findsOneWidget);
    scan.acknowledgementSucceeds = true;
    await tester.tap(key('sync-notice-ok'));
    await tester.pumpAndSettle();
    expect(find.textContaining('CODE-TWO'), findsOneWidget);
    await tester.tap(key('sync-notice-ok'));
    await tester.pumpAndSettle();
    expect(key('sync-notice'), findsNothing);
    expect(scan.savedNotices, isEmpty);
  });
  testWidgets('leaving with scans on the phone asks first', (tester) async {
    final scan = QueuedScan(3);
    await openScan(tester, scan);
    expect(find.text('3 scans not synced'), findsOneWidget);
    expect(find.text('Upload now'), findsOneWidget);

    await tester.pageBack();
    await tester.pumpAndSettle();
    expect(key('leave-queue-dialog'), findsOneWidget);
    expect(
        find.textContaining('3 scans are saved on this phone'), findsOneWidget);
    await tester.tap(key('leave-stay'));
    await tester.pumpAndSettle();
    expect(find.byType(ScanScreen), findsOneWidget);

    await tester.pageBack();
    await tester.pumpAndSettle();
    await tester.tap(key('leave-anyway'));
    await tester.pumpAndSettle();
    expect(find.byType(ScanScreen), findsNothing);
  });

  testWidgets('with an empty queue the screen is left at once', (tester) async {
    await openScan(tester, QueuedScan(0));
    await tester.pageBack();
    await tester.pumpAndSettle();
    expect(key('leave-queue-dialog'), findsNothing);
    expect(find.byType(ScanScreen), findsNothing);
  });

  testWidgets('"Upload now" uploads and the queue count goes', (tester) async {
    final scan = QueuedScan(2);
    await openScan(tester, scan);
    await tester.tap(find.text('Upload now'));
    await tester.pumpAndSettle();
    expect(scan.synced, 1);
    expect(find.text('All scans synced'), findsOneWidget);
  });

  testWidgets('expired copy and clock warnings offer recovery', (tester) async {
    final scan = QueuedScan(0)
      ..clockUntrusted = true
      ..copyExpired = true;
    await openScan(tester, scan);
    expect(key('scan-copy-expired'), findsOneWidget);
    expect(key('scan-clock-untrusted'), findsOneWidget);
    await tester.tap(key('scan-refresh-copy'));
    await tester.pumpAndSettle();
    expect(scan.synced, 1);
    expect(key('scan-copy-expired'), findsNothing);
    expect(key('scan-clock-untrusted'), findsNothing);
  });

  testWidgets('a result the phone decided says so', (tester) async {
    final scan = QueuedScan(1)
      ..result = const ScanResult(
          verdict: ScanVerdict.admitted, decidedByPhone: true, scanId: 'x');
    await openScan(tester, scan);
    await tester.tap(key('manual-entry'));
    await tester.pumpAndSettle();
    await tester.enterText(key('manual-field'), 'ABC');
    await tester.tap(key('manual-submit'));
    await tester.pumpAndSettle();
    expect(find.text('ENTRY OK'), findsOneWidget);
    expect(key('decided-by-phone'), findsOneWidget);
    expect(find.text('Decided by this phone'), findsOneWidget);
  });

  testWidgets('name erasure hides a visible offline result name',
      (tester) async {
    final scan = QueuedScan(0)
      ..result = const ScanResult(
        verdict: ScanVerdict.admitted,
        decidedByPhone: true,
        guest: Guest(
            ticketId: 'ticket',
            code: 'ABC',
            orderNo: '',
            name: 'Anna Novak',
            category: ''),
      );
    await openScan(tester, scan);
    await tester.tap(key('manual-entry'));
    await tester.pumpAndSettle();
    await tester.enterText(key('manual-field'), 'ABC');
    await tester.tap(key('manual-submit'));
    await tester.pumpAndSettle();
    expect(find.text('Anna Novak'), findsOneWidget);

    final container =
        ProviderScope.containerOf(tester.element(find.byType(ScanScreen)));
    container.read(guestNamesRevisionProvider('s1').notifier).state++;
    await tester.pump();
    expect(find.text('Anna Novak'), findsNothing);
    expect(find.text('ENTRY OK'), findsOneWidget);
  });

  testWidgets('a result from the server has no phone marker', (tester) async {
    await openScan(tester, QueuedScan(0));
    await tester.tap(key('manual-entry'));
    await tester.pumpAndSettle();
    await tester.enterText(key('manual-field'), 'ABC');
    await tester.tap(key('manual-submit'));
    await tester.pumpAndSettle();
    expect(find.text('ENTRY OK'), findsOneWidget);
    expect(key('decided-by-phone'), findsNothing);
  });

  testWidgets('a late server answer that differs shows a notice',
      (tester) async {
    final scan = QueuedScan(0);
    await openScan(tester, scan);
    scan.notice.add(SyncNotice(
      scanId: 'a',
      at: fixedNow,
      code: 'C',
      ticketNumber: 'A-1001',
      phoneAdmitted: true,
      serverAdmitted: false,
      serverReason: 'already_used',
    ));
    await tester.pumpAndSettle();
    expect(key('sync-notice'), findsOneWidget);
    expect(find.textContaining('A-1001'), findsOneWidget);
    expect(find.textContaining('server refused'), findsOneWidget);
    await tester.tap(key('sync-notice-ok'));
    await tester.pumpAndSettle();
    expect(key('sync-notice'), findsNothing);

    scan.notice.add(SyncNotice(
      scanId: 'b',
      at: fixedNow,
      code: 'C2',
      phoneAdmitted: true,
      serverAdmitted: true,
      conflict: true,
    ));
    await tester.pumpAndSettle();
    expect(find.textContaining('came first'), findsOneWidget);
  });

  testWidgets('scans the server did not accept are counted on the screen',
      (tester) async {
    await openScan(tester, QueuedScan(0)..notAccepted = 2);
    expect(key('not-accepted'), findsOneWidget);
    expect(
        find.text('2 scans were not accepted by the server. They are kept '
            'on this phone.'),
        findsOneWidget);
  });

  testWidgets('no strip while every scan was accepted', (tester) async {
    await openScan(tester, QueuedScan(0));
    expect(key('not-accepted'), findsNothing);
  });

  testWidgets('the phone refused, the server let in: a notice says so',
      (tester) async {
    final scan = QueuedScan(0);
    await openScan(tester, scan);
    scan.notice.add(SyncNotice(
      scanId: 'c',
      at: fixedNow,
      code: 'C3',
      ticketNumber: 'A-7',
      phoneAdmitted: false,
      serverAdmitted: true,
    ));
    await tester.pumpAndSettle();
    expect(find.text('This phone refused A-7, but the server let it in.'),
        findsOneWidget);
  });

  testWidgets('saved scan files that could not be opened are counted',
      (tester) async {
    await openScan(tester, QueuedScan(0)..setAside = 1);
    expect(key('set-aside'), findsOneWidget);
    expect(
        find.text('1 saved scan file could not be opened. Its scans were not '
            'uploaded.'),
        findsOneWidget);
  });

  testWidgets('a refused undo is told', (tester) async {
    final scan = QueuedScan(0);
    await openScan(tester, scan);
    scan.notice.add(SyncNotice(
      scanId: 'u',
      at: fixedNow,
      code: 'C',
      ticketNumber: 'A-9',
      phoneAdmitted: true,
      serverAdmitted: true,
      undoRefused: true,
    ));
    await tester.pumpAndSettle();
    expect(
        find.text('The server did not accept undoing the entry of A-9: the '
            'ticket stays entered.'),
        findsOneWidget);
  });

  testWidgets(
      'a yellow the server let in later turns green: no admit or '
      'refuse buttons are left', (tester) async {
    final scan = QueuedScan(0)
      ..result = const ScanResult(
          verdict: ScanVerdict.needsDecision,
          scanId: 'y1',
          code: 'NOPE',
          decidedByPhone: true,
          guest: Guest(
              ticketId: 'ticket',
              code: 'NOPE',
              orderNo: '',
              name: 'Anna Novak',
              category: ''));
    await openScan(tester, scan);
    await tester.tap(key('manual-entry'));
    await tester.pumpAndSettle();
    await tester.enterText(key('manual-field'), 'NOPE');
    await tester.tap(key('manual-submit'));
    await tester.pumpAndSettle();
    expect(find.text('Let in'), findsOneWidget);
    scan.notice.add(SyncNotice(
      scanId: 'y1',
      at: fixedNow,
      code: 'NOPE',
      phoneAdmitted: false,
      serverAdmitted: true,
    ));
    await tester.pump();
    await tester.pump();
    expect(find.text('Let in'), findsNothing);
    expect(find.text('Refuse'), findsNothing);
    expect(find.text('ENTRY OK'), findsOneWidget);
    expect(find.text('Anna Novak'), findsOneWidget);
    final container =
        ProviderScope.containerOf(tester.element(find.byType(ScanScreen)));
    container.read(guestNamesRevisionProvider('s1').notifier).state++;
    await tester.pump();
    expect(find.text('Anna Novak'), findsNothing);
    await tester.pumpAndSettle(const Duration(seconds: 5));
  });
}
