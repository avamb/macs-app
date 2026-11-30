import 'package:arenasoldout_macs/domain/models.dart';
import 'package:arenasoldout_macs/features/scan/scan_result_view.dart';
import 'package:arenasoldout_macs/l10n/app_localizations.dart';
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';

import 'helpers.dart';

const _locales = [
  Locale('en'),
  Locale('ru'),
  Locale('es'),
  Locale('he'),
  Locale('cs'),
];

const _guest = Guest(
    ticketId: 'T1', code: '1', orderNo: '1', name: 'Anna', category: 'A');

Widget _host(ScanResult r, Locale locale,
        {bool accessible = false,
        VoidCallback? onDismiss,
        double scale = 1,
        Size size = const Size(400, 800)}) =>
    MaterialApp(
      locale: locale,
      localizationsDelegates: const [
        AppLocalizations.delegate,
        GlobalMaterialLocalizations.delegate,
        GlobalWidgetsLocalizations.delegate,
        GlobalCupertinoLocalizations.delegate,
      ],
      supportedLocales: AppLocalizations.supportedLocales,
      home: MediaQuery(
        data: MediaQueryData(
            size: size,
            accessibleNavigation: accessible,
            textScaler: TextScaler.linear(scale)),
        child: Scaffold(
            body: ScanResultView(
                result: r,
                onDismiss: onDismiss ?? () {},
                onDecide: (_) {},
                canSeeGuestName: true)),
      ),
    );

/// Every button-like control currently on screen must be at least 48x48.
void _expectTargets(WidgetTester t, {String where = ''}) {
  final finders = [
    find.byWidgetPredicate((w) => w is ButtonStyleButton),
    find.byType(IconButton),
    find.byType(ListTile),
    find.byType(NavigationDestination),
  ];
  for (final f in finders) {
    for (final e in f.evaluate()) {
      final size = (e.renderObject! as RenderBox).size;
      expect(size.width >= 48 && size.height >= 48, isTrue,
          reason: '$where ${e.widget.runtimeType} is $size');
    }
  }
}

void main() {
  group('result view', () {
    testWidgets('time_suspect note and order_not_entered are shown',
        (tester) async {
      await tester.pumpWidget(_host(
          const ScanResult(
            verdict: ScanVerdict.admitted,
            guest: _guest,
            ticketInOrder: 2,
            ticketsInOrder: 3,
            orderNotEntered: 1,
            timeSuspect: true,
          ),
          const Locale('en')));
      await tester.pump();
      expect(find.byKey(const ValueKey('time-suspect')), findsOneWidget);
      expect(find.byKey(const ValueKey('order-not-entered')), findsOneWidget);
      expect(find.textContaining('1 more ticket'), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('no note without the flags', (tester) async {
      await tester.pumpWidget(_host(
          const ScanResult(verdict: ScanVerdict.admitted, guest: _guest),
          const Locale('en')));
      await tester.pump();
      expect(find.byKey(const ValueKey('time-suspect')), findsNothing);
      expect(find.byKey(const ValueKey('order-not-entered')), findsNothing);
      await tester.pumpWidget(const SizedBox());
    });

    for (final r in [
      RefusalReason.undoTooLate,
      RefusalReason.undoNotYours,
      RefusalReason.nothingToUndo,
      RefusalReason.overrideNotAllowed,
    ]) {
      testWidgets('reason ${r.name} has its own words', (tester) async {
        await tester.pumpWidget(_host(
            ScanResult(verdict: ScanVerdict.refused, reason: r),
            const Locale('en')));
        await tester.pump();
        expect(
            find.text(switch (r) {
              RefusalReason.undoTooLate => 'Too late to undo this entry.',
              RefusalReason.undoNotYours =>
                'This entry was made by another controller.',
              RefusalReason.nothingToUndo => 'Nothing to undo.',
              _ => 'This device may not decide on this ticket.',
            }),
            findsOneWidget);
        expect(tester.takeException(), isNull);
      });
    }

    testWidgets('green closes by itself, but not with accessibleNavigation',
        (tester) async {
      var closed = 0;
      await tester.pumpWidget(_host(
          const ScanResult(verdict: ScanVerdict.admitted, guest: _guest),
          const Locale('en'),
          onDismiss: () => closed++));
      await tester.pump(ScanResultView.autoCloseDelay * 2);
      expect(closed, 1);
      await tester.pumpWidget(const SizedBox());

      await tester.pumpWidget(_host(
          const ScanResult(verdict: ScanVerdict.admitted, guest: _guest),
          const Locale('en'),
          accessible: true,
          onDismiss: () => closed++));
      await tester.pump(ScanResultView.autoCloseDelay * 2);
      expect(closed, 1, reason: 'no auto-close with a screen reader');
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('dismiss hint is a Semantics hint', (tester) async {
      final handle = tester.ensureSemantics();
      await tester.pumpWidget(_host(
          const ScanResult(verdict: ScanVerdict.refused, guest: _guest),
          const Locale('en')));
      await tester.pump();
      final node =
          tester.getSemantics(find.bySemanticsLabel(RegExp('DENIED')).first);
      expect(node.hint, 'Tap to continue');
      handle.dispose();
      await tester.pumpWidget(const SizedBox());
    });
  });

  for (final locale in _locales) {
    group('text scale 1.6 in ${locale.languageCode}', () {
      for (final v in ScanVerdict.values) {
        testWidgets('result ${v.name}: big word scales, no overflow',
            (tester) async {
          tester.view.physicalSize = const Size(320, 640);
          tester.view.devicePixelRatio = 1;
          addTearDown(tester.view.resetPhysicalSize);
          addTearDown(tester.view.resetDevicePixelRatio);
          await tester.pumpWidget(_host(
              ScanResult(
                  verdict: v,
                  reason: v == ScanVerdict.refused
                      ? RefusalReason.alreadyUsed
                      : null,
                  guest: _guest,
                  timeSuspect: true,
                  ticketInOrder: 1,
                  ticketsInOrder: 2,
                  orderNotEntered: 1),
              locale,
              scale: 1.6,
              size: const Size(320, 640)));
          await tester.pump();
          expect(tester.takeException(), isNull);
          await tester.pumpWidget(const SizedBox());
        });
      }

      testWidgets('scan screen: no overflow, targets >= 48', (tester) async {
        await pumpApp(tester,
            device: organizer,
            go: '/session/s1/scan',
            locale: locale,
            textScale: 1.6,
            demo: true);
        expect(tester.takeException(), isNull);
        _expectTargets(tester, where: 'scan ${locale.languageCode}');
        await tester.pumpWidget(const SizedBox());
      });
    });
  }

  group('touch targets >= 48x48', () {
    testWidgets('scan screen and a result', (tester) async {
      await pumpApp(tester,
          device: organizer, go: '/session/s1/scan', demo: true);
      _expectTargets(tester, where: 'scan');
      await tester.tap(find.byKey(const ValueKey('demo-valid')));
      await tester.pump(const Duration(milliseconds: 100));
      expect(find.byType(ScanResultView), findsOneWidget);
      _expectTargets(tester, where: 'result');
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('settings screen', (tester) async {
      await pumpApp(tester, device: organizer, go: '/settings');
      _expectTargets(tester, where: 'settings');
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('yellow result buttons', (tester) async {
      await tester.pumpWidget(_host(
          const ScanResult(verdict: ScanVerdict.needsDecision, code: '1'),
          const Locale('en')));
      await tester.pump();
      _expectTargets(tester, where: 'yellow');
      await tester.pumpWidget(const SizedBox());
    });
  });
}
