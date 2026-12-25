import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../domain/models.dart';
import '../../l10n/app_localizations.dart';
import '../../theme/app_theme.dart';
import '../../util/format.dart';
import '../../util/venue_time.dart';

/// Full-screen verdict. Colour is never the only signal: every verdict and
/// every refusal reason also has its own icon and its own words.
///
/// Green closes by itself after [autoCloseDelay] or on a tap. Red closes on a
/// tap only. Yellow closes only through one of its two buttons.
class ScanResultView extends StatefulWidget {
  const ScanResultView({
    super.key,
    required this.result,
    required this.onDismiss,
    this.onDecide,
    this.canSeeGuestName = false,
    this.autoClose = true,
    this.checkOnly = false,
    this.exitMode = false,
    this.venueTimezone = '',
  });

  final ScanResult result;
  final VoidCallback onDismiss;

  /// The scanner's answer on a yellow result: true = let in, false = refuse.
  final void Function(bool admit)? onDecide;

  /// From the device: when false the guest's name is not shown or spoken;
  /// category, seat and "ticket N of M" still are.
  final bool canSeeGuestName;

  /// False in "with confirmation" and "check only" modes: even green waits
  /// for a tap.
  final bool autoClose;

  /// "Check only" mode: nothing was marked as entered. Every result says so,
  /// and a yellow one has no decision buttons (there is nothing to store).
  final bool checkOnly;
  final bool exitMode;

  /// IANA zone of the session's venue; times are shown in it. Empty means
  /// the phone's own zone.
  final String venueTimezone;

  static const autoCloseDelay = Duration(milliseconds: 2500);

  static String wordFor(AppLocalizations l, ScanVerdict v,
          {bool checkOnly = false}) =>
      switch (v) {
        ScanVerdict.admitted =>
          checkOnly ? l.resultValidCheckOnly : l.resultAdmitted,
        ScanVerdict.refused => l.resultRefused,
        // Check only has nothing to decide: the word says what was found.
        ScanVerdict.needsDecision =>
          checkOnly ? l.resultNotInTheList : l.resultNeedsDecision,
      };

  static (Color, Color, IconData) styleFor(ScanVerdict v) => switch (v) {
        ScanVerdict.admitted => (
            Tokens.resultGreen,
            Colors.white,
            Icons.check_circle
          ),
        ScanVerdict.refused => (Tokens.resultRed, Colors.white, Icons.cancel),
        ScanVerdict.needsDecision => (
            Tokens.resultYellow,
            Tokens.onResultDark,
            Icons.warning_amber_rounded
          ),
      };

  static IconData reasonIcon(RefusalReason r) => switch (r) {
        RefusalReason.alreadyUsed => Icons.repeat,
        RefusalReason.refunded => Icons.undo,
        RefusalReason.cancelled => Icons.block,
        RefusalReason.wrongSession => Icons.event_busy,
        RefusalReason.wrongGate => Icons.alt_route,
        RefusalReason.gateNotOpen => Icons.schedule,
        RefusalReason.sample => Icons.description_outlined,
        RefusalReason.unknown => Icons.help_outline,
        RefusalReason.exitDisabled => Icons.logout,
        RefusalReason.notInside => Icons.login,
        RefusalReason.nonAdmitting => Icons.shopping_bag,
        RefusalReason.refundPending => Icons.hourglass_top,
        RefusalReason.undoTooLate => Icons.timer_off,
        RefusalReason.undoNotYours => Icons.person_off,
        RefusalReason.nothingToUndo => Icons.remove_circle_outline,
        RefusalReason.overrideNotAllowed => Icons.lock_outline,
        RefusalReason.notRecorded => Icons.sd_card_alert,
        RefusalReason.other => Icons.report_gmailerrorred,
      };

  static String reasonFor(
          BuildContext context, AppLocalizations l, ScanResult r,
          {String venueTimezone = ''}) =>
      switch (r.reason!) {
        RefusalReason.alreadyUsed => l.reasonUsed,
        RefusalReason.refunded => refundDetails(
            context,
            l.reasonRefunded,
            r.refundedAt == null
                ? null
                : venueWall(r.refundedAt!, venueTimezone)),
        RefusalReason.cancelled => l.reasonCancelled,
        RefusalReason.wrongSession => l.reasonWrongSession,
        RefusalReason.wrongGate => l.reasonWrongGate(r.gate ?? ''),
        RefusalReason.gateNotOpen => r.opensAt == null
            ? l.reasonGateNotOpenNoTime
            : l.reasonGateNotOpen(
                formatTime(context, venueWall(r.opensAt!, venueTimezone))),
        RefusalReason.sample => l.reasonSample,
        RefusalReason.unknown => l.reasonUnknown,
        RefusalReason.exitDisabled => l.reasonExitDisabled,
        RefusalReason.notInside => l.reasonNotInside,
        RefusalReason.nonAdmitting => l.nonAdmitting,
        RefusalReason.refundPending => l.refundPending,
        RefusalReason.undoTooLate => l.undoTooLate,
        RefusalReason.undoNotYours => l.undoNotYours,
        RefusalReason.nothingToUndo => l.undoNothing,
        RefusalReason.overrideNotAllowed => l.overrideNotAllowed,
        RefusalReason.notRecorded => l.reasonNotRecorded,
        RefusalReason.other => l.reasonOther,
      };

  @override
  State<ScanResultView> createState() => _ScanResultViewState();
}

class _ScanResultViewState extends State<ScanResultView> {
  Timer? _timer;
  // The countdown starts once per result; a later didChangeDependencies
  // (keyboard, rotation, MediaQuery change) must not restart or extend it.
  bool _countdownStarted = false;

  @override
  void initState() {
    super.initState();
    _haptic(widget.result.verdict);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // A screen-reader or switch user needs time: no auto-close then, and a
    // countdown already running is cancelled if that turns on mid-result.
    if (MediaQuery.accessibleNavigationOf(context)) {
      _timer?.cancel();
      _timer = null;
      return;
    }
    if (_countdownStarted) return;
    _countdownStarted = true;
    if (widget.autoClose && widget.result.verdict == ScanVerdict.admitted) {
      _timer = Timer(ScanResultView.autoCloseDelay, widget.onDismiss);
    }
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  /// A different feel for each verdict, so the scanner can tell without looking.
  static void _haptic(ScanVerdict v) {
    final Future<void> f = switch (v) {
      ScanVerdict.admitted => HapticFeedback.lightImpact(),
      ScanVerdict.refused => HapticFeedback.heavyImpact(),
      ScanVerdict.needsDecision => HapticFeedback.mediumImpact(),
    };
    f.catchError((Object _) {}); // no vibrator or no platform: nothing to do
  }

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    final result = widget.result;
    final (bg, fg, icon) = ScanResultView.styleFor(result.verdict);
    final checkOnly = widget.checkOnly;
    final word = widget.exitMode
        ? (result.verdict == ScanVerdict.admitted ? l.exitDone : l.exitDenied)
        : ScanResultView.wordFor(l, result.verdict, checkOnly: checkOnly);
    final reason = result.reason == null
        ? null
        : ScanResultView.reasonFor(context, l, result,
            venueTimezone: widget.venueTimezone);
    final openingDate = result.reason == RefusalReason.gateNotOpen &&
            result.opensAt != null
        ? formatDate(context, venueWall(result.opensAt!, widget.venueTimezone))
        : null;
    final guest = result.guest;
    final text = Theme.of(context).textTheme;
    final decision = result.verdict == ScanVerdict.needsDecision && !checkOnly;
    final closesOnTap = !decision;

    final spoken = [
      if (checkOnly) l.checkOnlyBanner,
      word,
      if (reason != null) reason,
      if (openingDate != null) openingDate,
      if (result.decidedByPhone) l.resultByPhone,
      if (result.timeSuspect) l.resultTimeSuspect,
      if (decision) l.decisionHint,
      if (guest != null && widget.canSeeGuestName && guest.name.isNotEmpty)
        guest.name,
      if (result.isVip) l.vipBadge,
      if (result.message != null) result.message!,
    ].join('. ');

    final content = SafeArea(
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
                    padding:
                        const EdgeInsets.symmetric(horizontal: 20, vertical: 8),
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
                if (checkOnly) ...[
                  Container(
                    key: const ValueKey('check-only-banner'),
                    padding:
                        const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
                    decoration: BoxDecoration(
                      color: fg,
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(Icons.visibility, color: bg),
                        const SizedBox(width: 8),
                        Flexible(
                          child: Text(
                            l.checkOnlyBanner,
                            textAlign: TextAlign.center,
                            style: text.titleMedium?.copyWith(
                                color: bg, fontWeight: FontWeight.w800),
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 16),
                ],
                Icon(icon, size: 120, color: fg),
                const SizedBox(height: 16),
                // A long word shrinks to the width instead of being cut short.
                FittedBox(
                  fit: BoxFit.scaleDown,
                  child: Text(
                    word,
                    key: const ValueKey('result-word'),
                    maxLines: 1,
                    style: text.displayMedium
                        ?.copyWith(color: fg, fontWeight: FontWeight.w900),
                  ),
                ),
                if (reason != null && result.reason != null) ...[
                  const SizedBox(height: 12),
                  Icon(ScanResultView.reasonIcon(result.reason!),
                      size: 32, color: fg),
                  const SizedBox(height: 4),
                  Text(reason, style: text.headlineSmall?.copyWith(color: fg)),
                  if (openingDate != null)
                    Text(openingDate,
                        style: text.titleLarge?.copyWith(color: fg)),
                  if (result.reason == RefusalReason.gateNotOpen) ...[
                    if (openingDate != null) Text(l.venueClock),
                    const SizedBox(height: 12),
                    Text(l.entryWait,
                        style: text.bodyLarge?.copyWith(color: fg)),
                  ],
                ],
                if (result.decidedByPhone) ...[
                  const SizedBox(height: 12),
                  Row(
                    key: const ValueKey('decided-by-phone'),
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(Icons.smartphone, size: 20, color: fg),
                      const SizedBox(width: 6),
                      Flexible(
                        child: Text(l.resultByPhone,
                            textAlign: TextAlign.center,
                            style: text.titleSmall?.copyWith(color: fg)),
                      ),
                    ],
                  ),
                ],
                if (result.timeSuspect) ...[
                  const SizedBox(height: 12),
                  Row(
                    key: const ValueKey('time-suspect'),
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(Icons.schedule, size: 20, color: fg),
                      const SizedBox(width: 6),
                      Flexible(
                        child: Text(l.resultTimeSuspect,
                            textAlign: TextAlign.center,
                            style: text.titleSmall?.copyWith(color: fg)),
                      ),
                    ],
                  ),
                ],
                if (decision) ...[
                  const SizedBox(height: 12),
                  Text(l.decisionHint,
                      style: text.titleLarge?.copyWith(color: fg)),
                ],
                if (result.enteredAt != null) ...[
                  const SizedBox(height: 8),
                  Text(
                    l.enteredAt(formatTime(context,
                        venueWall(result.enteredAt!, widget.venueTimezone))),
                    style: text.titleLarge?.copyWith(color: fg),
                  ),
                  if (result.enteredGate != null)
                    Text(l.usedGate(result.enteredGate!),
                        style: text.titleMedium?.copyWith(color: fg)),
                  if (result.enteredBy != null)
                    Text(l.usedBy(result.enteredBy!),
                        style: text.titleMedium?.copyWith(color: fg)),
                ],
                if (guest != null) ...[
                  const SizedBox(height: 24),
                  if (widget.canSeeGuestName && guest.name.isNotEmpty) ...[
                    Text(guest.name,
                        style: text.headlineMedium
                            ?.copyWith(color: fg, fontWeight: FontWeight.w700)),
                    const SizedBox(height: 4),
                  ],
                  if (guest.category.isNotEmpty || guest.seat != null)
                    Text(
                      [
                        if (guest.category.isNotEmpty) guest.category,
                        if (guest.seat != null) guest.seat!,
                      ].join(' · '),
                      style: text.titleLarge?.copyWith(color: fg),
                    ),
                ],
                if (result.ticketInOrder != null &&
                    result.ticketsInOrder != null) ...[
                  const SizedBox(height: 8),
                  Text(
                    l.ticketInOrder(
                        result.ticketInOrder!, result.ticketsInOrder!),
                    style: text.titleMedium?.copyWith(color: fg),
                  ),
                  if (result.orderNotEntered != null)
                    Text(
                      l.orderNotEntered(result.orderNotEntered!),
                      key: const ValueKey('order-not-entered'),
                      style: text.titleSmall?.copyWith(color: fg),
                    ),
                ],
                if (result.message != null) ...[
                  const SizedBox(height: 16),
                  Container(
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                      border: Border.all(color: fg, width: 2),
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(Icons.info_outline, color: fg),
                        const SizedBox(width: 8),
                        Flexible(
                          child: Text(result.message!,
                              style: text.titleMedium?.copyWith(
                                  color: fg, fontWeight: FontWeight.w700)),
                        ),
                      ],
                    ),
                  ),
                ],
                const SizedBox(height: 32),
                if (decision)
                  Wrap(
                    alignment: WrapAlignment.center,
                    spacing: 12,
                    runSpacing: 12,
                    children: [
                      FilledButton.icon(
                        style: FilledButton.styleFrom(
                            backgroundColor: Tokens.resultGreen,
                            minimumSize: const Size(148, 64),
                            foregroundColor: Colors.white),
                        onPressed: () => widget.onDecide?.call(true),
                        icon: const Icon(Icons.check),
                        label: Text(l.admitButton),
                      ),
                      FilledButton.icon(
                        style: FilledButton.styleFrom(
                            backgroundColor: Tokens.resultRed,
                            minimumSize: const Size(148, 64),
                            foregroundColor: Colors.white),
                        onPressed: () => widget.onDecide?.call(false),
                        icon: const Icon(Icons.close),
                        label: Text(l.refuseButton),
                      ),
                    ],
                  )
                else
                  Text(l.dismissResult,
                      style: text.bodyLarge?.copyWith(color: fg)),
              ],
            ),
          ),
        ),
      ),
    );

    // A yellow result keeps its buttons readable by a screen reader.
    final body = decision
        ? Semantics(
            container: true, liveRegion: true, label: spoken, child: content)
        : Semantics(
            container: true,
            liveRegion: true,
            label: spoken,
            hint: l.dismissResult,
            button: true,
            onTap: widget.onDismiss,
            child: ExcludeSemantics(child: content),
          );

    return Material(
      color: bg,
      child: closesOnTap ? InkWell(onTap: widget.onDismiss, child: body) : body,
    );
  }
}

/// The scan got no answer: neither green nor red. The person scans again.
class ScanNotConfirmedView extends StatelessWidget {
  const ScanNotConfirmedView(
      {super.key, required this.onDismiss, this.exitMode = false});
  final bool exitMode;
  final VoidCallback onDismiss;

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    final text = Theme.of(context).textTheme;
    final scheme = Theme.of(context).colorScheme;
    return Material(
      color: scheme.surface,
      child: Semantics(
        container: true,
        liveRegion: true,
        label:
            '${(exitMode ? l.exitUnknown : l.scanNotConfirmedTitle)}. ${(exitMode ? l.exitRetry : l.scanNotConfirmedBody)}',
        child: SafeArea(
          child: Center(
            child: SingleChildScrollView(
              padding: const EdgeInsets.all(24),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(Icons.cloud_off, size: 96, color: scheme.onSurface),
                  const SizedBox(height: 16),
                  Text(
                    (exitMode ? l.exitUnknown : l.scanNotConfirmedTitle),
                    textAlign: TextAlign.center,
                    style: text.headlineLarge?.copyWith(
                        color: scheme.onSurface, fontWeight: FontWeight.w900),
                  ),
                  const SizedBox(height: 12),
                  Text(
                    (exitMode ? l.exitRetry : l.scanNotConfirmedBody),
                    textAlign: TextAlign.center,
                    style: text.titleLarge?.copyWith(color: scheme.onSurface),
                  ),
                  const SizedBox(height: 32),
                  FilledButton.icon(
                    key: const ValueKey('not-confirmed-dismiss'),
                    style: FilledButton.styleFrom(
                        minimumSize: const Size(148, 64)),
                    onPressed: onDismiss,
                    icon: const Icon(Icons.qr_code_scanner),
                    label: Text(l.scanNotConfirmedAgain),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
