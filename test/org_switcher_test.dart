import 'dart:async';

import 'package:arenasoldout_macs/data/api_repositories.dart';
import 'package:arenasoldout_macs/data/providers.dart';
import 'package:arenasoldout_macs/domain/models.dart';
import 'package:arenasoldout_macs/features/scan/scan_result_view.dart';
import 'package:arenasoldout_macs/l10n/app_localizations.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;

import 'fake_scan_engine.dart';
import 'helpers.dart';
import 'scan_camera_test.dart' show RecordingScan, ean;
import 'sessions_api_test.dart'
    show Rig, flushAsync, jsonRes, listJson, sessionJson, tokensOf;

const _key = ValueKey('org-switcher');
final _longId = 'x' * 56; // the name is "Org " + id: 60 characters

/// o1 answers with "Alpha show", every other organization with "Beta show",
/// told apart by the bearer token the request carries.
FutureOr<http.Response> _byToken(http.Request req) {
  final auth = req.headers['authorization'] ?? '';
  if (req.url.path.endsWith('/scanner-app/me')) {
    final org = auth.replaceFirst('Bearer a-', '');
    return jsonRes(200, tokensOf(org).me);
  }
  final alpha = auth == 'Bearer a-o1';
  return jsonRes(
      200,
      listJson([
        {
          ...sessionJson('s-${alpha ? 'a' : 'b'}'),
          'title': alpha ? 'Alpha show' : 'Beta show'
        },
      ]));
}

Future<(Rig, ProviderContainer)> _open(
  WidgetTester tester, {
  required List<String> orgs,
  Locale locale = const Locale('en'),
  double textScale = 1.0,
  String? go,
}) async {
  final r = Rig(_byToken, orgs: orgs);
  await tester.runAsync(() => r.client.init());
  final c = await pumpApp(tester,
      source: DataSource.api,
      locale: locale,
      textScale: textScale,
      go: go,
      overrides: [
        apiClientProvider.overrideWithValue(r.client),
        deviceRepositoryProvider.overrideWith(
            (ref) => ApiDeviceRepository(r.client, platform: 'other')),
        clockProvider.overrideWithValue(() => fixedNow),
      ]);
  await flushAsync(tester);
  if (find.byType(Tab).evaluate().isNotEmpty) {
    await tester.tap(find.byType(Tab).at(1));
    await tester.pumpAndSettle();
  }
  return (r, c);
}

void main() {
  testWidgets('one organization: its name is plain text, no switcher',
      (tester) async {
    await _open(tester, orgs: ['o1']);
    expect(find.text('Org o1'), findsOneWidget);
    expect(find.byKey(_key), findsNothing);
    expect(find.text('Alpha show'), findsOneWidget);
  });

  testWidgets('Settings offers to connect another organization',
      (tester) async {
    await _open(tester, orgs: ['o1'], go: '/settings');
    expect(find.text('Connect another organization'), findsOneWidget);
    await tester.tap(find.text('Connect another organization'));
    await tester.pumpAndSettle();
    expect(find.text('Connect this phone'), findsOneWidget);
    expect(find.byKey(const ValueKey('add-org-back')), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('add-org-back')));
    await tester.pumpAndSettle();
    expect(find.text('Connect this phone'), findsNothing);
  });

  testWidgets('the demo build has no switcher', (tester) async {
    await pumpApp(tester, device: organizer, demo: true);
    expect(find.byKey(_key), findsNothing);
  });

  testWidgets(
      'two organizations: choosing the other re-reads the list with its token',
      (tester) async {
    final (r, _) = await _open(tester, orgs: ['o1', 'o2']);
    expect(find.byKey(_key), findsOneWidget);
    expect(find.text('Alpha show'), findsOneWidget);

    await tester.tap(find.byKey(_key));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('org-o1')), findsOneWidget);
    expect(find.byKey(const ValueKey('org-o2')), findsOneWidget);
    expect(find.byIcon(Icons.check), findsOneWidget);
    expect(find.text('Connect another organization'), findsOneWidget);

    r.calls.clear();
    await tester.tap(find.byKey(const ValueKey('org-o2')));
    await tester.pumpAndSettle();
    await flushAsync(tester);

    final lists = r.calls.where((q) => q.url.path.endsWith('/sessions'));
    expect(lists, isNotEmpty);
    expect(lists.every((q) => q.headers['authorization'] == 'Bearer a-o2'),
        isTrue);
    expect(find.text('Org o2'), findsOneWidget);
    expect(find.text('Beta show'), findsOneWidget);
    expect(find.text('Alpha show'), findsNothing);
  });

  testWidgets('"Connect another organization" in the sheet opens pairing',
      (tester) async {
    await _open(tester, orgs: ['o1', 'o2']);
    await tester.tap(find.byKey(_key));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('org-connect-another')));
    await tester.pumpAndSettle();
    expect(find.text('Connect this phone'), findsOneWidget);
  });

  for (final code in ['en', 'he']) {
    testWidgets('long name, text x1.6: bar and sheet do not overflow ($code)',
        (tester) async {
      await _open(tester,
          orgs: ['o1', _longId], locale: Locale(code), textScale: 1.6);
      expect(tester.takeException(), isNull);
      await tester.tap(find.byKey(_key));
      await tester.pumpAndSettle();
      expect(find.byKey(ValueKey('org-$_longId')), findsOneWidget);
      expect(tester.takeException(), isNull);

      await tester.tap(find.byKey(ValueKey('org-$_longId')));
      await tester.pumpAndSettle();
      await flushAsync(tester);
      expect(tester.takeException(), isNull);
      expect(find.byKey(_key), findsOneWidget);
    });
  }

  group('result times are in the venue zone', () {
    Widget host(ScanResult r, String zone) => MaterialApp(
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: Scaffold(
              body: ScanResultView(
                  result: r,
                  onDismiss: () {},
                  autoClose: false,
                  venueTimezone: zone)),
        );

    // 18:00 UTC is 19:00 in Prague in December and 03:00 (next day) in Tokyo;
    // the phone's own zone cannot be both.
    final at = DateTime.utc(2026, 12, 5, 18);

    testWidgets('a refused-doors result shows the opening time in Prague',
        (tester) async {
      await tester.pumpWidget(host(
          ScanResult(
              verdict: ScanVerdict.refused,
              reason: RefusalReason.gateNotOpen,
              opensAt: at),
          'Europe/Prague'));
      expect(find.text('Entrance opens at 19:00'), findsOneWidget);
    });

    testWidgets('another venue zone shows another time', (tester) async {
      await tester.pumpWidget(host(
          ScanResult(
              verdict: ScanVerdict.refused,
              reason: RefusalReason.gateNotOpen,
              opensAt: at),
          'Asia/Tokyo'));
      expect(find.text('Entrance opens at 03:00'), findsOneWidget);
    });

    testWidgets('the time of the first entry is in the venue zone too',
        (tester) async {
      await tester.pumpWidget(host(
          ScanResult(
              verdict: ScanVerdict.refused,
              reason: RefusalReason.alreadyUsed,
              enteredAt: at),
          'Europe/Prague'));
      expect(find.textContaining('19:00'), findsOneWidget);
    });
  });

  testWidgets('a typed code dropped while busy says so and is offered again',
      (tester) async {
    final e = FakeScanEngine();
    final scan = RecordingScan()..hold = Completer<void>();
    await pumpApp(tester,
        device: organizer,
        go: '/session/s1/scan',
        engine: e,
        overrides: [scanRepositoryProvider.overrideWithValue(scan)]);

    // A read already submitted before the button is rebuilt can still
    // overlap manual entry. Reads after the tap are blocked immediately.
    final cam = ean('210000100009');
    e.read(cam, times: 8, at: fixedNow);
    await tester.idle();
    await tester.tap(find.byKey(const ValueKey('manual-entry')));
    await tester.pumpAndSettle();
    expect(scan.codes, [cam], reason: 'the camera read is in flight');
    await tester.enterText(find.byKey(const ValueKey('manual-field')), '777');

    await tester.tap(find.byKey(const ValueKey('manual-submit')));
    await tester.pumpAndSettle();
    expect(scan.codes, [cam], reason: 'the typed code was not submitted');
    expect(find.byKey(const ValueKey('manual-busy')), findsOneWidget);
    expect(find.textContaining('777'), findsOneWidget);

    scan.hold!.complete();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));
    // close the result
    await tester.tap(find.byType(ScanResultView));
    await tester.pumpAndSettle();

    await tester.tap(find.text('Enter again'));
    await tester.pumpAndSettle();
    final field =
        tester.widget<TextField>(find.byKey(const ValueKey('manual-field')));
    expect(field.controller!.text, '777');
    await tester.tap(find.byKey(const ValueKey('manual-submit')));
    await tester.pumpAndSettle();
    expect(scan.codes, [cam, '777']);
  });
}
