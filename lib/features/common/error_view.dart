import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../data/repositories.dart';
import '../../diagnostics/diag_log.dart';
import '../../diagnostics/support_actions.dart';
import '../../l10n/app_localizations.dart';
import '../../theme/app_theme.dart';

/// A load failed: a translated sentence and a retry button, never the raw
/// error. "Send log" and "Write to support" are one tap away.
class ErrorView extends ConsumerStatefulWidget {
  const ErrorView({super.key, required this.onRetry, this.error});
  final VoidCallback onRetry;

  /// A feature the server does not offer yet gets its own sentence.
  final Object? error;

  @override
  ConsumerState<ErrorView> createState() => _ErrorViewState();
}

class _ErrorViewState extends ConsumerState<ErrorView> {
  @override
  void initState() {
    super.initState();
    final e = widget.error;
    if (e != null) DiagLog.instance.error('screen', e);
  }

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    final notYet = widget.error is NotAvailableYetException;
    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(24),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 480),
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
                    onPressed: widget.onRetry,
                    child: Text(l.retry)),
                const SizedBox(height: 12),
                const SupportButtons(),
              ],
            ],
          ),
        ),
      ),
    );
  }
}
