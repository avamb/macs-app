import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';

import 'scan_logic.dart';

/// One raw read from a camera engine, before any filtering.
class CodeRead {
  const CodeRead(this.value, this.format, this.at);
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
