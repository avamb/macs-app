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
  test('delayed autofocus cannot accept the first held ticket on restart', () {
    final filter = ReadFilter(
        confirmations: 3, stability: const Duration(milliseconds: 450));
    CodeRead read(int ms) =>
        CodeRead(a, ScanFormat.qr, t0.add(Duration(milliseconds: ms)));
    filter.previewStarted(t0, previous: a);
    for (final ms in [2500, 2750, 3000, 3499]) {
      expect(filter.accept(read(ms)), isNull);
      expect(filter.restartHeld, isTrue);
    }
    expect(filter.accept(read(4000)), isNull);
    expect(filter.accept(read(4290)), isNull);
    expect(filter.accept(read(4450)), a);
  });

  test('a slow preview restart is not a gap after a direction change', () {
    final filter = ReadFilter(
        confirmations: 3, stability: const Duration(milliseconds: 450));
    CodeRead read(int ms) =>
        CodeRead(a, ScanFormat.qr, t0.add(Duration(milliseconds: ms)));
    filter.accept(read(0));
    filter.changeDirection(read(2000).at, fromMenu: true);
    filter.previewStarted(read(3600).at);
    for (final ms in [3800, 4050, 4300, 4799]) {
      expect(filter.accept(read(ms)), isNull);
      expect(filter.directionHeld, isTrue);
    }
    expect(filter.accept(read(5299)), isNull);
    expect(filter.directionHeld, isFalse);
    expect(filter.accept(read(5549)), isNull);
    expect(filter.accept(read(5749)), a);
  });

  test('a code gone before switching starts a fresh confirmation', () {
    final filter = ReadFilter(
        confirmations: 3, stability: const Duration(milliseconds: 450));
    CodeRead read(int ms) =>
        CodeRead(a, ScanFormat.qr, t0.add(Duration(milliseconds: ms)));
    filter.accept(read(0));
    filter.changeDirection(read(600).at);
    expect(filter.accept(read(620)), isNull);
    expect(filter.directionHeld, isFalse);
    expect(filter.accept(read(899)), isNull);
    expect(filter.accept(read(1070)), a);
  });

  test('guard waits for stable reads and records only conflict type', () {
    final events = <bool>[];
    final filter = ReadFilter(
        confirmations: 3,
        stability: const Duration(milliseconds: 450),
        maxGap: const Duration(milliseconds: 800),
        onConflict: events.add);
    CodeRead raw(String value, int ms, [ScanFormat format = ScanFormat.qr]) =>
        CodeRead(value, format, t0.add(Duration(milliseconds: ms)));
    expect(filter.accept(raw(a, 0)), isNull);
    expect(filter.accept(raw(a, 100, ScanFormat.code128)), isNull);
    expect(filter.accept(raw(a, 449)), isNull);
    expect(filter.accept(raw(b, 450)), isNull);
    expect(events, [false]);
    filter.accept(CodeRead.ambiguous(t0), busy: true);
    expect(events, [false]);
    filter.accept(CodeRead.ambiguous(t0));
    expect(events, [false, true]);
    expect(filter.accept(raw(a, 500)), isNull);
    expect(filter.accept(raw(b, 1301)), isNull);
    expect(filter.accept(raw(b, 1500, ScanFormat.code128)), isNull);
    expect(filter.accept(raw(b, 1751)), b);
    expect(events, [false, true]);
  });

  test('one confirmation per frame for equal QR, EAN and Code 128', () {
    final filter = ReadFilter();
    final qr = CodeRead(a, ScanFormat.qr, t0);
    for (final format in [
      ScanFormat.qr,
      ScanFormat.ean13,
      ScanFormat.code128
    ]) {
      filter.clear();
      final bar = CodeRead(a, format, t0);
      final first = CodeRead.fromFrame([bar, qr])!;
      expect(first.ambiguous, isFalse);
      expect(filter.accept(first, busy: false), isNull);
      expect(filter.accept(CodeRead.fromFrame([qr, bar])!, busy: false), a);
    }
    expect(CodeRead.fromFrame([]), isNull);
    expect(CodeRead.fromFrame([CodeRead('  ', ScanFormat.qr, t0)]), isNull);
    expect(
        CodeRead.fromFrame([
          CodeRead('0036000291452', ScanFormat.qr, t0),
          CodeRead('036000291452', ScanFormat.upcA, t0)
        ])!
            .ambiguous,
        isFalse);
  });
  test(
      'different QR, EAN and Code 128 block in either order and reset confirmation',
      () {
    final qr = CodeRead(a, ScanFormat.qr, t0);
    for (final format in [
      ScanFormat.qr,
      ScanFormat.ean13,
      ScanFormat.code128
    ]) {
      final bar = CodeRead(b, format, t0);
      for (final reads in [
        [qr, bar],
        [bar, qr],
        [qr, qr, bar]
      ]) {
        final filter = ReadFilter();
        expect(filter.accept(qr, busy: false), isNull);
        final frame = CodeRead.fromFrame(reads)!;
        expect(frame.ambiguous, isTrue);
        expect(filter.accept(frame, busy: false), isNull);
        expect(filter.accept(qr, busy: false), isNull);
      }
    }
  });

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
