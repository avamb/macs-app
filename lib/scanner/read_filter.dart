/// Turns the camera's stream of raw reads into scans: no Flutter, no camera.
library;

import 'scan_engine.dart';
import 'scan_logic.dart';

/// Decides which raw reads become a scan.
///
/// A read becomes a scan when
/// 1. it is a well-formed code: a 12/13-digit 1D product code (EAN-13, UPC-A)
///    must have a correct EAN-13 check digit. QR and other 2D codes pass as
///    they are, and their value is never changed;
/// 2. the same code was read [confirmations] times in a row, each read no
///    more than [maxGap] after the previous one (one different read in
///    between, valid or not, starts the count again) - a single noisy frame
///    never counts;
/// 3. the same code has been absent for [repeatWindow] (or [absence]
///    after dismissal of an instant camera result). The
///    window slides: while the code is still held in front of the camera it
///    stays suppressed, even for reads that arrived while a result was shown.
///    A code entered by hand or by a keyboard wedge is held too (see
///    [markHeld]), so the camera does not read it again while it is still in
///    front of the lens.
class ReadFilter {
  ReadFilter({
    this.confirmations = defaultConfirmations,
    this.repeatWindow = defaultRepeatWindow,
    this.maxGap = defaultMaxGap,
    this.stability,
    this.onConflict,
  });

  static const defaultConfirmations = 2;
  static const defaultRepeatWindow = Duration(seconds: 3);
  static const defaultMaxGap = Duration(milliseconds: 1200);

  /// When enabled, require stable sightings before submitting. No timer
  /// may submit a ticket that has already left the frame.
  final Duration? stability;
  final void Function(bool sameFrame)? onConflict;
  DateTime? _firstAt;
  // Elapsed time of the successful streak only, never a ticket value.
  Duration? _acceptedAfter;
  Duration? get acceptedAfter => _acceptedAfter;

  final int confirmations;
  final Duration repeatWindow;
  final Duration maxGap;

  String? _streakCode;
  int _streak = 0;
  DateTime? _streakAt;
  final Map<String, DateTime> _held = {};

  // Only completed instant camera scans opt into faster re-presentation.
  // Wedge input continues to use the full repeat window.
  static const absence = Duration(milliseconds: 500);
  final Set<String> _instant = {};
  String? _lastCamera;
  bool suppressed = false;

  // Remember camera sightings even during a result or before confirmation.
  // Never transfer a partial confirmation streak across a direction change.
  String? _visible;
  DateTime? _visibleAt;
  String? _guardCode;
  DateTime? _guardAt;
  bool _restart = false;
  bool _awaitFirst = false;
  bool directionHeld = false;
  bool get restartHeld => directionHeld && _restart;
  String? get lastVisible => _visible;

  void changeDirection(DateTime now, {bool fromMenu = false}) {
    final visible = _visible;
    final seen = _visibleAt;
    clear();
    // Opening the bottom sheet can pause the preview.
    if (visible == null ||
        seen == null ||
        (!fromMenu && now.difference(seen) >= absence)) return;
    _visible = _guardCode = visible;
    _visibleAt = _guardAt = now;
  }

  // Time spent restarting the preview is not evidence of removal.
  void previewStarted(DateTime now, {String? previous}) {
    _reset();
    _awaitFirst = previous != null;
    if (previous != null) {
      // Keep a switch warning if the direction changed via the mode sheet.
      _restart = _guardCode != previous ||
          _restart ||
          (_guardAt != null && now.difference(_guardAt!) >= absence);
      _visible = _guardCode = previous;
      _visibleAt = now;
    }
    if (_guardCode != null) _guardAt = now;
  }

  void finishResult({required bool instant}) {
    _reset();
    final last = _lastCamera;
    if (instant && last != null) _instant.add(last);
    _lastCamera = null;
  }

  /// Feeds one read. Returns the normalized code when it is a new scan,
  /// otherwise null. While [busy] (a result is on screen or a request is in
  /// flight) nothing is returned, but a code that just became a scan stays
  /// suppressed while it is still being read.
  String? accept(CodeRead read, {bool busy = false}) {
    suppressed = false;
    directionHeld = false;
    _acceptedAfter = null;
    if (read.ambiguous) {
      _reset();
      if (!busy) onConflict?.call(true);
      return null;
    }
    final value = _valueOf(read);
    if (value.isNotEmpty) {
      _visible = value;
      _visibleAt = read.at;
    }
    // Refresh before conflict handling so a mixed streak still triggers
    // the usual warning and cannot release the old ticket.
    // Slow autofocus can delay the first decode well beyond 500 ms.
    // The first sighting of the old ticket cannot prove it was removed.
    if (_awaitFirst && value.isNotEmpty) {
      _awaitFirst = false;
      if (value == _guardCode) _guardAt = read.at;
    }
    if (_guardAt != null && read.at.difference(_guardAt!) >= absence) {
      _guardAt = null;
      _guardCode = null;
    }
    final blocked = value == _guardCode;
    if (blocked && read.at.isAfter(_guardAt!)) _guardAt = read.at;
    if (!busy &&
        stability != null &&
        _streakAt != null &&
        read.at.difference(_streakAt!).abs() <= maxGap &&
        value != _streakCode) {
      _reset();
      onConflict?.call(false);
      return null;
    }
    if (blocked) {
      _reset();
      directionHeld = suppressed = !busy;
      return null;
    }
    final cls = _classOf(value, read.format);
    if (cls == ReadClass.badChecksum || cls == ReadClass.truncated) {
      // A bad read is still a read of something else: it breaks the streak,
      // so "X, bad Y, X" is not two in a row.
      _reset();
      return null;
    }
    final at = read.at;

    final held = _held[value];
    final recent = held != null &&
        (_instant.contains(value)
            ? at.difference(held).abs() < absence
            : _within(at, held));
    suppressed = !busy && recent && _instant.contains(value);
    if (busy || recent) {
      // A code that just became a scan and is still in front of the camera
      // stays suppressed. Any other code read while busy is simply dropped,
      // so a ticket shown early is read as soon as the result closes.
      if (held != null) _held[value] = at;
      _reset();
      return null;
    }

    final continues = _streakCode == value &&
        _streakAt != null &&
        at.difference(_streakAt!) <= maxGap;
    if (!continues) _firstAt = at;
    _streak = continues ? _streak + 1 : 1;
    _streakCode = value;
    _streakAt = at;
    if (_streak < confirmations) return null;
    if (stability != null && at.difference(_firstAt!) < stability!) return null;
    _acceptedAfter = at.difference(_firstAt!);
    _instant.removeWhere((key) => !_within(at, _held[key]!));
    _instant.remove(value);
    _lastCamera = value;
    _held[value] = at;
    _reset();
    return value;
  }

  /// Marks [code] as just submitted from somewhere other than the camera
  /// (manual entry, keyboard wedge, demo panel): reads of it inside
  /// [repeatWindow] of [at] are suppressed. [code] is used as given, so pass
  /// the same normalized value the screen submits.
  void markHeld(String code, {required DateTime at}) {
    _lastCamera = null;
    _instant.remove(code);
    _held[code] = at;
    _reset();
  }

  /// True when [code] became a scan less than [repeatWindow] before [at]
  /// (or is being held by the camera right now). Used by the keyboard wedge,
  /// which may not submit the same code twice inside the window.
  bool isRecentlyHeld(String code, {required DateTime at}) {
    final held = _held[code];
    return held != null && _within(at, held);
  }

  /// The value the filter works with: a 1D product code gets its leading
  /// zero back (see [normalizeCode]); anything else is only trimmed.
  static String _valueOf(CodeRead read) {
    final v = read.value.trim();
    return _isProductCode(read.format) ? normalizeCode(v) : v;
  }

  /// A 12-digit value from a non-product format is never an EAN-13 with a
  /// missing zero, so it is not judged by the EAN check digit.
  static ReadClass _classOf(String value, ScanFormat format) {
    if (!_isProductCode(format) && _twelveDigits.hasMatch(value)) {
      return ReadClass.other;
    }
    return classifyRead(value, format);
  }

  static bool _isProductCode(ScanFormat f) =>
      f == ScanFormat.ean13 || f == ScanFormat.upcA;

  static final _twelveDigits = RegExp(r'^[0-9]{12}$');

  /// Symmetric: a read stamped a little before the held time is the same
  /// sighting too, and a far-away timestamp is simply a different moment.
  bool _within(DateTime at, DateTime held) =>
      at.difference(held).abs() < repeatWindow;

  bool get hasCandidate => _firstAt != null;

  void resetCandidate() => _reset();

  void _reset() {
    _firstAt = null;
    _streakCode = null;
    _streak = 0;
    _streakAt = null;
  }

  void clear() {
    _reset();
    _lastCamera = null;
    _instant.clear();
    _visible = _guardCode = null;
    _visibleAt = _guardAt = null;
    directionHeld = suppressed = false;
    _restart = _awaitFirst = false;
    _held.clear();
  }
}
