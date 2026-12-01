import 'dart:async';

import 'package:arenasoldout_macs/data/memory_repositories.dart';
import 'package:arenasoldout_macs/data/providers.dart';
import 'package:arenasoldout_macs/data/repositories.dart';
import 'package:arenasoldout_macs/domain/models.dart';
import 'package:arenasoldout_macs/features/scan/scan_result_view.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'fake_scan_engine.dart';
import 'helpers.dart';
import 'scan_api_screen_test.dart' show ScriptedScan, manual, manualEnabled;

/// A device repository the test can move: `refresh` counts and may switch the
/// device to what the test says `me` now answers.
class MovableDevice implements DeviceRepository {
  MovableDevice(this.current);
  @override
  DeviceInfo? current;
  DeviceInfo? onRefresh;
  int refreshes = 0;
  final _changes = StreamController<DeviceChange>.broadcast();

  @override
  Future<void> refresh() async {
    refreshes++;
    final next = onRefresh;
    if (next != null) {
      current = next;
      _changes.add(DeviceChange(next));
    }
  }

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
  Future<void> unpair() => throw UnimplementedError();

  @override
  Future<UnpairScans> uploadBeforeUnpair() async =>
      (unsent: 0, kept: const KeptScans());
  @override
  Future<DeviceInfo?> selectOrganization(String id) async => current;
}

const _closed =
    DeviceInfo(name: 'Door 1', role: DeviceRole.controller, passClosed: true);

Finder key(String k) => find.byKey(ValueKey(k));

Future<({FakeScanEngine engine, ProviderContainer container})> open(
  WidgetTester tester,
  ScriptedScan scan, {
  MovableDevice? device,
  DataSource source = DataSource.demo,
}) async {
  final engine = FakeScanEngine();
  final container = await pumpApp(tester,
      device: organizer,
      go: '/session/s1/scan',
      engine: engine,
      source: source,
      overrides: [
        scanRepositoryProvider.overrideWithValue(scan),
        if (device != null) deviceRepositoryProvider.overrideWithValue(device),
        if (source == DataSource.api)
          sessionsRepositoryProvider.overrideWith((ref) =>
              MemorySessionsRepository(ref.watch(memoryStoreProvider))),
      ]);
  return (engine: engine, container: container);
}

LastAdmission last(String id) =>
    LastAdmission(label: 'A-1001', at: fixedNow, scanId: id);

void main() {
  group('(1) undo is exactly what was confirmed', () {
    testWidgets('camera, wedge and manual input are ignored under the dialog',
        (tester) async {
      final scan = ScriptedScan(last: last('scan-A'));
      final engine = (await open(tester, scan)).engine;
      await tester.tap(key('undo-button'));
      await tester.pumpAndSettle();
      expect(key('undo-confirm'), findsOneWidget);

      engine.read('2100001000011', times: 4, at: DateTime.now());
      await tester.pump(const Duration(milliseconds: 100));
      for (final ch in '1234567'.split('')) {
        await tester.sendKeyDownEvent(LogicalKeyboardKey.digit1, character: ch);
        await tester.sendKeyUpEvent(LogicalKeyboardKey.digit1);
      }
      await tester.sendKeyDownEvent(LogicalKeyboardKey.enter);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.enter);
      await tester.pump(const Duration(milliseconds: 100));
      expect(manualEnabled(tester), isFalse);
      expect(scan.submits, isEmpty);

      await tester.tap(key('undo-confirm-yes'));
      await tester.pumpAndSettle();
      expect(scan.undoIds, ['scan-A'], reason: 'the id shown in the strip');
    });

    testWidgets('a second tap does not send undo twice', (tester) async {
      final scan = ScriptedScan(last: last('scan-A'))
        ..undoHold = Completer<void>();
      await open(tester, scan);
      await tester.tap(key('undo-button'));
      await tester.pumpAndSettle();
      await tester.tap(key('undo-confirm-yes'));
      await tester.pump(const Duration(milliseconds: 500));
      expect(scan.undoIds, hasLength(1));

      await tester.tap(key('undo-button'), warnIfMissed: false);
      await tester.pump(const Duration(milliseconds: 500));
      expect(key('undo-confirm'), findsNothing, reason: 'no second dialog');

      scan.undoHold!.complete();
      await tester.pumpAndSettle();
      expect(scan.undoIds, hasLength(1));
      expect(scan.undone, 1);
    });
  });

  group('(3) the closed state follows the device', () {
    testWidgets('me active after closed: scanning is back, no restart',
        (tester) async {
      final scan = ScriptedScan();
      final dev = MovableDevice(_closed);
      await open(tester, scan, device: dev);
      expect(key('pass-closed'), findsOneWidget);
      final base = dev.refreshes;

      dev.onRefresh = controller;
      await tester.pump(const Duration(seconds: 60));
      await tester.pumpAndSettle();
      expect(dev.refreshes, base + 1, reason: 'me is read every 60 s');
      expect(key('pass-closed'), findsNothing);
      expect(key('manual-entry'), findsOneWidget);

      await manual(tester, 'ABC');
      expect(scan.submits, ['ABC']);
    });

    testWidgets('while closed me is read at once on resume, not while paused',
        (tester) async {
      final dev = MovableDevice(_closed);
      await open(tester, ScriptedScan(), device: dev);
      final base = dev.refreshes;

      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
      await tester.pump(const Duration(seconds: 150));
      expect(dev.refreshes, base, reason: 'paused: no reads');

      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pump();
      expect(dev.refreshes, base + 1, reason: 'at once on resume');
      await tester.pump(const Duration(seconds: 60));
      expect(dev.refreshes, base + 2);
    });
  });

  group('(4) counters every 30 seconds', () {
    testWidgets('while visible and resumed; none while paused or closed',
        (tester) async {
      final scan = ScriptedScan();
      await open(tester, scan, device: MovableDevice(controller));
      expect(scan.counterReads, 0);

      await tester.pump(const Duration(seconds: 30));
      expect(scan.counterReads, 1);
      await tester.pump(const Duration(seconds: 30));
      expect(scan.counterReads, 2);

      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
      await tester.pump(const Duration(seconds: 120));
      expect(scan.counterReads, 2, reason: 'paused');

      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pump(const Duration(seconds: 30));
      expect(scan.counterReads, 3);
    });

    testWidgets('a closed pass reads no counters', (tester) async {
      final scan = ScriptedScan();
      await open(tester, scan, device: MovableDevice(_closed));
      await tester.pump(const Duration(seconds: 120));
      expect(scan.counterReads, 0);
    });

    testWidgets('timers are disposed with the screen', (tester) async {
      final scan = ScriptedScan();
      final dev = MovableDevice(controller);
      final container = (await open(tester, scan, device: dev)).container;
      container.dispose();
      await tester.pumpWidget(const SizedBox());
      final reads = scan.counterReads;
      await tester.pump(const Duration(seconds: 90));
      expect(scan.counterReads, reads);
    });
  });

  group('(6) the guest name follows the server outside the demo', () {
    Guest guest(String name) => Guest(
        ticketId: 't1',
        code: 'ZZ',
        orderNo: 'O-1',
        name: name,
        category: 'Balcony');

    testWidgets('a pass device shows the name when the server sent it',
        (tester) async {
      final scan = ScriptedScan()
        ..result = ScanResult(
            verdict: ScanVerdict.admitted,
            code: 'ZZ',
            guest: guest('Anna Novak'));
      await open(tester, scan,
          device: MovableDevice(controller), source: DataSource.api);
      await manual(tester, 'ZZ');
      expect(find.byType(ScanResultView), findsOneWidget);
      expect(find.text('Anna Novak'), findsOneWidget);
    });

    testWidgets('no name sent: none shown', (tester) async {
      final scan = ScriptedScan()
        ..result = ScanResult(
            verdict: ScanVerdict.admitted, code: 'ZZ', guest: guest(''));
      await open(tester, scan,
          device: MovableDevice(controller), source: DataSource.api);
      await manual(tester, 'ZZ');
      expect(find.byType(ScanResultView), findsOneWidget);
      expect(find.text('Anna Novak'), findsNothing);
    });

    testWidgets('the demo build keeps its rule: a pass sees no name',
        (tester) async {
      final scan = ScriptedScan()
        ..result = ScanResult(
            verdict: ScanVerdict.admitted,
            code: 'ZZ',
            guest: guest('Anna Novak'));
      await open(tester, scan, device: MovableDevice(controller));
      await manual(tester, 'ZZ');
      expect(find.byType(ScanResultView), findsOneWidget);
      expect(find.text('Anna Novak'), findsNothing);
    });
  });
}
