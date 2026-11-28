import 'package:arenasoldout_macs/domain/models.dart';
import 'package:arenasoldout_macs/features/scan/scan_result_view.dart';
import 'package:arenasoldout_macs/l10n/app_localizations.dart';
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';

Widget host(ScanResult r, VoidCallback onDismiss) => MaterialApp(
      localizationsDelegates: const [
        AppLocalizations.delegate,
        GlobalMaterialLocalizations.delegate,
        GlobalWidgetsLocalizations.delegate,
      ],
      supportedLocales: AppLocalizations.supportedLocales,
      home: Scaffold(body: ScanResultView(result: r, onDismiss: onDismiss)),
    );

const guest = Guest(
  ticketId: 'T1',
  code: '1',
  orderNo: '1',
  name: 'Anna Novak',
  category: 'Stalls',
  seat: 'A-1',
);

Color bgOf(WidgetTester t) => t
    .widget<Material>(find
        .descendant(of: find.byType(ScanResultView), matching: find.byType(Material))
        .first)
    .color!;

void main() {
  testWidgets('green: word, icon, guest, no reason', (tester) async {
    await tester.pumpWidget(
        host(const ScanResult(verdict: ScanVerdict.valid, guest: guest), () {}));
    expect(find.text('ENTRY OK'), findsOneWidget);
    expect(find.byIcon(Icons.check_circle), findsOneWidget);
    expect(find.text('Anna Novak'), findsOneWidget);
    expect(find.text('VIP'), findsNothing);
    expect(bgOf(tester), const Color(0xFF15803D));
  });

  testWidgets('green with VIP plate', (tester) async {
    const vip = Guest(
        ticketId: 'T2',
        code: '2',
        orderNo: '1',
        name: 'Boris',
        category: 'Stalls',
        vip: true);
    await tester.pumpWidget(
        host(const ScanResult(verdict: ScanVerdict.valid, guest: vip), () {}));
    expect(find.text('VIP'), findsOneWidget);
    expect(find.byIcon(Icons.star), findsOneWidget);
  });

  testWidgets('red: word, icon and the reason', (tester) async {
    await tester.pumpWidget(host(
        const ScanResult(verdict: ScanVerdict.invalid, reason: ScanReason.notFound),
        () {}));
    expect(find.text('DENIED'), findsOneWidget);
    expect(find.byIcon(Icons.cancel), findsOneWidget);
    expect(find.text('Ticket not found'), findsOneWidget);
    expect(bgOf(tester), const Color(0xFFB91C1C));
  });

  testWidgets('yellow: already used with the time of first entry', (tester) async {
    await tester.pumpWidget(host(
        ScanResult(
            verdict: ScanVerdict.alreadyUsed,
            guest: guest,
            enteredAt: DateTime(2026, 11, 28, 19, 5)),
        () {}));
    expect(find.text('ALREADY USED'), findsOneWidget);
    expect(find.byIcon(Icons.warning_amber_rounded), findsOneWidget);
    expect(find.text('Entered at 19:05'), findsOneWidget);
    expect(bgOf(tester), const Color(0xFFFBBF24));
  });

  testWidgets('tap dismisses', (tester) async {
    var dismissed = false;
    await tester.pumpWidget(host(
        const ScanResult(verdict: ScanVerdict.valid, guest: guest),
        () => dismissed = true));
    await tester.tap(find.byType(ScanResultView));
    expect(dismissed, isTrue);
  });
}
