import 'package:flutter_test/flutter_test.dart';
import 'package:arenasoldout_macs/diagnostics/device_info.dart';
import 'package:arenasoldout_macs/diagnostics/diag_log.dart';

void main() {
  test('android format', () {
    expect(
        formatAndroidInfo(
            manufacturer: 'samsung',
            model: 'SM-S918B',
            release: '14',
            sdkInt: 34),
        'samsung SM-S918B; Android 14 (SDK 34)');
  });

  test('ios format', () {
    expect(
        formatIosInfo(
            machine: 'iPhone15,2', systemName: 'iOS', systemVersion: '17.5.1'),
        'iPhone15,2; iOS 17.5.1');
  });

  test('whitelist and length', () {
    expect(cleanDeviceField('Ann\u2019s <iPhone>@home!'), 'Anns iPhonehome');
    expect(cleanDeviceField('a' * 100).length, 40);
    expect(formatAndroidInfo(), 'Android');
  });

  test('export keeps model and OS after redact', () {
    final log = DiagLog();
    for (final info in [
      formatAndroidInfo(
          manufacturer: 'samsung',
          model: 'SM-S918B',
          release: '14',
          sdkInt: 34),
      formatAndroidInfo(
          manufacturer: 'Google', model: 'Pixel 8', release: '14', sdkInt: 34),
      formatIosInfo(
          machine: 'iPhone15,2', systemName: 'iOS', systemVersion: '17.5.1'),
    ]) {
      final out = log.export(deviceInfo: info);
      expect(out, contains('device: $info'));
    }
    final out = log.export(deviceInfo: 'samsung SM-S918B; Android 14 (SDK 34)');
    expect(out, contains('samsung SM-S918B'));
    expect(out, contains('Android 14 (SDK 34)'));
    expect(
        log.export(deviceInfo: 'Google Pixel 8'), contains('Google Pixel 8'));
    expect(log.export(deviceInfo: 'iPhone15,2; iOS 17.5.1'),
        allOf(contains('iPhone15,2'), contains('iOS 17.5.1')));
  });
}
