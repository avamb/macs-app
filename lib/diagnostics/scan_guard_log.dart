import 'dart:io';

import 'package:path_provider/path_provider.dart';

import 'diag_log.dart';

Future<void> _pending = Future.value();

/// One event per warning, without raw values, hashes or visitor identifiers.
void logScanGuard({required bool sameFrame, required String mode}) {
  final reason = sameFrame ? 'same_frame' : 'adjacent_frames';
  final event = 'blocked $reason mode=$mode';
  DiagLog.instance.add('scan', event);
  if (!const bool.fromEnvironment('USB_GUARD_LOG')) return;
  final line = '${DateTime.now().toUtc().toIso8601String()} $event\n';
  _pending = _pending.then((_) async {
    try {
      final dir = await getApplicationSupportDirectory();
      final file = File('${dir.path}/scan_guard.log');
      final rotate = await file.exists() && await file.length() >= 32768;
      await file.writeAsString(line,
          mode: rotate ? FileMode.write : FileMode.append, flush: true);
    } catch (_) {
      DiagLog.instance.add('scan', 'guard log unavailable');
    }
  });
}
