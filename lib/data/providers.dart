import 'dart:async';

import 'package:app_links/app_links.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart' show ThemeMode;
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../api/api_client.dart';
import '../api/pair_code.dart';
import '../api/scanner_socket.dart';
import '../api/token_store.dart';
import '../domain/models.dart';
import '../offline/crypto.dart';
import '../offline/engine.dart';
import '../offline/store.dart';
import '../offline/uploader.dart';
import '../security/organizer_pin.dart';
import '../util/venue_time.dart';
import 'api_repositories.dart';
import 'memory_repositories.dart';
import 'repositories.dart';

/// Where the data comes from. The demo build keeps everything in memory on
/// made-up data; any other build talks to the Arena API.
enum DataSource { demo, api }

/// Demo mode: demo codes and demo scan buttons. Only a build made with
/// `--dart-define=DEMO=true` has it; tests override the provider.
const bool kDemoBuild = bool.fromEnvironment('DEMO');
final demoModeProvider = Provider<bool>((ref) => kDemoBuild);

/// Tests override this to run the in-memory data without the demo panel.
final dataSourceProvider = Provider<DataSource>(
    (ref) => kDemoBuild ? DataSource.demo : DataSource.api);

/// The API client; `main` builds it (storage must be read first).
final apiClientProvider = Provider<ApiClient>(
    (ref) => throw UnimplementedError('apiClientProvider is set in main'));

final memoryStoreProvider = Provider<MemoryStore>((ref) => MemoryStore());

bool _demo(Ref ref) => ref.watch(dataSourceProvider) == DataSource.demo;

final organizerPinProvider = Provider<OrganizerPin>((ref) {
  final store =
      _demo(ref) ? MemoryOrganizerPinStore() : ref.watch(apiClientProvider);
  return OrganizerPin(store);
});

String get _platformName => kIsWeb
    ? 'other'
    : switch (defaultTargetPlatform) {
        TargetPlatform.android => 'android',
        TargetPlatform.iOS => 'ios',
        _ => 'other',
      };

String get _deviceLabel => kIsWeb
    ? 'Browser'
    : switch (defaultTargetPlatform) {
        TargetPlatform.android => 'Android phone',
        TargetPlatform.iOS => 'iPhone',
        _ => '',
      };

final Provider<DeviceRepository> deviceRepositoryProvider =
    Provider<DeviceRepository>((ref) {
  if (_demo(ref)) {
    return MemoryDeviceRepository(ref.watch(memoryStoreProvider));
  }
  final client = ref.watch(apiClientProvider);
  final repo = ApiDeviceRepository(client,
      platform: _platformName,
      deviceLabel: _deviceLabel,
      offline: ref.watch(offlineEngineProvider),
      sessionsCache: ref.watch(sessionsCacheStoreProvider));
  // Both the offline store and session-list cache erasers must be registered
  // before resuming the revocations recovered from secure storage.
  ref.watch(sessionsRepositoryProvider);
  client.resumeSelectionErasures();
  ref.onDispose(repo.dispose);
  return repo;
});

/// Where the last received sessions list is kept; tests override.
final sessionsCacheStoreProvider = Provider<SessionsCacheStore>(
    (ref) => kIsWeb ? MemorySessionsCacheStore() : SecureSessionsCacheStore());

/// The phone-to-server clock offset, shared by the sessions list and scans.
/// The last offset is kept in the secure storage, so a phone restarted
/// without a connection still knows it.
final serverClockProvider = Provider<ServerClock>((ref) {
  final clock = ServerClock(store: kIsWeb ? null : SecureClockOffsetStore());
  unawaited(clock.restore());
  return clock;
});

/// A route answered 403 `scanner_app.pass_closed`: the device re-reads `me`
/// and the screens switch to the closed-pass state.
Future<void> _passClosed(Ref ref, String? orgId) async {
  final d = ref.read(deviceRepositoryProvider);
  if (d is ApiDeviceRepository) await d.passClosedSeen(orgId);
}

final sessionsRepositoryProvider = Provider<SessionsRepository>((ref) {
  if (_demo(ref))
    return MemorySessionsRepository(ref.watch(memoryStoreProvider));
  final repo = ApiSessionsRepository(
      ref.watch(apiClientProvider), ref.watch(sessionsCacheStoreProvider),
      clock: ref.watch(serverClockProvider),
      onPassClosed: (org) => _passClosed(ref, org),
      offline: ref.watch(offlineEngineProvider));
  ref.onDispose(repo.dispose);
  return repo;
});

/// The offline copy and scan queue (spec 69, MA-24a): encrypted files in the
/// app's support directory, the key in the secure storage. Not in the demo
/// build (memory repositories) and not in the browser (no files there);
/// tests override it.
final Provider<OfflineEngine?> offlineEngineProvider =
    Provider<OfflineEngine?>((ref) {
  if (_demo(ref) || kIsWeb) return null;
  final files = DirOfflineFiles.inSupportDirectory();
  var active = true;
  final engine = OfflineEngine(
    client: ref.watch(apiClientProvider),
    store: OfflineStore(files: files, keys: SecureOfflineKeyStore()),
    clock: ref.watch(serverClockProvider),
    onPassClosed: (org) => _passClosed(ref, org),
    onNamesErased: (sessionId) => scheduleMicrotask(() {
      if (active)
        ref.read(guestNamesRevisionProvider(sessionId).notifier).state++;
    }),
    // iOS: no offline copy unless its directory is out of every backup
    storageCheck: files.prepare,
  );
  engine.onKeptChanged = () => scheduleMicrotask(() {
        if (active) ref.read(_keptAfterRevocationRevision.notifier).state++;
      });
  engine.onWiped = (org) {
    final d = ref.read(deviceRepositoryProvider);
    if (d is ApiDeviceRepository) d.orgWiped(org);
  };
  ref.onDispose(() {
    active = false;
    engine.dispose();
  });
  return engine;
});

/// Uploads every queue with no scan screen open (resume, link back, every
/// minute in the foreground). Alive while the phone holds an organization;
/// the app watches it.
final offlineUploaderProvider = Provider<OfflineUploader?>((ref) {
  if (_demo(ref)) return null;
  final paired =
      ref.watch(pairedOrganizationsProvider.select((l) => l.isNotEmpty));
  if (!paired) return null;
  final OfflineEngine? engine;
  final ApiClient client;
  try {
    engine = ref.watch(offlineEngineProvider);
    client = ref.watch(apiClientProvider);
  } catch (_) {
    return null; // a build or a test without the real client
  }
  if (engine == null) return null;
  final u = OfflineUploader(engine: engine, client: client);
  u.start();
  ref.onDispose(u.dispose);
  return u;
});

/// The hint socket (spec 69, 5.3). Screens that want hints call `retain` on
/// open and `release` on close. Null in the demo build, in the browser and
/// wherever there is no offline engine to ask for changes.
final scannerSocketProvider = Provider<ScannerSocketClient?>((ref) {
  if (_demo(ref)) return null;
  final OfflineEngine? engine;
  final ApiClient client;
  try {
    engine = ref.watch(offlineEngineProvider);
    client = ref.watch(apiClientProvider);
  } catch (_) {
    return null; // a build or a test without the real client
  }
  if (engine == null) return null;
  final socket = ScannerSocketClient(
    client: client,
    onChanges: (org, sid) async {
      final ran = await engine!.changesHint(org, sid);
      if (ran) {
        ref.invalidate(scanStatusProvider(sid));
        ref.invalidate(guestListingProvider(sid));
        ref.invalidate(summaryProvider(sid));
      }
      // the conflicts come from their own route, hinted or not
      ref.invalidate(conflictsProvider(sid));
    },
    onResync: (org) => engine!.syncOrg(org),
    onPassClosed: (org) => engine!.passClosed(org),
  );
  // the organization in use changed: the socket follows it
  ref.listen(deviceProvider, (prev, next) {
    if (prev?.passClosed == true && next != null && !next.passClosed) {
      socket.passReopened();
    } else {
      socket.refresh();
    }
  });
  WidgetsBinding.instance.addObserver(socket);
  ref.onDispose(() {
    WidgetsBinding.instance.removeObserver(socket);
    socket.dispose();
  });
  return socket;
});

final conflictsRepositoryProvider = Provider<ConflictsRepository>((ref) {
  if (_demo(ref)) {
    return MemoryConflictsRepository(ref.watch(memoryStoreProvider));
  }
  final repo = ApiConflictsRepository(ref.watch(apiClientProvider),
      onPassClosed: (org) => _passClosed(ref, org));
  ref.onDispose(repo.dispose);
  return repo;
});

final scanRepositoryProvider = Provider<ScanRepository>((ref) {
  if (_demo(ref)) return MemoryScanRepository(ref.watch(memoryStoreProvider));
  final repo = ApiScanRepository(ref.watch(apiClientProvider),
      clock: ref.watch(serverClockProvider),
      offline: ref.watch(offlineEngineProvider),
      onPassClosed: (org) => _passClosed(ref, org));
  ref.onDispose(repo.dispose);
  return repo;
});
final guestsRepositoryProvider = Provider<GuestsRepository>((ref) {
  if (_demo(ref)) return MemoryGuestsRepository(ref.watch(memoryStoreProvider));
  final scans = ref.watch(scanRepositoryProvider);
  return ApiGuestsRepository(
      ref.watch(apiClientProvider),
      ref.watch(offlineEngineProvider),
      scans is ApiScanRepository ? scans : null);
});
final passesRepositoryProvider = Provider<PassesRepository>((ref) => _demo(ref)
    ? MemoryPassesRepository(ref.watch(memoryStoreProvider))
    : UnavailablePassesRepository());

/// The current time; screens never reach into the store for it.
final clockProvider = Provider<DateTime Function()>(
    (ref) => _demo(ref) ? ref.watch(memoryStoreProvider).now : DateTime.now);

/// The server's time for grouping sessions by day when the offset is trusted.
final sessionsClockProvider = Provider<DateTime Function()>((ref) {
  final wallClock = ref.watch(clockProvider);
  if (_demo(ref)) return wallClock;
  final clock = ref.watch(serverClockProvider);
  return () {
    final wall = wallClock();
    return clock.synced ? clock.estimate(wall) : wall;
  };
});

/// Why the phone is on the pairing screen after the server revoked the
/// organization in use.
class RevokedInfo {
  const RevokedInfo(this.orgName, {this.passEnded = false});
  final bool passEnded;

  /// May be empty when the name was never known.
  final String orgName;
}

/// Set when the server revoked the organization in use; the pairing screen
/// explains why. Never set when the person disconnected the phone.
class RevokedNotice extends Notifier<RevokedInfo?> {
  @override
  RevokedInfo? build() => null;
  void set(RevokedInfo? value) => state = value;
}

final revokedNoticeProvider =
    NotifierProvider<RevokedNotice, RevokedInfo?>(RevokedNotice.new);

/// Organizations the phone is still connected to; the pairing screen offers
/// them so the person can pick one explicitly.
final _pairedOrganizationsRevision = StateProvider<int>((ref) => 0);

final pairedOrganizationsProvider = Provider<List<PairedOrganization>>((ref) {
  ref.watch(_pairedOrganizationsRevision);
  ref.watch(deviceProvider);
  return ref.watch(deviceRepositoryProvider).pairedOrganizations;
});

/// The code of an app link that was opened, waiting for the pairing screen.
class PendingPairCode extends Notifier<String?> {
  @override
  String? build() => null;
  void set(String? value) => state = value;
}

final pendingPairCodeProvider =
    NotifierProvider<PendingPairCode, String?>(PendingPairCode.new);

/// Links opened from outside (`https://host/scan/pair#CODE`). Tests override.
final incomingLinksProvider = Provider<Stream<Uri>>((ref) {
  if (kIsWeb) return const Stream.empty();
  final links = AppLinks();
  late final StreamController<Uri> out;
  StreamSubscription<Uri>? sub;
  out = StreamController<Uri>(
    onListen: () {
      links.getInitialLink().then((u) {
        if (u != null && !out.isClosed) out.add(u);
      }).catchError((_) {});
      sub = links.uriLinkStream.listen(out.add, onError: (_) {});
    },
    onCancel: () => sub?.cancel(),
  );
  ref.onDispose(out.close);
  return out.stream;
});

/// Why a pairing attempt failed, for the pairing screen.
class PairError {
  const PairError(this.failure, {this.retryAfter});
  final PairFailure failure;
  final Duration? retryAfter;
}

typedef _PinBinding = ({
  String? organization,
  String? pairing,
  DeviceRole? role,
  bool hasOrganizations,
  DeviceInfo? memory,
});

class UnpairPermission {
  UnpairPermission._(this._isCurrent, this._pinVerified);
  final bool Function() _isCurrent;

  /// The PIN was entered for this permission.
  bool _pinVerified;
}

typedef _PassExit = ({bool Function() current, bool pinVerified});

/// Bumped whenever what was kept after a revocation may have changed.
final _keptAfterRevocationRevision = StateProvider<int>((ref) => 0);

/// Records of scans left on this phone by organizations whose device the
/// server revoked (no tokens, so they cannot be uploaded): shown on the
/// pairing screen and in Settings until the person clears them. Empty in the
/// demo build, in the browser and when the storage cannot be read.
final keptAfterRevocationProvider =
    FutureProvider.autoDispose<List<KeptAfterRevocation>>((ref) async {
  ref.watch(_keptAfterRevocationRevision);
  ref.watch(deviceProvider);
  ref.watch(pairedOrganizationsProvider);
  final OfflineEngine? engine;
  try {
    engine = ref.watch(offlineEngineProvider);
  } catch (_) {
    return const []; // a build or a test without the real client
  }
  if (engine == null) return const [];
  try {
    return await engine.keptAfterRevocation();
  } catch (_) {
    return const [];
  }
});

/// The paired device; null sends the router to the pairing screen.
class DeviceController extends Notifier<DeviceInfo?> {
  int _buildEpoch = 0;

  @override
  DeviceInfo? build() {
    final epoch = ++_buildEpoch;
    ref.onDispose(() {
      if (_buildEpoch == epoch) _buildEpoch++;
    });
    final repo = ref.watch(deviceRepositoryProvider);
    final sub = repo.changes.listen((c) {
      state = c.device;
      ref.read(_pairedOrganizationsRevision.notifier).state++;
      if (c.passEnded) {
        ref
            .read(revokedNoticeProvider.notifier)
            .set(const RevokedInfo('', passEnded: true));
      } else if (c.revoked) {
        ref
            .read(revokedNoticeProvider.notifier)
            .set(RevokedInfo(c.revokedOrgName ?? ''));
        ref.read(_keptAfterRevocationRevision.notifier).state++;
      }
    });
    ref.onDispose(sub.cancel);
    Future.microtask(() async {
      try {
        await repo.refresh();
      } catch (_) {
        // refresh keeps the cached device; nothing may escape a microtask
      }
    });
    return repo.current;
  }

  /// The code of the last pairing that succeeded: the same app link
  /// delivered again (initial link and stream) is not exchanged twice.
  /// Only a success is remembered, so the same link works again after a
  /// failure.
  String? lastPairedCode;

  bool get needsUnpairRecovery {
    final repo = ref.read(deviceRepositoryProvider);
    return repo is ApiDeviceRepository && repo.hasPendingUnpair;
  }

  bool get bindingChangePending {
    final repo = ref.read(deviceRepositoryProvider);
    return repo is ApiDeviceRepository && repo.bindingChangePending;
  }

  _PinBinding _pinBinding() {
    final repo = ref.read(deviceRepositoryProvider);
    final selected = repo is ApiDeviceRepository ? repo.selectedPairing : null;
    return (
      organization: selected?.organization,
      pairing: selected?.pairing,
      role: repo is ApiDeviceRepository ? selected?.role : state?.role,
      hasOrganizations: selected?.hasOrganizations ?? state != null,
      memory: repo is ApiDeviceRepository ? null : state,
    );
  }

  Future<bool Function()?> _authorizePassExit(
          Future<bool> Function()? confirmPin) async =>
      (await _authorizePassExitWithPin(confirmPin))?.current;

  Future<_PassExit?> _authorizePassExitWithPin(
      Future<bool> Function()? confirmPin) async {
    final binding = _pinBinding();
    bool current() => !needsUnpairRecovery && _pinBinding() == binding;
    if (binding.role == DeviceRole.organizer || !binding.hasOrganizations) {
      return current() ? (current: current, pinVerified: false) : null;
    }
    try {
      final pin = ref.read(organizerPinProvider);
      final revision = await pin.readRevision();
      if (revision != null && (confirmPin == null || !await confirmPin())) {
        return null;
      }
      bool currentWithPin() => current() && pin.cachedRevision == revision;
      return currentWithPin()
          ? (current: currentWithPin, pinVerified: revision != null)
          : null;
    } catch (_) {
      return null;
    }
  }

  Future<UnpairPermission?> authorizeUnpair(
      Future<bool> Function() confirmPin) async {
    final permission = await _authorizePassExitWithPin(confirmPin);
    return permission == null
        ? null
        : UnpairPermission._(permission.current, permission.pinVerified);
  }

  /// Records on this phone (unsent, not accepted, unreadable, kept after a
  /// revocation) are deleted only with the PIN when one is set: asked here
  /// unless it was already entered for [permission]. False on "cancel", a
  /// wrong PIN or a PIN that cannot be read.
  Future<bool> confirmPinForErasing(
      UnpairPermission permission, Future<bool> Function() confirmPin) async {
    if (permission._pinVerified) return true;
    final ok = await _pinForErasing(confirmPin);
    if (ok) permission._pinVerified = true;
    return ok;
  }

  /// Records on this phone are deleted only with the PIN when one is set
  /// (the list of scans the server did not accept, for one): true when no
  /// PIN is set or it was entered.
  Future<bool> confirmPinForDeletingRecords(
          Future<bool> Function() confirmPin) =>
      _pinForErasing(confirmPin);

  Future<bool> _pinForErasing(Future<bool> Function()? confirmPin) async {
    try {
      final pin = ref.read(organizerPinProvider);
      if (await pin.readRevision() == null) return true;
      return confirmPin != null && await confirmPin();
    } catch (_) {
      return false;
    }
  }

  OfflineEngine? _offlineEngine() {
    try {
      return ref.read(offlineEngineProvider);
    } catch (_) {
      return null;
    }
  }

  /// The records kept for [org] after its device was revoked, as text for
  /// the share sheet (never a name). Null when there is nothing to send.
  Future<String?> exportKeptAfterRevocation(String org) async {
    try {
      return await _offlineEngine()?.exportKept(org);
    } catch (_) {
      return null;
    }
  }

  /// Clears the records kept for [org] after its device was revoked. The
  /// caller asked the person to confirm (with the count); the PIN is asked
  /// here when one is set. True when they are gone.
  ///
  /// [expected] is what the person confirmed: when the kept records changed
  /// meanwhile nothing is deleted and [KeptRecordsChanged] is thrown, for
  /// the question to be asked again.
  Future<bool> clearKeptAfterRevocation(
      String org, Future<bool> Function() confirmPin,
      {KeptAfterRevocation? expected}) async {
    final engine = _offlineEngine();
    if (engine == null) return false;
    try {
      if (!await _pinForErasing(confirmPin)) return false;
      return await engine.clearKept(org, expected: expected);
    } on KeptRecordsChanged {
      rethrow;
    } catch (_) {
      return false;
    } finally {
      ref.read(_keptAfterRevocationRevision.notifier).state++;
    }
  }

  Future<bool> setOrganizerPin(String pin, {String? current}) async {
    final binding = _pinBinding();
    bool canSet() =>
        !needsUnpairRecovery &&
        binding.role == DeviceRole.organizer &&
        _pinBinding() == binding;
    return await ref.read(organizerPinProvider).set(
          pin,
          current: current,
          canSet: canSet,
        );
  }

  /// Returns null on success, else why it failed. Never throws.
  /// [confirmUnsent] is asked when pairing an organization this phone already
  /// holds would lose scans that could not be sent (the count).
  Future<PairError?> pair(String linkOrCode,
      {String? controllerName,
      Future<bool> Function(int unsent)? confirmUnsent,
      Future<bool> Function(KeptScans kept)? confirmKept,
      Future<bool> Function()? confirmPin}) async {
    try {
      final exit = await _authorizePassExitWithPin(confirmPin);
      final canPair = exit?.current;
      if (canPair == null || !canPair()) {
        return const PairError(PairFailure.pinRequired);
      }
      // Pairing an organization again deletes what the phone kept of it:
      // only after the question with the count, and with the PIN when one
      // is set (asked once).
      var pinVerified = exit!.pinVerified;
      Future<bool> withPin(bool confirmed) async {
        if (!confirmed) return false;
        if (pinVerified) return true;
        return pinVerified = await _pinForErasing(confirmPin);
      }

      final repo = ref.read(deviceRepositoryProvider);
      if (repo is ApiDeviceRepository) ref.read(sessionsRepositoryProvider);
      final info = repo is ApiDeviceRepository
          ? await repo.pairConfirming(linkOrCode,
              controllerName: controllerName,
              confirmUnsent: confirmUnsent == null
                  ? null
                  : (n) async => withPin(await confirmUnsent(n)),
              confirmKept: confirmKept == null
                  ? null
                  : (k) async => withPin(await confirmKept(k)),
              canPair: canPair)
          : await repo.pair(linkOrCode, controllerName: controllerName);
      if (info == null) return const PairError(PairFailure.invalid);
      lastPairedCode = parsePairInput(linkOrCode) ?? linkOrCode.trim();
      ref.read(revokedNoticeProvider.notifier).set(null);
      state = info;
      return null;
    } on PairException catch (e) {
      return PairError(e.failure, retryAfter: e.retryAfter);
    } catch (_) {
      return const PairError(PairFailure.network);
    } finally {
      ref.read(_keptAfterRevocationRevision.notifier).state++;
    }
  }

  /// Opens another organization the phone is connected to, only ever on the
  /// person's own choice.
  Future<void> selectOrganization(String id,
      {Future<bool> Function()? confirmPin,
      void Function()? onAuthorized}) async {
    final epoch = _buildEpoch;
    if (_pinBinding().organization == id) return;
    final canSelect = await _authorizePassExit(confirmPin);
    if (canSelect == null || !canSelect()) return;
    final repo = ref.read(deviceRepositoryProvider);
    onAuthorized?.call();
    try {
      final info = repo is ApiDeviceRepository
          ? await repo.selectOrganization(id, canSelect: canSelect)
          : await repo.selectOrganization(id);
      if (info != null) ref.read(revokedNoticeProvider.notifier).set(null);
      state = info;
    } on SelectionPublicationPending catch (pending) {
      throw SelectionPublicationPending(pending.completion.then((changed) {
        if (changed && _buildEpoch == epoch) {
          state = repo.current;
          if (state != null) ref.read(revokedNoticeProvider.notifier).set(null);
        }
        return changed;
      }));
    }
  }

  /// A route said the pass is closed and the screen in front must stop at
  /// once; the next re-read of `me` sets the state straight again.
  void markPassClosed() {
    final d = state;
    if (d != null && !d.passClosed) state = d.copyWith(passClosed: true);
  }

  /// Attempts the upload and checks what "Disconnect" would delete.
  Future<UnpairScans> uploadBeforeUnpair() async {
    try {
      return await ref.read(deviceRepositoryProvider).uploadBeforeUnpair();
    } catch (_) {
      return (unsent: 0, kept: const KeptScans(unknown: true));
    }
  }

  /// The person disconnects the phone: no "revoked" sentence afterwards.
  Future<void> unpair({UnpairPermission? permission}) async {
    final repo = ref.read(deviceRepositoryProvider);
    if (!needsUnpairRecovery) {
      final canUnpair =
          permission?._isCurrent ?? await _authorizePassExit(null);
      if (canUnpair == null || !canUnpair())
        throw StateError('PIN verification required');
    }
    if (repo is ApiDeviceRepository) ref.read(sessionsRepositoryProvider);
    try {
      await repo.unpair();
      if (repo is! ApiDeviceRepository) {
        final store = ref.read(organizerPinProvider).store;
        if (store is MemoryOrganizerPinStore) store.clearAfterUnpair();
      }
      lastPairedCode = null;
      ref.read(pendingPairCodeProvider.notifier).set(null);
    } finally {
      ref.read(revokedNoticeProvider.notifier).set(null);
      ref.read(_keptAfterRevocationRevision.notifier).state++;
      state = repo.current;
    }
  }
}

final deviceProvider =
    NotifierProvider<DeviceController, DeviceInfo?>(DeviceController.new);

/// Language names are shown in their own language on purpose.
const languageNames = {
  'en': 'English',
  'ru': 'Русский',
  'es': 'Español',
  'he': 'עברית',
  'cs': 'Čeština',
};

/// null means "follow the system language".
class LocaleController extends Notifier<Locale?> {
  static const _key = 'scanner_language';
  bool _touched = false;
  @override
  Locale? build() {
    if (!kIsWeb) {
      unawaited(() async {
        try {
          final code = await SecureTokenStore.defaultStorage.read(key: _key);
          if (!_touched && languageNames.containsKey(code))
            state = Locale(code!);
        } catch (_) {}
      }());
    }
    return null;
  }

  void set(Locale? value) {
    _touched = true;
    state = value;
    if (!kIsWeb) {
      unawaited(() async {
        try {
          await SecureTokenStore.defaultStorage
              .write(key: _key, value: value?.languageCode);
        } catch (_) {}
      }());
    }
  }
}

final localeProvider =
    NotifierProvider<LocaleController, Locale?>(LocaleController.new);

/// Where the manual light/dark choice is kept (one word, nothing personal).
abstract class ThemeModeStore {
  Future<ThemeMode?> read();
  Future<void> write(ThemeMode mode);
}

class MemoryThemeModeStore implements ThemeModeStore {
  ThemeMode? value;
  @override
  Future<ThemeMode?> read() async => value;
  @override
  Future<void> write(ThemeMode mode) async => value = mode;
}

class SecureThemeModeStore implements ThemeModeStore {
  static const key = 'scanner_theme_mode_v1';
  @override
  Future<ThemeMode?> read() async {
    final v = await SecureTokenStore.defaultStorage.read(key: key);
    return ThemeMode.values.where((m) => m.name == v).firstOrNull;
  }

  @override
  Future<void> write(ThemeMode mode) =>
      SecureTokenStore.defaultStorage.write(key: key, value: mode.name);
}

final themeModeStoreProvider = Provider<ThemeModeStore>(
    (ref) => kIsWeb ? MemoryThemeModeStore() : SecureThemeModeStore());

/// The screens follow the phone's light/dark setting until the person picks
/// one in Settings.
class ThemeModeController extends Notifier<ThemeMode> {
  bool _touched = false;

  @override
  ThemeMode build() {
    final store = ref.read(themeModeStoreProvider);
    unawaited(() async {
      try {
        final saved = await store.read();
        if (saved != null && !_touched) state = saved;
      } catch (_) {
        // no storage (a test, a locked keystore): the phone's setting stays
      }
    }());
    return ThemeMode.system;
  }

  void set(ThemeMode mode) {
    _touched = true;
    state = mode;
    final store = ref.read(themeModeStoreProvider);
    unawaited(() async {
      try {
        await store.write(mode);
      } catch (_) {
        // the choice holds for this run
      }
    }());
  }
}

final themeModeProvider =
    NotifierProvider<ThemeModeController, ThemeMode>(ThemeModeController.new);

class SoundController extends Notifier<bool> {
  @override
  bool build() => true;
  void set(bool value) => state = value;
}

final soundProvider =
    NotifierProvider<SoundController, bool>(SoundController.new);

final sessionsSnapshotProvider =
    FutureProvider.autoDispose<SessionsSnapshot>((ref) async {
  // Rebuilt on every device change, so a switch of the organization in use
  // re-reads the list for that organization (never the previous one's).
  ref.watch(deviceProvider);
  final repo = ref.watch(sessionsRepositoryProvider);
  if (repo is ApiSessionsRepository) return repo.snapshot();
  return SessionsSnapshot(await repo.list());
});

final sessionsProvider = FutureProvider.autoDispose<List<EventSession>>(
    (ref) async => (await ref.watch(sessionsSnapshotProvider.future)).sessions);

final sessionProvider = FutureProvider.autoDispose
    .family<EventSession?, String>(
        (ref, id) => ref.watch(sessionsRepositoryProvider).byId(id));

/// The venue's time zone of a session, for showing its times. The cached
/// list is enough, so it also answers without a connection; empty (the
/// phone's zone) while nothing is known.
final sessionZoneProvider =
    Provider.autoDispose.family<String, String>((ref, id) {
  final one = ref.watch(sessionProvider(id)).valueOrNull;
  if (one != null) return one.venueTimezone;
  final list = ref.watch(sessionsProvider).valueOrNull ?? const [];
  for (final s in list) {
    if (s.id == id) return s.venueTimezone;
  }
  return '';
});

/// Changes when an offline copy loses its names, including while disconnected.
final guestNamesRevisionProvider =
    StateProvider.autoDispose.family<int, String>((ref, id) => 0);

final summaryProvider =
    FutureProvider.autoDispose.family<SessionSummary, String>((ref, id) {
  ref.watch(guestNamesRevisionProvider(id));
  return ref.watch(sessionsRepositoryProvider).summary(id);
});

/// The double passes of a session. Only an organizer's device asks: any other
/// device answers [ConflictsHiddenException] without a request.
final conflictsProvider = FutureProvider.autoDispose
    .family<ConflictsSnapshot, String>((ref, id) async {
  final organizer =
      ref.watch(deviceProvider.select((d) => d?.isOrganizer ?? false));
  if (!organizer) throw const ConflictsHiddenException();
  return ref.watch(conflictsRepositoryProvider).load(id);
});

final scanStatusProvider = FutureProvider.autoDispose
    .family<ScanStatus, String>(
        (ref, id) => ref.watch(scanRepositoryProvider).status(id));

/// The scans of the organization in use the server did not accept.
final notAcceptedProvider =
    FutureProvider.autoDispose<List<NotAcceptedScan>>((ref) async {
  ref.watch(deviceProvider);
  final scan = ref.watch(scanRepositoryProvider);
  if (scan is! NotAcceptedSource) return const [];
  return (scan as NotAcceptedSource).notAcceptedScans();
});

final guestsProvider =
    FutureProvider.autoDispose.family<List<Guest>, String>((ref, id) {
  ref.watch(guestNamesRevisionProvider(id));
  return ref.watch(guestsRepositoryProvider).list(id);
});

/// The guest list of a session with what decides what the screen shows.
final guestListingProvider =
    FutureProvider.autoDispose.family<GuestListing, String>((ref, id) {
  ref.watch(guestNamesRevisionProvider(id));
  return ref.watch(guestsRepositoryProvider).listing(id);
});

/// Whether this device may open the guest list: an organizer device always,
/// a controller pass only when the organizer allowed it (`show_guest_names`).
/// Past the names' time the list stays, without names (numbers still search).
bool guestListVisible(DeviceInfo? device) => device?.canSeeGuests ?? false;

final passesProvider = FutureProvider.autoDispose<List<ScannerPass>>(
    (ref) => ref.watch(passesRepositoryProvider).list());

final myDevicesProvider = FutureProvider.autoDispose<List<ScannerDevice>>(
    (ref) => ref.watch(deviceRepositoryProvider).myDevices());

/// Session bucket relative to [now]: calendar days of the VENUE's zone
/// (the phone's zone when the session names none, as in demo data).
/// A session that began on an earlier day but ends today or later (a show
/// running past midnight) is still today.
SessionBucket bucketOf(EventSession s, DateTime now) {
  final d = venueDay(s.startsAt, s.venueTimezone);
  final today = venueDay(now, s.venueTimezone);
  if (d == today) return SessionBucket.today;
  if (d.isAfter(today)) return SessionBucket.upcoming;
  final end = s.endsAt;
  if (end != null && !venueDay(end, s.venueTimezone).isBefore(today)) {
    return SessionBucket.today;
  }
  return SessionBucket.past;
}
