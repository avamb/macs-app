// ignore: unused_import
import 'package:intl/intl.dart' as intl;
import 'app_localizations.dart';

// ignore_for_file: type=lint

/// The translations for English (`en`).
class AppLocalizationsEn extends AppLocalizations {
  AppLocalizationsEn([String locale = 'en']) : super(locale);

  @override
  String get appTitle => 'Arena MACS';

  @override
  String get navSessions => 'Sessions';

  @override
  String get navControllers => 'Controllers';

  @override
  String get navSettings => 'Settings';

  @override
  String get pairTitle => 'Connect this phone';

  @override
  String get pairSubtitle =>
      'Open the link from Telegram, or enter the 8-character code.';

  @override
  String get pairFieldLabel => 'Link or code';

  @override
  String get pairButton => 'Connect';

  @override
  String get pairErrorInvalid => 'This link or code is not valid.';

  @override
  String get pairDemoHint =>
      'Demo codes: ORG00001 (organizer), CTL00001 (controller).';

  @override
  String get sessionsTitle => 'Sessions';

  @override
  String get tabToday => 'Today';

  @override
  String get tabUpcoming => 'Upcoming';

  @override
  String get tabPast => 'Past';

  @override
  String get searchSessionsHint => 'Search by name or venue';

  @override
  String get sessionsEmpty => 'No sessions here.';

  @override
  String sessionsReceivedAt(String time) {
    return 'No connection. List received at $time';
  }

  @override
  String get sessionCancelled => 'Cancelled';

  @override
  String get sessionsHasMore => 'Showing the 200 sessions closest to today.';

  @override
  String sessionEnteredOfTotal(int entered, int total) {
    return '$entered of $total entered';
  }

  @override
  String get scanTitle => 'Scanning';

  @override
  String get scanCameraPlaceholder =>
      'The camera view appears here. It is not connected in this build.';

  @override
  String scanEnteredOfTotal(int entered, int total) {
    return 'Entered $entered of $total';
  }

  @override
  String get connOnline => 'Online';

  @override
  String get connOffline => 'Offline';

  @override
  String get connSyncing => 'Syncing';

  @override
  String unsyncedScans(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count scans not synced',
      one: '1 scan not synced',
      zero: 'All scans synced',
    );
    return '$_temp0';
  }

  @override
  String get reasonWrongSession => 'Ticket is for another session';

  @override
  String enteredAt(String time) {
    return 'Entered at $time';
  }

  @override
  String get vipBadge => 'VIP';

  @override
  String get dismissResult => 'Tap to continue';

  @override
  String get demoSectionTitle => 'Demo scans (no camera)';

  @override
  String get demoValid => 'Valid ticket';

  @override
  String get demoVip => 'VIP ticket';

  @override
  String get demoUsed => 'Used ticket';

  @override
  String get demoInvalid => 'Unknown code';

  @override
  String get guestsTitle => 'Guest list';

  @override
  String get multipleCodes =>
      'Different codes detected. Nothing recorded. Leave only one ticket in view and retry.';

  @override
  String get privateTicketSearch => 'Ticket number or barcode';

  @override
  String get guestsSearchHint => 'Name, order or ticket number';

  @override
  String get filterNotEntered => 'Not entered';

  @override
  String get filterVip => 'VIP';

  @override
  String get guestsEmpty => 'No guests match.';

  @override
  String get guestInside => 'Inside';

  @override
  String get guestExited => 'Exited';

  @override
  String get guestEntered => 'Entered';

  @override
  String get guestNotEntered => 'Not entered';

  @override
  String get guestCancelled => 'Cancelled';

  @override
  String get markEntered => 'Mark as entered';

  @override
  String markedSnack(String name) {
    return '$name marked as entered';
  }

  @override
  String orderLabel(String order) {
    return 'Order $order';
  }

  @override
  String ticketLabel(String ticket) {
    return 'Ticket $ticket';
  }

  @override
  String get summaryTitle => 'Session summary';

  @override
  String get summaryByCategory => 'By category';

  @override
  String get summaryByGate => 'By entrance';

  @override
  String get summaryRecent => 'Latest scans';

  @override
  String summaryConflicts(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count conflicts',
      one: '1 conflict',
      zero: 'No conflicts',
    );
    return '$_temp0';
  }

  @override
  String get openGuests => 'Guest list';

  @override
  String get openScan => 'Scan';

  @override
  String get openSummary => 'Summary';

  @override
  String get controllersTitle => 'Controllers';

  @override
  String get controllersBotInstructions =>
      'When the feature is enabled, select the same organization in the organizer Telegram bot and open your event → Sales and orders → Controllers. Select a pass to view or revoke its devices. Menu names depend on the bot language.';

  @override
  String get devicesSection => 'Devices';

  @override
  String passValidUntil(String date) {
    return 'Valid until $date';
  }

  @override
  String get passGuestList => 'Can see the guest list';

  @override
  String get passEnabled => 'Enabled';

  @override
  String get passDisabled => 'Disabled';

  @override
  String deviceLastSeen(String time) {
    return 'Last seen $time';
  }

  @override
  String get devicesNone => 'No devices yet.';

  @override
  String get settingsTitle => 'Settings';

  @override
  String get settingsSignedInAs => 'Signed in as';

  @override
  String get roleOrganizer => 'Organizer';

  @override
  String get roleController => 'Controller';

  @override
  String get settingsSound => 'Sound';

  @override
  String get settingsLanguage => 'Language';

  @override
  String get languageSystem => 'System default';

  @override
  String get settingsMyDevices => 'My devices';

  @override
  String get settingsUnpair => 'Delete data and unpair this phone';

  @override
  String get unpairConfirmTitle => 'Delete data and unpair this phone?';

  @override
  String get unpairEraseFailed =>
      'The phone could not delete all local data. Try deleting it again.';

  @override
  String get unpairConfirmBody =>
      'Every organization connected to this phone is disconnected and its data is deleted from the phone: saved scans, the copy of the sessions and the sign-in. You will need a new link or code to connect again.';

  @override
  String get cancel => 'Cancel';

  @override
  String get confirm => 'Disconnect';

  @override
  String get resultAdmitted => 'ENTRY OK';

  @override
  String get resultRefused => 'DENIED';

  @override
  String get resultNeedsDecision => 'NOT IN LIST';

  @override
  String get resultNotInTheList => 'NOT IN THE LIST';

  @override
  String get decisionHint =>
      'Not in the downloaded list and no connection. You decide.';

  @override
  String get admitButton => 'Let in';

  @override
  String get refuseButton => 'Refuse';

  @override
  String get reasonUsed => 'Already entered';

  @override
  String usedGate(String gate) {
    return 'Entrance: $gate';
  }

  @override
  String usedBy(String name) {
    return 'Controller: $name';
  }

  @override
  String get reasonRefunded => 'Ticket was refunded';

  @override
  String get reasonCancelled => 'Ticket was cancelled';

  @override
  String reasonWrongGate(String gate) {
    return 'Wrong entrance. Use: $gate';
  }

  @override
  String reasonGateNotOpen(String time) {
    return 'Entrance opens at $time';
  }

  @override
  String get entryWait =>
      'Entry was not recorded. Ask the guest to wait. Try again when doors open. If admission should have started, contact the organizer and refresh the session.';

  @override
  String get entryHelpTitle => 'How to check tickets';

  @override
  String get entryHelpBody =>
      'Check the session name and date. Scan the ticket code or find the guest in the list and tap Mark as entered. Let the guest in only after entry is confirmed. Check-only mode does not record entry.';

  @override
  String get venueClock => 'Venue time';

  @override
  String get defaultRule => 'Default opening one hour before the start';

  @override
  String get entryDefault => 'Default entrance time';

  @override
  String get entryScheduled => 'Doors open';

  @override
  String get reasonGateNotOpenNoTime => 'Entrance is not open yet';

  @override
  String get reasonSample => 'Sample ticket, not valid';

  @override
  String get reasonUnknown => 'Unknown code';

  @override
  String ticketInOrder(int n, int total) {
    return 'Ticket $n of $total in the order';
  }

  @override
  String offlineSince(String time) {
    return 'No connection since $time';
  }

  @override
  String get syncNow => 'Upload now';

  @override
  String get loadError => 'Could not load. Check the connection and try again.';

  @override
  String get retry => 'Retry';

  @override
  String get demoOffline => 'Simulate no connection';

  @override
  String get demoRefunded => 'Refunded ticket';

  @override
  String get demoCancelled => 'Cancelled ticket';

  @override
  String get demoWrongSession => 'Other session';

  @override
  String get demoWrongGate => 'Other entrance';

  @override
  String get demoNotOpen => 'Entrance not open';

  @override
  String get demoSample => 'Sample ticket';

  @override
  String get settingsScanTest => 'Scanner test';

  @override
  String get scanTestTitle => 'Scanner test';

  @override
  String get scanTestAccepted => 'Reads';

  @override
  String get scanTestLast => 'Last reads';

  @override
  String get scanTestNothing => 'Point the camera at a code.';

  @override
  String get scanTestReset => 'Reset';

  @override
  String get scanTestTorch => 'Torch';

  @override
  String get scanTestCopyReport => 'Copy report';

  @override
  String get scanTestReportCopied => 'Report copied';

  @override
  String get scanTestUnavailable =>
      'Scanner test is not available on this platform.';

  @override
  String get scanTestClassValid => 'Valid EAN-13';

  @override
  String get scanTestClassBadChecksum => 'Wrong check digit';

  @override
  String get scanTestClassTruncated => 'Truncated';

  @override
  String get scanTestClassOther => 'Other code';

  @override
  String scanTestStats(
      String unique, String perMinute, String median, String p95) {
    return 'Unique $unique · $perMinute per min · median $median ms · p95 $p95 ms';
  }

  @override
  String scanTestCameraError(String error) {
    return 'Camera error: $error';
  }

  @override
  String get pairErrorCodeNotFound =>
      'The code did not work. Ask for a new link.';

  @override
  String get pairErrorPassFull =>
      'This pass is already in use on all its devices. Ask the organizer to free a place.';

  @override
  String get pairErrorTooMany =>
      'Too many attempts. Wait a little and try again.';

  @override
  String pairErrorTooManyWait(int seconds) {
    return 'Too many attempts. Try again in $seconds s.';
  }

  @override
  String get pairErrorNetwork =>
      'Could not reach the server. Check the connection and try again.';

  @override
  String get pairControllerNameLabel => 'Your name (for controllers, optional)';

  @override
  String get pairRevoked =>
      'This phone was disconnected. Connect it again with a new link or code.';

  @override
  String get notAvailableYet => 'This will appear with the next server update.';

  @override
  String get pairErrorBadResponse =>
      'The server sent an answer the app cannot read. Try again later.';

  @override
  String pairRevokedBy(String org) {
    return 'The organization $org disconnected this phone. Connect it again with a new link or code.';
  }

  @override
  String get pairOtherOrgsTitle => 'This phone is still connected to:';

  @override
  String pairOpenOrg(String org) {
    return 'Open $org';
  }

  @override
  String get pairAnotherTitle => 'Connect another organization?';

  @override
  String get pairAnotherBody =>
      'This phone is already connected. The link adds one more organization; the current one stays.';

  @override
  String get pairAnotherConfirm => 'Connect';

  @override
  String get scanModeTitle => 'Scan mode';

  @override
  String get entryMode => 'Entry';

  @override
  String get uniqueEntriesHint =>
      'Each ticket is counted once. Exits do not reduce the count.';

  @override
  String get entryExitHint => 'Tap the session to choose Entry or Exit.';

  @override
  String get exitMode => 'Exit';

  @override
  String get exitOnline => 'Exit · Online only';

  @override
  String get exitHint =>
      'Scan when the guest leaves. A confirmed exit permits re-entry. Switch back to entry mode to admit guests.';

  @override
  String get exitDone => 'Exit recorded. Re-entry allowed';

  @override
  String get exitDenied => 'Exit refused';

  @override
  String get exitUnknown => 'Exit not confirmed';

  @override
  String get exitRetry =>
      'Check your connection, sync entries and scan again in Exit mode.';

  @override
  String get scanModeInstant => 'Instant';

  @override
  String get scanModeInstantHint =>
      'A green result closes by itself and scanning continues.';

  @override
  String get scanModeConfirm => 'With confirmation';

  @override
  String get scanModeConfirmHint =>
      'Every result stays on screen until you tap it.';

  @override
  String get scanModeCheckOnly => 'Check only';

  @override
  String get scanModeCheckOnlyHint =>
      'Tickets are checked but NOT marked as entered.';

  @override
  String scanModeButton(String mode) {
    return 'Mode: $mode';
  }

  @override
  String get checkOnlyBanner => 'CHECK ONLY. Not marked as entered.';

  @override
  String get resultValidCheckOnly => 'TICKET VALID';

  @override
  String get scanManualButton => 'Enter code';

  @override
  String get scanManualTitle => 'Enter the code on the ticket';

  @override
  String get scanManualField => 'Ticket code';

  @override
  String get scanManualSubmit => 'Check';

  @override
  String get orgSwitcherTitle => 'Organizations';

  @override
  String get orgConnectAnother => 'Connect another organization';

  @override
  String scanManualBusy(String code) {
    return 'Another scan is being processed, so the code $code was not sent. It is kept.';
  }

  @override
  String get scanManualBusyAgain => 'Enter again';

  @override
  String get scanTorch => 'Torch';

  @override
  String get scanCameraErrorTitle => 'The camera is not available';

  @override
  String get scanCameraDenied =>
      'Camera access was refused. Allow it in the phone settings, or enter codes by hand.';

  @override
  String get scanCameraFailed =>
      'The camera could not start. You can still enter codes by hand.';

  @override
  String get scanOpenSettings => 'Open settings';

  @override
  String get scanCameraRetry => 'Try the camera again';

  @override
  String get reasonExitDisabled => 'Exit is not enabled for this session';

  @override
  String get refundPending =>
      'Refund in progress. Do not admit. Contact the organizer.';

  @override
  String get nonAdmitting =>
      'This code is for merchandise. Ask for the event admission ticket.';

  @override
  String get pairAfterScan =>
      'Close the session and open the link again to connect another organization.';

  @override
  String get retryRejected => 'Send again';

  @override
  String get reasonNotInside => 'This ticket has not entered';

  @override
  String get reasonOther => 'Refused by the server';

  @override
  String get scanNotConfirmedTitle => 'NOT CONFIRMED';

  @override
  String get scanNotConfirmedBody =>
      'No connection. The scan was not confirmed. Scan again.';

  @override
  String get scanNotConfirmedAgain => 'Scan again';

  @override
  String get passClosedTitle => 'This pass is closed';

  @override
  String get passClosedBody =>
      'Your pass expired or the organizer closed it. Scanning has stopped. Ask the organizer to extend your pass or issue a new one. To reconnect, open their link or enter the 8-character code.';

  @override
  String get passClosedBanner =>
      'Your pass expired or was closed. Ask the organizer to extend it or issue a new pass.';

  @override
  String undoLast(String label) {
    return 'Last: $label admitted';
  }

  @override
  String get undoButton => 'Undo';

  @override
  String get undoConfirmTitle => 'Undo this entry?';

  @override
  String undoConfirmBody(String label) {
    return '$label will be marked as not entered.';
  }

  @override
  String get undoConfirmYes => 'Undo entry';

  @override
  String get undoDone => 'Entry undone.';

  @override
  String get undoTooLate => 'Too late to undo this entry.';

  @override
  String get undoNotYours => 'This entry was made by another controller.';

  @override
  String get undoNothing => 'Nothing to undo.';

  @override
  String get undoOther => 'Could not undo this entry.';

  @override
  String get overrideNotAllowed => 'This device may not decide on this ticket.';

  @override
  String get resultByPhone => 'Decided by this phone';

  @override
  String syncNoticeRefused(String ticket, String reason) {
    return 'This phone let in $ticket, but the server refused it: $reason';
  }

  @override
  String syncNoticeConflict(String ticket) {
    return 'Another entry of $ticket came first. The server counts that one.';
  }

  @override
  String get syncNoticeOk => 'Got it';

  @override
  String get scanNotSavedNotice =>
      'This scan could not be saved on the phone. Keep the app open until the phone is online.';

  @override
  String unpairUnsentBody(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count scans were not sent. Disconnect anyway?',
      one: '1 scan was not sent. Disconnect anyway?',
    );
    return '$_temp0';
  }

  @override
  String get leaveQueueTitle => 'Scans not uploaded';

  @override
  String leaveQueueBody(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other:
          '$count scans are saved on this phone and not uploaded yet. They are safe, but the organizer will not see them until the phone is online.',
      one:
          '1 scan is saved on this phone and not uploaded yet. It is safe, but the organizer will not see it until the phone is online.',
    );
    return '$_temp0';
  }

  @override
  String get leaveStay => 'Stay';

  @override
  String get leaveAnyway => 'Leave anyway';

  @override
  String repairUnsentBody(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other:
          '$count scans of this organization were not sent. Connect anyway? They will be lost.',
      one:
          '1 scan of this organization was not sent. Connect anyway? It will be lost.',
    );
    return '$_temp0';
  }

  @override
  String get pairErrorUnsentKept =>
      'Not connected: this phone still has scans of this organization that were not sent. Connect again when it is online.';

  @override
  String notAcceptedNotice(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other:
          '$count scans were not accepted by the server. They are kept on this phone.',
      one: '1 scan was not accepted by the server. It is kept on this phone.',
    );
    return '$_temp0';
  }

  @override
  String syncNoticeAdmittedByServer(String ticket) {
    return 'This phone refused $ticket, but the server let it in.';
  }

  @override
  String setAsideNotice(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other:
          '$count saved scan files could not be opened. Their scans were not uploaded.',
      one:
          '1 saved scan file could not be opened. Its scans were not uploaded.',
    );
    return '$_temp0';
  }

  @override
  String syncNoticeUndoRefused(String ticket) {
    return 'The server did not accept undoing the entry of $ticket: the ticket stays entered.';
  }

  @override
  String get resultTimeSuspect =>
      'Clock not verified: the entry time may be wrong.';

  @override
  String orderNotEntered(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count more tickets of the order have not entered',
      one: '$count more ticket of the order has not entered',
    );
    return '$_temp0';
  }

  @override
  String get reasonNotRecorded =>
      'This phone could not record the entry. Scan again or check on another phone.';

  @override
  String get scanCopyExpired => 'Offline copy expired';

  @override
  String get scanClockUntrusted =>
      'Phone clock is unreliable. Connect to verify the time.';

  @override
  String get scanRefreshCopy => 'Refresh copy';

  @override
  String get offlineOffBackup =>
      'Offline mode is off: this phone could not keep its saved scans out of backups. Scanning works only with a connection.';

  @override
  String get notAcceptedShow => 'Show';

  @override
  String get notAcceptedTitle => 'Scans not accepted';

  @override
  String get notAcceptedIntro =>
      'The server did not accept these scans. They stay on this phone until you delete them. While they are here, the phone stays connected to this organization.';

  @override
  String get notAcceptedEmpty => 'No scans here.';

  @override
  String notAcceptedPhone(String verdict) {
    return 'Phone: $verdict';
  }

  @override
  String notAcceptedServer(String reason) {
    return 'Server: $reason';
  }

  @override
  String get phoneVerdictAdmitted => 'let in';

  @override
  String get phoneVerdictRefused => 'refused';

  @override
  String get phoneVerdictNeedsDecision => 'not in the list';

  @override
  String get phoneVerdictOther => 'other';

  @override
  String get notAcceptedDelete => 'Delete these scans';

  @override
  String notAcceptedDeleteBody(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other:
          'Delete $count scans? They are not sent to the server and cannot be restored.',
      one:
          'Delete 1 scan? It is not sent to the server and cannot be restored.',
    );
    return '$_temp0';
  }

  @override
  String get notAcceptedDeleteYes => 'Delete';

  @override
  String get keptTitle => 'Scans on this phone will be deleted';

  @override
  String keptNotAccepted(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count scans were not accepted by the server.',
      one: '1 scan was not accepted by the server.',
    );
    return '$_temp0';
  }

  @override
  String keptUnreadable(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count saved scan files cannot be read on this phone.',
      one: '1 saved scan file cannot be read on this phone.',
    );
    return '$_temp0';
  }

  @override
  String get keptUnknown =>
      'The phone could not check its saved scans. Some may not have reached the server.';

  @override
  String get keptQuestion =>
      'They are deleted if you continue. Continue anyway?';

  @override
  String get keptContinue => 'Continue';

  @override
  String get undoNotRecorded =>
      'This phone could not record the undo. The entry still counts. Try again.';

  @override
  String get guestsUnavailable =>
      'The guest list is not available here: this phone has no guest names.';

  @override
  String get guestsNoCopy =>
      'This session\'s list is not on the phone yet. Connect to the internet and open it again.';

  @override
  String get guestRefunded => 'Refunded';

  @override
  String get undoMark => 'Undo mark';

  @override
  String get markRefusedUsed => 'Already entered.';

  @override
  String get markRefusedInvalid => 'This ticket is cancelled or refunded.';

  @override
  String get markRefusedOther => 'The mark was not accepted.';

  @override
  String get markFailed => 'Could not mark this guest. Try again.';

  @override
  String get markNotRecorded =>
      'This phone could not record the mark. Try again.';

  @override
  String summaryUpdatedAt(String time) {
    return 'Updated $time';
  }

  @override
  String get summaryNoCopy =>
      'This phone has no copy of the session yet. Connect to the internet to download it.';

  @override
  String get summaryGateUnknown => 'Entrance not known';

  @override
  String get summaryNoCategory => 'No category';

  @override
  String get summaryRecentEmpty => 'Nobody has entered yet.';

  @override
  String get summarySearchHint => 'Find a guest: name, order or ticket';

  @override
  String get summarySearchAction => 'Open the guest list';

  @override
  String get conflictsTitle => 'Conflicts';

  @override
  String get summaryConflictsOpenHint => 'Tickets that went in more than once';

  @override
  String conflictsMore(int count) {
    return '$count+ conflicts';
  }

  @override
  String get conflictsUnavailable =>
      'Conflicts are shown on the organizer\'s device only.';

  @override
  String get conflictsSessionGone =>
      'This session is no longer available to this device.';

  @override
  String conflictsLoadedAt(String time) {
    return 'List loaded at $time';
  }

  @override
  String conflictsOfflineAt(String time) {
    return 'No connection. List loaded at $time';
  }

  @override
  String conflictsCut(int count) {
    return 'Showing the first $count conflicts.';
  }

  @override
  String get conflictsFirst => 'First entry';

  @override
  String get conflictsSecond => 'Second entry';

  @override
  String get conflictsSourceArenaApp => 'Arena app';

  @override
  String get conflictsSourceMacs => 'MACS';

  @override
  String get conflictsSourceArenaScanner => 'Arena scanner';

  @override
  String get conflictsSourceLegacy => 'Old scanner';

  @override
  String get conflictsMarkOffline => 'Offline';

  @override
  String get conflictsMarkTimeSuspect => 'Time not trusted';

  @override
  String get settingsAppearance => 'Appearance';

  @override
  String get themeSystem => 'Same as the phone';

  @override
  String get themeLight => 'Light';

  @override
  String get themeDark => 'Dark';

  @override
  String get settingsHelp => 'Help';

  @override
  String get settingsSendLog => 'Send log';

  @override
  String get settingsWriteSupport => 'Write to support';

  @override
  String get settingsLogHint =>
      'The log has no ticket codes, guest names, e-mail addresses or tokens. You choose where to send it.';

  @override
  String get logShareSubject => 'Arena MACS log';

  @override
  String get logShareFailed => 'Could not open the share menu.';

  @override
  String get supportNoAddress =>
      'The support address is not set in this version of the app.';

  @override
  String get supportMailSubject => 'Arena MACS: help needed';

  @override
  String get supportMailIntro => 'Describe what happened:';

  @override
  String get supportMailFailed => 'No mail app was found on this phone.';

  @override
  String get organizerPinTitle => 'Organizer PIN';

  @override
  String get organizerPinPrompt =>
      'Enter the organizer PIN to leave this controller pass.';

  @override
  String get organizerPinCurrent => 'Current PIN';

  @override
  String get organizerPinNew => 'New PIN';

  @override
  String get organizerPinRepeat => 'Repeat new PIN';

  @override
  String get organizerPinSixDigits => 'Use a six-digit PIN.';

  @override
  String get organizerPinMismatch => 'The new PINs do not match.';

  @override
  String get organizerPinWrong => 'The PIN could not be verified.';

  @override
  String get organizerPinLocked => 'Too many attempts. Try again later.';

  @override
  String get organizerPinUnavailable =>
      'Could not access the PIN on this phone.';

  @override
  String get organizerPinForgot => 'Forgot PIN';

  @override
  String get organizerPinRequired => 'Enter the organizer PIN to continue.';

  @override
  String get pairErrorStoragePending =>
      'This pairing is still being saved. You can keep scanning in the organization already in use.';

  @override
  String get organizationSelectionPending =>
      'The organization is still switching. Keep the phone with you until this message closes.';

  @override
  String get organizationSelectionFailed =>
      'Could not save your choice of organization. Try again.';

  @override
  String get organizationRefreshUncertain =>
      'The last sign-in could not be confirmed. Ask your organizer for a new pairing code. Pending scans are still on this phone. Review the saved scans warning before pairing again.';

  @override
  String keptRevokedRecords(int count, String org) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other:
          '$count entry records did not reach the server (organization $org, phone revoked).',
      one:
          '1 entry record did not reach the server (organization $org, phone revoked).',
    );
    return '$_temp0';
  }

  @override
  String keptRevokedFilesOnly(String org) {
    return 'Organization $org revoked this phone. Saved entry records are still on it.';
  }

  @override
  String get keptRevokedHint =>
      'This phone can no longer upload them. Send the export to your organizer.';

  @override
  String get keptRevokedExport => 'Send export';

  @override
  String get keptRevokedExportSubject =>
      'Arena scanner: entry records not delivered to the server';

  @override
  String get keptRevokedClear => 'Clear';

  @override
  String get keptRevokedClearTitle => 'Delete the entry records?';

  @override
  String keptRevokedClearBody(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other:
          '$count entry records will be deleted from this phone for good. Send the export first.',
      one:
          '1 entry record will be deleted from this phone for good. Send the export first.',
    );
    return '$_temp0';
  }

  @override
  String get keptRevokedClearConfirm => 'Delete';

  @override
  String get keptRevokedClearFailed => 'The records were not deleted.';

  @override
  String get scanReadyNext => 'Ready to scan';

  @override
  String get scanRestartHeld =>
      'Camera restarted. Move the ticket out of view for a second, then show it again.';

  @override
  String get scanDirectionHeld =>
      'Direction changed. Move the ticket out of view for a second, then show it again.';

  @override
  String get scanRemoveTicket => 'Ticket already checked. Move it out of view.';

  @override
  String get scanCheckingTicket => 'Checking ticket…';

  @override
  String get organizerPinForgotHelp =>
      'The organizer knows the PIN. If it is forgotten, the organizer revokes this phone in the bot: “Controllers” → the device. This phone cannot be disconnected without the PIN.';
}
