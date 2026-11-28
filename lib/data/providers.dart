import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../domain/models.dart';
import 'memory_repositories.dart';
import 'repositories.dart';

/// Tests and, later, the real wiring override these providers.
final memoryStoreProvider = Provider<MemoryStore>((ref) => MemoryStore());

final deviceRepositoryProvider = Provider<DeviceRepository>(
    (ref) => MemoryDeviceRepository(ref.watch(memoryStoreProvider)));
final sessionsRepositoryProvider = Provider<SessionsRepository>(
    (ref) => MemorySessionsRepository(ref.watch(memoryStoreProvider)));
final scanRepositoryProvider = Provider<ScanRepository>(
    (ref) => MemoryScanRepository(ref.watch(memoryStoreProvider)));
final guestsRepositoryProvider = Provider<GuestsRepository>(
    (ref) => MemoryGuestsRepository(ref.watch(memoryStoreProvider)));
final passesRepositoryProvider = Provider<PassesRepository>(
    (ref) => MemoryPassesRepository(ref.watch(memoryStoreProvider)));

/// Demo mode: demo codes and demo scan buttons. Only a build made with
/// `--dart-define=DEMO=true` has it; tests override the provider.
const bool kDemoBuild = bool.fromEnvironment('DEMO');
final demoModeProvider = Provider<bool>((ref) => kDemoBuild);

/// The current time; screens never reach into the store for it.
final clockProvider =
    Provider<DateTime Function()>((ref) => ref.watch(memoryStoreProvider).now);

/// The paired device; null sends the router to the pairing screen.
class DeviceController extends Notifier<DeviceInfo?> {
  @override
  DeviceInfo? build() => ref.watch(deviceRepositoryProvider).current;

  Future<bool> pair(String linkOrCode) async {
    final info = await ref.read(deviceRepositoryProvider).pair(linkOrCode);
    state = info;
    return info != null;
  }

  Future<void> unpair() async {
    await ref.read(deviceRepositoryProvider).unpair();
    state = null;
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
