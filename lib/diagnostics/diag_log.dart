/// A local diagnostic log (spec 69, MA-27): the last [capacity] lines of what
/// the app did, kept in memory only and handed over by the person through the
/// share sheet. Nothing leaves the phone by itself.
///
/// The log must NEVER carry a token, a ticket code, a guest name, an e-mail,
/// a phone number or a URL with a query string. Two layers: callers write
/// only fixed words, route shapes and numbers, and every line still passes
/// through [redact] before it is stored.
library;

import 'dart:collection';

/// The version shown in the log and in the support mail. A release build can
/// override it: `--dart-define=APP_VERSION=2.0.0+27`.
const String kAppVersion =
    String.fromEnvironment('APP_VERSION', defaultValue: '2.0.0+26');

/// Where "Write to support" goes. PLACEHOLDER: the owner fills it in before a
/// release; while it is empty the button explains that no address is set.
const String kSupportEmail = '';

final _url = RegExp(r'https?://[^\s"<>)]+', caseSensitive: false);
final _query = RegExp(r'\?[^\s"<>]+');
final _fragment = RegExp(r'#[^\s"<>]+');
final _bearer = RegExp(r'bearer\s+[^\s"]+', caseSensitive: false);
final _jwt = RegExp(r'eyJ[\w-]+\.[\w-]+\.[\w-]*');
// key: "value with spaces" / key=value for the fields that carry personal data
const _keys =
    r'(?:access_token|refresh_token|token|authorization|pair_code|pairing_code|'
    r'code|password|secret|ticket|barcode|qr|name|guest|holder|email|e-mail|phone)';
final _quotedPair = RegExp('($_keys)(["\']?\\s*[:=]\\s*)(["\'])[^"\']*\\3',
    caseSensitive: false);
final _plainPair = RegExp('\\b($_keys)(["\']?\\s*[:=]\\s*)[^\\s,;"\'}&]+',
    caseSensitive: false);
final _email = RegExp(r'[\w.+-]+@[\w-]+(?:\.[\w-]+)+');
final _uuid = RegExp(
    r'\b[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}\b');
final _phone = RegExp(r'\+\d[\d\s().-]{6,}\d');
final _digits = RegExp(r'\d{6,}');
final _grouped = RegExp(r'\b[A-Za-z0-9]{4}(?:-[A-Za-z0-9]{4}){1,3}\b');
final _mixed = RegExp(
    r'\b(?=[A-Za-z0-9_-]*\d)(?=[A-Za-z0-9_-]*[A-Za-z])[A-Za-z0-9_-]{9,}\b');
final _long = RegExp(r'[A-Za-z0-9_+=-]{24,}');
final _upper8 = RegExp(r'\b[A-Z0-9]{8}\b');

/// The path part of a route with every id-like segment replaced by `:id`:
/// `/v1/scanner/sessions/3f2…/scan?x=1` -> `/v1/scanner/sessions/:id/scan`.
String safePath(String path) {
  var p = path;
  final cut = p.indexOf(RegExp(r'[?#]'));
  if (cut >= 0) p = p.substring(0, cut);
  final out = <String>[];
  for (final seg in p.split('/')) {
    if (seg.isEmpty) {
      out.add(seg);
    } else if (RegExp(r'^v\d{1,2}$').hasMatch(seg) ||
        RegExp(r'^[a-z][a-z_.-]{0,23}$').hasMatch(seg)) {
      out.add(seg);
    } else {
      out.add(':id');
    }
  }
  return out.join('/');
}

/// Removes everything that could identify a person, a ticket or a session of
/// the app. Safe to call twice.
String redact(String input) {
  var s = input;
  s = s.replaceAllMapped(_url, (m) {
    final u = Uri.tryParse(m[0]!);
    if (u == null || u.host.isEmpty) return '[url]';
    return '${u.scheme}://${u.host}${safePath(u.path)}';
  });
  s = s.replaceAll(_bearer, 'Bearer [redacted]');
  s = s.replaceAll(_jwt, '[token]');
  s = s.replaceAllMapped(_quotedPair, (m) => '${m[1]}${m[2]}[redacted]');
  s = s.replaceAllMapped(_plainPair, (m) => '${m[1]}${m[2]}[redacted]');
  s = s.replaceAll(_query, '?[query]');
  s = s.replaceAll(_fragment, '#[redacted]');
  s = s.replaceAll(_email, '[email]');
  s = s.replaceAll(_uuid, '[id]');
  s = s.replaceAll(_phone, '[number]');
  s = s.replaceAll(_digits, '[number]');
  s = s.replaceAll(_grouped, '[code]');
  s = s.replaceAll(_mixed, '[code]');
  s = s.replaceAll(_long, '[token]');
  s = s.replaceAll(_upper8, '[code]');
  return s;
}

class DiagLog {
  DiagLog({this.capacity = 500, DateTime Function()? now})
      : _now = now ?? DateTime.now;

  /// The app's one log. Tests build their own.
  static final DiagLog instance = DiagLog();

  final int capacity;
  final DateTime Function() _now;
  final Queue<String> _lines = Queue<String>();

  int get length => _lines.length;
  List<String> get lines => List.unmodifiable(_lines);

  void clear() => _lines.clear();

  /// One event. [tag] is a fixed word (`nav`, `http`, `sync`, `socket`,
  /// `scan`, `error`); [message] is redacted and cut to 300 characters.
  void add(String tag, String message) {
    var m = redact(message).replaceAll(RegExp(r'\s+'), ' ').trim();
    if (m.length > 300) m = '${m.substring(0, 300)}…';
    _lines.addLast('${_now().toUtc().toIso8601String()} [$tag] $m');
    while (_lines.length > capacity) {
      _lines.removeFirst();
    }
  }

  /// A request: method, the route shape, the status (null = no answer), how
  /// long it took and the server's error code. Never the query or the body.
  void http(String method, String path, int? status, Duration took,
      {String? errorCode}) {
    final code = errorCode != null &&
            RegExp(r'^[a-z][a-z0-9_.]{0,63}$').hasMatch(errorCode)
        ? ' err=$errorCode'
        : '';
    add('http',
        '$method ${safePath(path)} ${status ?? 'no-answer'} ${took.inMilliseconds}ms$code');
  }

  /// An error: its type only. Exception text originates outside the app and
  /// may contain a guest name or ticket data that cannot be safely inferred.
  void error(String where, Object error) {
    add('error', '$where ${error.runtimeType}');
  }

  /// The text file the person shares: a short header, then the lines.
  String export({String? deviceInfo, String? locale}) {
    final b = StringBuffer()
      ..writeln('Arena Sold Out scanner log')
      ..writeln('app: $kAppVersion');
    if (deviceInfo != null && deviceInfo.isNotEmpty) {
      b.writeln('device: ${redact(deviceInfo)}');
    }
    if (locale != null) b.writeln('locale: $locale');
    b
      ..writeln('created: ${_now().toUtc().toIso8601String()}')
      ..writeln('lines: ${_lines.length}')
      ..writeln('---');
    for (final l in _lines) {
      b.writeln(l);
    }
    return b.toString();
  }
}
