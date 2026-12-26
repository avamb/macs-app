import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:mobile_scanner/mobile_scanner.dart';

import 'scan_logic.dart';
import '../diagnostics/diag_log.dart';
import 'scan_engine.dart';

class MobileScannerEngine implements ScanEngine {
  MobileScannerEngine()
      : _controller = MobileScannerController(
          // Sample more often on iOS without shortening the multi-code guard.
          detectionTimeoutMs:
              defaultTargetPlatform == TargetPlatform.iOS ? 80 : 250,
          formats: const [
            BarcodeFormat.ean13,
            BarcodeFormat.ean8,
            BarcodeFormat.upcA,
            BarcodeFormat.qrCode,
            BarcodeFormat.code128,
          ],
        ) {
    _controller.addListener(_syncTorch);
    _sub = _controller.barcodes.listen((capture) {
      final now = DateTime.now();
      final frame = CodeRead.fromFrame(capture.barcodes
          .map((b) => CodeRead(b.rawValue ?? '', _map(b.format), now)));
      if (frame != null) _reads.add(frame);
    });
  }

  final _starts = StreamController<DateTime>.broadcast(sync: true);
  @override
  Stream<DateTime> get previewStarts => _starts.stream;

  bool _running = false;
  final _startup = Stopwatch()..start();

  void _syncTorch() {
    final running = _controller.value.isRunning;
    if (running != _running) {
      _running = running;
      if (running) _starts.add(DateTime.now());
      DiagLog.instance.add(
          'camera',
          running
              ? 'running startup_ms=${_startup.elapsedMilliseconds}'
              : 'stopped');
    }
    _torch.value = switch (_controller.value.torchState) {
      TorchState.off => TorchStatus.off,
      TorchState.on => TorchStatus.on,
      _ => TorchStatus.unavailable,
    };
  }

  static const engineId = 'mobile_scanner';

  final MobileScannerController _controller;
  final _torch = ValueNotifier<TorchStatus>(TorchStatus.unavailable);
  final _reads = StreamController<CodeRead>.broadcast();
  final _errors = StreamController<String>.broadcast();
  StreamSubscription<BarcodeCapture>? _sub;

  static ScanFormat _map(BarcodeFormat f) {
    switch (f) {
      case BarcodeFormat.ean13:
        return ScanFormat.ean13;
      case BarcodeFormat.upcA:
        return ScanFormat.upcA;
      case BarcodeFormat.ean8:
        return ScanFormat.ean8;
      case BarcodeFormat.code128:
        return ScanFormat.code128;
      case BarcodeFormat.qrCode:
        return ScanFormat.qr;
      default:
        return ScanFormat.other;
    }
  }

  @override
  String get id => engineId;

  @override
  Stream<CodeRead> get reads => _reads.stream;

  @override
  Stream<String> get errors => _errors.stream;

  @override
  Widget buildPreview(BuildContext context) => MobileScanner(
        controller: _controller,
        // The screen decides when the camera runs (route and app lifecycle).
        useAppLifecycleState: false,
        errorBuilder: (context, error) {
          scheduleMicrotask(() {
            if (!_errors.isClosed) {
              DiagLog.instance
                  .add('camera', 'preview_error ${error.errorCode.name}');
              _errors.add(error.errorCode.name);
            }
          });
          return const SizedBox.shrink();
        },
      );

  @override
  ValueListenable<TorchStatus> get torchStatus => _torch;

  @override
  Future<void> toggleTorch() => _controller.toggleTorch();

  @override
  // Recreate the preview on return. Reusing the paused texture can
  // leave a black preview after manual entry on iOS.
  Future<void> stop() => _controller.stop();

  @override
  Future<void> start() async {
    if (_controller.value.isRunning || _controller.value.isStarting) return;
    try {
      _startup.reset();
      await _controller.start();
    } on MobileScannerException catch (error) {
      if (error.errorCode != MobileScannerErrorCode.controllerInitializing &&
          !_controller.value.isRunning) rethrow;
    }
  }

  @override
  Future<void> dispose() async {
    _controller.removeListener(_syncTorch);
    await _sub?.cancel();
    await _starts.close();
    await _reads.close();
    await _errors.close();
    await _controller.dispose();
    _torch.dispose();
  }
}
