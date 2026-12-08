import 'dart:async';

import 'package:arenasoldout_macs/app.dart';
import 'package:arenasoldout_macs/data/api_repositories.dart';
import 'package:arenasoldout_macs/data/memory_repositories.dart';
import 'package:arenasoldout_macs/data/providers.dart';
import 'package:arenasoldout_macs/diagnostics/diagnostic_cache.dart';
import 'package:arenasoldout_macs/domain/models.dart';
import 'package:arenasoldout_macs/features/scan/scan_services.dart';
import 'package:arenasoldout_macs/router.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';

import 'fake_scan_engine.dart';

final fixedNow = DateTime(2026, 11, 28, 12);

const organizer = DeviceInfo(name: 'Anna', role: DeviceRole.organizer);
const controller = DeviceInfo(name: 'Door 1', role: DeviceRole.controller);
const controllerWithGuests = DeviceInfo(
    name: 'Door 1', role: DeviceRole.controller, guestListAllowed: true);

/// Starts the whole app on in-memory data, as [device] (null = not paired).
Future<ProviderContainer> pumpApp(
  WidgetTester tester, {
  DeviceInfo? device,
  Locale locale = const Locale('en'),
  double textScale = 1.0,
  Size size = const Size(360, 740),
  String? go,
  bool demo = false,
  DataSource source = DataSource.demo,
  List<Override> overrides = const [],
  FakeScanEngine? engine,
  FakeAwake? awake,
  FakeSettings? settings,
}) async {
  final fakeEngine = engine ?? FakeScanEngine();
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1.0;
  tester.platformDispatcher.textScaleFactorTestValue = textScale;
  addTearDown(() {
    tester.view.resetPhysicalSize();
    tester.view.resetDevicePixelRatio();
    tester.platformDispatcher.clearAllTestValues();
  });
  await tester.pumpWidget(ProviderScope(
    overrides: [
      sessionsCacheStoreProvider.overrideWithValue(MemorySessionsCacheStore()),
      memoryStoreProvider.overrideWith(
          (ref) => MemoryStore(now: () => fixedNow, pairedAs: device)),
      demoModeProvider.overrideWithValue(demo),
      diagnosticCacheCleanupProvider.overrideWithValue(() async {}),
      dataSourceProvider.overrideWithValue(source),
      incomingLinksProvider.overrideWithValue(const Stream<Uri>.empty()),
      scanEngineFactoryProvider.overrideWithValue(() => fakeEngine),
      screenAwakeProvider.overrideWithValue(awake ?? FakeAwake()),
      settingsOpenerProvider.overrideWithValue(settings ?? FakeSettings()),
      ...overrides,
    ],
    child: const ArenaApp(),
  ));
  final container =
      ProviderScope.containerOf(tester.element(find.byType(ArenaApp)));
  container.read(localeProvider.notifier).set(locale);
  await tester.pumpAndSettle();
  if (go != null) {
    container.read(routerProvider).go(go);
    await tester.pumpAndSettle();
  }
  return container;
}

GoRouter routerOf(ProviderContainer c) => c.read(routerProvider);
