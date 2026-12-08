import 'dart:io';

import 'package:arenasoldout_macs/diagnostics/diagnostic_cache.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('removes legacy diagnostic exports from both share caches', () async {
    final cache = await Directory.systemTemp.createTemp('scanner-cache-test-');
    addTearDown(() => cache.delete(recursive: true));

    Future<File> file(String path) async {
      final result = File('${cache.path}/$path');
      await result.create(recursive: true);
      return result.writeAsString('test');
    }

    const name = 'arena-scanner-log-20261201-1130.txt';
    final attachment = await file('aab732e2-cea2-4519-af6d-ab3807b5183b/$name');
    final androidCopy = await file('share_plus/$name');
    final unrelated = await file('share_plus/report.txt');
    final separateFolder = await file('other/$name');

    await deleteLegacyDiagnosticExports(cache);
    await deleteLegacyDiagnosticExports(cache);

    expect(await attachment.exists(), isFalse);
    expect(await androidCopy.exists(), isFalse);
    expect(await unrelated.exists(), isTrue);
    expect(await separateFolder.exists(), isTrue);
  });
}
