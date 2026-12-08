import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'helpers.dart';

void main() {
  testWidgets('Not entered filter hides guests who already came',
      (tester) async {
    await pumpApp(tester,
        device: organizer,
        size: const Size(360, 4000),
        go: '/session/s1/guests');
    // Two guests are seeded as already inside.
    expect(find.text('Eva Svobodova'), findsOneWidget);
    expect(find.text('Filip Dvorak'), findsOneWidget);
    expect(find.text('Anna Novak'), findsOneWidget);

    await tester.tap(find.text('Not entered').first);
    await tester.pumpAndSettle();

    expect(find.text('Eva Svobodova'), findsNothing);
    expect(find.text('Filip Dvorak'), findsNothing);
    expect(find.text('Anna Novak'), findsOneWidget);
  });

  testWidgets('VIP filter and search', (tester) async {
    await pumpApp(tester,
        device: organizer,
        size: const Size(360, 4000),
        go: '/session/s1/guests');
    await tester.tap(find.text('VIP').first);
    await tester.pumpAndSettle();
    expect(find.text('Anna Novak'), findsOneWidget);
    expect(find.text('Hana Levi'), findsNothing);
    await tester.tap(find.text('VIP').first);
    await tester.enterText(find.byType(TextField), 'hana');
    await tester.pumpAndSettle();
    expect(find.text('Hana Levi'), findsOneWidget);
    expect(find.text('Anna Novak'), findsNothing);
  });

  testWidgets('manual check-in marks the guest', (tester) async {
    await pumpApp(tester,
        device: organizer,
        size: const Size(360, 4000),
        go: '/session/s1/guests');
    await tester.enterText(find.byType(TextField), 'Anna');
    await tester.pumpAndSettle();
    await tester.tap(find.text('Mark as entered'));
    await tester.pumpAndSettle();
    expect(find.text('Anna Novak marked as entered'), findsOneWidget);
    expect(find.text('Mark as entered'), findsNothing);
  });
}
