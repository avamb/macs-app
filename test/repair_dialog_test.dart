import 'package:arenasoldout_macs/api/api_client.dart';
import 'package:arenasoldout_macs/api/token_store.dart';
import 'package:arenasoldout_macs/data/api_repositories.dart';
import 'package:arenasoldout_macs/data/providers.dart';
import 'package:arenasoldout_macs/data/repositories.dart';
import 'package:arenasoldout_macs/domain/models.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import 'helpers.dart';

/// Pairing an organization this phone already holds, with scans of it that
/// could not be sent: the repository asks through [confirmUnsent].
class _RepairDevice extends ApiDeviceRepository {
  _RepairDevice(super.client, this.left) : super(platform: 'other');
  final int left;
  final answers = <bool>[];

  @override
  Future<DeviceInfo?> pairConfirming(String linkOrCode,
      {String? controllerName,
      Future<bool> Function(int unsent)? confirmUnsent,
      Future<bool> Function(KeptScans kept)? confirmKept,
      bool Function()? canPair}) async {
    final ok = await confirmUnsent!(left);
    answers.add(ok);
    if (!ok) throw const PairException(PairFailure.unsentKept);
    return null;
  }
}

ApiClient _client() => ApiClient(
      baseUrl: 'https://api.test',
      http: MockClient((_) async => http.Response('', 404)),
      store: MemoryTokenStore(),
    );

Future<_RepairDevice> _start(WidgetTester tester) async {
  final d = _RepairDevice(_client(), 3);
  await pumpApp(tester,
      overrides: [deviceRepositoryProvider.overrideWithValue(d)]);
  await tester.enterText(find.byType(TextField).first, 'ABCDEFGH');
  await tester.tap(find.byType(FilledButton));
  await tester.pumpAndSettle();
  return d;
}

void main() {
  testWidgets(
      're-pairing with scans left asks with the count; "no" keeps '
      'them and says why', (tester) async {
    final d = await _start(tester);
    expect(find.byKey(const ValueKey('repair-unsent')), findsOneWidget);
    expect(
        find.text('3 scans of this organization were not sent. Connect '
            'anyway? They will be lost.'),
        findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('repair-keep')));
    await tester.pumpAndSettle();
    expect(d.answers, [false]);
    expect(find.textContaining('still has scans of this organization'),
        findsOneWidget);
  });

  testWidgets('"yes" goes on with the pairing', (tester) async {
    final d = await _start(tester);
    await tester.tap(find.byKey(const ValueKey('repair-anyway')));
    await tester.pumpAndSettle();
    expect(d.answers, [true]);
  });
}
