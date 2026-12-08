import 'package:arenasoldout_macs/data/providers.dart';
import 'package:arenasoldout_macs/features/controllers/controllers_screen.dart';
import 'package:arenasoldout_macs/l10n/app_localizations.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('API mode gives the organizer the bot management path',
      (tester) async {
    await tester.pumpWidget(ProviderScope(
      overrides: [dataSourceProvider.overrideWithValue(DataSource.api)],
      child: const MaterialApp(
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: ControllersScreen(),
      ),
    ));

    expect(find.textContaining('Sales and orders'), findsOneWidget);
    expect(find.textContaining('Select a pass'), findsOneWidget);
    expect(find.byType(SwitchListTile), findsNothing);
  });

  testWidgets('instructions remain readable in RTL with large text',
      (tester) async {
    await tester.pumpWidget(ProviderScope(
      overrides: [dataSourceProvider.overrideWithValue(DataSource.api)],
      child: MaterialApp(
        locale: const Locale('he'),
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context)
              .copyWith(textScaler: const TextScaler.linear(2)),
          child: child!,
        ),
        home: const ControllersScreen(),
      ),
    ));

    final instructions = find.textContaining('Sales and orders');
    expect(instructions, findsOneWidget);
    expect(Directionality.of(tester.element(instructions)), TextDirection.rtl);
    await tester.drag(find.byType(ListView), const Offset(0, -250));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  });
}
