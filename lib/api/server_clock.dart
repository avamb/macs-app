/// The difference between the server's clock and the phone's, kept from the
/// latest answers (sessions list, scans). Until one answer was seen the phone
/// reports `clock_synced: false`.
///
/// With a [ClockOffsetStore] the last offset is kept with the time it was
/// measured, so a phone restarted without a connection still knows it.
library;

import 'dart:async';
import 'dart:convert';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';

import 'token_store.dart';

/// One measured offset.
class ClockSample {
  const ClockSample(this.offset, this.measuredAt);
  final Duration offset;

  /// The phone's time of the measurement.
  final DateTime measuredAt;

  Map<String, dynamic> toJson() => {
        'offset_ms': offset.inMilliseconds,
        'measured_at': measuredAt.toUtc().toIso8601String(),
      };

  static ClockSample? fromJson(Object? v) {
    if (v is! Map) return null;
    final ms = v['offset_ms'];
    final at = DateTime.tryParse('${v['measured_at']}');
    if (ms is! num || at == null) return null;
    return ClockSample(Duration(milliseconds: ms.toInt()), at);
  }
}

/// Where the last offset is kept between runs of the app.
abstract class ClockOffsetStore {
  Future<ClockSample?> read();
  Future<void> write(ClockSample sample);
}

class MemoryClockOffsetStore implements ClockOffsetStore {
  ClockSample? sample;
  @override
  Future<ClockSample?> read() async => sample;
  @override
  Future<void> write(ClockSample s) async => sample = s;
}

/// The secure storage (Keychain / Keystore), one small entry.
class SecureClockOffsetStore implements ClockOffsetStore {
  SecureClockOffsetStore([FlutterSecureStorage? storage])
      : _storage = storage ?? SecureTokenStore.defaultStorage;
  final FlutterSecureStorage _storage;
  static const key = 'scanner_clock_offset_v1';

  @override
  Future<ClockSample?> read() async {
    final v = await _storage.read(key: key);
    if (v == null) return null;
    try {
      return ClockSample.fromJson(jsonDecode(v));
    } on FormatException {
      return null;
    }
  }

  @override
  Future<void> write(ClockSample s) =>
      _storage.write(key: key, value: jsonEncode(s.toJson()));
}

class ServerClock {
  ServerClock({this.store, this.saveEvery = const Duration(minutes: 5)}) {
    if (store == null) _restored.complete();
  }

  /// Keeps the last offset; null keeps it in memory only.
  final ClockOffsetStore? store;

  /// An offset that moved less than a second is written again only after this
  /// long (every scan answer observes the clock).
  final Duration saveEvery;

  Duration _offset = Duration.zero;
  bool _synced = false;
  bool _observed = false;
  ClockSample? _saved;
  final _restored = Completer<void>();

  bool get synced => _synced;
  Duration get offset => _offset;

  /// Completes once the kept offset was read (at once without a store); the
  /// first one to ask starts the read.
  Future<void> get restored => store == null ? _restored.future : restore();

  Future<void>? _restoring;

  /// Reads the kept offset (once). An answer seen meanwhile wins over it.
  Future<void> restore() => _restoring ??= _restore();

  Future<void> _restore() async {
    if (_restored.isCompleted) return;
    try {
      final s = await store!.read();
      if (s != null && !_observed) {
        _offset = s.offset;
        _synced = true;
        _saved = s;
      }
    } catch (_) {
      // nothing kept, or unreadable: the phone judges with a margin
    } finally {
      if (!_restored.isCompleted) _restored.complete();
    }
  }

  /// [serverTime] came with an answer the phone received at [receivedAt].
  void observe(DateTime serverTime, {required DateTime receivedAt}) {
    _offset = serverTime.difference(receivedAt);
    _synced = true;
    _observed = true;
    final st = store;
    if (st == null) return;
    final last = _saved;
    if (last != null &&
        (last.offset - _offset).abs() < const Duration(seconds: 1) &&
        receivedAt.difference(last.measuredAt).abs() < saveEvery) {
      return;
    }
    final s = ClockSample(_offset, receivedAt);
    _saved = s;
    unawaited(st.write(s).catchError((Object _) {}));
  }

  /// The server's time for the phone's time [phone].
  DateTime estimate(DateTime phone) => phone.add(_offset);
}
