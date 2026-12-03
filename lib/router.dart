import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import 'data/providers.dart';
import 'diagnostics/diag_log.dart';
import 'domain/models.dart';
import 'features/common/organization_switcher.dart';
import 'features/conflicts/conflicts_screen.dart';
import 'features/controllers/controllers_screen.dart';
import 'features/guests/guests_screen.dart';
import 'features/pairing/pairing_screen.dart';
import 'features/scan/not_accepted_screen.dart';
import 'features/scan/scan_screen.dart';
import 'features/scantest/scan_test_screen.dart';
import 'features/sessions/sessions_screen.dart';
import 'features/settings/settings_screen.dart';
import 'features/shell/home_shell.dart';
import 'features/summary/summary_screen.dart';

/// Where a device may go. Returns null to stay, or the location to move to.
/// Pure, so the role rules are testable without a widget tree.
String? redirectFor(DeviceInfo? device, String location, {bool demo = false}) {
  // An app link that reached the router as a route: pairing is handled by
  // the link listener, the route only has to land somewhere sensible.
  if (location.startsWith('/scan/pair')) {
    return device == null ? '/pair' : '/sessions';
  }
  if (device == null) return location == '/pair' ? null : '/pair';
  if (location == '/pair') return '/sessions';
  if (location == '/scan-test' && !demo) return '/sessions';
  if (location.startsWith('/controllers') && !device.canSeeControllers) {
    return '/sessions';
  }
  if (location.endsWith('/summary') && !device.canSeeSummary)
    return '/sessions';
  if (location.endsWith('/conflicts') && !device.canSeeSummary) {
    return '/sessions';
  }
  if (location.endsWith('/guests') && !device.canSeeGuests) return '/sessions';
  return null;
}

final routerProvider = Provider<GoRouter>((ref) {
  final refresh = ValueNotifier<int>(0);
  String? lastLogged;
  ref.listen(deviceProvider, (_, __) => refresh.value++);
  ref.onDispose(refresh.dispose);

  final router = GoRouter(
    initialLocation: '/sessions',
    refreshListenable: refresh,
    redirect: (context, state) {
      final template = state.fullPath;
      final route =
          template == null || template.isEmpty ? '/[unknown]' : template;
      if (route != lastLogged) {
        lastLogged = route;
        DiagLog.instance.add('nav', route);
      }
      return redirectFor(ref.read(deviceProvider), state.uri.path,
          demo: ref.read(demoModeProvider));
    },
    routes: [
      GoRoute(path: '/pair', builder: (_, __) => const PairingScreen()),
      // Another organization, opened from the switcher or Settings.
      GoRoute(
          path: '/add-organization',
          builder: (_, __) => const AddOrganizationScreen()),
      ShellRoute(
        builder: (context, state, child) =>
            HomeShell(location: state.uri.path, child: child),
        routes: [
          GoRoute(
              path: '/sessions',
              pageBuilder: (_, __) =>
                  const NoTransitionPage(child: SessionsScreen())),
          GoRoute(
              path: '/controllers',
              pageBuilder: (_, __) =>
                  const NoTransitionPage(child: ControllersScreen())),
          GoRoute(
              path: '/settings',
              pageBuilder: (_, __) =>
                  const NoTransitionPage(child: SettingsScreen())),
        ],
      ),
      GoRoute(
        path: '/session/:id/scan',
        builder: (_, s) => ScanScreen(sessionId: s.pathParameters['id']!),
      ),
      GoRoute(path: '/scan-test', builder: (_, __) => const ScanTestScreen()),
      GoRoute(
          path: notAcceptedRoute,
          builder: (_, __) => const NotAcceptedScreen()),
      GoRoute(
        path: '/session/:id/guests',
        builder: (_, s) => GuestsScreen(
            sessionId: s.pathParameters['id']!,
            initialQuery: s.uri.queryParameters['q'] ?? ''),
      ),
      GoRoute(
        path: '/session/:id/conflicts',
        builder: (_, s) => ConflictsScreen(sessionId: s.pathParameters['id']!),
      ),
      GoRoute(
        path: '/session/:id/summary',
        builder: (_, s) => SummaryScreen(sessionId: s.pathParameters['id']!),
      ),
    ],
  );
  ref.onDispose(router.dispose);
  return router;
});
