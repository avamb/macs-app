import 'package:flutter/material.dart';

import '../../domain/models.dart';
import '../../l10n/app_localizations.dart';

/// "These scans on the phone will be deleted - continue?" before a
/// disconnect or a new pairing of the same organization erases records the
/// server did not accept, records that cannot be read, or records that could
/// not even be counted. True only on "continue".
Future<bool> confirmKeptScans(BuildContext context, KeptScans kept) async {
  if (!kept.any) return true;
  if (!context.mounted) return false;
  final l = AppLocalizations.of(context);
  final lines = [
    if (kept.notAccepted > 0) l.keptNotAccepted(kept.notAccepted),
    if (kept.unreadable > 0) l.keptUnreadable(kept.unreadable),
    if (kept.unknown) l.keptUnknown,
    l.keptQuestion,
  ];
  final ok = await showDialog<bool>(
    context: context,
    builder: (ctx) => AlertDialog(
      key: const ValueKey('kept-scans'),
      title: Text(l.keptTitle),
      content: Text(lines.join('\n\n')),
      actions: [
        TextButton(
            key: const ValueKey('kept-scans-keep'),
            onPressed: () => Navigator.pop(ctx, false),
            child: Text(l.cancel)),
        TextButton(
            key: const ValueKey('kept-scans-anyway'),
            onPressed: () => Navigator.pop(ctx, true),
            child: Text(l.keptContinue)),
      ],
    ),
  );
  return ok == true;
}
