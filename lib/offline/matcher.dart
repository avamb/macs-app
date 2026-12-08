/// Matching a read string against the codes of a downloaded copy (spec 69,
/// G.4). Pure functions and an index; no I/O.
///
/// The rule mirrors the server's `resolveCode` in
/// `apps/backend/internal/platform/scannerapp/scan_record.go` (with
/// `CodeCandidates`, `StoredScanCode` in `scan_rules.go`, `humancode.Normalize`
/// and the `ResolveScannerCodeBy*` / `ScannerCodeIsSample` queries in
/// `queries/scanner_app_scans.sql`):
///
///  0. The read string is trimmed; a blank one, one with a control character
///     or one longer than 512 characters is never looked up.
///  1. The candidates are built from the READ string only: the string itself
///     and, for an all-digit string, its second EAN-13 form (12 digits: "0" +
///     code; 13 or 14 digits with a leading zero: without it). Stored codes are
///     compared as they are, never turned into other forms.
///  2. A `barcode` code equal to a candidate wins, revoked or not (a revoked
///     one answers as a cancelled ticket). The server breaks a tie by the
///     barcode's creation; the copy does not carry it, so the read string
///     itself comes before its second form, then the copy's order.
///  3. Else a `qr` code equal to the read string (no second form), then a
///     `human` code equal to the read string normalized (only when that is an
///     8-character Crockford code).
///  4. Else a `number` code (the retired formula) equal to a candidate.
///  5. Else, with no ticket, a sample code equal to a candidate.
///
/// What the copy cannot mirror: the server looks the code up in the whole
/// organization and only then checks that the ticket is in this device's
/// scope; the copy holds this session's tickets only.
library;

/// Where a code of a ticket came from: the order in which the server looks.
enum CodeSource { barcode, qr, human, number }

CodeSource? codeSourceOf(Object? v) {
  for (final s in CodeSource.values) {
    if (s.name == v) return s;
  }
  return null;
}

/// The longest code the server looks up (`MaxScanCodeLen`).
const kMaxScanCodeLength = 512;

const _crockford = '0123456789ABCDEFGHJKMNPQRSTVWXYZ';

bool _allDigits(String s) {
  if (s.isEmpty) return false;
  for (final c in s.codeUnits) {
    if (c < 0x30 || c > 0x39) return false;
  }
  return true;
}

/// The read code as the server looks it up, or null when it is not looked up
/// at all (`StoredScanCode` with ok=false).
String? lookupCode(String input) {
  final c = input.trim();
  if (c.isEmpty) return null;
  for (final r in c.runes) {
    // unicode.IsControl: C0, DEL and C1
    if (r < 0x20 || (r >= 0x7f && r <= 0x9f)) return null;
  }
  if (c.runes.length > kMaxScanCodeLength) return null;
  return c;
}

/// `CodeCandidates`: the string itself and its second EAN-13 form.
List<String> codeCandidates(String code) {
  final c = code.trim();
  if (c.isEmpty) return const [];
  final out = [c];
  if (!_allDigits(c)) return out;
  if (c.length == 12) {
    out.add('0$c');
  } else if ((c.length == 13 || c.length == 14) && c.startsWith('0')) {
    out.add(c.substring(1));
  }
  return out;
}

/// `humancode.Normalize`: no hyphens, spaces or tabs, ASCII letters upper
/// case, `I` and `L` as `1`, `O` as `0`; null unless the result is exactly 8
/// characters of the Crockford alphabet.
String? normalizeHuman(String s) {
  final b = StringBuffer();
  for (final r in s.runes) {
    var c = String.fromCharCode(r);
    if (c == '-' || c == ' ' || c == '\t') continue;
    if (r >= 0x61 && r <= 0x7a) c = c.toUpperCase();
    b.write(switch (c) {
      'I' || 'L' => '1',
      'O' => '0',
      final u => u,
    });
  }
  final out = b.toString();
  if (out.length != 8) return null;
  for (final ch in out.split('')) {
    if (!_crockford.contains(ch)) return null;
  }
  return out;
}

/// One code of one ticket, as found in the index.
class CodeHit {
  const CodeHit(this.ticketId, this.code, this.source, this.revoked);
  final String ticketId;
  final String code;
  final CodeSource source;
  final bool revoked;
}

/// code -> ticket, per source. Built from the tickets' codes; changes are
/// applied one ticket at a time.
class CopyIndex {
  /// source -> stored code (a human code in its canonical form) -> hits in
  /// the copy's order.
  final Map<CodeSource, Map<String, List<CodeHit>>> _codes = {
    for (final s in CodeSource.values) s: <String, List<CodeHit>>{},
  };
  final Map<String, Set<(CodeSource, String)>> _byTicket = {};
  final Set<String> _samples = {};

  static String _key(CodeHit h) {
    // Stored codes are compared as they are (no trim); only a human code is
    // brought to its canonical form.
    final c = h.code;
    if (h.source == CodeSource.human) return normalizeHuman(c) ?? c;
    return c;
  }

  void addCode(CodeHit h) {
    final k = _key(h);
    if (k.isEmpty) return;
    (_codes[h.source]![k] ??= []).add(h);
    _byTicket.putIfAbsent(h.ticketId, () => {}).add((h.source, k));
  }

  void removeTicket(String ticketId) {
    final keys = _byTicket.remove(ticketId);
    if (keys == null) return;
    for (final (src, k) in keys) {
      final map = _codes[src]!;
      final list = map[k];
      if (list == null) continue;
      list.removeWhere((h) => h.ticketId == ticketId);
      if (list.isEmpty) map.remove(k);
    }
  }

  void setSamples(Iterable<String> codes) {
    _samples
      ..clear()
      ..addAll([
        for (final c in codes)
          if (c.isNotEmpty) c
      ]);
  }

  CodeHit? _first(CodeSource src, Iterable<String> keys) {
    final map = _codes[src]!;
    for (final k in keys) {
      final hits = map[k];
      if (hits != null && hits.isNotEmpty) return hits.first;
    }
    return null;
  }

  /// The ticket the server would find for [input] (see the library comment).
  CodeHit? find(String input) {
    final code = lookupCode(input);
    if (code == null) return null;
    final cands = codeCandidates(code);
    final bar = _first(CodeSource.barcode, cands);
    if (bar != null) return bar;
    final qr = _first(CodeSource.qr, [code]);
    if (qr != null) return qr;
    final human = normalizeHuman(code);
    if (human != null) {
      final h = _first(CodeSource.human, [human]);
      if (h != null) return h;
    }
    return _first(CodeSource.number, cands);
  }

  /// A sample code of the session (asked only when no ticket was found).
  bool isSample(String input) {
    final code = lookupCode(input);
    if (code == null) return false;
    return codeCandidates(code).any(_samples.contains);
  }
}
