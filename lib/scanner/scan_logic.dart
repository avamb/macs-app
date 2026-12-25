/// Pure logic shared by the scan screen and the scanner test screen: no
/// Flutter, no camera.
library;

/// Barcode formats the test cares about; every engine maps its own onto these.
enum ScanFormat { ean13, upcA, ean8, qr, code128, other }

/// How one accepted read is judged.
enum ReadClass { validEan13, badChecksum, truncated, other }

/// True when [code] is 13 digits whose last digit is the EAN-13 check digit.
bool isValidEan13(String code) {
  if (code.length != 13 || !_digitsOnly(code)) return false;
  var sum = 0;
  for (var i = 0; i < 12; i++) {
    final d = code.codeUnitAt(i) - 0x30;
    sum += i.isEven ? d : d * 3;
  }
  return (10 - sum % 10) % 10 == code.codeUnitAt(12) - 0x30;
}

/// Engines report an EAN-13 with a leading zero as a 12-digit UPC-A: put the
/// zero back so both engines give the same value for the same ticket.
String normalizeCode(String raw) {
  final v = raw.trim();
  if (v.length == 12 && _digitsOnly(v)) return '0$v';
  return v;
}

/// Classifies an already normalized [value] read as [format].
ReadClass classifyRead(String value, ScanFormat format) {
  if (format == ScanFormat.qr || format == ScanFormat.code128)
    return ReadClass.other;
  if (value.isEmpty || !_digitsOnly(value)) return ReadClass.other;
  if (value.length < 12 || value.length > 13) return ReadClass.truncated;
  return isValidEan13(normalizeCode(value))
      ? ReadClass.validEan13
      : ReadClass.badChecksum;
}

bool _digitsOnly(String s) {
  if (s.isEmpty) return false;
  for (final c in s.codeUnits) {
    if (c < 0x30 || c > 0x39) return false;
  }
  return true;
}

/// Drops a code seen again within [window] of its previous sighting. The
/// window slides: a code held in front of the camera counts once.
class RepeatSuppressor {
  RepeatSuppressor({this.window = const Duration(milliseconds: 1500)});

  final Duration window;
  final Map<String, DateTime> _lastSeen = {};

  /// True when the read at [at] is new and should be counted.
  bool accept(String value, DateTime at) {
    final last = _lastSeen[value];
    _lastSeen[value] = at;
    return last == null || at.difference(last) >= window;
  }

  void clear() => _lastSeen.clear();
}

/// One accepted read, for the "last reads" list.
class AcceptedRead {
  const AcceptedRead(this.value, this.format, this.readClass, this.at);
  final String value;
  final ScanFormat format;
  final ReadClass readClass;
  final DateTime at;
}

/// Collects the numbers the field test is about.
class ScanStats {
  final Map<ReadClass, int> _byClass = {for (final c in ReadClass.values) c: 0};
  final Set<String> _unique = {};
  final List<int> _intervalsMs = [];
  DateTime? _first;
  DateTime? _last;
  int _total = 0;
  int _suppressed = 0;

  int get total => _total;
  int get unique => _unique.length;
  int get suppressed => _suppressed;
  DateTime? get firstAt => _first;
  DateTime? get lastAt => _last;
  int count(ReadClass c) => _byClass[c]!;
  List<int> get intervalsMs => List.unmodifiable(_intervalsMs);

  void addSuppressed() => _suppressed++;

  void add(String value, ReadClass c, DateTime at) {
    _total++;
    _byClass[c] = _byClass[c]! + 1;
    _unique.add(value);
    if (_last != null) _intervalsMs.add(at.difference(_last!).inMilliseconds);
    _first ??= at;
    _last = at;
  }

  /// Median of the gaps between accepted reads, in ms; null below two reads.
  int? get medianIntervalMs {
    if (_intervalsMs.isEmpty) return null;
    final s = [..._intervalsMs]..sort();
    final m = s.length ~/ 2;
    return s.length.isOdd ? s[m] : ((s[m - 1] + s[m]) / 2).round();
  }

  /// 95th percentile of the same gaps (nearest rank), in ms.
  int? get p95IntervalMs {
    if (_intervalsMs.isEmpty) return null;
    final s = [..._intervalsMs]..sort();
    final rank = (0.95 * s.length).ceil();
    return s[rank.clamp(1, s.length) - 1];
  }

  /// Accepted reads per minute over [elapsed] (time since the run started).
  double readsPerMinute(Duration elapsed) {
    final minutes = elapsed.inMilliseconds / 60000;
    return minutes <= 0 ? 0 : _total / minutes;
  }

  double share(ReadClass c) => _total == 0 ? 0 : _byClass[c]! / _total;
}

/// Plain-text report that goes to the clipboard (English on purpose: it is
/// pasted into a spreadsheet or chat, not shown to a buyer).
String buildScanReport({
  required String engine,
  required DateTime startedAt,
  required Duration duration,
  required ScanStats stats,
}) {
  String pct(ReadClass c) =>
      '${stats.count(c)} (${(stats.share(c) * 100).toStringAsFixed(1)}%)';
  String ms(int? v) => v == null ? '-' : '$v ms';
  final b = StringBuffer()
    ..writeln('Scanner test report')
    ..writeln('Engine: $engine')
    ..writeln('Started: ${startedAt.toIso8601String()}')
    ..writeln('Duration: ${duration.inSeconds} s')
    ..writeln('Accepted reads: ${stats.total}')
    ..writeln('Unique codes: ${stats.unique}')
    ..writeln('Repeats suppressed: ${stats.suppressed}')
    ..writeln('Valid EAN-13: ${pct(ReadClass.validEan13)}')
    ..writeln('Wrong check digit: ${pct(ReadClass.badChecksum)}')
    ..writeln('Truncated: ${pct(ReadClass.truncated)}')
    ..writeln('Other: ${pct(ReadClass.other)}')
    ..writeln('Interval median: ${ms(stats.medianIntervalMs)}')
    ..writeln('Interval p95: ${ms(stats.p95IntervalMs)}')
    ..writeln(
        'Reads per minute: ${stats.readsPerMinute(duration).toStringAsFixed(1)}');
  return b.toString();
}
