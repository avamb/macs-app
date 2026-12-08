import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path_provider/path_provider.dart';

final _logFile = RegExp(r'^arena-scanner-log-\d{8}-\d{4}\.txt$');
final _shareFolder =
    RegExp(r'^(?:share_plus|[0-9a-f]{8}-(?:[0-9a-f]{4}-){3}[0-9a-f]{12})$');

final diagnosticCacheCleanupProvider =
    Provider<Future<void> Function()>((ref) => clearDiagnosticShareCache);

Future<void> clearDiagnosticShareCache() async {
  if (kIsWeb) return;
  await deleteLegacyDiagnosticExports(await getTemporaryDirectory());
}

/// Older share sheets received an attachment. The plugin stored it under a
/// UUID in the app cache and also copied it into `share_plus` on Android.
Future<void> deleteLegacyDiagnosticExports(Directory cache) async {
  await for (final entry in cache.list(followLinks: false)) {
    if (entry is! Directory || !_shareFolder.hasMatch(_entryName(entry))) {
      continue;
    }
    await for (final child in entry.list(followLinks: false)) {
      if (child is File && _logFile.hasMatch(_entryName(child))) {
        try {
          await child.delete();
        } on FileSystemException {
          if (await child.exists()) rethrow;
        }
      }
    }
  }
}

String _entryName(FileSystemEntity entry) =>
    entry.uri.pathSegments.lastWhere((segment) => segment.isNotEmpty);
