import 'dart:async';

import 'package:arenasoldout_macs/features/scan/scan_services.dart';
import 'package:arenasoldout_macs/scanner/scan_engine.dart';
import 'package:arenasoldout_macs/scanner/scan_logic.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

/// Stand-in for the camera: tests push reads and errors by hand.
class FakeScanEngine implements ScanEngine {
  FakeScanEngine({TorchStatus torch = TorchStatus.unavailable})
      : torch = ValueNotifier(torch);

  final readController = StreamController<CodeRead>.broadcast();
  final errorStream = StreamController<String>.broadcast();
  final ValueNotifier<TorchStatus> torch;
  final previewEvents = StreamController<DateTime>.broadcast(sync: true);
  @override
  Stream<DateTime> get previewStarts => previewEvents.stream;
  int starts = 0;
  int stops = 0;
  int torchToggles = 0;
  bool disposed = false;
  Object? startError;

  @override
  String get id => 'fake';
  @override
  Stream<CodeRead> get reads => readController.stream;
  @override
  Stream<String> get errors => errorStream.stream;
  @override
  ValueListenable<TorchStatus> get torchStatus => torch;
  @override
  Widget buildPreview(BuildContext context) =>
      const ColoredBox(key: ValueKey('fake-preview'), color: Colors.black);
  @override
  Future<void> toggleTorch() async => torchToggles++;
  @override
  Future<void> start() async {
    starts++;
    if (startError != null) throw startError!;
    previewEvents.add(DateTime.now());
  }

  @override
  Future<void> stop() async {
    stops++;
    if (holdStop != null) await holdStop!.future;
  }

  Completer<void>? holdStop;
  @override
  Future<void> dispose() async {
    disposed = true;
  }

  /// One raw read of [code]; [times] reads 250 ms apart, starting at [at].
  void read(String code,
      {int times = 1,
      ScanFormat format = ScanFormat.ean13,
      required DateTime at}) {
    for (var i = 0; i < times; i++) {
      readController
          .add(CodeRead(code, format, at.add(Duration(milliseconds: 250 * i))));
    }
  }
}

class FakeAwake implements ScreenAwake {
  int enables = 0;
  int disables = 0;
  bool on = false;
  @override
  Future<void> enable() async {
    enables++;
    on = true;
  }

  @override
  Future<void> disable() async {
    disables++;
    on = false;
  }
}

class FakeSettings implements SettingsOpener {
  FakeSettings({this.available = true});
  @override
  final bool available;
  int opened = 0;
  @override
  Future<void> open() async => opened++;
}
