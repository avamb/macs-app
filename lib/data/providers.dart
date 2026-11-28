import 'dart:async';

import 'package:app_links/app_links.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../api/api_client.dart';
import '../api/pair_code.dart';
import '../domain/models.dart';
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

final deviceRepositoryProvider = Provider<DeviceRepository>((ref) {
  if (_demo(ref)) {
    return MemoryDeviceRepository(ref.watch(memoryStoreProvider));
  }
  final repo = ApiDeviceRepository(ref.watch(apiClientProvider),
      platform: _platformName, deviceLabel: _deviceLabel);
  ref.onDispose(repo.dispose);
  return repo;
});
final sessionsRepositoryProvider = Provider<SessionsRepository>((ref) => _demo(ref)
    ? MemorySessionsRepository(ref.watch(memoryStoreProvider))
    : UnavailableSessionsRepository());
final scanRepositoryProvider = Provider<ScanRepository>((ref) => _demo(ref)
    ? MemoryScanRepository(ref.watch(memoryStoreProvider))
    : UnavailableScanRepository());
final guestsRepositoryProvider = Provider<GuestsRepository>((ref) => _demo(ref)
    ? MemoryGuestsRepository(ref.watch(memoryStoreProvider))
    : UnavailableGuestsRepository());
final passesRepositoryProvider = Provider<PassesRepository>((ref) => _demo(ref)
    ? MemoryPassesRepository(ref.watch(memoryStoreProvider))
    : UnavailablePassesRepository());

/// The current time; screens never reach into the store for it.
final clockProvider = Provider<DateTime Function()>((ref) =>
    _demo(ref) ? ref.watch(memoryStoreProvider).now : DateTime.now);

/// Why the phone is on the pairing screen after the server revoked the
/// organization in use.
class RevokedInfo {
  const RevokedInfo(this.orgName);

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
final pairedOrganizationsProvider = Provider<List<PairedOrganization>>((ref) {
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

/// The paired device; null sends the router to the pairing screen.
class DeviceController extends Notifier<DeviceInfo?> {
  @override
  DeviceInfo? build() {
    final repo = ref.watch(deviceRepositoryProvider);
    final sub = repo.changes.listen((c) {
      state = c.device;
      if (c.revoked) {
        ref
            .read(revokedNoticeProvider.notifier)
            .set(RevokedInfo(c.revokedOrgName ?? ''));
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

  /// Returns null on success, else why it failed. Never throws.
  Future<PairError?> pair(String linkOrCode, {String? controllerName}) async {
    try {
      final info = await ref
          .read(deviceRepositoryProvider)
          .pair(linkOrCode, controllerName: controllerName);
      if (info == null) return const PairError(PairFailure.invalid);
      lastPairedCode = parsePairInput(linkOrCode) ?? linkOrCode.trim();
      ref.read(revokedNoticeProvider.notifier).set(null);
      state = info;
      return null;
    } on PairException catch (e) {
      return PairError(e.failure, retryAfter: e.retryAfter);
    } catch (_) {
      return const PairError(PairFailure.network);
    }
  }

  /// Opens another organization the phone is connected to, only ever on the
  /// person's own choice.
  Future<void> selectOrganization(String id) async {
    final info =
        await ref.read(deviceRepositoryProvider).selectOrganization(id);
    if (info != null) ref.read(revokedNoticeProvider.notifier).set(null);
    state = info;
  }

  /// The person disconnects the phone: no "revoked" sentence afterwards.
  Future<void> unpair() async {
    final repo = ref.read(deviceRepositoryProvider);
    try {
      await repo.unpair();
    } finally {
      ref.read(revokedNoticeProvider.notifier).set(null);
      state = repo.current;
    }
  }
}

final deviceProvider =
    NotifierProvider<DeviceController, DeviceInfo?>(DeviceController.new);

/// null means "follow the system language".
class LocaleController extends Notifier<Locale?> {
  @override
  Locale? build() => null;
  void set(Locale? value) => state = value;
}

final localeProvider =
    NotifierProvider<LocaleController, Locale?>(LocaleController.new);

class SoundController extends Notifier<bool> {
  @override
  bool build() => true;
  void set(bool value) => state = value;
}

final soundProvider =
    NotifierProvider<SoundController, bool>(SoundController.new);

final sessionsProvider = FutureProvider.autoDispose<List<EventSession>>(
    (ref) => ref.watch(sessionsRepositoryProvider).list());

final sessionProvider = FutureProvider.autoDispose
    .family<EventSession?, String>(
        (ref, id) => ref.watch(sessionsRepositoryProvider).byId(id));

final summaryProvider = FutureProvider.autoDispose
    .family<SessionSummary, String>(
        (ref, id) => ref.watch(sessionsRepositoryProvider).summary(id));

final scanStatusProvider = FutureProvider.autoDispose
    .family<ScanStatus, String>(
        (ref, id) => ref.watch(scanRepositoryProvider).status(id));

final guestsProvider = FutureProvider.autoDispose.family<List<Guest>, String>(
    (ref, id) => ref.watch(guestsRepositoryProvider).list(id));

final passesProvider = FutureProvider.autoDispose<List<ScannerPass>>(
    (ref) => ref.watch(passesRepositoryProvider).list());

final myDevicesProvider = FutureProvider.autoDispose<List<ScannerDevice>>(
    (ref) => ref.watch(deviceRepositoryProvider).myDevices());

/// Session bucket relative to [now] (calendar days, local time).
SessionBucket bucketOf(EventSession s, DateTime now) {
  final d = DateTime(s.startsAt.year, s.startsAt.month, s.startsAt.day);
  final today = DateTime(now.year, now.month, now.day);
  if (d == today) return SessionBucket.today;
  return d.isAfter(today) ? SessionBucket.upcoming : SessionBucket.past;
}
