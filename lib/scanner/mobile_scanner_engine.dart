import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:mobile_scanner/mobile_scanner.dart';

import '../features/scantest/scan_logic.dart';
import 'scan_engine.dart';

class MobileScannerEngine implements ScanEngine {
  MobileScannerEngine()
      : _controller = MobileScannerController(
          formats: const [
            BarcodeFormat.ean13,
            BarcodeFormat.ean8,
            BarcodeFormat.upcA,
            BarcodeFormat.qrCode,
          ],
        ) {
    _sub = _controller.barcodes.listen((capture) {
      for (final b in capture.barcodes) {
        final v = b.rawValue;
        if (v == null || v.isEmpty) continue;
        _reads.add(CodeRead(v, _map(b.format), DateTime.now()));
      }
    });
  }

  static const engineId = 'mobile_scanner';

  final MobileScannerController _controller;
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
        errorBuilder: (context, error) {
          scheduleMicrotask(() {
            if (!_errors.isClosed) _errors.add(error.errorCode.name);
          });
          return const SizedBox.shrink();
        },
      );

  @override
  Future<void> toggleTorch() => _controller.toggleTorch();

  @override
  Future<void> stop() => _controller.stop();

  @override
  Future<void> start() => _controller.start();

  @override
  Future<void> dispose() async {
    await _sub?.cancel();
    await _reads.close();
    await _errors.close();
    await _controller.dispose();
  }
}
