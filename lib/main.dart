import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:http/http.dart' as http;

import 'api/api_client.dart';
import 'api/token_store.dart';
import 'app.dart';
import 'data/providers.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  final overrides = <Override>[];
  if (!kDemoBuild) {
    // The browser has no secure storage: the web build keeps tokens in memory.
    final client = ApiClient(
      baseUrl: kApiBaseUrl,
      http: http.Client(),
      store: kIsWeb ? MemoryTokenStore() : SecureTokenStore(),
    );
    await client.init();
    overrides.add(apiClientProvider.overrideWithValue(client));
  }
  runApp(ProviderScope(overrides: overrides, child: const ArenaApp()));
}
