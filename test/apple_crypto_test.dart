import 'dart:convert';
import 'dart:typed_data';

import 'package:arenasoldout_macs/offline/crypto.dart';
import 'package:arenasoldout_macs/security/apple_crypto.dart';
import 'package:arenasoldout_macs/security/organizer_pin.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final key = List<int>.generate(32, (i) => i);
  final nonce = key.take(12).toList();
  final salt = key.take(16).toList();
  final aad = utf8.encode('arena-offline-v1|o1|s1');
  final data = utf8.encode('arena');
  final combined = base64Decode('AAECAwQFBgcICQoLJnCzdaQDUTXGJ3OoaOOqYp/5+CbE');
  final digest = base64Decode('NDdwDUa1DgvqpUBt8ITsvBJvy0pvZ4jI8TPgNL9wyos=');
  const channel = MethodChannel('arenasoldout/crypto');
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  tearDown(() => messenger.setMockMethodCallHandler(channel, null));

  test('ASO1 independent fixture binds session and queue type', () async {
    final file = base64Decode(
        'QVNPMQABAgMEBQYHCAkKC1iJ3hvF5cIbj748JbTpO9IldYU08Ht5TfRTOUaz/joz1WYfNlIn');
    final sealer = Sealer();
    expect(await sealer.open(key, 'o1', 's1', file), '{}');
    await expectLater(sealer.open(key, 'o1', 's1', file, queue: true),
        throwsA(isA<SealedFileException>()));
  });

  test('v1 PIN matches PBKDF2 SHA256 with 310000 rounds', () async {
    final store = MemoryOrganizerPinStore();
    await store.writePin(
        null,
        jsonEncode({
          'v': 1,
          'salt': base64Encode(salt),
          'digest': base64Encode(digest),
          'attempts': 0,
          'lockouts': 0,
        }));
    expect(await OrganizerPin(store).verify('012345'), PinResult.verified);
  }, timeout: const Timeout(Duration(minutes: 2)));

  test('iOS channel uses binary data and preserves the combined format',
      () async {
    messenger.setMockMethodCallHandler(channel, (call) async {
      final args = call.arguments as Map;
      if (call.method == 'derive') {
        expect(args['pin'], utf8.encode('012345'));
        expect(args['salt'], salt);
        expect(args['rounds'], 310000);
        return digest;
      }
      expect(args['key'], isA<Uint8List>());
      expect(args['key'], key);
      expect(args['aad'], aad);
      if (call.method == 'seal') {
        expect(args['nonce'], nonce);
        expect(args['data'], data);
        return combined;
      }
      expect(call.method, 'open');
      expect(args['data'], combined);
      return data;
    });
    expect(await AppleCrypto.seal(key, nonce, aad, data), combined);
    expect(await AppleCrypto.open(key, aad, combined), data);
    expect(
        await AppleCrypto.derive(utf8.encode('012345'), salt, 310000), digest);
  });

  test('missing or malformed iOS responses fail closed', () async {
    await expectLater(AppleCrypto.open(key, aad, combined),
        throwsA(isA<MissingPluginException>()));
    messenger.setMockMethodCallHandler(channel, (_) async => Uint8List(0));
    await expectLater(
        AppleCrypto.seal(key, nonce, aad, data), throwsStateError);
  });
}
