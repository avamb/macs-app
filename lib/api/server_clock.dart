/// The difference between the server's clock and the phone's, kept from the
/// latest answers (sessions list, scans). Until one answer was seen the phone
/// reports `clock_synced: false`.
///
/// With a [ClockOffsetStore] the last offset is kept with the time it was
/// measured, so a phone restarted without a connection still knows it.
library;

import 'dart:async';
import 'dart:convert';
import 'boot_clock_stub.dart' if (dart.library.io) 'boot_clock_io.dart';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';

import 'token_store.dart';

/// One measured offset.
class ClockSample {
  const ClockSample(this.offset, this.measuredAt, {this.trusted = true});
  final Duration offset;

  /// The phone's time of the measurement.
  final DateTime measuredAt;
  final bool trusted;

  Map<String, dynamic> toJson() => {
        'offset_ms': offset.inMilliseconds,
        'measured_at': measuredAt.toUtc().toIso8601String(),
        if (!trusted) 'trusted': false,
      };

  static ClockSample? fromJson(Object? v) {
    if (v is! Map) return null;
    final ms = v['offset_ms'];
    final at = DateTime.tryParse('${v['measured_at']}');
    if (ms is! num || at == null) return null;
    return ClockSample(Duration(milliseconds: ms.toInt()), at,
        trusted: v['trusted'] != false);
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
  ServerClock({
    this.store,
    this.saveEvery = const Duration(minutes: 5),
    this.maxSampleAge = const Duration(hours: 12),
    this.maxDrift = const Duration(minutes: 2),
    DateTime Function()? now,
    Duration Function()? elapsed,
  })  : _now = now ?? DateTime.now,
        _elapsed = elapsed ?? bootClock() ?? Stopwatch().elapsedFn() {
    if (store == null) _restored.complete();
  }

  /// Keeps the last offset; null keeps it in memory only.
  final ClockOffsetStore? store;

  /// An offset that moved less than a second is written again only after this
  /// long (every scan answer observes the clock).
  final Duration saveEvery;

  /// A kept offset older than this (the longest term of a copy, G.6) is not
  /// trusted for offline decisions.
  final Duration maxSampleAge;

  /// The phone's wall clock may drift this much against the time that really
  /// passed before the offset stops counting.
  final Duration maxDrift;

  /// The phone's wall clock and a monotonic count of the time that passed.
  final DateTime Function() _now;
  final Duration Function() _elapsed;

  Duration _offset = Duration.zero;
  bool _synced = false;
  bool _observed = false;
  ClockSample? _saved;
  final _restored = Completer<void>();

  /// Where the offset was learned: the wall clock and the monotonic count at
  /// that moment. A wall clock moved by hand (or by the network) shows as a
  /// difference between the two, and the offset is dropped.
  DateTime? _anchorWall;
  DateTime? _anchorServer;
  DateTime? _lastServerSample;
  Duration _anchorElapsed = Duration.zero;
  Duration _ageAtAnchor = Duration.zero;
  Future<void> _writing = Future.value();

  void _anchor(DateTime serverNow, {Duration sampleAge = Duration.zero}) {
    _anchorWall = _now();
    _anchorServer = serverNow;
    _anchorElapsed = _elapsed();
    _ageAtAnchor = sampleAge.isNegative ? Duration.zero : sampleAge;
  }

  final List<void Function()> _listeners = [];

  /// [f] is called whenever the clock state changes: the offset was learned
  /// or moved, the kept one was read (or found too old), or the wall clock
  /// was seen to move and the offset stopped counting. Returns the remover.
  void Function() addListener(void Function() f) {
    _listeners.add(f);
    return () => _listeners.remove(f);
  }

  void _changed() {
    for (final f in List.of(_listeners)) {
      try {
        f();
      } catch (_) {
        // a listener never breaks the clock
      }
    }
  }

  /// The phone knows the server's clock: an offset was learned (in this run,
  /// or kept from a recent one) and the wall clock has not moved since.
  bool get synced {
    if (!_synced) return false;
    final w = _anchorWall;
    if (w != null) {
      final wall = _now().difference(w);
      final real = _elapsed() - _anchorElapsed;
      if ((wall - real).abs() > maxDrift ||
          _ageAtAnchor + real >= maxSampleAge) {
        _synced = false;
        if (store != null) {
          _save(ClockSample(Duration.zero, _now(), trusted: false));
        }
        _changed();
        return false;
      }
    }
    return true;
  }

  /// The kept offset was read (or there is no store) and the phone still
  /// does not know the server's clock: never learned, too old, or dropped
  /// because the wall clock moved. Anything due by the server's time (names,
  /// G.6) must then be done at once, on the safe side.
  bool get untrusted => _restored.isCompleted && !synced;

  Duration? get freshnessRemaining => synced
      ? maxSampleAge - _ageAtAnchor - (_elapsed() - _anchorElapsed)
      : null;

  Duration get offset => _offset;

  Duration get elapsed => _elapsed();

  Future<void> get idle => _writing;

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
      if (s != null && !_observed && _fresh(s)) {
        _offset = s.offset;
        _synced = true;
        _saved = s;
        _lastServerSample = s.measuredAt.add(s.offset);
        _anchor(_now().add(s.offset),
            sampleAge: _now().difference(s.measuredAt));
      }
    } catch (_) {
      // Offline decisions require verified time.
    } finally {
      if (!_restored.isCompleted) {
        _restored.complete();
        _changed();
      }
    }
  }

  /// A kept offset counts only when it was measured at most [maxSampleAge]
  /// ago by the wall clock, and not in its future (a clock moved back).
  bool _fresh(ClockSample s) {
    final age = _now().difference(s.measuredAt);
    return s.trusted && age >= -maxDrift && age < maxSampleAge;
  }

  /// [serverTime] came with an answer the phone received at [receivedAt].
  void observe(DateTime serverTime, {required DateTime receivedAt}) {
    final lastSample = _lastServerSample;
    if (lastSample != null && !serverTime.isAfter(lastSample)) return;
    // Keep progressing across wall-clock rollbacks and delayed replies. A
    // server timestamp was taken before the response reached this phone,
    // so it can also fall behind the current monotonic estimate.
    final existing = _monotonicServerNow;
    final anchored = existing != null && existing.isAfter(serverTime)
        ? existing
        : serverTime;
    final was = _synced;
    final before = _offset;
    _lastServerSample = serverTime;
    _offset = anchored.difference(receivedAt);
    _synced = true;
    _observed = true;
    _anchor(anchored);
    if (!was || (before - _offset).abs() >= const Duration(seconds: 1)) {
      _changed();
    }
    final st = store;
    if (st == null) return;
    final last = _saved;
    if (last != null &&
        last.trusted &&
        (last.offset - _offset).abs() < const Duration(seconds: 1) &&
        receivedAt.difference(last.measuredAt).abs() < saveEvery) {
      return;
    }
    _save(ClockSample(_offset, receivedAt));
  }

  void _save(ClockSample sample) {
    _saved = sample;
    _writing =
        _writing.then((_) => store!.write(sample)).catchError((Object _) {
      if (identical(_saved, sample)) _saved = null;
    });
  }

  DateTime? get _monotonicServerNow =>
      _anchorServer?.add(_elapsed() - _anchorElapsed);

  /// The current server time, projected from the last sample without
  /// using the device's adjustable wall clock to measure elapsed time.
  DateTime estimate(DateTime phone) =>
      _monotonicServerNow ?? phone.add(_offset);
}

extension on Stopwatch {
  /// A monotonic count that starts now.
  Duration Function() elapsedFn() {
    start();
    return () => elapsed;
  }
}
