import 'package:flutter/material.dart';

import '../../domain/models.dart';
import '../../l10n/app_localizations.dart';
import '../../theme/app_theme.dart';
import '../../util/format.dart';

/// Full-screen verdict. Colour is never the only signal: every state also
/// has its own icon and its own word.
class ScanResultView extends StatelessWidget {
  const ScanResultView({super.key, required this.result, required this.onDismiss});

  final ScanResult result;
  final VoidCallback onDismiss;

  static String wordFor(AppLocalizations l, ScanVerdict v) => switch (v) {
        ScanVerdict.valid => l.resultValid,
        ScanVerdict.invalid => l.resultInvalid,
        ScanVerdict.alreadyUsed => l.resultUsed,
      };

  static String reasonFor(AppLocalizations l, ScanReason r) => switch (r) {
        ScanReason.notFound => l.reasonNotFound,
        ScanReason.wrongSession => l.reasonWrongSession,
        ScanReason.revoked => l.reasonRevoked,
      };

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    final (bg, fg, icon) = switch (result.verdict) {
      ScanVerdict.valid => (Tokens.resultGreen, Colors.white, Icons.check_circle),
      ScanVerdict.invalid => (Tokens.resultRed, Colors.white, Icons.cancel),
      ScanVerdict.alreadyUsed =>
        (Tokens.resultYellow, Tokens.onResultDark, Icons.warning_amber_rounded),
    };
    final word = wordFor(l, result.verdict);
    final reason = result.reason == null ? null : reasonFor(l, result.reason!);
    final guest = result.guest;
    final text = Theme.of(context).textTheme;

    final spoken = [
      word,
      if (reason != null) reason,
      if (guest != null) guest.name,
      if (result.isVip) l.vipBadge,
    ].join('. ');

    return Semantics(
      container: true,
      liveRegion: true,
      label: spoken,
      button: true,
      onTap: onDismiss,
      child: ExcludeSemantics(
        child: Material(
          color: bg,
          child: InkWell(
            onTap: onDismiss,
            child: SafeArea(
              child: Center(
                child: SingleChildScrollView(
                  padding: const EdgeInsets.all(24),
                  child: DefaultTextStyle.merge(
                    style: TextStyle(color: fg),
                    textAlign: TextAlign.center,
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        if (result.isVip) ...[
                          Container(
                            padding: const EdgeInsets.symmetric(
                                horizontal: 20, vertical: 8),
                            decoration: BoxDecoration(
                              color: fg,
                              borderRadius: BorderRadius.circular(999),
                            ),
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Icon(Icons.star, color: bg),
                                const SizedBox(width: 8),
                                Text(
                                  l.vipBadge,
                                  style: text.titleLarge?.copyWith(
                                      color: bg, fontWeight: FontWeight.w800),
                                ),
                              ],
                            ),
                          ),
                          const SizedBox(height: 24),
                        ],
                        Icon(icon, size: 120, color: fg),
                        const SizedBox(height: 16),
                        Text(
                          word,
                          style: text.displayMedium?.copyWith(
                              color: fg, fontWeight: FontWeight.w900),
                        ),
                        if (reason != null) ...[
                          const SizedBox(height: 12),
                          Text(reason,
                              style: text.headlineSmall?.copyWith(color: fg)),
                        ],
                        if (guest != null) ...[
                          const SizedBox(height: 24),
                          Text(guest.name,
                              style: text.headlineMedium?.copyWith(
                                  color: fg, fontWeight: FontWeight.w700)),
                          const SizedBox(height: 4),
                          Text(
                            [guest.category, if (guest.seat != null) guest.seat!]
                                .join(' · '),
                            style: text.titleLarge?.copyWith(color: fg),
                          ),
                        ],
                        if (result.enteredAt != null) ...[
                          const SizedBox(height: 8),
                          Text(
                            l.enteredAt(formatTime(context, result.enteredAt!)),
                            style: text.titleLarge?.copyWith(color: fg),
                          ),
                        ],
                        const SizedBox(height: 32),
                        Text(l.dismissResult,
                            style: text.bodyLarge?.copyWith(color: fg)),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
