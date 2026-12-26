import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_svg/flutter_svg.dart';

import '../../data/providers.dart';
import '../../data/repositories.dart';
import '../../l10n/app_localizations.dart';
import '../common/kept_after_revocation_panel.dart';
import '../common/kept_scans_dialog.dart';
import '../common/organizer_pin_dialog.dart';

class PairingScreen extends ConsumerStatefulWidget {
  const PairingScreen({super.key});

  @override
  ConsumerState<PairingScreen> createState() => _PairingScreenState();
}

class _PairingScreenState extends ConsumerState<PairingScreen> {
  final _controller = TextEditingController();
  final _name = TextEditingController();
  PairError? _error;
  bool _busy = false;
  bool _wipeFailed = false;

  @override
  void initState() {
    super.initState();
    // A link opened at a cold start may have arrived before this screen.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      if (ref.read(deviceProvider.notifier).needsUnpairRecovery) {
        unawaited(_finishUnpair());
      } else {
        _takePending(ref.read(pendingPairCodeProvider));
      }
    });
  }

  @override
  void dispose() {
    _controller.dispose();
    _name.dispose();
    super.dispose();
  }

  /// A code from an opened link: fill it in and exchange it at once.
  void _takePending(String? code) {
    if (code == null) return;
    ref.read(pendingPairCodeProvider.notifier).set(null);
    if (ref.read(deviceProvider.notifier).needsUnpairRecovery) return;
    _controller.text = code;
    if (!_busy) _submit();
  }

  Future<void> _finishUnpair() async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _wipeFailed = false;
    });
    var failed = false;
    try {
      await ref.read(deviceProvider.notifier).unpair();
    } catch (_) {
      failed = true;
    } finally {
      if (mounted) {
        setState(() {
          _busy = false;
          _wipeFailed = failed;
        });
      }
    }
  }

  Future<void> _submit() async {
    if (_controller.text.trim().isEmpty &&
        ref.read(revokedNoticeProvider)?.passEnded == true) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    PairError? err;
    try {
      err = await ref.read(deviceProvider.notifier).pair(_controller.text,
          controllerName: _name.text,
          confirmUnsent: (n) => confirmUnsentScans(context, n),
          confirmKept: (k) => confirmKeptScans(context, k),
          confirmPin: () => confirmOrganizerPin(context, ref));
    } catch (_) {
      err = const PairError(PairFailure.network);
    } finally {
      // On success the router moves on by itself; the button is never left
      // disabled.
      if (mounted) {
        setState(() {
          _busy = false;
          _error = err;
        });
      }
    }
  }

  Future<void> _open(String orgId) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      await selectOrganizationWithPin(context, ref, orgId);
    } catch (_) {
      // stays on this screen
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    if (ref.read(deviceProvider.notifier).needsUnpairRecovery) {
      return Scaffold(
        appBar: AppBar(title: Text(l.settingsUnpair)),
        body: SafeArea(
          child: Center(
            child: SingleChildScrollView(
              padding: const EdgeInsets.all(24),
              child: _busy
                  ? const CircularProgressIndicator()
                  : Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        if (_wipeFailed) ...[
                          Text(l.unpairEraseFailed,
                              textAlign: TextAlign.center),
                          const SizedBox(height: 12),
                        ],
                        FilledButton(
                          onPressed: _finishUnpair,
                          child: Text(l.retry),
                        ),
                      ],
                    ),
            ),
          ),
        ),
      );
    }
    final scheme = Theme.of(context).colorScheme;
    ref.listen(pendingPairCodeProvider, (_, code) => _takePending(code));
    final revoked = ref.watch(revokedNoticeProvider);
    final others = ref.watch(pairedOrganizationsProvider);
    return Scaffold(
      body: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(24),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 480),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(children: [
                    Expanded(
                        child: Align(
                            alignment: AlignmentDirectional.centerStart,
                            child: SvgPicture.asset(
                                'assets/brand/arena-logo.svg',
                                height: 40,
                                colorFilter: ColorFilter.mode(
                                    scheme.primary, BlendMode.srcIn),
                                semanticsLabel: l.appTitle))),
                    const SizedBox(width: 12),
                    PopupMenuButton<String>(
                      key: const ValueKey('pair-language'),
                      tooltip: l.settingsLanguage,
                      enabled: !_busy,
                      initialValue:
                          ref.watch(localeProvider)?.languageCode ?? 'system',
                      itemBuilder: (_) => [
                        PopupMenuItem(
                            value: 'system', child: Text(l.languageSystem)),
                        for (final e in languageNames.entries)
                          PopupMenuItem(value: e.key, child: Text(e.value)),
                      ],
                      onSelected: (v) => ref
                          .read(localeProvider.notifier)
                          .set(v == 'system' ? null : Locale(v)),
                      child: Padding(
                          padding: const EdgeInsets.symmetric(vertical: 12),
                          child: Row(mainAxisSize: MainAxisSize.min, children: [
                            const Icon(Icons.language),
                            const SizedBox(width: 6),
                            Text(Localizations.localeOf(context)
                                .languageCode
                                .toUpperCase()),
                            const Icon(Icons.arrow_drop_down),
                          ])),
                    ),
                  ]),
                  const SizedBox(height: 24),
                  Text(
                      revoked?.passEnded == true
                          ? l.passClosedTitle
                          : l.pairTitle,
                      style: Theme.of(context).textTheme.headlineSmall),
                  const SizedBox(height: 8),
                  if (revoked?.passEnded != true) Text(l.pairSubtitle),
                  if (revoked != null) ...[
                    const SizedBox(height: 16),
                    Text(
                        revoked.passEnded
                            ? l.passClosedBody
                            : revoked.orgName.trim().isEmpty
                                ? l.pairRevoked
                                : l.pairRevokedBy(revoked.orgName),
                        style: TextStyle(color: scheme.error)),
                  ],
                  const KeptAfterRevocationPanel(),
                  if (others.isNotEmpty) ...[
                    const SizedBox(height: 16),
                    Text(l.pairOtherOrgsTitle),
                    const SizedBox(height: 8),
                    for (final o in others)
                      Padding(
                        padding: const EdgeInsets.only(bottom: 8),
                        child: OutlinedButton(
                          key: ValueKey('open-org-${o.id}'),
                          onPressed: _busy ? null : () => _open(o.id),
                          child: Text(l.pairOpenOrg(
                              o.name.trim().isEmpty ? o.id : o.name)),
                        ),
                      ),
                  ],
                  const SizedBox(height: 24),
                  TextField(
                    controller: _controller,
                    onChanged: revoked?.passEnded == true
                        ? (_) => setState(() => _error = null)
                        : null,
                    autocorrect: false,
                    textInputAction: TextInputAction.next,
                    decoration: InputDecoration(
                      labelText: l.pairFieldLabel,
                      errorText:
                          _error == null ? null : pairErrorText(l, _error!),
                      errorMaxLines: 6,
                    ),
                  ),
                  const SizedBox(height: 12),
                  TextField(
                    controller: _name,
                    maxLength: 80,
                    textInputAction: TextInputAction.done,
                    onSubmitted: (_) => _submit(),
                    decoration:
                        InputDecoration(labelText: l.pairControllerNameLabel),
                  ),
                  const SizedBox(height: 16),
                  FilledButton(
                    onPressed: _busy ||
                            (revoked?.passEnded == true &&
                                _controller.text.trim().isEmpty)
                        ? null
                        : _submit,
                    child: Padding(
                      padding: const EdgeInsets.symmetric(vertical: 8),
                      child: Text(l.pairButton),
                    ),
                  ),
                  if (ref.watch(demoModeProvider)) ...[
                    const SizedBox(height: 24),
                    Text(l.pairDemoHint,
                        style: Theme.of(context).textTheme.bodySmall),
                  ],
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// The sentence for each way a pairing can fail.
String pairErrorText(AppLocalizations l, PairError e) {
  switch (e.failure) {
    case PairFailure.invalid:
      return l.pairErrorInvalid;
    case PairFailure.codeNotFound:
      return l.pairErrorCodeNotFound;
    case PairFailure.passFull:
      return l.pairErrorPassFull;
    case PairFailure.tooManyAttempts:
      final s = e.retryAfter?.inSeconds;
      return s == null || s <= 0
          ? l.pairErrorTooMany
          : l.pairErrorTooManyWait(s);
    case PairFailure.network:
      return l.pairErrorNetwork;
    case PairFailure.pinRequired:
      return l.organizerPinRequired;
    case PairFailure.storagePending:
      return l.pairErrorStoragePending;
    case PairFailure.badResponse:
      return l.pairErrorBadResponse;
    case PairFailure.unsentKept:
      return l.pairErrorUnsentKept;
  }
}

/// "N scans were not sent. Continue?" before a new device of an organization
/// this phone already holds erases the old one's scans. True only on "yes".
Future<bool> confirmUnsentScans(BuildContext context, int count) async {
  if (!context.mounted) return false;
  final l = AppLocalizations.of(context);
  final ok = await showDialog<bool>(
    context: context,
    builder: (ctx) => AlertDialog(
      key: const ValueKey('repair-unsent'),
      title: Text(l.leaveQueueTitle),
      content: Text(l.repairUnsentBody(count)),
      actions: [
        TextButton(
            key: const ValueKey('repair-keep'),
            onPressed: () => Navigator.pop(ctx, false),
            child: Text(l.cancel)),
        TextButton(
            key: const ValueKey('repair-anyway'),
            onPressed: () => Navigator.pop(ctx, true),
            child: Text(l.keptContinue)),
      ],
    ),
  );
  return ok == true;
}
