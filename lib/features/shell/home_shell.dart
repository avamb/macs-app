import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../data/providers.dart';
import '../../l10n/app_localizations.dart';

/// Bottom navigation for the top-level screens. The device role decides
/// which destinations exist at all.
class HomeShell extends ConsumerWidget {
  const HomeShell({super.key, required this.location, required this.child});

  final String location;
  final Widget child;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l = AppLocalizations.of(context);
    final device = ref.watch(deviceProvider);
    final tabs = <({String path, Widget icon, String label})>[
      (path: '/sessions', icon: const Icon(Icons.event), label: l.navSessions),
      if (device?.canSeeControllers ?? false)
        (
          path: '/controllers',
          icon: const Icon(Icons.badge),
          label: l.navControllers
        ),
      (
        path: '/settings',
        icon: const Icon(Icons.settings),
        label: l.navSettings
      ),
    ];
    final index = tabs.indexWhere((t) => location.startsWith(t.path));
    return Scaffold(
      body: child,
      bottomNavigationBar: NavigationBar(
        selectedIndex: index < 0 ? 0 : index,
        onDestinationSelected: (i) => context.go(tabs[i].path),
        destinations: [
          for (final t in tabs)
            NavigationDestination(icon: t.icon, label: t.label),
        ],
      ),
    );
  }
}
