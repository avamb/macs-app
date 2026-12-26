import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:http/http.dart' as http;

import 'api/api_client.dart';
import 'api/server_clock.dart';
import 'api/token_store.dart';
import 'app.dart';
import 'data/providers.dart';
import 'diagnostics/device_info.dart';
import 'diagnostics/diag_log.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  // Only the exception type goes to the local diagnostic log.
  final previous = FlutterError.onError;
  FlutterError.onError = (details) {
    DiagLog.instance.error('flutter', details.exception);
    previous?.call(details);
  };
  PlatformDispatcher.instance.onError = (error, stack) {
    DiagLog.instance.error('platform', error);
    return false;
  };
  DiagLog.instance.add('app', 'start $kAppVersion');
  unawaited(loadDeviceInfo());
  final overrides = <Override>[];
  if (!kDemoBuild) {
    // The browser has no secure storage: the web build keeps tokens in memory.
    final clock = ServerClock(store: kIsWeb ? null : SecureClockOffsetStore());
    await clock.restore();
    overrides.add(serverClockProvider.overrideWithValue(clock));
    final client = ApiClient(
      tokenClock: () => clock.estimate(DateTime.now()),
      baseUrl: kApiBaseUrl,
      http: http.Client(),
      store: kIsWeb ? MemoryTokenStore() : SecureTokenStore(),
    );
    await client.init();
    overrides.add(apiClientProvider.overrideWithValue(client));
  }
  runApp(ProviderScope(overrides: overrides, child: const ArenaApp()));
}
