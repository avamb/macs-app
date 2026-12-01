import 'dart:math' as math;

import 'package:arenasoldout_macs/data/providers.dart';
import 'package:arenasoldout_macs/diagnostics/diag_log.dart';
import 'package:arenasoldout_macs/diagnostics/support_actions.dart';
import 'package:arenasoldout_macs/data/repositories.dart';
import 'package:arenasoldout_macs/domain/models.dart';
import 'package:arenasoldout_macs/features/common/error_view.dart';
import 'package:arenasoldout_macs/features/scan/scan_result_view.dart';
import 'package:arenasoldout_macs/theme/app_theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'helpers.dart';

class _FakeSupport implements SupportActions {
  final shared = <String>[];
  final mails = <({String to, String subject, String body})>[];
  bool shareOk = true;
  bool mailOk = true;

  @override
  Future<bool> shareLog({
    required String text,
    required String subject,
    Rect? origin,
  }) async {
    shared.add(text);
    return shareOk;
  }

  @override
  Future<bool> openMail(
      {required String to,
      required String subject,
      required String body}) async {
    mails.add((to: to, subject: subject, body: body));
    return mailOk;
  }
}

double _luminance(Color c) {
  double ch(double v) =>
      v <= 0.03928 ? v / 12.92 : math.pow((v + 0.055) / 1.055, 2.4).toDouble();
  return 0.2126 * ch(c.r) + 0.7152 * ch(c.g) + 0.0722 * ch(c.b);
}

double _contrast(Color a, Color b) {
  final la = _luminance(a), lb = _luminance(b);
  return (math.max(la, lb) + 0.05) / (math.min(la, lb) + 0.05);
}

void main() {
  group('redaction', () {
    test('tokens, codes, names, e-mails, phones and query strings never stay',
        () {
      const secrets = [
        'eyJhbGciOiJIUzI1NiJ9.eyJzdWIiOiIxMjMifQ.c2lnbmF0dXJl',
        'AbCdEf0123456789AbCdEf0123456789xyz',
        '4006381333931',
        'K7M2-9QXH',
        'K7M29QXH',
        'anna.smith@example.com',
        '+34 600 123 456',
        'Anna Smith',
        '3f2b8c1e-9d4a-4e0b-8a6f-0c1d2e3f4a5b',
        'secretvalue99',
      ];
      final lines = [
        'Authorization: Bearer ${secrets[0]}',
        'refresh_token=${secrets[1]}',
        'GET https://api.arenasoldout.com/v1/scanner-app/sessions?code=${secrets[2]}&t=${secrets[1]} 200',
        'code: ${secrets[3]}',
        'typed ${secrets[4]}',
        'mail ${secrets[5]}',
        'call ${secrets[6]}',
        'guest: "${secrets[7]}"',
        'name=${secrets[7].split(' ').first}',
        'session ${secrets[8]}',
        'pair link https://api.arenasoldout.com/scan/pair#${secrets[4]}',
        'password=${secrets[9]}',
      ];
      final log = DiagLog();
      for (final l in lines) {
        log.add('test', l);
      }
      final out = log.export(deviceInfo: 'android 14; ${secrets[5]}');
      for (final s in [
        secrets[0],
        secrets[1],
        secrets[2],
        secrets[3],
        secrets[4],
        secrets[5],
        secrets[6],
        '${secrets[7]}',
        secrets[8],
        secrets[9],
        'Anna',
        '?code=',
        'code=4006',
        '&t=',
      ]) {
        expect(out.contains(s), isFalse, reason: 'leaked: $s\n$out');
      }
      // the useful parts stay
      expect(out,
          contains('https://api.arenasoldout.com/v1/scanner-app/sessions'));
      expect(out, contains('app: $kAppVersion'));
    });

    test('a route keeps its shape and loses its ids and query', () {
      expect(
          safePath('/v1/scanner-app/sessions/anna-smith/changes?cursor=abc123'),
          '/v1/scanner-app/sessions/:id/changes');
      expect(safePath('/v1/scanner-app/sessions/4006381333931'),
          '/v1/scanner-app/sessions/:id');
      expect(safePath('/v1/scanner-app/device'), '/v1/scanner-app/device');
      expect(safePath('/v1/scanner-app/private/anna-smith'), '/[unknown]');
    });

    test('an http line carries route, status, time and the error code only',
        () {
      final log = DiagLog();
      log.http('POST', '/v1/scanner-app/scans?x=SECRET99', 403,
          const Duration(milliseconds: 87),
          errorCode: 'scanner_app.pass_closed');
      log.http('GET', '/v1/scanner-app/me', null, const Duration(seconds: 1));
      expect(
          log.lines[0],
          endsWith(
              '[http] POST /v1/scanner-app/scans 403 87ms err=scanner_app.pass_closed'));
      expect(log.lines[1], endsWith('GET /v1/scanner-app/me no-answer 1000ms'));
    });

    test('an unrecognised error code from the API is omitted', () {
      final log = DiagLog();
      log.http('GET', '/v1/scanner-app/sessions/anna-smith', 400,
          const Duration(milliseconds: 87),
          errorCode: 'scanner_app.anna.smith');

      expect(log.lines.single,
          endsWith('[http] GET /v1/scanner-app/sessions/:id 400 87ms'));
    });

    test('the buffer keeps the last 500 lines', () {
      final log = DiagLog();
      for (var i = 0; i < 620; i++) {
        log.add('nav', 'screen $i');
      }
      expect(log.length, 500);
      expect(log.lines.first, contains('screen 120'));
      expect(log.lines.last, contains('screen 619'));
    });

    test('an error is logged by type without its arbitrary text', () {
      final log = DiagLog();
      log.error('screen', Exception('Could not parse ticket for Anna Smith'));
      expect(log.lines.single, contains('_Exception'));
      expect(log.lines.single, isNot(contains('Anna Smith')));
      expect(log.lines.single, isNot(contains('ticket')));
    });
  });

  testWidgets('navigation logs route templates and hides unknown paths',
      (tester) async {
    final log = DiagLog.instance;
    log.clear();
    addTearDown(log.clear);
    final c = await pumpApp(tester);
    final router = routerOf(c);

    router.go('/session/anna-smith/scan?code=ticket-code');
    await tester.pumpAndSettle();
    router.go('/private/jane-smith');
    await tester.pumpAndSettle();

    final exported = log.export();
    expect(exported, contains('[nav] /session/:id/scan'));
    expect(exported, contains('[nav] /[unknown]'));
    expect(exported, isNot(contains('anna-smith')));
    expect(exported, isNot(contains('jane-smith')));
    expect(exported, isNot(contains('ticket-code')));
  });

  group('contrast (AA)', () {
    test('the three verdict screens read at 4.5:1 or better', () {
      for (final v in ScanVerdict.values) {
        final (bg, fg, _) = ScanResultView.styleFor(v);
        expect(_contrast(bg, fg), greaterThanOrEqualTo(4.5), reason: '$v');
      }
    });

    test('the verdicts stay apart from each other and from the dark page', () {
      final colours = [
        for (final v in ScanVerdict.values) ScanResultView.styleFor(v).$1
      ];
      for (var i = 0; i < colours.length; i++) {
        for (var j = i + 1; j < colours.length; j++) {
          // different hue, not just a different shade
          expect(colours[i], isNot(colours[j]));
        }
        expect(_contrast(colours[i], Tokens.darkBg), greaterThan(2.0));
      }
      // every verdict also has its own icon (colour is never the only signal)
      final icons = {
        for (final v in ScanVerdict.values) ScanResultView.styleFor(v).$3
      };
      expect(icons.length, ScanVerdict.values.length);
    });

    test('text and the accent read at 4.5:1 in both themes', () {
      for (final t in [AppTheme.light(), AppTheme.dark()]) {
        final s = t.colorScheme;
        expect(_contrast(s.onSurface, s.surface), greaterThanOrEqualTo(4.5));
        expect(_contrast(s.onSurfaceVariant, s.surface),
            greaterThanOrEqualTo(4.5));
        expect(_contrast(s.onPrimary, s.primary), greaterThanOrEqualTo(4.5));
        expect(_contrast(s.onError, s.error), greaterThanOrEqualTo(4.5));
      }
    });
  });

  group('theme choice', () {
    testWidgets('follows the system, then the person picks dark',
        (tester) async {
      final c =
          await pumpApp(tester, device: organizer, go: '/settings', demo: true);
      MaterialApp app() => tester.widget<MaterialApp>(find.byType(MaterialApp));
      expect(app().themeMode, ThemeMode.system);
      expect(c.read(themeModeProvider), ThemeMode.system);

      await tester.tap(find.byKey(const ValueKey('theme-mode')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Dark').last);
      await tester.pumpAndSettle();
      expect(app().themeMode, ThemeMode.dark);
      expect(Theme.of(tester.element(find.byType(Scaffold).first)).brightness,
          Brightness.dark);
    });

    testWidgets('a saved choice is read back', (tester) async {
      final store = MemoryThemeModeStore()..value = ThemeMode.light;
      final c = await pumpApp(tester,
          device: organizer,
          demo: true,
          overrides: [themeModeStoreProvider.overrideWithValue(store)]);
      expect(c.read(themeModeProvider), ThemeMode.light);
      c.read(themeModeProvider.notifier).set(ThemeMode.dark);
      await tester.pump();
      expect(store.value, ThemeMode.dark);
    });
  });

  group('send log and write to support', () {
    testWidgets('Settings shares the log, without anything personal',
        (tester) async {
      final fake = _FakeSupport();
      DiagLog.instance.clear();
      DiagLog.instance.add('test', 'guest: "Anna Smith" code=K7M29QXH');
      await pumpApp(tester,
          device: organizer,
          go: '/settings',
          demo: true,
          overrides: [supportActionsProvider.overrideWithValue(fake)]);
      final b = find.byKey(const ValueKey('send-log'));
      await tester.scrollUntilVisible(b, 200);
      expect(tester.getSize(b).height, greaterThanOrEqualTo(48));
      await tester.tap(b);
      await tester.pumpAndSettle();
      expect(fake.shared, hasLength(1));
      final text = fake.shared.single;
      expect(text, contains('app: $kAppVersion'));
      expect(text, contains('screen 360x740'));
      expect(text, isNot(contains('Anna')));
      expect(text, isNot(contains('K7M29QXH')));
      expect(text, contains('[nav]'));
    });

    testWidgets('a share that cannot open says so', (tester) async {
      final fake = _FakeSupport()..shareOk = false;
      await pumpApp(tester,
          device: organizer,
          go: '/settings',
          demo: true,
          overrides: [supportActionsProvider.overrideWithValue(fake)]);
      final b = find.byKey(const ValueKey('send-log'));
      await tester.scrollUntilVisible(b, 200);
      await tester.tap(b);
      await tester.pumpAndSettle();
      expect(find.text('Could not open the share menu.'), findsOneWidget);
    });

    testWidgets('no support address set: a sentence, no mail', (tester) async {
      final fake = _FakeSupport();
      await pumpApp(tester,
          device: organizer,
          go: '/settings',
          demo: true,
          overrides: [
            supportActionsProvider.overrideWithValue(fake),
            supportEmailProvider.overrideWithValue(''),
          ]);
      final b = find.byKey(const ValueKey('write-support'));
      await tester.scrollUntilVisible(b, 200);
      await tester.tap(b);
      await tester.pumpAndSettle();
      expect(fake.mails, isEmpty);
      expect(find.textContaining('support address is not set'), findsOneWidget);
    });

    testWidgets('the mail has the version and the device in the body',
        (tester) async {
      final fake = _FakeSupport();
      await pumpApp(tester,
          device: organizer,
          go: '/settings',
          demo: true,
          overrides: [
            supportActionsProvider.overrideWithValue(fake),
            supportEmailProvider.overrideWithValue('help@example.test'),
          ]);
      final b = find.byKey(const ValueKey('write-support'));
      await tester.scrollUntilVisible(b, 200);
      await tester.tap(b);
      await tester.pumpAndSettle();
      expect(fake.mails, hasLength(1));
      expect(fake.mails.single.to, 'help@example.test');
      expect(fake.mails.single.body, contains('App: $kAppVersion'));
      expect(fake.mails.single.body, contains('Device: '));
    });

    test('the mailto link encodes spaces as %20', () {
      final u = mailtoUri(to: 'a@b.test', subject: 'Hi there', body: 'x y\nz');
      expect(
          u.toString(), 'mailto:a%40b.test?subject=Hi%20there&body=x%20y%0Az');
    });

    testWidgets('the error screen has both buttons, and logs the error',
        (tester) async {
      final fake = _FakeSupport();
      DiagLog.instance.clear();
      await pumpApp(tester, device: organizer, overrides: [
        sessionsRepositoryProvider.overrideWithValue(_Failing()),
        supportActionsProvider.overrideWithValue(fake),
      ]);
      expect(find.byType(ErrorView), findsOneWidget);
      expect(find.byKey(const ValueKey('write-support')), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('send-log')));
      await tester.pumpAndSettle();
      expect(fake.shared.single, contains('[error] screen'));
    });
  });

  // Tablet in any orientation, a phone on its side, dark and light.
  const sizes = <String, Size>{
    'tablet landscape 1280x800': Size(1280, 800),
    'tablet portrait 800x1280': Size(800, 1280),
    'phone landscape 740x360': Size(740, 360),
  };
  const screens = <String, String>{
    'sessions': '/sessions',
    'scan': '/session/s1/scan',
    'guests': '/session/s1/guests',
    'summary': '/session/s1/summary',
    'conflicts': '/session/s1/conflicts',
    'controllers': '/controllers',
    'settings': '/settings',
  };
  for (final s in sizes.entries) {
    for (final e in screens.entries) {
      for (final dark in [false, true]) {
        testWidgets(
            '${e.key} on ${s.key} ${dark ? 'dark' : 'light'} without overflow',
            (tester) async {
          final c = await pumpApp(tester,
              device: organizer, demo: true, size: s.value);
          if (dark) {
            c.read(themeModeProvider.notifier).set(ThemeMode.dark);
          }
          await tester.pumpAndSettle();
          routerOf(c).go(e.value);
          await tester.pumpAndSettle();
          expect(tester.takeException(), isNull);
        });
      }
    }

    testWidgets('scan results on ${s.key} without overflow', (tester) async {
      await pumpApp(tester,
          device: organizer, demo: true, size: s.value, go: '/session/s1/scan');
      for (final k in ['unknown', 'valid', 'refunded']) {
        final b = find.byKey(ValueKey('demo-$k'));
        await tester.ensureVisible(b);
        await tester.tap(b);
        await tester.pump(const Duration(milliseconds: 100));
        await tester.pump(const Duration(milliseconds: 100));
        expect(tester.takeException(), isNull, reason: k);
        await tester.tap(find.byType(ScanResultView));
        await tester.pumpAndSettle();
      }
    });
  }

  testWidgets('landscape scan screen moves the controls to a side panel',
      (tester) async {
    await pumpApp(tester,
        device: organizer,
        demo: true,
        size: const Size(1280, 800),
        go: '/session/s1/scan');
    expect(find.byKey(const ValueKey('scan-side-panel')), findsOneWidget);
    expect(find.byKey(const ValueKey('manual-entry')), findsOneWidget);
    final panel = tester.getRect(find.byKey(const ValueKey('scan-side-panel')));
    expect(panel.width, lessThanOrEqualTo(420));
    final manual = tester.getSize(find.byKey(const ValueKey('manual-entry')));
    expect(manual.height, greaterThanOrEqualTo(48));
  });

  for (final dark in [false, true]) {
    testWidgets(
        'landscape scan preview stays outside the side panel in ${dark ? 'dark' : 'light'} mode',
        (tester) async {
      final c = await pumpApp(tester,
          device: organizer,
          demo: true,
          size: const Size(568, 320),
          go: '/session/s1/scan');
      if (dark) c.read(themeModeProvider.notifier).set(ThemeMode.dark);
      await tester.pumpAndSettle();

      final preview =
          tester.getRect(find.byKey(const ValueKey('fake-preview')));
      final panel =
          tester.getRect(find.byKey(const ValueKey('scan-side-panel')));
      expect(preview.right, lessThanOrEqualTo(panel.left));
      expect(preview.height, panel.height);
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('portrait scan screen keeps the column', (tester) async {
    await pumpApp(tester,
        device: organizer, demo: true, go: '/session/s1/scan');
    expect(find.byKey(const ValueKey('scan-side-panel')), findsNothing);
  });
}

class _Failing implements SessionsRepository {
  @override
  Future<List<EventSession>> list() async => throw Exception('boom');
  @override
  Future<EventSession?> byId(String id) async => null;
  @override
  Future<SessionSummary> summary(String sessionId) =>
      throw UnimplementedError();
}
