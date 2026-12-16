import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:cryptography/cryptography.dart';

import 'apple_crypto.dart';

abstract interface class OrganizerPinStore {
  String? get cachedPin;
  Future<String?> readPin();
  Future<void> writePin(String? previous, String encoded);
}

class MemoryOrganizerPinStore implements OrganizerPinStore {
  String? _encoded;

  @override
  String? get cachedPin => _encoded;

  @override
  Future<String?> readPin() async => _encoded;

  @override
  Future<void> writePin(String? previous, String encoded) async {
    if (_encoded != previous) throw StateError('PIN state changed');
    _encoded = encoded;
  }

  void clearAfterUnpair() => _encoded = null;
}

enum PinResult { verified, incorrect, locked }

/// The organizer PIN is a local protection for one installation.
class OrganizerPin {
  OrganizerPin(this.store,
      {Duration Function()? elapsed, int iterations = 310000})
      : _elapsed = elapsed ?? _monotonicClock(),
        _iterations = iterations;

  final OrganizerPinStore store;
  final Duration Function() _elapsed;
  final int _iterations;
  final _random = Random.secure();
  Future<void> _tail = Future.value();

  static const length = 6;
  static const _attemptLimit = 5;
  static const _maxLockouts = 5;
  static final _digits = RegExp(r'^\d{6}$');
  ({String record, Duration until})? _cooldown;

  static Duration Function() _monotonicClock() {
    final stopwatch = Stopwatch()..start();
    return () => stopwatch.elapsed;
  }

  static bool valid(String pin) =>
      pin.length == length && _digits.hasMatch(pin);

  Future<T> _serial<T>(Future<T> Function() work) {
    final result = _tail.then((_) => work());
    _tail = result.then<void>((_) {}, onError: (Object _) {});
    return result;
  }

  Future<bool> isConfigured() async => await store.readPin() != null;

  String? get cachedRevision => _revision(store.cachedPin);
  Future<String?> readRevision() async => _revision(await store.readPin());

  static String? _revision(String? encoded) {
    if (encoded == null) return null;
    try {
      return base64Encode(_PinRecord.decode(encoded).salt);
    } catch (_) {
      return '';
    }
  }

  Future<PinResult> verify(String candidate) =>
      _serial(() => _verify(candidate, store.readPin()));

  Future<bool> set(String pin, {String? current, bool Function()? canSet}) =>
      _serial(() async {
        if (!valid(pin) || canSet?.call() == false) return false;
        var saved = await store.readPin();
        if (saved != null) {
          if (current == null ||
              await _verify(current, Future.value(saved)) !=
                  PinResult.verified) {
            return false;
          }
          saved = await store.readPin();
          if (saved == null) return false;
        }
        final salt = List<int>.generate(16, (_) => _random.nextInt(256));
        final digest = await _derive(pin, salt);
        if (canSet?.call() == false) return false;
        await store.writePin(saved, _PinRecord(salt, digest, 0, 0).encode());
        return true;
      });

  Future<PinResult> _verify(String candidate, Future<String?> reading) async {
    final saved = await reading;
    if (saved == null || !valid(candidate)) return PinResult.incorrect;
    final record = _PinRecord.decode(saved);
    final now = _elapsed();
    final coolingDown = record.attempts == _attemptLimit;
    if (coolingDown) {
      // Across a restart the previous process's monotonic clock is gone.
      // Enforce the full persisted cooldown when the lock is first seen.
      if (_cooldown?.record != saved) {
        _cooldown =
            (record: saved, until: now + Duration(minutes: record.lockouts));
      }
      if (now < _cooldown!.until) return PinResult.locked;
    }
    final attempts = coolingDown ? 1 : record.attempts + 1;
    final lockouts = attempts == _attemptLimit
        ? min(record.lockouts + 1, _maxLockouts)
        : record.lockouts;
    final attempt =
        _PinRecord(record.salt, record.digest, attempts, lockouts).encode();
    // Reserve the attempt before hashing so stopping the app cannot undo it.
    await store.writePin(saved, attempt);
    _cooldown = attempts == _attemptLimit
        ? (record: attempt, until: _elapsed() + Duration(minutes: lockouts))
        : null;
    final actual = await _derive(candidate, record.salt);
    var difference = 0;
    for (var i = 0; i < record.digest.length; i++) {
      difference |= actual[i] ^ record.digest[i];
    }
    if (difference != 0) return PinResult.incorrect;
    await store.writePin(
        attempt, _PinRecord(record.salt, record.digest, 0, 0).encode());
    _cooldown = null;
    return PinResult.verified;
  }

  Future<List<int>> _derive(String pin, List<int> salt) async {
    final bytes = utf8.encode(pin);
    if (Platform.isIOS) return AppleCrypto.derive(bytes, salt, _iterations);
    final kdf = Pbkdf2(
        macAlgorithm: Hmac.sha256(), iterations: _iterations, bits: 256);
    return (await kdf.deriveKey(secretKey: SecretKey(bytes), nonce: salt))
        .extractBytes();
  }
}

class _PinRecord {
  const _PinRecord(this.salt, this.digest, this.attempts, this.lockouts);

  factory _PinRecord.decode(String encoded) {
    final data = jsonDecode(encoded);
    if (data is! Map ||
        data['v'] != 1 ||
        data['salt'] is! String ||
        data['digest'] is! String ||
        data['attempts'] is! int ||
        data['lockouts'] is! int) {
      throw const FormatException('invalid PIN record');
    }
    final salt = base64Decode(data['salt'] as String);
    final digest = base64Decode(data['digest'] as String);
    final attempts = data['attempts'] as int;
    final lockouts = data['lockouts'] as int;
    if (salt.length != 16 ||
        digest.length != 32 ||
        attempts < 0 ||
        attempts > OrganizerPin._attemptLimit ||
        lockouts < 0 ||
        lockouts > OrganizerPin._maxLockouts ||
        (attempts == OrganizerPin._attemptLimit && lockouts == 0)) {
      throw const FormatException('invalid PIN record');
    }
    return _PinRecord(salt, digest, attempts, lockouts);
  }

  final List<int> salt;
  final List<int> digest;
  final int attempts;
  final int lockouts;

  String encode() => jsonEncode({
        'v': 1,
        'salt': base64Encode(salt),
        'digest': base64Encode(digest),
        'attempts': attempts,
        'lockouts': lockouts,
      });
}
