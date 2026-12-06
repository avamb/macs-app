/// Phone model and OS version for the log and the support mail. Only fields
/// that are the same on every phone of a model: never a device name, an id,
/// a serial number or a fingerprint.
library;

import 'dart:io' show Platform;

import 'package:device_info_plus/device_info_plus.dart';
import 'package:flutter/foundation.dart';

final _unsafe = RegExp(r'[^A-Za-z0-9 ,._()-]');

/// Keeps only `[A-Za-z0-9 ,._()-]`, collapses spaces, cuts to 40 characters.
String cleanDeviceField(String? v) {
  var s = (v ?? '').replaceAll(_unsafe, '').replaceAll(RegExp(r'\s+'), ' ');
  s = s.trim();
  return s.length > 40 ? s.substring(0, 40).trim() : s;
}

/// `samsung SM-S918B; Android 14 (SDK 34)`. Empty when nothing is known.
String formatAndroidInfo(
    {String? manufacturer, String? model, String? release, int? sdkInt}) {
  final m = [cleanDeviceField(manufacturer), cleanDeviceField(model)]
      .where((e) => e.isNotEmpty)
      .join(' ');
  final r = cleanDeviceField(release);
  final sdk = sdkInt == null ? '' : cleanDeviceField('$sdkInt');
  final os = [
    if (r.isNotEmpty) 'Android $r' else 'Android',
    if (sdk.isNotEmpty) '(SDK $sdk)',
  ].join(' ');
  return [if (m.isNotEmpty) m, os].join('; ');
}

/// `iPhone15,2; iOS 17.5.1`.
String formatIosInfo(
    {String? machine, String? systemName, String? systemVersion}) {
  final m = cleanDeviceField(machine);
  final os = [cleanDeviceField(systemName), cleanDeviceField(systemVersion)]
      .where((e) => e.isNotEmpty)
      .join(' ');
  return [if (m.isNotEmpty) m, if (os.isNotEmpty) os].join('; ');
}

String? _cached;

/// The cached description, or null before [loadDeviceInfo] finished.
String? get cachedDeviceInfo => _cached;

@visibleForTesting
set cachedDeviceInfo(String? v) => _cached = v;

/// Reads the model and the OS once. Never throws.
Future<void> loadDeviceInfo() async {
  if (_cached != null || kIsWeb) return;
  try {
    final plugin = DeviceInfoPlugin();
    String text = '';
    if (Platform.isAndroid) {
      final a = await plugin.androidInfo;
      text = formatAndroidInfo(
        manufacturer: a.manufacturer,
        model: a.model,
        release: a.version.release,
        sdkInt: a.version.sdkInt,
      );
    } else if (Platform.isIOS) {
      final i = await plugin.iosInfo;
      text = formatIosInfo(
        machine: i.utsname.machine,
        systemName: i.systemName,
        systemVersion: i.systemVersion,
      );
    }
    if (text.isNotEmpty) _cached = text;
  } catch (_) {}
}
