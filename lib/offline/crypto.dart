/// Encrypted files of the offline copy: AES-256-GCM, one random 32-byte key
/// per organization kept in the secure storage, one file per organization
/// and session, written atomically (spec 69, MA-24a).
///
/// iOS uses CryptoKit. Other platforms use the same ASO1 format via Dart.
/// The spec's drift + sqlite3mc idea needs a native toolchain this project
/// does not have; the copy and the queue are sealed files (the queue in its
/// own small one, so a scan is never lost with a damaged copy).
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:cryptography/cryptography.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:path_provider/path_provider.dart';

import '../api/token_store.dart';
import '../security/apple_crypto.dart';

/// Where the key of an organization lives. Erased with the organization.
abstract class OfflineKeyStore {
  Future<List<int>?> read(String orgId);
  Future<void> write(String orgId, List<int> key);
  Future<void> delete(String orgId);
  Future<Set<String>> organizationIds();
}

class MemoryOfflineKeyStore implements OfflineKeyStore {
  final Map<String, List<int>> keys = {};
  @override
  Future<List<int>?> read(String orgId) async => keys[orgId];
  @override
  Future<void> write(String orgId, List<int> key) async =>
      keys[orgId] = List.of(key);
  @override
  Future<void> delete(String orgId) async => keys.remove(orgId);
  @override
  Future<Set<String>> organizationIds() async => keys.keys.toSet();
}

/// Keychain on iOS, Keystore-backed storage on Android.
class SecureOfflineKeyStore implements OfflineKeyStore {
  SecureOfflineKeyStore([FlutterSecureStorage? storage])
      : _storage = storage ?? SecureTokenStore.defaultStorage;
  final FlutterSecureStorage _storage;
  static const _prefix = 'scanner_offline_key_v1_';
  static String keyOf(String orgId) => '$_prefix$orgId';

  @override
  Future<Set<String>> organizationIds() =>
      storedOrganizationIds(_storage, _prefix);

  @override
  Future<List<int>?> read(String orgId) async {
    final v = await _storage.read(key: keyOf(orgId));
    if (v == null) return null;
    final bytes = base64Decode(v);
    return bytes.length == 32 ? bytes : null;
  }

  @override
  Future<void> write(String orgId, List<int> key) =>
      _storage.write(key: keyOf(orgId), value: base64Encode(key));

  @override
  Future<void> delete(String orgId) => _storage.delete(key: keyOf(orgId));
}

const _backupChannel = MethodChannel('arenasoldout/backup');

/// iOS: marks [path] `isExcludedFromBackup` (the app's own channel in
/// `AppDelegate.swift`, which answers true only once it read the mark back).
/// Elsewhere nothing to do: Android leaves the files out by its manifest
/// rules.
///
/// Returns whether the directory is known to stay out of every backup. On iOS
/// a build without the channel, an error or any other answer than true is
/// false: the offline copy is then neither kept nor used (spec 69, G.7).
Future<bool> excludeFromBackup(String path) async {
  if (kIsWeb || defaultTargetPlatform != TargetPlatform.iOS) return true;
  try {
    final ok =
        await _backupChannel.invokeMethod<bool>('exclude', {'path': path});
    return ok == true;
  } on MissingPluginException {
    return false; // an older build without the channel
  } on PlatformException {
    return false; // the mark could not be set
  }
}

/// The directory of the offline copy could not be kept out of backups: the
/// phone keeps no offline data in it.
class OfflineStorageRefused implements Exception {
  const OfflineStorageRefused();
  @override
  String toString() => 'OfflineStorageRefused';
}

/// Named blobs. A write is atomic: either the whole new content is there or
/// the old one is.
abstract class OfflineFiles {
  Future<List<int>?> read(String name);
  Future<void> write(String name, List<int> bytes);
  Future<void> delete(String name);
  Future<List<String>> list();

  /// Moves [from] to [to] (replacing it). A file that does not open is kept
  /// aside this way instead of being written over.
  Future<void> rename(String from, String to);
}

class MemoryOfflineFiles implements OfflineFiles {
  final Map<String, List<int>> files = {};
  @override
  Future<List<int>?> read(String name) async => files[name];
  @override
  Future<void> write(String name, List<int> bytes) async =>
      files[name] = List.of(bytes);
  @override
  Future<void> delete(String name) async => files.remove(name);
  @override
  Future<List<String>> list() async => files.keys.toList();
  @override
  Future<void> rename(String from, String to) async {
    final b = files.remove(from);
    if (b != null) files[to] = b;
  }
}

/// Files in a directory (the app's support directory by default).
class DirOfflineFiles implements OfflineFiles {
  DirOfflineFiles(this._dir, {this.onCreated});

  /// Called with the directory before it is first used (and again whenever
  /// it had to be made again); answers whether the directory stays out of
  /// backups. False refuses every later read and write with
  /// [OfflineStorageRefused]; listing and deleting what is there still work
  /// (they keep nothing). An error is not an answer: it is tried again.
  final Future<bool> Function(String path)? onCreated;
  Future<bool>? _ready;

  /// Under `getApplicationSupportDirectory()`, which is private to the app
  /// and not part of the user's visible files. The directory never goes into
  /// a backup: on iOS it is marked `isExcludedFromBackup` (the app's own
  /// channel) and nothing is kept when that fails, on Android the manifest
  /// turns backups off and the data extraction rules leave it out of a
  /// device transfer. Its key never leaves the device anyway
  /// (`..._this_device` keychain accessibility).
  factory DirOfflineFiles.inSupportDirectory() => DirOfflineFiles(() async {
        final base = await getApplicationSupportDirectory();
        return Directory(
            '${base.path}${Platform.pathSeparator}scanner_offline');
      }, onCreated: excludeFromBackup);

  final Future<Directory> Function() _dir;
  Directory? _resolved;

  /// Creates the directory and marks it out of backups (once). False when
  /// the mark could not be confirmed: then nothing is kept in it.
  Future<bool> prepare() {
    final have = _ready;
    if (have != null) return have;
    final f = _prepare();
    _ready = f;
    // a directory that could not be created is tried again next time
    unawaited(f.then<void>((_) {}, onError: (Object _) {
      if (identical(_ready, f)) _ready = null;
    }));
    return f;
  }

  Future<bool> _prepare() async {
    final d = _resolved ??= await _dir();
    if (!await d.exists()) await d.create(recursive: true);
    final mark = onCreated;
    if (mark == null) return true;
    // an exception propagates: [prepare] forgets it and asks again later
    return mark(d.path);
  }

  Future<Directory> _d() async {
    if (!await prepare()) throw const OfflineStorageRefused();
    final d = _resolved!;
    if (!await d.exists()) {
      // made again (deleted from outside): it needs the mark again
      await d.create(recursive: true);
      final mark = onCreated;
      if (mark != null && !await mark(d.path)) {
        _ready = Future.value(false);
        throw const OfflineStorageRefused();
      }
    }
    return d;
  }

  /// The directory as it is, for listing and deleting: no mark needed, never
  /// created. Null when it does not exist.
  Future<Directory?> _existing() async {
    final d = _resolved ??= await _dir();
    return await d.exists() ? d : null;
  }

  Future<File> _file(String name) async =>
      File('${(await _d()).path}${Platform.pathSeparator}$name');

  @override
  Future<List<int>?> read(String name) async {
    final f = await _file(name);
    if (!await f.exists()) return null;
    return f.readAsBytes();
  }

  @override
  Future<void> write(String name, List<int> bytes) async {
    final f = await _file(name);
    final tmp = File('${f.path}.tmp');
    await tmp.writeAsBytes(bytes, flush: true);
    await tmp.rename(f.path);
  }

  @override
  Future<void> delete(String name) async {
    final d = await _existing();
    if (d == null) return;
    final f = File('${d.path}${Platform.pathSeparator}$name');
    for (final x in [f, File('${f.path}.tmp')]) {
      try {
        if (await x.exists()) await x.delete();
      } on FileSystemException {
        if (await x.exists()) rethrow;
      }
    }
  }

  @override
  Future<void> rename(String from, String to) async {
    final f = await _file(from);
    if (await f.exists()) await f.rename((await _file(to)).path);
  }

  @override
  Future<List<String>> list() async {
    final d = await _existing();
    if (d == null) return const [];
    return [
      // `.tmp` leftovers too: an erase must take them with the rest
      await for (final e in d.list(followLinks: false))
        if (e is File) e.uri.pathSegments.last,
    ];
  }
}

/// A file that cannot be opened: wrong format, wrong key, or changed after it
/// was written. The copy in it counts as not there.
class SealedFileException implements Exception {
  const SealedFileException(this.reason);
  final String reason;
  @override
  String toString() => 'SealedFileException($reason)';
}

/// Seals and opens the bytes of one file. The organization and session are
/// bound into the sealed data, so a file copied under another name will not
/// open.
class Sealer {
  Sealer({Random? random}) : _random = random ?? Random.secure();
  final Random _random;
  static final _algo = AesGcm.with256bits();
  static const _magic = [0x41, 0x53, 0x4f, 0x31]; // "ASO1"
  static const _nonceLength = 12;
  static const _macLength = 16;

  List<int> newKey() => [for (var i = 0; i < 32; i++) _random.nextInt(256)];

  /// [queue] seals the queue file: its data is bound apart from the copy
  /// file's, so one can never be opened as the other.
  List<int> _aad(String org, String session, bool queue) =>
      utf8.encode('${queue ? 'arena-offline-queue-v1' : 'arena-offline-v1'}'
          '|${_safe(org)}|${_safe(session)}');

  Future<List<int>> seal(List<int> key, String org, String session, String json,
      {bool queue = false}) async {
    final plain = gzip.encode(utf8.encode(json));
    final nonce = [for (var i = 0; i < _nonceLength; i++) _random.nextInt(256)];
    final aad = _aad(org, session, queue);
    if (Platform.isIOS) {
      final combined = await AppleCrypto.seal(key, nonce, aad, plain);
      return [..._magic, ...combined];
    }
    final box = await _algo.encrypt(
      plain,
      secretKey: SecretKey(key),
      nonce: nonce,
      aad: aad,
    );
    return [..._magic, ...box.concatenation()];
  }

  Future<String> open(
      List<int> key, String org, String session, List<int> bytes,
      {bool queue = false}) async {
    if (bytes.length < _magic.length + _nonceLength + _macLength ||
        !_startsWithMagic(bytes)) {
      throw const SealedFileException('not a sealed file');
    }
    try {
      if (Platform.isIOS) {
        final plain = await AppleCrypto.open(
            key, _aad(org, session, queue), bytes.sublist(_magic.length));
        return utf8.decode(gzip.decode(plain));
      }
      final box = SecretBox.fromConcatenation(
        bytes.sublist(_magic.length),
        nonceLength: _nonceLength,
        macLength: _macLength,
      );
      final plain = await _algo.decrypt(box,
          secretKey: SecretKey(key), aad: _aad(org, session, queue));
      return utf8.decode(gzip.decode(plain));
    } on PlatformException catch (error) {
      if (error.code != 'authentication') rethrow;
      throw const SealedFileException('does not authenticate');
    } on SecretBoxAuthenticationError {
      throw const SealedFileException('does not authenticate');
    } on FormatException {
      throw const SealedFileException('unreadable content');
    }
  }

  static bool _startsWithMagic(List<int> b) {
    for (var i = 0; i < _magic.length; i++) {
      if (b[i] != _magic[i]) return false;
    }
    return true;
  }
}

/// File name of one organization's session. Everything outside
/// `[A-Za-z0-9-]` becomes `_`, and the two parts are told apart by `__`.
String offlineFileName(String org, String session) =>
    '${_safe(org)}__${_safe(session)}.sealed';

/// The queue (and the notice log) of the same session: its own small file,
/// written before anything is shown, never held back by the big copy file.
String offlineQueueFileName(String org, String session) =>
    '${_safe(org)}__${_safe(session)}.queue';

String offlineFilePrefix(String org) => '${_safe(org)}__';

const _keptStore = 'kept~';

/// Where the records of scans of [org] are kept after its device was
/// revoked: files and a key of their own, apart from any later pairing of
/// the same organization.
String keptStoreId(String org) => '$_keptStore$org';

bool isKeptStoreId(String id) => id.startsWith(_keptStore);

/// The organization a kept store belongs to.
String orgOfKeptStoreId(String id) =>
    isKeptStoreId(id) ? id.substring(_keptStore.length) : id;

String _safe(String s) => s.replaceAll(RegExp(r'[^A-Za-z0-9-]'), '_');
