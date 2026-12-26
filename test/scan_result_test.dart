import 'package:arenasoldout_macs/domain/models.dart';
import 'package:arenasoldout_macs/features/scan/scan_result_view.dart';
import 'package:arenasoldout_macs/l10n/app_localizations.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';

Widget host(ScanResult r, VoidCallback onDismiss,
        {void Function(bool)? onDecide, bool canSeeGuestName = true}) =>
    MaterialApp(
      localizationsDelegates: const [
        AppLocalizations.delegate,
        GlobalMaterialLocalizations.delegate,
        GlobalWidgetsLocalizations.delegate,
      ],
      supportedLocales: AppLocalizations.supportedLocales,
      home: Scaffold(
          body: ScanResultView(
              result: r,
              onDismiss: onDismiss,
              onDecide: onDecide,
              canSeeGuestName: canSeeGuestName)),
    );

const guest = Guest(
  ticketId: 'T1',
  code: '1',
  orderNo: '1',
  name: 'Anna Novak',
  category: 'Stalls',
  seat: 'A-1',
);

const green = Color(0xFF15803D);
const red = Color(0xFFB91C1C);
const yellow = Color(0xFFFBBF24);

Color bgOf(WidgetTester t) => t
    .widget<Material>(find
        .descendant(
            of: find.byType(ScanResultView), matching: find.byType(Material))
        .first)
    .color!;

/// Removes the view so a pending auto-close timer does not outlive the test.
Future<void> finish(WidgetTester t) => t.pumpWidget(const SizedBox());

/// Every refusal reason with the words and the icon it must show.
final reasons = <RefusalReason, (ScanResult, String, IconData)>{
  RefusalReason.alreadyUsed: (
    ScanResult(
      verdict: ScanVerdict.refused,
      reason: RefusalReason.alreadyUsed,
      guest: guest,
      enteredAt: DateTime(2026, 11, 28, 19, 42),
      enteredGate: 'Side door',
      enteredBy: 'Anna',
    ),
    'Already entered',
    Icons.repeat,
  ),
  RefusalReason.refunded: (
    const ScanResult(
        verdict: ScanVerdict.refused,
        reason: RefusalReason.refunded,
        guest: guest),
    'Ticket was refunded',
    Icons.undo,
  ),
  RefusalReason.cancelled: (
    const ScanResult(
        verdict: ScanVerdict.refused,
        reason: RefusalReason.cancelled,
        guest: guest),
    'Ticket was cancelled',
    Icons.block,
  ),
  RefusalReason.wrongSession: (
    const ScanResult(
        verdict: ScanVerdict.refused, reason: RefusalReason.wrongSession),
    'Ticket is for another session',
    Icons.event_busy,
  ),
  RefusalReason.wrongGate: (
    const ScanResult(
        verdict: ScanVerdict.refused,
        reason: RefusalReason.wrongGate,
        guest: guest,
        gate: 'Side door'),
    'Wrong entrance. Use: Side door',
    Icons.alt_route,
  ),
  RefusalReason.gateNotOpen: (
    ScanResult(
        verdict: ScanVerdict.refused,
        reason: RefusalReason.gateNotOpen,
        guest: guest,
        opensAt: DateTime(2026, 11, 28, 18, 30)),
    'Entrance opens at 18:30',
    Icons.schedule,
  ),
  RefusalReason.sample: (
    const ScanResult(
        verdict: ScanVerdict.refused, reason: RefusalReason.sample),
    'Sample ticket, not valid',
    Icons.description_outlined,
  ),
  RefusalReason.unknown: (
    const ScanResult(
        verdict: ScanVerdict.refused, reason: RefusalReason.unknown),
    'Unknown code',
    Icons.help_outline,
  ),
  RefusalReason.exitDisabled: (
    const ScanResult(
        verdict: ScanVerdict.refused, reason: RefusalReason.exitDisabled),
    'Exit is not enabled for this session',
    Icons.logout,
  ),
  RefusalReason.notInside: (
    const ScanResult(
        verdict: ScanVerdict.refused, reason: RefusalReason.notInside),
    'This ticket has not entered',
    Icons.login,
  ),
  RefusalReason.refundPending: (
    const ScanResult(
        verdict: ScanVerdict.refused, reason: RefusalReason.refundPending),
    'Refund in progress. Do not admit. Contact the organizer.',
    Icons.hourglass_top,
  ),
  RefusalReason.nonAdmitting: (
    const ScanResult(
        verdict: ScanVerdict.refused, reason: RefusalReason.nonAdmitting),
    'This code is for merchandise. Ask for the event admission ticket.',
    Icons.shopping_bag,
  ),
  RefusalReason.undoTooLate: (
    const ScanResult(
        verdict: ScanVerdict.refused, reason: RefusalReason.undoTooLate),
    'Too late to undo this entry.',
    Icons.timer_off,
  ),
  RefusalReason.undoNotYours: (
    const ScanResult(
        verdict: ScanVerdict.refused, reason: RefusalReason.undoNotYours),
    'This entry was made by another controller.',
    Icons.person_off,
  ),
  RefusalReason.nothingToUndo: (
    const ScanResult(
        verdict: ScanVerdict.refused, reason: RefusalReason.nothingToUndo),
    'Nothing to undo.',
    Icons.remove_circle_outline,
  ),
  RefusalReason.overrideNotAllowed: (
    const ScanResult(
        verdict: ScanVerdict.refused, reason: RefusalReason.overrideNotAllowed),
    'This device may not decide on this ticket.',
    Icons.lock_outline,
  ),
  RefusalReason.notRecorded: (
    const ScanResult(
        verdict: ScanVerdict.refused, reason: RefusalReason.notRecorded),
    'This phone could not record the entry. Scan again or check on another '
        'phone.',
    Icons.sd_card_alert,
  ),
  RefusalReason.other: (
    const ScanResult(verdict: ScanVerdict.refused, reason: RefusalReason.other),
    'Refused by the server',
    Icons.report_gmailerrorred,
  ),
};

void main() {
  testWidgets('green: word, icon, guest, order line, no reason',
      (tester) async {
    await tester.pumpWidget(host(
        const ScanResult(
            verdict: ScanVerdict.admitted,
            guest: guest,
            ticketInOrder: 2,
            ticketsInOrder: 3),
        () {}));
    expect(find.text('ENTRY OK'), findsOneWidget);
    expect(find.byIcon(Icons.check_circle), findsOneWidget);
    expect(find.text('Anna Novak'), findsOneWidget);
    expect(find.text('Ticket 2 of 3 in the order'), findsOneWidget);
    expect(find.text('VIP'), findsNothing);
    expect(bgOf(tester), green);
    await finish(tester);
  });

  testWidgets('without the name permission the guest name is hidden',
      (tester) async {
    await tester.pumpWidget(host(
        const ScanResult(
            verdict: ScanVerdict.admitted,
            guest: guest,
            ticketInOrder: 2,
            ticketsInOrder: 3),
        () {},
        canSeeGuestName: false));
    expect(find.text('Anna Novak'), findsNothing);
    expect(find.textContaining('Anna'), findsNothing);
    // Category, seat and the order line are still shown.
    expect(find.text('Stalls · A-1'), findsOneWidget);
    expect(find.text('Ticket 2 of 3 in the order'), findsOneWidget);
    expect(find.text('ENTRY OK'), findsOneWidget);
    await finish(tester);
  });

  testWidgets('green with VIP plate and a note for the scanner',
      (tester) async {
    const vip = Guest(
        ticketId: 'T2',
        code: '2',
        orderNo: '1',
        name: 'Boris',
        category: 'Stalls',
        vip: true,
        message: 'Check the ID');
    await tester.pumpWidget(host(
        const ScanResult(verdict: ScanVerdict.admitted, guest: vip), () {}));
    expect(find.text('VIP'), findsOneWidget);
    expect(find.byIcon(Icons.star), findsOneWidget);
    expect(find.text('Check the ID'), findsOneWidget);
    await finish(tester);
  });

  for (final e in reasons.entries) {
    testWidgets('red: ${e.key.name} has its own words and icon',
        (tester) async {
      final (result, words, icon) = e.value;
      await tester.pumpWidget(host(result, () {}));
      expect(find.text('DENIED'), findsOneWidget);
      expect(find.byIcon(Icons.cancel), findsOneWidget);
      expect(find.text(words), findsOneWidget);
      expect(find.byIcon(icon), findsOneWidget);
      expect(bgOf(tester), red);
    });
  }

  testWidgets('red: already used shows when, where and who', (tester) async {
    await tester
        .pumpWidget(host(reasons[RefusalReason.alreadyUsed]!.$1, () {}));
    expect(find.text('Entered at 19:42'), findsOneWidget);
    expect(find.text('Entrance: Side door'), findsOneWidget);
    expect(find.text('Controller: Anna'), findsOneWidget);
  });

  testWidgets('every reason uses a different icon', (tester) async {
    final icons = reasons.values.map((v) => v.$3).toSet();
    expect(icons.length, RefusalReason.values.length);
    expect(reasons.length, RefusalReason.values.length);
  });

  testWidgets('yellow: word, icon, hint and both buttons', (tester) async {
    await tester.pumpWidget(host(
        const ScanResult(verdict: ScanVerdict.needsDecision, code: '123'),
        () {},
        onDecide: (_) {}));
    expect(find.text('NOT IN LIST'), findsOneWidget);
    expect(find.byIcon(Icons.warning_amber_rounded), findsOneWidget);
    expect(
        find.text('Not in the downloaded list and no connection. You decide.'),
        findsOneWidget);
    expect(find.text('Let in'), findsOneWidget);
    expect(find.text('Refuse'), findsOneWidget);
    expect(bgOf(tester), yellow);
  });

  testWidgets('both buttons of yellow hand the decision on', (tester) async {
    final decisions = <bool>[];
    var dismissed = 0;
    await tester.pumpWidget(host(
        const ScanResult(verdict: ScanVerdict.needsDecision, code: '123'),
        () => dismissed++,
        onDecide: decisions.add));
    await tester.tap(find.text('Let in'));
    await tester.tap(find.text('Refuse'));
    expect(decisions, [true, false]);
    // Only the buttons answer a yellow result; a tap elsewhere does nothing.
    await tester.tapAt(const Offset(5, 300));
    expect(dismissed, 0);
  });

  testWidgets('green closes by itself after the delay', (tester) async {
    var dismissed = 0;
    await tester.pumpWidget(host(
        const ScanResult(verdict: ScanVerdict.admitted, guest: guest),
        () => dismissed++));
    await tester.pump(
        ScanResultView.autoCloseDelay - const Duration(milliseconds: 100));
    expect(dismissed, 0);
    await tester.pump(const Duration(milliseconds: 200));
    expect(dismissed, 1);
    expect(ScanResultView.autoCloseDelay, const Duration(milliseconds: 700));
  });

  testWidgets('a context change during the countdown does not extend it',
      (tester) async {
    var dismissed = 0;
    // A later didChangeDependencies (here a theme change the view depends on,
    // like a keyboard or rotation rebuild) must not restart the countdown.
    Widget build(Color seed) => MaterialApp(
          localizationsDelegates: const [
            AppLocalizations.delegate,
            GlobalMaterialLocalizations.delegate,
            GlobalWidgetsLocalizations.delegate,
          ],
          supportedLocales: AppLocalizations.supportedLocales,
          home: Theme(
            data: ThemeData(colorSchemeSeed: seed),
            child: Scaffold(
              body: ScanResultView(
                result: const ScanResult(
                    verdict: ScanVerdict.admitted, guest: guest),
                onDismiss: () => dismissed++,
              ),
            ),
          ),
        );
    await tester.pumpWidget(build(Colors.red));
    await tester.pump(const Duration(milliseconds: 500));
    expect(dismissed, 0);
    await tester.pumpWidget(build(Colors.blue));
    await tester.pump(const Duration(milliseconds: 201));
    expect(dismissed, 1);
  });

  testWidgets('red and yellow never close by themselves', (tester) async {
    var dismissed = 0;
    await tester.pumpWidget(host(
        const ScanResult(
            verdict: ScanVerdict.refused, reason: RefusalReason.unknown),
        () => dismissed++));
    await tester.pump(const Duration(seconds: 30));
    expect(dismissed, 0);
    await tester.pumpWidget(host(
        const ScanResult(verdict: ScanVerdict.needsDecision, code: '1'),
        () => dismissed++,
        onDecide: (_) {}));
    await tester.pump(const Duration(seconds: 30));
    expect(dismissed, 0);
  });

  testWidgets('tap dismisses green and red', (tester) async {
    var dismissed = 0;
    await tester.pumpWidget(host(
        const ScanResult(verdict: ScanVerdict.admitted, guest: guest),
        () => dismissed++));
    await tester.tap(find.byType(ScanResultView));
    expect(dismissed, 1);
    await finish(tester);
    await tester.pumpWidget(host(
        const ScanResult(
            verdict: ScanVerdict.refused, reason: RefusalReason.unknown),
        () => dismissed++));
    await tester.tap(find.byType(ScanResultView));
    expect(dismissed, 2);
  });

  testWidgets('each verdict has its own haptic feedback', (tester) async {
    final calls = <String>[];
    tester.binding.defaultBinaryMessenger
        .setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method == 'HapticFeedback.vibrate')
        calls.add(call.arguments as String);
      return null;
    });
    addTearDown(() => tester.binding.defaultBinaryMessenger
        .setMockMethodCallHandler(SystemChannels.platform, null));

    for (final r in [
      const ScanResult(verdict: ScanVerdict.admitted, guest: guest),
      const ScanResult(
          verdict: ScanVerdict.refused, reason: RefusalReason.unknown),
      const ScanResult(verdict: ScanVerdict.needsDecision, code: '1'),
    ]) {
      await tester.pumpWidget(host(r, () {}, onDecide: (_) {}));
      await finish(tester);
    }
    expect(calls, [
      'HapticFeedbackType.lightImpact',
      'HapticFeedbackType.heavyImpact',
      'HapticFeedbackType.mediumImpact',
    ]);
  });
}
