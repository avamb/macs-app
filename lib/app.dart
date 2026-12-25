import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'api/pair_code.dart';
import 'data/providers.dart';
import 'features/common/organizer_pin_dialog.dart';
import 'features/pairing/pairing_screen.dart';
import 'l10n/app_localizations.dart';
import 'router.dart';
import 'theme/app_theme.dart';

final _messengerKey = GlobalKey<ScaffoldMessengerState>();

class ArenaApp extends ConsumerStatefulWidget {
  const ArenaApp({super.key});

  @override
  ConsumerState<ArenaApp> createState() => _ArenaAppState();
}

class _ArenaAppState extends ConsumerState<ArenaApp> {
  StreamSubscription<Uri>? _links;
  String? _inFlightCode;

  @override
  void initState() {
    super.initState();
    _links = ref.read(incomingLinksProvider).listen(_onLink);
  }

  @override
  void dispose() {
    _links?.cancel();
    super.dispose();
  }

  /// `https://<API host>/scan/pair#CODE`, cold or warm start. Never throws.
  Future<void> _onLink(Uri uri) async {
    try {
      await _handleLink(uri);
    } catch (_) {
      // a link must never crash the app
    }
  }

  Future<void> _handleLink(Uri uri) async {
    // Only the https link of this build's API host with a well-formed code;
    // anything else (another host, the old arenasoldout:// scheme) is ignored.
    final code = pairCodeFromUri(uri);
    if (code == null) return;
    final ctl = ref.read(deviceProvider.notifier);
    if (ctl.needsUnpairRecovery || ctl.bindingChangePending) return;
    // The same link can be delivered twice (initial link and stream). Only a
    // SUCCESS is remembered, so opening it again after a failure retries.
    if (code == ctl.lastPairedCode || _inFlightCode != null) return;
    if (ref.read(deviceProvider) == null) {
      // The pairing screen fills the code in and starts the exchange.
      ref.read(pendingPairCodeProvider.notifier).set(code);
      return;
    }
    // A pairing dialog must never replace the organization behind an active
    // scanner or a guest list, even if a modal is covering that route.
    bool inSession() => ref
        .read(routerProvider)
        .routerDelegate
        .currentConfiguration
        .uri
        .path
        .startsWith('/session/');
    if (inSession()) {
      final ctx = _messengerKey.currentContext;
      if (ctx != null)
        _messengerKey.currentState?.showSnackBar(
            SnackBar(content: Text(AppLocalizations.of(ctx).pairAfterScan)));
      return;
    }
    // Already paired: never exchange on its own, ask first.
    _inFlightCode = code;
    try {
      final ctx =
          ref.read(routerProvider).routerDelegate.navigatorKey.currentContext;
      if (ctx == null || !ctx.mounted) return;
      final name = await showDialog<String>(
          context: ctx, builder: (_) => const AnotherOrganizationDialog());
      if (name == null || inSession()) return;
      final err = await ctl.pair(code,
          controllerName: name,
          confirmPin: () => confirmOrganizerPin(ctx, ref));
      final mctx = _messengerKey.currentContext;
      if (err != null && mctx != null && mctx.mounted) {
        _messengerKey.currentState?.showSnackBar(SnackBar(
            content: Text(pairErrorText(AppLocalizations.of(mctx), err))));
      }
    } finally {
      _inFlightCode = null;
    }
  }

  @override
  Widget build(BuildContext context) {
    // The queues go up with no scan screen open, while the phone is paired.
    ref.watch(offlineUploaderProvider);
    return MaterialApp.router(
      debugShowCheckedModeBanner: false,
      scaffoldMessengerKey: _messengerKey,
      onGenerateTitle: (c) => AppLocalizations.of(c).appTitle,
      theme: AppTheme.light(),
      darkTheme: AppTheme.dark(),
      themeMode: ref.watch(themeModeProvider),
      locale: ref.watch(localeProvider),
      localizationsDelegates: const [
        AppLocalizations.delegate,
        GlobalMaterialLocalizations.delegate,
        GlobalWidgetsLocalizations.delegate,
        GlobalCupertinoLocalizations.delegate,
      ],
      supportedLocales: AppLocalizations.supportedLocales,
      routerConfig: ref.watch(routerProvider),
    );
  }
}

/// "Connect another organization?" for a link opened on a phone that is
/// already paired. Answers the controller's name ("" for none), or null when
/// the person cancels.
class AnotherOrganizationDialog extends StatefulWidget {
  const AnotherOrganizationDialog({super.key});

  @override
  State<AnotherOrganizationDialog> createState() =>
      _AnotherOrganizationDialogState();
}

class _AnotherOrganizationDialogState extends State<AnotherOrganizationDialog> {
  final _name = TextEditingController();

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  void _complete([String? name]) {
    final route = ModalRoute.of(context);
    if (route?.isCurrent == true) route!.navigator?.pop(name);
  }

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    return AlertDialog(
      title: Text(l.pairAnotherTitle),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(l.pairAnotherBody),
          const SizedBox(height: 12),
          TextField(
            key: const ValueKey('another-org-name'),
            controller: _name,
            maxLength: 80,
            decoration: InputDecoration(labelText: l.pairControllerNameLabel),
          ),
        ],
      ),
      actions: [
        TextButton(
          onPressed: _complete,
          child: Text(l.cancel),
        ),
        FilledButton(
          key: const ValueKey('another-org-confirm'),
          onPressed: () => _complete(_name.text.trim()),
          child: Text(l.pairAnotherConfirm),
        ),
      ],
    );
  }
}
