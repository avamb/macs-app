import 'package:arenasoldout_macs/features/scantest/scan_logic.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('isValidEan13', () {
    test('accepts correct check digits', () {
      expect(isValidEan13('4006381333931'), isTrue);
      expect(isValidEan13('5901234123457'), isTrue);
      expect(isValidEan13('0000000000000'), isTrue);
    });
    test('rejects wrong check digit, length and letters', () {
      expect(isValidEan13('4006381333932'), isFalse);
      expect(isValidEan13('400638133393'), isFalse);
      expect(isValidEan13('40063813339311'), isFalse);
      expect(isValidEan13('40063813339a1'), isFalse);
      expect(isValidEan13(''), isFalse);
    });
  });

  group('normalizeCode', () {
    test('UPC-A with 12 digits gets the leading zero', () {
      expect(normalizeCode('036000291452'), '0036000291452');
    });
    test('other values stay as they are', () {
      expect(normalizeCode('4006381333931'), '4006381333931');
      expect(normalizeCode('12345'), '12345');
      expect(normalizeCode('https://x.y/1'), 'https://x.y/1');
      expect(normalizeCode(' 4006381333931 '), '4006381333931');
    });
  });

  group('classifyRead', () {
    test('valid EAN-13', () {
      expect(classifyRead('4006381333931', ScanFormat.ean13),
          ReadClass.validEan13);
    });
    test('UPC-A 12 digits of a valid EAN-13 with leading zero is valid', () {
      expect(classifyRead('036000291452', ScanFormat.upcA),
          ReadClass.validEan13);
    });
    test('wrong check digit', () {
      expect(classifyRead('4006381333932', ScanFormat.ean13),
          ReadClass.badChecksum);
    });
    test('digits of the wrong length are truncated', () {
      expect(classifyRead('400638133', ScanFormat.ean13), ReadClass.truncated);
      expect(classifyRead('40063813339311', ScanFormat.other),
          ReadClass.truncated);
      expect(classifyRead('12345678', ScanFormat.ean8), ReadClass.truncated);
    });
    test('QR and non-numeric are other', () {
      expect(classifyRead('4006381333931', ScanFormat.qr), ReadClass.other);
      expect(classifyRead('ABC-123', ScanFormat.other), ReadClass.other);
    });
  });

  group('RepeatSuppressor', () {
    final t0 = DateTime(2026, 11, 28, 12);
    DateTime at(int ms) => t0.add(Duration(milliseconds: ms));

    test('drops the same code inside 1.5 s, keeps it after', () {
      final s = RepeatSuppressor();
      expect(s.accept('A', at(0)), isTrue);
      expect(s.accept('A', at(1000)), isFalse);
      // sliding: 1.4 s after the last sighting is still a repeat
      expect(s.accept('A', at(2400)), isFalse);
      expect(s.accept('A', at(3900)), isTrue);
    });
    test('different codes do not affect each other', () {
      final s = RepeatSuppressor();
      expect(s.accept('A', at(0)), isTrue);
      expect(s.accept('B', at(100)), isTrue);
    });
    test('clear forgets everything', () {
      final s = RepeatSuppressor();
      s.accept('A', at(0));
      s.clear();
      expect(s.accept('A', at(10)), isTrue);
    });
  });

  group('ScanStats', () {
    final t0 = DateTime(2026, 11, 28, 12);
    DateTime at(int ms) => t0.add(Duration(milliseconds: ms));

    test('empty', () {
      final s = ScanStats();
      expect(s.total, 0);
      expect(s.medianIntervalMs, isNull);
      expect(s.p95IntervalMs, isNull);
      expect(s.readsPerMinute(const Duration(minutes: 1)), 0);
      expect(s.share(ReadClass.validEan13), 0);
    });

    test('counts, unique and classes', () {
      final s = ScanStats()
        ..add('A', ReadClass.validEan13, at(0))
        ..add('B', ReadClass.badChecksum, at(1000))
        ..add('A', ReadClass.validEan13, at(5000))
        ..add('12', ReadClass.truncated, at(6000))
        ..addSuppressed();
      expect(s.total, 4);
      expect(s.unique, 3);
      expect(s.suppressed, 1);
      expect(s.count(ReadClass.validEan13), 2);
      expect(s.count(ReadClass.badChecksum), 1);
      expect(s.count(ReadClass.truncated), 1);
      expect(s.count(ReadClass.other), 0);
      expect(s.share(ReadClass.validEan13), 0.5);
    });

    test('median and p95 of the intervals', () {
      final s = ScanStats();
      var ms = 0;
      s.add('a', ReadClass.other, at(ms));
      for (final gap in [1000, 2000, 3000, 4000]) {
        ms += gap;
        s.add('a', ReadClass.other, at(ms));
      }
      expect(s.medianIntervalMs, 2500);
      expect(s.p95IntervalMs, 4000);
    });

    test('p95 over 100 gaps takes the 95th value', () {
      final s = ScanStats();
      var ms = 0;
      s.add('a', ReadClass.other, at(ms));
      for (var i = 1; i <= 100; i++) {
        ms += i * 10;
        s.add('a', ReadClass.other, at(ms));
      }
      expect(s.p95IntervalMs, 950);
      expect(s.medianIntervalMs, 505);
    });

    test('reads per minute', () {
      final s = ScanStats();
      for (var i = 0; i < 30; i++) {
        s.add('a', ReadClass.other, at(i * 1000));
      }
      expect(s.readsPerMinute(const Duration(seconds: 30)), 60);
      expect(s.readsPerMinute(Duration.zero), 0);
    });
  });

  test('report carries engine, start, duration and numbers', () {
    final t0 = DateTime.utc(2026, 11, 28, 12);
    final s = ScanStats()
      ..add('4006381333931', ReadClass.validEan13, t0)
      ..add('4006381333932', ReadClass.badChecksum,
          t0.add(const Duration(seconds: 2)));
    final r = buildScanReport(
        engine: 'mobile_scanner',
        startedAt: t0,
        duration: const Duration(minutes: 1),
        stats: s);
    expect(r, contains('Engine: mobile_scanner'));
    expect(r, contains('Started: 2026-11-28T12:00:00.000Z'));
    expect(r, contains('Duration: 60 s'));
    expect(r, contains('Accepted reads: 2'));
    expect(r, contains('Valid EAN-13: 1 (50.0%)'));
    expect(r, contains('Wrong check digit: 1 (50.0%)'));
    expect(r, contains('Interval median: 2000 ms'));
    expect(r, contains('Reads per minute: 2.0'));
  });
}
