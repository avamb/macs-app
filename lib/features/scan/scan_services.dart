import 'package:app_settings/app_settings.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:wakelock_plus/wakelock_plus.dart';

import '../../scanner/mobile_scanner_engine.dart';
import '../../scanner/scan_engine.dart';

/// How the scan screen treats a result. Chosen on the screen and kept for as
/// long as the app runs (not saved to disk).
enum ScanMode {
  /// A green result closes by itself and scanning continues.
  instant,

  /// Every result stays until the controller taps it.
  confirm,

  /// The ticket is checked but not marked as entered.
  checkOnly,
  exit,
}

class ScanModeNotifier extends Notifier<ScanMode> {
  @override
  ScanMode build() => ScanMode.instant;
  void set(ScanMode value) => state = value;
}

final scanModeProvider =
    NotifierProvider<ScanModeNotifier, ScanMode>(ScanModeNotifier.new);

/// Builds the camera engine the scan screen uses; tests override it with a
/// fake. The screen owns the engine it builds and disposes it.
final scanEngineFactoryProvider =
    Provider<ScanEngine Function()>((ref) => MobileScannerEngine.new);

/// Keeps the screen awake. A seam so tests never call the plugin.
abstract class ScreenAwake {
  Future<void> enable();
  Future<void> disable();
}

class WakelockScreenAwake implements ScreenAwake {
  const WakelockScreenAwake();
  @override
  Future<void> enable() => _safe(WakelockPlus.enable);
  @override
  Future<void> disable() => _safe(WakelockPlus.disable);

  static Future<void> _safe(Future<void> Function() call) async {
    try {
      await call();
    } catch (_) {
      // No platform channel (unsupported platform): the screen may dim.
    }
  }
}

final screenAwakeProvider =
    Provider<ScreenAwake>((ref) => const WakelockScreenAwake());

/// Opens the phone's settings page of this app (camera permission lives there).
abstract class SettingsOpener {
  /// False where the platform has no such page (web, desktop).
  bool get available;
  Future<void> open();
}

class PlatformSettingsOpener implements SettingsOpener {
  const PlatformSettingsOpener();
  @override
  bool get available =>
      !kIsWeb &&
      (defaultTargetPlatform == TargetPlatform.android ||
          defaultTargetPlatform == TargetPlatform.iOS);
  @override
  Future<void> open() async {
    try {
      await AppSettings.openAppSettings();
    } catch (_) {}
  }
}

final settingsOpenerProvider =
    Provider<SettingsOpener>((ref) => const PlatformSettingsOpener());
