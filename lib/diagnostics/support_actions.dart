/// "Send log" and "Write to support" (spec 69, MA-27): the OS share sheet and
/// the mail app, behind one small interface so tests never open either.
library;

import 'dart:convert';
import 'dart:io' show Platform;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:share_plus/share_plus.dart';
import 'package:url_launcher/url_launcher.dart';

import '../l10n/app_localizations.dart';
import 'diag_log.dart';

abstract class SupportActions {
  /// Hands [text] to the OS share sheet as a text file. False when it could
  /// not be shown.
  Future<bool> shareLog({
    required String text,
    required String fileName,
    required String subject,
    Rect? origin,
  });

  /// Opens the mail app on a new message. False when no app took it.
  Future<bool> openMail({
    required String to,
    required String subject,
    required String body,
  });
}

class PlatformSupportActions implements SupportActions {
  const PlatformSupportActions();

  @override
  Future<bool> shareLog({
    required String text,
    required String fileName,
    required String subject,
    Rect? origin,
  }) async {
    try {
      final file = XFile.fromData(Uint8List.fromList(utf8.encode(text)),
          mimeType: 'text/plain', name: fileName);
      final res = await SharePlus.instance.share(ShareParams(
        files: [file],
        fileNameOverrides: [fileName],
        subject: subject,
        sharePositionOrigin: origin,
      ));
      return res.status != ShareResultStatus.unavailable;
    } catch (_) {
      return false;
    }
  }

  @override
  Future<bool> openMail({
    required String to,
    required String subject,
    required String body,
  }) async {
    try {
      return await launchUrl(mailtoUri(to: to, subject: subject, body: body));
    } catch (_) {
      return false;
    }
  }
}

final supportActionsProvider =
    Provider<SupportActions>((ref) => const PlatformSupportActions());

/// Overridable in tests; the production value is [kSupportEmail].
final supportEmailProvider = Provider<String>((ref) => kSupportEmail);

/// `mailto:` with the subject and the body percent-encoded (a `+` for a space
/// is not understood by every mail app).
Uri mailtoUri(
    {required String to, required String subject, required String body}) {
  return Uri.parse('mailto:${Uri.encodeComponent(to)}'
      '?subject=${Uri.encodeComponent(subject)}'
      '&body=${Uri.encodeComponent(body)}');
}

/// What a support person needs to know about the phone, no personal data.
String describeDevice(BuildContext context) {
  final view = View.of(context);
  final size = view.physicalSize;
  final String os;
  if (kIsWeb) {
    os = 'web';
  } else {
    try {
      os = '${Platform.operatingSystem} ${Platform.operatingSystemVersion}';
    } catch (_) {
      return 'unknown';
    }
  }
  final locale = Localizations.maybeLocaleOf(context);
  return '$os; screen ${size.width.round()}x${size.height.round()} '
      '@${view.devicePixelRatio.toStringAsFixed(2)}; '
      'locale ${locale ?? 'unknown'}';
}

String _stamp(DateTime t) {
  String two(int n) => n.toString().padLeft(2, '0');
  final u = t.toUtc();
  return '${u.year}${two(u.month)}${two(u.day)}-${two(u.hour)}${two(u.minute)}';
}

/// The log goes to the share sheet; a sentence tells when it did not.
Future<void> sendDiagnosticLog(BuildContext context, WidgetRef ref,
    {DiagLog? log, DateTime? now}) async {
  final l = AppLocalizations.of(context);
  final messenger = ScaffoldMessenger.maybeOf(context);
  final box = context.findRenderObject();
  final origin = box is RenderBox && box.hasSize
      ? box.localToGlobal(Offset.zero) & box.size
      : null;
  final text =
      (log ?? DiagLog.instance).export(deviceInfo: describeDevice(context));
  final ok = await ref.read(supportActionsProvider).shareLog(
        text: text,
        fileName: 'arena-scanner-log-${_stamp(now ?? DateTime.now())}.txt',
        subject: l.logShareSubject,
        origin: origin,
      );
  if (!ok) messenger?.showSnackBar(SnackBar(content: Text(l.logShareFailed)));
}

/// A new mail to support with the app version and the device in the body.
Future<void> writeToSupport(BuildContext context, WidgetRef ref) async {
  final l = AppLocalizations.of(context);
  final messenger = ScaffoldMessenger.maybeOf(context);
  final to = ref.read(supportEmailProvider).trim();
  if (to.isEmpty) {
    messenger?.showSnackBar(SnackBar(content: Text(l.supportNoAddress)));
    return;
  }
  final body = '${l.supportMailIntro}\n\n\n---\n'
      'App: $kAppVersion\nDevice: ${describeDevice(context)}\n';
  final ok = await ref
      .read(supportActionsProvider)
      .openMail(to: to, subject: l.supportMailSubject, body: body);
  if (!ok)
    messenger?.showSnackBar(SnackBar(content: Text(l.supportMailFailed)));
}

/// The two buttons, the same in Settings and on the error screen.
class SupportButtons extends ConsumerWidget {
  const SupportButtons({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l = AppLocalizations.of(context);
    return Wrap(
      alignment: WrapAlignment.center,
      spacing: 12,
      runSpacing: 8,
      children: [
        Builder(
          builder: (ctx) => OutlinedButton.icon(
            key: const ValueKey('send-log'),
            style: OutlinedButton.styleFrom(minimumSize: const Size(48, 48)),
            onPressed: () => sendDiagnosticLog(ctx, ref),
            icon: const Icon(Icons.ios_share),
            label: Text(l.settingsSendLog),
          ),
        ),
        Builder(
          builder: (ctx) => OutlinedButton.icon(
            key: const ValueKey('write-support'),
            style: OutlinedButton.styleFrom(minimumSize: const Size(48, 48)),
            onPressed: () => writeToSupport(ctx, ref),
            icon: const Icon(Icons.mail_outline),
            label: Text(l.settingsWriteSupport),
          ),
        ),
      ],
    );
  }
}
