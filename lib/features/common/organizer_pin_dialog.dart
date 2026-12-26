import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../api/api_client.dart';
import '../../data/providers.dart';
import '../../l10n/app_localizations.dart';
import '../../security/organizer_pin.dart';

class _PinDialogs {
  bool active = false;
}

final _pinDialogs = Provider<_PinDialogs>((ref) => _PinDialogs());

Future<void> selectOrganizationWithPin(
    BuildContext context, WidgetRef ref, String organization) async {
  final navigator = Navigator.of(context, rootNavigator: true);
  final l = AppLocalizations.of(context);
  DialogRoute<void>? overlay;

  void showProgress() {
    if (!context.mounted) return;
    final route = DialogRoute<void>(
      context: context,
      barrierDismissible: false,
      builder: (_) => PopScope(
        canPop: false,
        child: AlertDialog(
          key: const ValueKey('organization-selection-pending'),
          scrollable: true,
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const CircularProgressIndicator(),
              const SizedBox(height: 16),
              Text(l.organizationSelectionPending),
            ],
          ),
        ),
      ),
    );
    overlay = route;
    unawaited(navigator.push(route));
  }

  var failed = false;
  var refreshUncertain = false;
  try {
    await ref.read(deviceProvider.notifier).selectOrganization(organization,
        confirmPin: () => confirmOrganizerPin(context, ref),
        onAuthorized: showProgress);
  } on SelectionPublicationPending catch (pending) {
    failed = !await pending.completion;
  } on RecoveryRefreshUncertain {
    refreshUncertain = true;
  } catch (_) {
    failed = true;
  } finally {
    if (overlay case final route? when route.isActive && navigator.mounted) {
      navigator.removeRoute(route);
    }
  }
  if (!context.mounted) return;
  if (refreshUncertain) {
    await showDialog<void>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        scrollable: true,
        content: Text(l.organizationRefreshUncertain),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(),
            child: Text(MaterialLocalizations.of(dialogContext).okButtonLabel),
          ),
        ],
      ),
    );
  } else if (failed) {
    ScaffoldMessenger.maybeOf(context)
        ?.showSnackBar(SnackBar(content: Text(l.organizationSelectionFailed)));
  }
}

/// True only when the PIN was entered and verified. With [allowForgot] the
/// dialog has "Forgot PIN": it explains that the organizer revokes this
/// phone in the bot, and never lets anything past the PIN.
Future<bool> confirmOrganizerPin(BuildContext context, WidgetRef ref,
    {bool allowForgot = false}) async {
  if (!context.mounted) return false;
  final dialogs = ref.read(_pinDialogs);
  if (dialogs.active) return false;
  final pin = ref.read(organizerPinProvider);
  dialogs.active = true;
  try {
    return await showDialog<bool>(
          context: context,
          barrierDismissible: false,
          builder: (_) => _PinDialog(pin: pin, allowForgot: allowForgot),
        ) ==
        true;
  } finally {
    dialogs.active = false;
  }
}

Future<void> showOrganizerPinSettings(
    BuildContext context, WidgetRef ref) async {
  final pin = ref.read(organizerPinProvider);
  final device = ref.read(deviceProvider.notifier);
  final dialogs = ref.read(_pinDialogs);
  if (dialogs.active) return;
  dialogs.active = true;
  try {
    final configured = await pin.isConfigured();
    if (!context.mounted) return;
    await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (_) => _PinDialog(
        pin: pin,
        setPin: (value, current) =>
            device.setOrganizerPin(value, current: current),
        configured: configured,
      ),
    );
  } catch (_) {
    if (!context.mounted) return;
    ScaffoldMessenger.maybeOf(context)?.showSnackBar(SnackBar(
        content: Text(AppLocalizations.of(context).organizerPinUnavailable)));
  } finally {
    dialogs.active = false;
  }
}

class _PinDialog extends StatefulWidget {
  const _PinDialog({
    required this.pin,
    this.allowForgot = false,
    this.setPin,
    this.configured = false,
  });

  final OrganizerPin pin;
  final bool allowForgot;
  final Future<bool> Function(String, String?)? setPin;
  final bool configured;

  @override
  State<_PinDialog> createState() => _PinDialogState();
}

class _PinDialogState extends State<_PinDialog> {
  final _current = TextEditingController();
  final _new = TextEditingController();
  final _repeat = TextEditingController();
  String? _error;
  bool _busy = false;
  bool _forgotHelp = false;

  @override
  void dispose() {
    _current.dispose();
    _new.dispose();
    _repeat.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    if (_busy) return;
    final route = ModalRoute.of(context);
    if (route?.isCurrent != true) return;
    final l = AppLocalizations.of(context);
    final setPin = widget.setPin;
    final needsCurrent = setPin == null || widget.configured;
    if ((needsCurrent && !OrganizerPin.valid(_current.text)) ||
        (setPin != null && !OrganizerPin.valid(_new.text))) {
      setState(() => _error = l.organizerPinSixDigits);
      return;
    }
    if (setPin != null && _new.text != _repeat.text) {
      setState(() => _error = l.organizerPinMismatch);
      return;
    }
    setState(() {
      _error = null;
      _busy = true;
    });
    final current = needsCurrent ? _current.text : null;
    final next = _new.text;
    String? error;
    try {
      if (setPin != null) {
        if (!await setPin(next, current)) error = l.organizerPinWrong;
      } else {
        final result = await widget.pin.verify(current!);
        error = switch (result) {
          PinResult.verified => null,
          PinResult.incorrect => l.organizerPinWrong,
          PinResult.locked => l.organizerPinLocked,
        };
      }
    } catch (_) {
      error = l.organizerPinUnavailable;
    }
    if (!mounted) return;
    if (route?.isCurrent != true) {
      if (route?.isActive == true) route!.navigator?.removeRoute(route, false);
      return;
    }
    setState(() {
      _busy = false;
      _error = error;
    });
    if (error == null) {
      route!.navigator?.pop(true);
    } else {
      _current.clear();
    }
  }

  void _complete(bool result) {
    final route = ModalRoute.of(context);
    if (route?.isCurrent == true) route!.navigator?.pop(result);
  }

  Widget _field(String key, String label, TextEditingController controller,
      {bool autofocus = false}) {
    return TextField(
      key: ValueKey(key),
      controller: controller,
      obscureText: true,
      enabled: !_busy,
      autofocus: autofocus,
      keyboardType: TextInputType.number,
      enableSuggestions: false,
      enableInteractiveSelection: false,
      autocorrect: false,
      inputFormatters: [
        FilteringTextInputFormatter.digitsOnly,
        LengthLimitingTextInputFormatter(OrganizerPin.length),
      ],
      decoration: InputDecoration(labelText: label),
    );
  }

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    final setup = widget.setPin != null;
    final dialog = AlertDialog(
      key: const ValueKey('organizer-pin-dialog'),
      scrollable: true,
      title: Text(l.organizerPinTitle),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(setup ? l.organizerPinSixDigits : l.organizerPinPrompt),
          if (!setup || widget.configured)
            _field('organizer-pin-current', l.organizerPinCurrent, _current,
                autofocus: true),
          if (setup) ...[
            _field('organizer-pin-new', l.organizerPinNew, _new,
                autofocus: !widget.configured),
            _field('organizer-pin-repeat', l.organizerPinRepeat, _repeat),
          ],
          if (_error case final error?)
            Semantics(
              liveRegion: true,
              child: Text(error,
                  style: TextStyle(color: Theme.of(context).colorScheme.error)),
            ),
          if (_forgotHelp) ...[
            const SizedBox(height: 12),
            Semantics(
              liveRegion: true,
              child: Text(l.organizerPinForgotHelp,
                  key: const ValueKey('organizer-pin-forgot-help')),
            ),
          ],
        ],
      ),
      actions: [
        // Forgetting the PIN opens nothing: only the organizer can take
        // this phone off by revoking it in the bot.
        if (widget.allowForgot && !_forgotHelp)
          TextButton(
            key: const ValueKey('organizer-pin-forgot'),
            onPressed: _busy ? null : () => setState(() => _forgotHelp = true),
            child: Text(l.organizerPinForgot),
          ),
        TextButton(
          onPressed: _busy ? null : () => _complete(false),
          child: Text(l.cancel),
        ),
        FilledButton(
          key: const ValueKey('organizer-pin-submit'),
          onPressed: _busy ? null : _submit,
          child: Text(l.keptContinue),
        ),
      ],
    );
    return PopScope(canPop: !_busy, child: dialog);
  }
}
