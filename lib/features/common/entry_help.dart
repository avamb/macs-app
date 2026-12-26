import 'package:flutter/material.dart';

import '../../domain/models.dart';
import '../../l10n/app_localizations.dart';
import '../../util/format.dart';
import '../../util/venue_time.dart';

class EntryHelp extends StatelessWidget {
  const EntryHelp({super.key, required this.session});
  final EventSession session;

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    final scheme = Theme.of(context).colorScheme;
    final opening = venueWall(
        session.doorsOpenAt ??
            session.startsAt.subtract(const Duration(hours: 1)),
        session.venueTimezone);
    final when =
        '${formatDate(context, opening)} · ${formatTime(context, opening)}';
    final label =
        session.doorsOpenAt == null ? l.entryDefault : l.entryScheduled;
    return Material(
      color: scheme.secondaryContainer,
      child: InkWell(
        onTap: () => showDialog<void>(
          context: context,
          builder: (context) => AlertDialog(
            scrollable: true,
            title: Text(l.entryHelpTitle),
            content:
                Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(session.name,
                  style: Theme.of(context).textTheme.titleMedium),
              Text('$label · $when'),
              Text(l.venueClock),
              if (session.doorsOpenAt == null) Text(l.defaultRule),
              const SizedBox(height: 16),
              Text(l.entryHelpBody),
            ]),
            actions: [
              FilledButton(
                  onPressed: () => Navigator.pop(context),
                  child: Text(MaterialLocalizations.of(context).okButtonLabel))
            ],
          ),
        ),
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 48),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12),
            child: Row(children: [
              Icon(Icons.schedule,
                  color: scheme.onSecondaryContainer, size: 20),
              const SizedBox(width: 8),
              Expanded(
                  child: Text('$label · $when',
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(color: scheme.onSecondaryContainer))),
              Icon(Icons.help_outline,
                  semanticLabel: l.entryHelpTitle,
                  color: scheme.onSecondaryContainer),
            ]),
          ),
        ),
      ),
    );
  }
}
