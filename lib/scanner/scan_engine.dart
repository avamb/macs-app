import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';

import 'scan_logic.dart';

/// One raw read from a camera engine, before any filtering.
class CodeRead {
  const CodeRead(this.value, this.format, this.at) : ambiguous = false;
  const CodeRead.ambiguous(this.at)
      : ambiguous = true,
        value = '',
        format = ScanFormat.other;
  final bool ambiguous;

  /// A frame supplies at most one confirmation. Never select by detector order.
  static CodeRead? fromFrame(Iterable<CodeRead> reads) {
    final visible = reads.where((r) => r.value.trim().isNotEmpty).toList();
    if (visible.isEmpty) return null;
    final candidate = visible.firstWhere((r) => r.format == ScanFormat.qr,
        orElse: () => visible.first);
    String key(CodeRead r) =>
        r.format == ScanFormat.upcA || r.format == ScanFormat.ean13
            ? normalizeCode(r.value)
            : r.value.trim();
    for (final read in visible) {
      if (candidate.value.trim() != read.value.trim() &&
          key(candidate) != key(read)) {
        return CodeRead.ambiguous(read.at);
      }
    }
    return candidate;
  }

  final String value;
  final ScanFormat format;
  final DateTime at;
}

/// What the torch can do right now. [unavailable] also covers "camera not
/// started yet", so the button stays hidden until the engine knows.
enum TorchStatus { unavailable, off, on }

/// A barcode-reading package behind one shape, so packages can be compared
/// on the same screen.
abstract class ScanEngine {
  String get id;

  /// Every read the engine reports (repeats included).
  Stream<CodeRead> get reads;

  /// Fires when the preview actually runs, including automatic starts.
  Stream<DateTime> get previewStarts;

  /// Errors the camera or decoder raised (permission denied and so on).
  Stream<String> get errors;

  /// The camera preview; the engine starts the camera itself.
  Widget buildPreview(BuildContext context);

  /// Torch state; the torch button is shown only when it is not
  /// [TorchStatus.unavailable].
  ValueListenable<TorchStatus> get torchStatus;

  Future<void> toggleTorch();

  /// Releases the camera (app went to the background).
  Future<void> stop();

  /// Starts the camera again after [stop] (app came back to the foreground).
  Future<void> start();

  Future<void> dispose();
}

typedef ScanEngineFactory = ScanEngine Function(String id);
