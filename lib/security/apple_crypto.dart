import 'dart:typed_data';

import 'package:flutter/services.dart';

/// iOS uses only OS primitives. A missing channel must never switch providers.
class AppleCrypto {
  static const _channel = MethodChannel('arenasoldout/crypto');

  static Future<Uint8List> _call(
      String method, Map<String, Object> args, int expected) async {
    final result = await _channel.invokeMethod<Uint8List>(method, args);
    if (result == null || result.length != expected) {
      throw StateError('Invalid response from iOS crypto service');
    }
    return result;
  }

  static Future<Uint8List> derive(List<int> pin, List<int> salt, int rounds) =>
      _call(
          'derive',
          {
            'pin': Uint8List.fromList(pin),
            'salt': Uint8List.fromList(salt),
            'rounds': rounds,
          },
          32);

  static Future<Uint8List> seal(
          List<int> key, List<int> nonce, List<int> aad, List<int> data) =>
      _call(
          'seal',
          {
            'key': Uint8List.fromList(key),
            'nonce': Uint8List.fromList(nonce),
            'aad': Uint8List.fromList(aad),
            'data': Uint8List.fromList(data),
          },
          data.length + 28);

  static Future<Uint8List> open(List<int> key, List<int> aad, List<int> data) =>
      _call(
          'open',
          {
            'key': Uint8List.fromList(key),
            'aad': Uint8List.fromList(aad),
            'data': Uint8List.fromList(data),
          },
          data.length - 28);
}
