import 'package:arenasoldout_macs/scanner/read_filter.dart';
import 'package:arenasoldout_macs/scanner/scan_engine.dart';
import 'package:arenasoldout_macs/scanner/scan_logic.dart';
import 'package:flutter_test/flutter_test.dart';

String ean(String body12) {
  for (var d = 0; d < 10; d++) {
    if (isValidEan13('$body12$d')) return '$body12$d';
  }
  throw StateError('unreachable');
}

void main() {
  final t0 = DateTime(2026, 11, 28, 12);
  final a = ean('210000100001');
  final b = ean('210000100002');

  CodeRead read(String v, int ms, {ScanFormat f = ScanFormat.ean13}) =>
      CodeRead(v, f, t0.add(Duration(milliseconds: ms)));

  test('one read is not enough, the second in a row is', () {
    final f = ReadFilter();
    expect(f.accept(read(a, 0)), isNull);
    expect(f.accept(read(a, 250)), a);
  });

  test('a different code in between starts the count again', () {
    final f = ReadFilter();
    expect(f.accept(read(a, 0)), isNull);
    expect(f.accept(read(b, 250)), isNull);
    expect(f.accept(read(a, 500)), isNull);
    expect(f.accept(read(a, 750)), a);
  });

  test('reads too far apart are not "in a row"', () {
    final f = ReadFilter();
    expect(f.accept(read(a, 0)), isNull);
    expect(f.accept(read(a, 5000)), isNull);
    expect(f.accept(read(a, 5250)), a);
  });

  test(
      'the same code is not a new scan inside the window, and the window slides',
      () {
    final f = ReadFilter();
    f.accept(read(a, 0));
    expect(f.accept(read(a, 250)), a);
    // Still held in front of the camera: suppressed far past 3 s.
    for (var ms = 500; ms < 9000; ms += 250) {
      expect(f.accept(read(a, ms)), isNull, reason: '$ms');
    }
    // Gone for more than the window, then shown again.
    expect(f.accept(read(a, 13000)), isNull);
    expect(f.accept(read(a, 13250)), a);
  });

  test('while busy nothing passes, and another code is not held back', () {
    final f = ReadFilter();
    f.accept(read(a, 0));
    expect(f.accept(read(a, 250)), a);
    expect(f.accept(read(b, 500), busy: true), isNull);
    expect(f.accept(read(b, 750), busy: true), isNull);
    // The result closed: b was never scanned, so it reads straight away.
    expect(f.accept(read(b, 1000)), isNull);
    expect(f.accept(read(b, 1250)), b);
  });

  test('a wrong check digit or a truncated code never passes', () {
    final f = ReadFilter();
    final bad = '${a.substring(0, 12)}${(int.parse(a[12]) + 1) % 10}';
    for (var i = 0; i < 5; i++) {
      expect(f.accept(read(bad, i * 250)), isNull);
      expect(f.accept(read('21000010', 5000 + i * 250)), isNull);
    }
  });

  test('a QR code and a UPC-A read as 12 digits are accepted as tickets', () {
    final f = ReadFilter();
    f.accept(read('https://x/y', 0, f: ScanFormat.qr));
    expect(f.accept(read('https://x/y', 250, f: ScanFormat.qr)), 'https://x/y');
    final upc = ean('021000010000'); // starts with 0: a UPC-A of 12 digits
    f.accept(read(upc.substring(1), 4000, f: ScanFormat.upcA));
    expect(f.accept(read(upc.substring(1), 4250, f: ScanFormat.upcA)), upc);
  });

  test('a 12-digit QR value is submitted unchanged, never zero-padded', () {
    final f = ReadFilter();
    const qr = '123456789012';
    expect(f.accept(read(qr, 0, f: ScanFormat.qr)), isNull);
    expect(f.accept(read(qr, 250, f: ScanFormat.qr)), qr);
  });

  test(
      'a bad-checksum read of another code resets the streak: X, bad Y, X '
      'is not two in a row', () {
    final f = ReadFilter();
    final bad = '${b.substring(0, 12)}${(int.parse(b[12]) + 1) % 10}';
    expect(f.accept(read(a, 0)), isNull);
    expect(f.accept(read(bad, 250)), isNull);
    expect(f.accept(read(a, 500)), isNull);
    expect(f.accept(read(a, 750)), a);
  });

  test('a truncated read of another code also resets the streak', () {
    final f = ReadFilter();
    expect(f.accept(read(a, 0)), isNull);
    expect(f.accept(read('21000010', 250)), isNull);
    expect(f.accept(read(a, 500)), isNull);
    expect(f.accept(read(a, 750)), a);
  });

  test('a code marked held is not read again inside the window', () {
    final f = ReadFilter();
    f.markHeld(a, at: t0);
    expect(f.isRecentlyHeld(a, at: t0.add(const Duration(seconds: 1))), isTrue);
    expect(
        f.isRecentlyHeld(b, at: t0.add(const Duration(seconds: 1))), isFalse);
    expect(f.accept(read(a, 250)), isNull);
    expect(f.accept(read(a, 500)), isNull);
    // Past the window the camera may count it again.
    expect(
        f.isRecentlyHeld(a, at: t0.add(const Duration(seconds: 10))), isFalse);
    expect(f.accept(read(a, 10000)), isNull);
    expect(f.accept(read(a, 10250)), a);
  });
}
