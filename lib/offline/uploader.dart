/// Uploads the scan queues of every paired organization whether or not a
/// scan screen is open (spec 69, V.4): when the app comes back to the
/// foreground, when a request gets through after a failure, and every
/// [every] while the app is in the foreground. Kept alive by the app while
/// the phone is paired.
library;

import 'dart:async';

import 'package:flutter/widgets.dart';

import '../api/api_client.dart';
import '../diagnostics/diag_log.dart';
import 'engine.dart';

class OfflineUploader with WidgetsBindingObserver {
  OfflineUploader({
    required this.engine,
    required this.client,
    this.every = const Duration(seconds: 60),
    this.observeLifecycle = true,
  });

  final OfflineEngine engine;
  final ApiClient client;
  final Duration every;

  /// Off in unit tests that drive [didChangeAppLifecycleState] by hand.
  final bool observeLifecycle;

  void Function()? _removeLink;
  Timer? _timer;
  bool _foreground = true;
  bool _lastFailed = false;
  bool _started = false;
  bool _disposed = false;
  bool _recovering = false;

  /// How many uploads this uploader started (for tests).
  int runs = 0;

  void start() {
    if (_started || _disposed) return;
    _started = true;
    if (observeLifecycle) WidgetsBinding.instance.addObserver(this);
    _removeLink = client.addLinkListener((ok) {
      final was = _lastFailed;
      _lastFailed = !ok;
      if (ok && was && !_recovering) {
        _recovering = true;
        unawaited(uploadNow(refreshCopies: true)
            .whenComplete(() => _recovering = false));
      }
    });
    _syncTimer();
    unawaited(() async {
      try {
        await engine.start();
      } catch (_) {}
      await uploadNow();
    }());
  }

  void _syncTimer() {
    if (_foreground && !_disposed) {
      _timer ??= Timer.periodic(every, (_) => unawaited(uploadNow()));
    } else {
      _timer?.cancel();
      _timer = null;
    }
  }

  /// Every non-empty queue goes up. Never throws.
  Future<void> uploadNow({bool refreshCopies = false}) async {
    if (_disposed) return;
    runs++;
    DiagLog.instance.add('sync', 'upload run');
    try {
      if (refreshCopies) {
        for (final org in client.state.orgs.keys.toList()) {
          await engine.syncOrg(org);
        }
      } else {
        await engine.uploadAll();
      }
    } catch (_) {
      // the next trigger tries again
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    final fg = state == AppLifecycleState.resumed;
    final back = fg && !_foreground;
    _foreground = fg;
    _syncTimer();
    if (back) {
      engine.recheckClock();
      unawaited(uploadNow());
    }
  }

  void dispose() {
    if (_disposed) return;
    _disposed = true;
    _timer?.cancel();
    _timer = null;
    _removeLink?.call();
    if (observeLifecycle && _started) {
      WidgetsBinding.instance.removeObserver(this);
    }
  }
}
