import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../data/providers.dart';
import '../../data/repositories.dart';
import '../../l10n/app_localizations.dart';
import '../pairing/pairing_screen.dart';
import 'organizer_pin_dialog.dart';

/// The organization in use, null while the data source knows none (demo).
final currentOrganizationProvider = Provider<PairedOrganization?>((ref) {
  for (final o in ref.watch(pairedOrganizationsProvider)) {
    if (o.selected) return o;
  }
  return null;
});

/// Organization name, with the pass label when the phone holds a pass.
String organizationLabel(PairedOrganization o) {
  final name = o.name.trim().isEmpty ? o.id : o.name.trim();
  final pass = o.passLabel?.trim() ?? '';
  return pass.isEmpty ? name : '$name · $pass';
}

/// App bar title: the organization's name. With more than one organization
/// on the phone it is a button that opens the list.
class OrganizationTitle extends ConsumerWidget {
  const OrganizationTitle({super.key, required this.fallback});

  /// Shown when no organization is known (the demo build).
  final String fallback;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final current = ref.watch(currentOrganizationProvider);
    if (current == null) return Text(fallback);
    final label = organizationLabel(current);
    final many = ref.watch(pairedOrganizationsProvider).length > 1;
    final text = Text(label, maxLines: 1, overflow: TextOverflow.ellipsis);
    if (!many) return Semantics(label: label, child: text);
    final l = AppLocalizations.of(context);
    return Semantics(
      button: true,
      label: '${l.orgSwitcherTitle}: $label',
      excludeSemantics: true,
      child: InkWell(
        key: const ValueKey('org-switcher'),
        borderRadius: BorderRadius.circular(8),
        onTap: () => _openSheet(context, ref),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Flexible(child: text),
            const Icon(Icons.arrow_drop_down),
          ],
        ),
      ),
    );
  }

  Future<void> _openSheet(BuildContext context, WidgetRef ref) async {
    final picked = await showModalBottomSheet<_Choice>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (_) => const _OrganizationSheet(),
    );
    if (picked == null || !context.mounted) return;
    if (picked.connectAnother) {
      if (context.mounted) context.push('/add-organization');
      return;
    }
    try {
      await selectOrganizationWithPin(context, ref, picked.id!);
    } catch (_) {
      // stays where it was
    }
  }
}

class _Choice {
  const _Choice.org(String this.id) : connectAnother = false;
  const _Choice.another()
      : id = null,
        connectAnother = true;
  final String? id;
  final bool connectAnother;
}

class _OrganizationSheet extends ConsumerWidget {
  const _OrganizationSheet();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l = AppLocalizations.of(context);
    final orgs = ref.watch(pairedOrganizationsProvider);
    return SingleChildScrollView(
      padding: const EdgeInsets.symmetric(vertical: 16),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: Text(l.orgSwitcherTitle,
                style: Theme.of(context)
                    .textTheme
                    .titleLarge
                    ?.copyWith(fontWeight: FontWeight.w800)),
          ),
          for (final o in orgs)
            ListTile(
              key: ValueKey('org-${o.id}'),
              minVerticalPadding: 12,
              selected: o.selected,
              title: Text(organizationLabel(o)),
              trailing: o.selected ? const Icon(Icons.check) : null,
              onTap: () => Navigator.of(context)
                  .pop(o.selected ? null : _Choice.org(o.id)),
            ),
          ListTile(
            key: const ValueKey('org-connect-another'),
            minVerticalPadding: 12,
            leading: const Icon(Icons.add),
            title: Text(l.orgConnectAnother),
            onTap: () => Navigator.of(context).pop(const _Choice.another()),
          ),
        ],
      ),
    );
  }
}

/// The pairing screen opened over a phone that is already connected. It
/// closes by itself once a code was accepted or another organization was
/// opened; the pairing screen itself is not changed.
class AddOrganizationScreen extends ConsumerStatefulWidget {
  const AddOrganizationScreen({super.key});

  @override
  ConsumerState<AddOrganizationScreen> createState() =>
      _AddOrganizationScreenState();
}

class _AddOrganizationScreenState extends ConsumerState<AddOrganizationScreen> {
  late final String? _startCode;
  late final String? _startOrg;

  @override
  void initState() {
    super.initState();
    _startCode = ref.read(deviceProvider.notifier).lastPairedCode;
    _startOrg = ref.read(currentOrganizationProvider)?.id;
  }

  void _maybeClose() {
    final code = ref.read(deviceProvider.notifier).lastPairedCode;
    final org = ref.read(currentOrganizationProvider)?.id;
    if (code != _startCode || org != _startOrg) {
      if (mounted && context.canPop()) context.pop();
    }
  }

  @override
  Widget build(BuildContext context) {
    ref.listen(deviceProvider, (_, __) => _maybeClose());
    return Stack(
      children: [
        const PairingScreen(),
        PositionedDirectional(
          top: 0,
          start: 0,
          child: SafeArea(
            child: Material(
              type: MaterialType.transparency,
              child: Padding(
                padding: const EdgeInsets.all(4),
                child: IconButton(
                  key: const ValueKey('add-org-back'),
                  tooltip: MaterialLocalizations.of(context).backButtonTooltip,
                  icon: const BackButtonIcon(),
                  onPressed: () => context.pop(),
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }
}
