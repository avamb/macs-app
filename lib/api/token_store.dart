/// What the phone keeps between launches: one token set per organization.
library;

import 'dart:convert';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';

/// A non-empty string under [key], else a [FormatException].
String requireString(Map<String, dynamic> j, String key) {
  final v = j[key];
  if (v is String && v.isNotEmpty) return v;
  throw FormatException('"$key" is missing or not a string');
}

/// An ISO 8601 time under [key], else a [FormatException].
DateTime requireTime(Map<String, dynamic> j, String key) {
  final t = DateTime.tryParse(requireString(j, key));
  if (t == null) throw FormatException('"$key" is not a time');
  return t;
}

/// A JSON object under [key], else a [FormatException].
Map<String, dynamic> requireMap(Map<String, dynamic> j, String key) {
  final v = j[key];
  if (v is Map) return v.cast<String, dynamic>();
  throw FormatException('"$key" is missing or not an object');
}

class OrgTokens {
  const OrgTokens({
    required this.orgId,
    required this.orgName,
    required this.accessToken,
    required this.accessExpiresAt,
    required this.refreshToken,
    required this.me,
    this.pairingId = '',
    this.refreshExpiresAt,
    this.passCloseRecorded = false,
    this.offlineCopyGeneration = 0,
    this.recoveryRefreshPending = false,
  });

  /// Strict: a stored entry with a missing or mistyped field is refused
  /// (the caller skips it) instead of turning into the string "null".
  factory OrgTokens.fromJson(Map<String, dynamic> j) {
    final name = j['org_name'];
    final pairing = j['pairing_id'];
    final me = requireMap(j, 'me');
    final generation = j['offline_copy_generation'] ?? 0;
    if (generation is! int || generation < 0) {
      throw const FormatException('invalid offline copy generation');
    }
    return OrgTokens(
      orgId: requireString(j, 'org_id'),
      orgName: name is String ? name : '',
      accessToken: requireString(j, 'access_token'),
      accessExpiresAt: requireTime(j, 'access_expires_at'),
      refreshToken: requireString(j, 'refresh_token'),
      me: me,
      passCloseRecorded: j.containsKey('pass_close_recorded') &&
          j['pass_close_recorded'] != false,
      offlineCopyGeneration: generation,
      recoveryRefreshPending: j.containsKey('recovery_refresh_pending') &&
          j['recovery_refresh_pending'] != false,
      refreshExpiresAt: DateTime.tryParse('${j['refresh_expires_at'] ?? ''}'),
      // entries written before pairing ids existed: the server's device id
      pairingId: pairing is String && pairing.isNotEmpty
          ? pairing
          : 'device:${(me['device'] is Map ? (me['device'] as Map)['id'] : null) ?? ''}',
    );
  }

  final String orgId;
  final String orgName;
  final String accessToken;
  final DateTime accessExpiresAt;
  final String refreshToken;

  /// When the refresh token ends (null: unknown, older entries).
  final DateTime? refreshExpiresAt;

  /// The last `me` body, so the app opens at once even without a connection.
  final Map<String, dynamic> me;
  final bool passCloseRecorded;

  /// Older sealed copies become invalid when this pairing reopens.
  final int offlineCopyGeneration;

  /// This recovery refresh may have reached the server. After a restart,
  /// only the original response could make it safe to use this credential.
  final bool recoveryRefreshPending;

  /// Local id of the pairing these tokens came from. A new pairing of the
  /// same organization gets a new one, so a renewal started for the old
  /// pairing can tell it must not overwrite the new tokens.
  final String pairingId;

  OrgTokens copyWith({
    String? accessToken,
    DateTime? accessExpiresAt,
    String? refreshToken,
    DateTime? refreshExpiresAt,
    Map<String, dynamic>? me,
    bool? passCloseRecorded,
    int? offlineCopyGeneration,
    bool? recoveryRefreshPending,
  }) =>
      OrgTokens(
        orgId: orgId,
        orgName: orgName,
        accessToken: accessToken ?? this.accessToken,
        accessExpiresAt: accessExpiresAt ?? this.accessExpiresAt,
        refreshToken: refreshToken ?? this.refreshToken,
        me: me ?? this.me,
        passCloseRecorded: passCloseRecorded ?? this.passCloseRecorded,
        offlineCopyGeneration:
            offlineCopyGeneration ?? this.offlineCopyGeneration,
        recoveryRefreshPending:
            recoveryRefreshPending ?? this.recoveryRefreshPending,
        pairingId: pairingId,
        refreshExpiresAt: refreshExpiresAt ?? this.refreshExpiresAt,
      );

  Map<String, dynamic> toJson() => {
        'org_id': orgId,
        'org_name': orgName,
        'access_token': accessToken,
        'access_expires_at': accessExpiresAt.toUtc().toIso8601String(),
        'refresh_token': refreshToken,
        'me': me,
        if (passCloseRecorded) 'pass_close_recorded': true,
        if (offlineCopyGeneration != 0)
          'offline_copy_generation': offlineCopyGeneration,
        if (recoveryRefreshPending) 'recovery_refresh_pending': true,
        'pairing_id': pairingId,
        'refresh_expires_at': refreshExpiresAt?.toUtc().toIso8601String(),
      };
}

class TokenState {
  const TokenState({
    this.orgs = const {},
    this.selected,
    this.pendingErasure = const {},
    this.deferredErasure = const {},
    this.wipePending = false,
    this.organizerPin,
    this.selectionSourcePairing,
  });

  /// Organizations are read one by one: a broken entry is skipped and the
  /// others survive.
  factory TokenState.fromJson(Map<String, dynamic> j) {
    final pending = _idsFromJson(j['pending_erasure']);
    final value = j['organizer_pin'];
    final pin =
        value is String ? value : (j.containsKey('organizer_pin') ? '' : null);
    if (j['wipe_pending'] == true || pending.isNotEmpty) {
      return TokenState(
          pendingErasure: pending, wipePending: true, organizerPin: pin);
    }
    final orgs = <String, OrgTokens>{};
    final list = j['orgs'];
    if (list is List) {
      for (final e in list) {
        try {
          final t = OrgTokens.fromJson((e as Map).cast<String, dynamic>());
          orgs[t.orgId] = t;
        } catch (_) {
          // this one entry is unreadable; keep going
        }
      }
    }
    final sel = j['selected'];
    return TokenState(
        orgs: orgs,
        selected: sel is String && orgs.containsKey(sel) ? sel : null,
        organizerPin: pin,
        selectionSourcePairing: j['selection_source_pairing'] is String
            ? j['selection_source_pairing'] as String
            : null,
        deferredErasure: _idsFromJson(j['deferred_erasure']));
  }

  static Set<String> _idsFromJson(Object? value) => value is List
      ? value.whereType<String>().where((id) => id.isNotEmpty).toSet()
      : const {};

  final Map<String, OrgTokens> orgs;

  /// A confirmed phone wipe being resumed. No device credentials are
  /// written into this state.
  final Set<String> pendingErasure;
  final bool wipePending;
  final String? organizerPin;
  final String? selectionSourcePairing;

  /// Older organization data that an automatic cleanup has yet to remove.
  final Set<String> deferredErasure;

  bool get hasPendingWipe => wipePending || pendingErasure.isNotEmpty;

  /// The organization in use; null when none is chosen (also after the
  /// chosen one was revoked while others are still paired).
  final String? selected;

  OrgTokens? get current => selected == null ? null : orgs[selected];

  Map<String, dynamic> toJson() => hasPendingWipe
      ? {
          'wipe_pending': true,
          'pending_erasure': pendingErasure.toList(),
          if (organizerPin != null) 'organizer_pin': organizerPin,
        }
      : {
          'selected': selected,
          'orgs': [for (final t in orgs.values) t.toJson()],
          if (organizerPin != null) 'organizer_pin': organizerPin,
          if (selectionSourcePairing != null)
            'selection_source_pairing': selectionSourcePairing,
          if (deferredErasure.isNotEmpty)
            'deferred_erasure': deferredErasure.toList(),
        };
}

/// The storage itself could not be read (not "it was empty"). Nothing may be
/// written over it until a read succeeds, or other organizations' tokens
/// would be lost.
class TokenStoreReadException implements Exception {
  const TokenStoreReadException([this.cause]);
  final Object? cause;

  @override
  String toString() => 'TokenStoreReadException($cause)';
}

abstract class TokenStore {
  /// Throws [TokenStoreReadException] when the storage cannot be read.
  Future<TokenState> read();
  Future<void> write(TokenState state);

  /// Stored independently so a late token snapshot cannot undo a revocation.
  Future<Map<String, String>> readInvalidatedPairings();
  Future<void> invalidatePairing(String pairing, String org);
  Future<void> clearInvalidatedPairings();

  /// Pairings in a selection snapshot whose publication may have stopped.
  Future<Set<String>> readSelectionFence();
  Future<void> writeSelectionFence(Set<String> pairings);
}

/// Existing scanner entries for a storage namespace that ends in an org ID.
Future<Set<String>> storedOrganizationIds(
    FlutterSecureStorage storage, String prefix) async {
  final entries = await storage.readAll();
  return {
    for (final key in entries.keys)
      if (key.startsWith(prefix) && key.length > prefix.length)
        key.substring(prefix.length),
  };
}

/// Tests, and the web build (no secure storage there).
class MemoryTokenStore implements TokenStore {
  MemoryTokenStore([TokenState? initial])
      : _state = initial ?? const TokenState();
  TokenState _state;
  final Map<String, String> _invalidated = {};
  Set<String> _selectionFence = const {};

  @override
  Future<TokenState> read() async => _state;

  @override
  Future<void> write(TokenState state) async => _state = state;

  @override
  Future<Map<String, String>> readInvalidatedPairings() async =>
      Map.of(_invalidated);

  @override
  Future<void> invalidatePairing(String pairing, String org) async {
    _invalidated[pairing] = org;
  }

  @override
  Future<void> clearInvalidatedPairings() async => _invalidated.clear();

  @override
  Future<Set<String>> readSelectionFence() async => _selectionFence;

  @override
  Future<void> writeSelectionFence(Set<String> pairings) async {
    _selectionFence = Set.unmodifiable(pairings);
  }
}

/// Keychain on iOS, Keystore-backed storage on Android.
class SecureTokenStore implements TokenStore {
  SecureTokenStore([FlutterSecureStorage? storage])
      : _storage = storage ?? defaultStorage;
  final FlutterSecureStorage _storage;
  static const _key = 'scanner_tokens_v1';
  static const _invalidatedPrefix = 'scanner_invalidated_pairing_v1_';
  static const _selectionFenceKey = 'scanner_selection_fence_v1';

  /// `first_unlock_this_device`: a renewal that lands while the screen is
  /// locked (a phone in a pocket at the door) can still be written, and the
  /// tokens and offline keys never move to another phone with a backup.
  static const defaultStorage = FlutterSecureStorage(
    aOptions: AndroidOptions(resetOnError: false),
    iOptions: IOSOptions(
        accessibility: KeychainAccessibility.first_unlock_this_device),
  );

  @override
  Future<TokenState> read() async {
    final String? raw;
    try {
      raw = await _storage.read(key: _key);
    } catch (e) {
      throw TokenStoreReadException(e);
    }
    if (raw == null) return const TokenState();
    final Object? decoded;
    try {
      decoded = jsonDecode(raw);
    } catch (_) {
      // Not JSON at all: nothing in it can be saved by any version.
      return const TokenState();
    }
    if (decoded is! Map) return const TokenState();
    return TokenState.fromJson(decoded.cast<String, dynamic>());
  }

  @override
  Future<void> write(TokenState state) async {
    if (state.orgs.isEmpty &&
        state.organizerPin == null &&
        !state.hasPendingWipe &&
        state.deferredErasure.isEmpty) {
      await _storage.delete(key: _key);
    } else {
      await _storage.write(key: _key, value: jsonEncode(state.toJson()));
    }
  }

  @override
  Future<Map<String, String>> readInvalidatedPairings() async => {
        for (final entry in (await _storage.readAll()).entries)
          if (entry.key.startsWith(_invalidatedPrefix))
            entry.key.substring(_invalidatedPrefix.length): entry.value,
      };

  @override
  Future<void> invalidatePairing(String pairing, String org) =>
      _storage.write(key: '$_invalidatedPrefix$pairing', value: org);

  @override
  Future<void> clearInvalidatedPairings() async {
    for (final pairing in (await readInvalidatedPairings()).keys) {
      await _storage.delete(key: '$_invalidatedPrefix$pairing');
    }
  }

  @override
  Future<Set<String>> readSelectionFence() async {
    final raw = await _storage.read(key: _selectionFenceKey);
    if (raw == null) return const {};
    final decoded = jsonDecode(raw);
    if (decoded is! List || decoded.any((id) => id is! String || id.isEmpty)) {
      throw const TokenStoreReadException('invalid selection fence');
    }
    return decoded.cast<String>().toSet();
  }

  @override
  Future<void> writeSelectionFence(Set<String> pairings) => pairings.isEmpty
      ? _storage.delete(key: _selectionFenceKey)
      : _storage.write(
          key: _selectionFenceKey, value: jsonEncode(pairings.toList()));
}
