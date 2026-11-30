import 'package:flutter/material.dart';

import '../../data/repositories.dart';
import '../../l10n/app_localizations.dart';
import '../../theme/app_theme.dart';

/// A load failed: a translated sentence and a retry button, never the raw error.
class ErrorView extends StatelessWidget {
  const ErrorView({super.key, required this.onRetry, this.error});
  final VoidCallback onRetry;

  /// A feature the server does not offer yet gets its own sentence.
  final Object? error;

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    final notYet = error is NotAvailableYetException;
    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(notYet ? Icons.hourglass_empty : Icons.cloud_off, size: 48),
            const SizedBox(height: 12),
            Text(notYet ? l.notAvailableYet : l.loadError,
                textAlign: TextAlign.center),
            if (!notYet) ...[
              const SizedBox(height: 16),
              FilledButton(
                  style: FilledButton.styleFrom(minimumSize: Tokens.minTouch),
                  onPressed: onRetry,
                  child: Text(l.retry)),
            ],
          ],
        ),
      ),
    );
  }
}
