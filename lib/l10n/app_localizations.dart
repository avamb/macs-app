import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:intl/intl.dart' as intl;

import 'app_localizations_cs.dart';
import 'app_localizations_en.dart';
import 'app_localizations_es.dart';
import 'app_localizations_he.dart';
import 'app_localizations_ru.dart';

// ignore_for_file: type=lint

/// Callers can lookup localized strings with an instance of AppLocalizations
/// returned by `AppLocalizations.of(context)`.
///
/// Applications need to include `AppLocalizations.delegate()` in their app's
/// `localizationDelegates` list, and the locales they support in the app's
/// `supportedLocales` list. For example:
///
/// ```dart
/// import 'l10n/app_localizations.dart';
///
/// return MaterialApp(
///   localizationsDelegates: AppLocalizations.localizationsDelegates,
///   supportedLocales: AppLocalizations.supportedLocales,
///   home: MyApplicationHome(),
/// );
/// ```
///
/// ## Update pubspec.yaml
///
/// Please make sure to update your pubspec.yaml to include the following
/// packages:
///
/// ```yaml
/// dependencies:
///   # Internationalization support.
///   flutter_localizations:
///     sdk: flutter
///   intl: any # Use the pinned version from flutter_localizations
///
///   # Rest of dependencies
/// ```
///
/// ## iOS Applications
///
/// iOS applications define key application metadata, including supported
/// locales, in an Info.plist file that is built into the application bundle.
/// To configure the locales supported by your app, you’ll need to edit this
/// file.
///
/// First, open your project’s ios/Runner.xcworkspace Xcode workspace file.
/// Then, in the Project Navigator, open the Info.plist file under the Runner
/// project’s Runner folder.
///
/// Next, select the Information Property List item, select Add Item from the
/// Editor menu, then select Localizations from the pop-up menu.
///
/// Select and expand the newly-created Localizations item then, for each
/// locale your application supports, add a new item and select the locale
/// you wish to add from the pop-up menu in the Value field. This list should
/// be consistent with the languages listed in the AppLocalizations.supportedLocales
/// property.
abstract class AppLocalizations {
  AppLocalizations(String locale)
      : localeName = intl.Intl.canonicalizedLocale(locale.toString());

  final String localeName;

  static AppLocalizations of(BuildContext context) {
    return Localizations.of<AppLocalizations>(context, AppLocalizations)!;
  }

  static const LocalizationsDelegate<AppLocalizations> delegate =
      _AppLocalizationsDelegate();

  /// A list of this localizations delegate along with the default localizations
  /// delegates.
  ///
  /// Returns a list of localizations delegates containing this delegate along with
  /// GlobalMaterialLocalizations.delegate, GlobalCupertinoLocalizations.delegate,
  /// and GlobalWidgetsLocalizations.delegate.
  ///
  /// Additional delegates can be added by appending to this list in
  /// MaterialApp. This list does not have to be used at all if a custom list
  /// of delegates is preferred or required.
  static const List<LocalizationsDelegate<dynamic>> localizationsDelegates =
      <LocalizationsDelegate<dynamic>>[
    delegate,
    GlobalMaterialLocalizations.delegate,
    GlobalCupertinoLocalizations.delegate,
    GlobalWidgetsLocalizations.delegate,
  ];

  /// A list of this localizations delegate's supported locales.
  static const List<Locale> supportedLocales = <Locale>[
    Locale('cs'),
    Locale('en'),
    Locale('es'),
    Locale('he'),
    Locale('ru')
  ];

  /// No description provided for @appTitle.
  ///
  /// In en, this message translates to:
  /// **'Arena MACS'**
  String get appTitle;

  /// No description provided for @navSessions.
  ///
  /// In en, this message translates to:
  /// **'Sessions'**
  String get navSessions;

  /// No description provided for @navControllers.
  ///
  /// In en, this message translates to:
  /// **'Controllers'**
  String get navControllers;

  /// No description provided for @navSettings.
  ///
  /// In en, this message translates to:
  /// **'Settings'**
  String get navSettings;

  /// No description provided for @pairTitle.
  ///
  /// In en, this message translates to:
  /// **'Connect this phone'**
  String get pairTitle;

  /// No description provided for @pairSubtitle.
  ///
  /// In en, this message translates to:
  /// **'Open the link from Telegram, or enter the 8-character code.'**
  String get pairSubtitle;

  /// No description provided for @pairFieldLabel.
  ///
  /// In en, this message translates to:
  /// **'Link or code'**
  String get pairFieldLabel;

  /// No description provided for @pairButton.
  ///
  /// In en, this message translates to:
  /// **'Connect'**
  String get pairButton;

  /// No description provided for @pairErrorInvalid.
  ///
  /// In en, this message translates to:
  /// **'This link or code is not valid.'**
  String get pairErrorInvalid;

  /// No description provided for @pairDemoHint.
  ///
  /// In en, this message translates to:
  /// **'Demo codes: ORG00001 (organizer), CTL00001 (controller).'**
  String get pairDemoHint;

  /// No description provided for @sessionsTitle.
  ///
  /// In en, this message translates to:
  /// **'Sessions'**
  String get sessionsTitle;

  /// No description provided for @tabToday.
  ///
  /// In en, this message translates to:
  /// **'Today'**
  String get tabToday;

  /// No description provided for @tabUpcoming.
  ///
  /// In en, this message translates to:
  /// **'Upcoming'**
  String get tabUpcoming;

  /// No description provided for @tabPast.
  ///
  /// In en, this message translates to:
  /// **'Past'**
  String get tabPast;

  /// No description provided for @searchSessionsHint.
  ///
  /// In en, this message translates to:
  /// **'Search by name or venue'**
  String get searchSessionsHint;

  /// No description provided for @sessionsEmpty.
  ///
  /// In en, this message translates to:
  /// **'No sessions here.'**
  String get sessionsEmpty;

  /// No description provided for @sessionsReceivedAt.
  ///
  /// In en, this message translates to:
  /// **'No connection. List received at {time}'**
  String sessionsReceivedAt(String time);

  /// No description provided for @sessionCancelled.
  ///
  /// In en, this message translates to:
  /// **'Cancelled'**
  String get sessionCancelled;

  /// No description provided for @sessionsHasMore.
  ///
  /// In en, this message translates to:
  /// **'Showing the 200 sessions closest to today.'**
  String get sessionsHasMore;

  /// No description provided for @sessionEnteredOfTotal.
  ///
  /// In en, this message translates to:
  /// **'{entered} of {total} entered'**
  String sessionEnteredOfTotal(int entered, int total);

  /// No description provided for @scanTitle.
  ///
  /// In en, this message translates to:
  /// **'Scanning'**
  String get scanTitle;

  /// No description provided for @scanCameraPlaceholder.
  ///
  /// In en, this message translates to:
  /// **'The camera view appears here. It is not connected in this build.'**
  String get scanCameraPlaceholder;

  /// No description provided for @scanEnteredOfTotal.
  ///
  /// In en, this message translates to:
  /// **'Entered {entered} of {total}'**
  String scanEnteredOfTotal(int entered, int total);

  /// No description provided for @connOnline.
  ///
  /// In en, this message translates to:
  /// **'Online'**
  String get connOnline;

  /// No description provided for @connOffline.
  ///
  /// In en, this message translates to:
  /// **'Offline'**
  String get connOffline;

  /// No description provided for @connSyncing.
  ///
  /// In en, this message translates to:
  /// **'Syncing'**
  String get connSyncing;

  /// No description provided for @unsyncedScans.
  ///
  /// In en, this message translates to:
  /// **'{count, plural, =0{All scans synced} one{1 scan not synced} other{{count} scans not synced}}'**
  String unsyncedScans(int count);

  /// No description provided for @reasonWrongSession.
  ///
  /// In en, this message translates to:
  /// **'Ticket is for another session'**
  String get reasonWrongSession;

  /// No description provided for @enteredAt.
  ///
  /// In en, this message translates to:
  /// **'Entered at {time}'**
  String enteredAt(String time);

  /// No description provided for @vipBadge.
  ///
  /// In en, this message translates to:
  /// **'VIP'**
  String get vipBadge;

  /// No description provided for @dismissResult.
  ///
  /// In en, this message translates to:
  /// **'Tap to continue'**
  String get dismissResult;

  /// No description provided for @demoSectionTitle.
  ///
  /// In en, this message translates to:
  /// **'Demo scans (no camera)'**
  String get demoSectionTitle;

  /// No description provided for @demoValid.
  ///
  /// In en, this message translates to:
  /// **'Valid ticket'**
  String get demoValid;

  /// No description provided for @demoVip.
  ///
  /// In en, this message translates to:
  /// **'VIP ticket'**
  String get demoVip;

  /// No description provided for @demoUsed.
  ///
  /// In en, this message translates to:
  /// **'Used ticket'**
  String get demoUsed;

  /// No description provided for @demoInvalid.
  ///
  /// In en, this message translates to:
  /// **'Unknown code'**
  String get demoInvalid;

  /// No description provided for @guestsTitle.
  ///
  /// In en, this message translates to:
  /// **'Guest list'**
  String get guestsTitle;

  /// No description provided for @multipleCodes.
  ///
  /// In en, this message translates to:
  /// **'Different codes detected. Nothing recorded. Leave only one ticket in view and retry.'**
  String get multipleCodes;

  /// No description provided for @privateTicketSearch.
  ///
  /// In en, this message translates to:
  /// **'Ticket number or barcode'**
  String get privateTicketSearch;

  /// No description provided for @guestsSearchHint.
  ///
  /// In en, this message translates to:
  /// **'Name, order or ticket number'**
  String get guestsSearchHint;

  /// No description provided for @filterNotEntered.
  ///
  /// In en, this message translates to:
  /// **'Not entered'**
  String get filterNotEntered;

  /// No description provided for @filterVip.
  ///
  /// In en, this message translates to:
  /// **'VIP'**
  String get filterVip;

  /// No description provided for @guestsEmpty.
  ///
  /// In en, this message translates to:
  /// **'No guests match.'**
  String get guestsEmpty;

  /// No description provided for @guestInside.
  ///
  /// In en, this message translates to:
  /// **'Inside'**
  String get guestInside;

  /// No description provided for @guestExited.
  ///
  /// In en, this message translates to:
  /// **'Exited'**
  String get guestExited;

  /// No description provided for @guestEntered.
  ///
  /// In en, this message translates to:
  /// **'Entered'**
  String get guestEntered;

  /// No description provided for @guestNotEntered.
  ///
  /// In en, this message translates to:
  /// **'Not entered'**
  String get guestNotEntered;

  /// No description provided for @guestCancelled.
  ///
  /// In en, this message translates to:
  /// **'Cancelled'**
  String get guestCancelled;

  /// No description provided for @markEntered.
  ///
  /// In en, this message translates to:
  /// **'Mark as entered'**
  String get markEntered;

  /// No description provided for @markedSnack.
  ///
  /// In en, this message translates to:
  /// **'{name} marked as entered'**
  String markedSnack(String name);

  /// No description provided for @orderLabel.
  ///
  /// In en, this message translates to:
  /// **'Order {order}'**
  String orderLabel(String order);

  /// No description provided for @ticketLabel.
  ///
  /// In en, this message translates to:
  /// **'Ticket {ticket}'**
  String ticketLabel(String ticket);

  /// No description provided for @summaryTitle.
  ///
  /// In en, this message translates to:
  /// **'Session summary'**
  String get summaryTitle;

  /// No description provided for @summaryByCategory.
  ///
  /// In en, this message translates to:
  /// **'By category'**
  String get summaryByCategory;

  /// No description provided for @summaryByGate.
  ///
  /// In en, this message translates to:
  /// **'By entrance'**
  String get summaryByGate;

  /// No description provided for @summaryRecent.
  ///
  /// In en, this message translates to:
  /// **'Latest scans'**
  String get summaryRecent;

  /// No description provided for @summaryConflicts.
  ///
  /// In en, this message translates to:
  /// **'{count, plural, =0{No conflicts} one{1 conflict} other{{count} conflicts}}'**
  String summaryConflicts(int count);

  /// No description provided for @openGuests.
  ///
  /// In en, this message translates to:
  /// **'Guest list'**
  String get openGuests;

  /// No description provided for @openScan.
  ///
  /// In en, this message translates to:
  /// **'Scan'**
  String get openScan;

  /// No description provided for @openSummary.
  ///
  /// In en, this message translates to:
  /// **'Summary'**
  String get openSummary;

  /// No description provided for @controllersTitle.
  ///
  /// In en, this message translates to:
  /// **'Controllers'**
  String get controllersTitle;

  /// No description provided for @controllersBotInstructions.
  ///
  /// In en, this message translates to:
  /// **'When the feature is enabled, select the same organization in the organizer Telegram bot and open your event → Sales and orders → Controllers. Select a pass to view or revoke its devices. Menu names depend on the bot language.'**
  String get controllersBotInstructions;

  /// No description provided for @devicesSection.
  ///
  /// In en, this message translates to:
  /// **'Devices'**
  String get devicesSection;

  /// No description provided for @passValidUntil.
  ///
  /// In en, this message translates to:
  /// **'Valid until {date}'**
  String passValidUntil(String date);

  /// No description provided for @passGuestList.
  ///
  /// In en, this message translates to:
  /// **'Can see the guest list'**
  String get passGuestList;

  /// No description provided for @passEnabled.
  ///
  /// In en, this message translates to:
  /// **'Enabled'**
  String get passEnabled;

  /// No description provided for @passDisabled.
  ///
  /// In en, this message translates to:
  /// **'Disabled'**
  String get passDisabled;

  /// No description provided for @deviceLastSeen.
  ///
  /// In en, this message translates to:
  /// **'Last seen {time}'**
  String deviceLastSeen(String time);

  /// No description provided for @devicesNone.
  ///
  /// In en, this message translates to:
  /// **'No devices yet.'**
  String get devicesNone;

  /// No description provided for @settingsTitle.
  ///
  /// In en, this message translates to:
  /// **'Settings'**
  String get settingsTitle;

  /// No description provided for @settingsSignedInAs.
  ///
  /// In en, this message translates to:
  /// **'Signed in as'**
  String get settingsSignedInAs;

  /// No description provided for @roleOrganizer.
  ///
  /// In en, this message translates to:
  /// **'Organizer'**
  String get roleOrganizer;

  /// No description provided for @roleController.
  ///
  /// In en, this message translates to:
  /// **'Controller'**
  String get roleController;

  /// No description provided for @settingsSound.
  ///
  /// In en, this message translates to:
  /// **'Sound'**
  String get settingsSound;

  /// No description provided for @settingsLanguage.
  ///
  /// In en, this message translates to:
  /// **'Language'**
  String get settingsLanguage;

  /// No description provided for @languageSystem.
  ///
  /// In en, this message translates to:
  /// **'System default'**
  String get languageSystem;

  /// No description provided for @settingsMyDevices.
  ///
  /// In en, this message translates to:
  /// **'My devices'**
  String get settingsMyDevices;

  /// No description provided for @settingsUnpair.
  ///
  /// In en, this message translates to:
  /// **'Delete data and unpair this phone'**
  String get settingsUnpair;

  /// No description provided for @unpairConfirmTitle.
  ///
  /// In en, this message translates to:
  /// **'Delete data and unpair this phone?'**
  String get unpairConfirmTitle;

  /// No description provided for @unpairEraseFailed.
  ///
  /// In en, this message translates to:
  /// **'The phone could not delete all local data. Try deleting it again.'**
  String get unpairEraseFailed;

  /// No description provided for @unpairConfirmBody.
  ///
  /// In en, this message translates to:
  /// **'Every organization connected to this phone is disconnected and its data is deleted from the phone: saved scans, the copy of the sessions and the sign-in. You will need a new link or code to connect again.'**
  String get unpairConfirmBody;

  /// No description provided for @cancel.
  ///
  /// In en, this message translates to:
  /// **'Cancel'**
  String get cancel;

  /// No description provided for @confirm.
  ///
  /// In en, this message translates to:
  /// **'Disconnect'**
  String get confirm;

  /// No description provided for @resultAdmitted.
  ///
  /// In en, this message translates to:
  /// **'ENTRY OK'**
  String get resultAdmitted;

  /// No description provided for @resultRefused.
  ///
  /// In en, this message translates to:
  /// **'DENIED'**
  String get resultRefused;

  /// No description provided for @resultNeedsDecision.
  ///
  /// In en, this message translates to:
  /// **'NOT IN LIST'**
  String get resultNeedsDecision;

  /// No description provided for @resultNotInTheList.
  ///
  /// In en, this message translates to:
  /// **'NOT IN THE LIST'**
  String get resultNotInTheList;

  /// No description provided for @decisionHint.
  ///
  /// In en, this message translates to:
  /// **'Not in the downloaded list and no connection. You decide.'**
  String get decisionHint;

  /// No description provided for @admitButton.
  ///
  /// In en, this message translates to:
  /// **'Let in'**
  String get admitButton;

  /// No description provided for @refuseButton.
  ///
  /// In en, this message translates to:
  /// **'Refuse'**
  String get refuseButton;

  /// No description provided for @reasonUsed.
  ///
  /// In en, this message translates to:
  /// **'Already entered'**
  String get reasonUsed;

  /// No description provided for @usedGate.
  ///
  /// In en, this message translates to:
  /// **'Entrance: {gate}'**
  String usedGate(String gate);

  /// No description provided for @usedBy.
  ///
  /// In en, this message translates to:
  /// **'Controller: {name}'**
  String usedBy(String name);

  /// No description provided for @reasonRefunded.
  ///
  /// In en, this message translates to:
  /// **'Ticket was refunded'**
  String get reasonRefunded;

  /// No description provided for @reasonCancelled.
  ///
  /// In en, this message translates to:
  /// **'Ticket was cancelled'**
  String get reasonCancelled;

  /// No description provided for @reasonWrongGate.
  ///
  /// In en, this message translates to:
  /// **'Wrong entrance. Use: {gate}'**
  String reasonWrongGate(String gate);

  /// No description provided for @reasonGateNotOpen.
  ///
  /// In en, this message translates to:
  /// **'Entrance opens at {time}'**
  String reasonGateNotOpen(String time);

  /// No description provided for @entryWait.
  ///
  /// In en, this message translates to:
  /// **'Entry was not recorded. Ask the guest to wait. Try again when doors open. If admission should have started, contact the organizer and refresh the session.'**
  String get entryWait;

  /// No description provided for @entryHelpTitle.
  ///
  /// In en, this message translates to:
  /// **'How to check tickets'**
  String get entryHelpTitle;

  /// No description provided for @entryHelpBody.
  ///
  /// In en, this message translates to:
  /// **'Check the session name and date. Scan the ticket code or find the guest in the list and tap Mark as entered. Let the guest in only after entry is confirmed. Check-only mode does not record entry.'**
  String get entryHelpBody;

  /// No description provided for @venueClock.
  ///
  /// In en, this message translates to:
  /// **'Venue time'**
  String get venueClock;

  /// No description provided for @defaultRule.
  ///
  /// In en, this message translates to:
  /// **'Default opening one hour before the start'**
  String get defaultRule;

  /// No description provided for @entryDefault.
  ///
  /// In en, this message translates to:
  /// **'Default entrance time'**
  String get entryDefault;

  /// No description provided for @entryScheduled.
  ///
  /// In en, this message translates to:
  /// **'Doors open'**
  String get entryScheduled;

  /// No description provided for @reasonGateNotOpenNoTime.
  ///
  /// In en, this message translates to:
  /// **'Entrance is not open yet'**
  String get reasonGateNotOpenNoTime;

  /// No description provided for @reasonSample.
  ///
  /// In en, this message translates to:
  /// **'Sample ticket, not valid'**
  String get reasonSample;

  /// No description provided for @reasonUnknown.
  ///
  /// In en, this message translates to:
  /// **'Unknown code'**
  String get reasonUnknown;

  /// No description provided for @ticketInOrder.
  ///
  /// In en, this message translates to:
  /// **'Ticket {n} of {total} in the order'**
  String ticketInOrder(int n, int total);

  /// No description provided for @offlineSince.
  ///
  /// In en, this message translates to:
  /// **'No connection since {time}'**
  String offlineSince(String time);

  /// No description provided for @syncNow.
  ///
  /// In en, this message translates to:
  /// **'Upload now'**
  String get syncNow;

  /// No description provided for @loadError.
  ///
  /// In en, this message translates to:
  /// **'Could not load. Check the connection and try again.'**
  String get loadError;

  /// No description provided for @retry.
  ///
  /// In en, this message translates to:
  /// **'Retry'**
  String get retry;

  /// No description provided for @demoOffline.
  ///
  /// In en, this message translates to:
  /// **'Simulate no connection'**
  String get demoOffline;

  /// No description provided for @demoRefunded.
  ///
  /// In en, this message translates to:
  /// **'Refunded ticket'**
  String get demoRefunded;

  /// No description provided for @demoCancelled.
  ///
  /// In en, this message translates to:
  /// **'Cancelled ticket'**
  String get demoCancelled;

  /// No description provided for @demoWrongSession.
  ///
  /// In en, this message translates to:
  /// **'Other session'**
  String get demoWrongSession;

  /// No description provided for @demoWrongGate.
  ///
  /// In en, this message translates to:
  /// **'Other entrance'**
  String get demoWrongGate;

  /// No description provided for @demoNotOpen.
  ///
  /// In en, this message translates to:
  /// **'Entrance not open'**
  String get demoNotOpen;

  /// No description provided for @demoSample.
  ///
  /// In en, this message translates to:
  /// **'Sample ticket'**
  String get demoSample;

  /// No description provided for @settingsScanTest.
  ///
  /// In en, this message translates to:
  /// **'Scanner test'**
  String get settingsScanTest;

  /// No description provided for @scanTestTitle.
  ///
  /// In en, this message translates to:
  /// **'Scanner test'**
  String get scanTestTitle;

  /// No description provided for @scanTestAccepted.
  ///
  /// In en, this message translates to:
  /// **'Reads'**
  String get scanTestAccepted;

  /// No description provided for @scanTestLast.
  ///
  /// In en, this message translates to:
  /// **'Last reads'**
  String get scanTestLast;

  /// No description provided for @scanTestNothing.
  ///
  /// In en, this message translates to:
  /// **'Point the camera at a code.'**
  String get scanTestNothing;

  /// No description provided for @scanTestReset.
  ///
  /// In en, this message translates to:
  /// **'Reset'**
  String get scanTestReset;

  /// No description provided for @scanTestTorch.
  ///
  /// In en, this message translates to:
  /// **'Torch'**
  String get scanTestTorch;

  /// No description provided for @scanTestCopyReport.
  ///
  /// In en, this message translates to:
  /// **'Copy report'**
  String get scanTestCopyReport;

  /// No description provided for @scanTestReportCopied.
  ///
  /// In en, this message translates to:
  /// **'Report copied'**
  String get scanTestReportCopied;

  /// No description provided for @scanTestUnavailable.
  ///
  /// In en, this message translates to:
  /// **'Scanner test is not available on this platform.'**
  String get scanTestUnavailable;

  /// No description provided for @scanTestClassValid.
  ///
  /// In en, this message translates to:
  /// **'Valid EAN-13'**
  String get scanTestClassValid;

  /// No description provided for @scanTestClassBadChecksum.
  ///
  /// In en, this message translates to:
  /// **'Wrong check digit'**
  String get scanTestClassBadChecksum;

  /// No description provided for @scanTestClassTruncated.
  ///
  /// In en, this message translates to:
  /// **'Truncated'**
  String get scanTestClassTruncated;

  /// No description provided for @scanTestClassOther.
  ///
  /// In en, this message translates to:
  /// **'Other code'**
  String get scanTestClassOther;

  /// No description provided for @scanTestStats.
  ///
  /// In en, this message translates to:
  /// **'Unique {unique} · {perMinute} per min · median {median} ms · p95 {p95} ms'**
  String scanTestStats(
      String unique, String perMinute, String median, String p95);

  /// No description provided for @scanTestCameraError.
  ///
  /// In en, this message translates to:
  /// **'Camera error: {error}'**
  String scanTestCameraError(String error);

  /// No description provided for @pairErrorCodeNotFound.
  ///
  /// In en, this message translates to:
  /// **'The code did not work. Ask for a new link.'**
  String get pairErrorCodeNotFound;

  /// No description provided for @pairErrorPassFull.
  ///
  /// In en, this message translates to:
  /// **'This pass is already in use on all its devices. Ask the organizer to free a place.'**
  String get pairErrorPassFull;

  /// No description provided for @pairErrorTooMany.
  ///
  /// In en, this message translates to:
  /// **'Too many attempts. Wait a little and try again.'**
  String get pairErrorTooMany;

  /// No description provided for @pairErrorTooManyWait.
  ///
  /// In en, this message translates to:
  /// **'Too many attempts. Try again in {seconds} s.'**
  String pairErrorTooManyWait(int seconds);

  /// No description provided for @pairErrorNetwork.
  ///
  /// In en, this message translates to:
  /// **'Could not reach the server. Check the connection and try again.'**
  String get pairErrorNetwork;

  /// No description provided for @pairControllerNameLabel.
  ///
  /// In en, this message translates to:
  /// **'Your name (for controllers, optional)'**
  String get pairControllerNameLabel;

  /// No description provided for @pairRevoked.
  ///
  /// In en, this message translates to:
  /// **'This phone was disconnected. Connect it again with a new link or code.'**
  String get pairRevoked;

  /// No description provided for @notAvailableYet.
  ///
  /// In en, this message translates to:
  /// **'This will appear with the next server update.'**
  String get notAvailableYet;

  /// No description provided for @pairErrorBadResponse.
  ///
  /// In en, this message translates to:
  /// **'The server sent an answer the app cannot read. Try again later.'**
  String get pairErrorBadResponse;

  /// No description provided for @pairRevokedBy.
  ///
  /// In en, this message translates to:
  /// **'The organization {org} disconnected this phone. Connect it again with a new link or code.'**
  String pairRevokedBy(String org);

  /// No description provided for @pairOtherOrgsTitle.
  ///
  /// In en, this message translates to:
  /// **'This phone is still connected to:'**
  String get pairOtherOrgsTitle;

  /// No description provided for @pairOpenOrg.
  ///
  /// In en, this message translates to:
  /// **'Open {org}'**
  String pairOpenOrg(String org);

  /// No description provided for @pairAnotherTitle.
  ///
  /// In en, this message translates to:
  /// **'Connect another organization?'**
  String get pairAnotherTitle;

  /// No description provided for @pairAnotherBody.
  ///
  /// In en, this message translates to:
  /// **'This phone is already connected. The link adds one more organization; the current one stays.'**
  String get pairAnotherBody;

  /// No description provided for @pairAnotherConfirm.
  ///
  /// In en, this message translates to:
  /// **'Connect'**
  String get pairAnotherConfirm;

  /// No description provided for @scanModeTitle.
  ///
  /// In en, this message translates to:
  /// **'Scan mode'**
  String get scanModeTitle;

  /// No description provided for @entryMode.
  ///
  /// In en, this message translates to:
  /// **'Entry'**
  String get entryMode;

  /// No description provided for @uniqueEntriesHint.
  ///
  /// In en, this message translates to:
  /// **'Each ticket is counted once. Exits do not reduce the count.'**
  String get uniqueEntriesHint;

  /// No description provided for @entryExitHint.
  ///
  /// In en, this message translates to:
  /// **'Tap the session to choose Entry or Exit.'**
  String get entryExitHint;

  /// No description provided for @exitMode.
  ///
  /// In en, this message translates to:
  /// **'Exit'**
  String get exitMode;

  /// No description provided for @exitOnline.
  ///
  /// In en, this message translates to:
  /// **'Exit · Online only'**
  String get exitOnline;

  /// No description provided for @exitHint.
  ///
  /// In en, this message translates to:
  /// **'Scan when the guest leaves. A confirmed exit permits re-entry. Switch back to entry mode to admit guests.'**
  String get exitHint;

  /// No description provided for @exitDone.
  ///
  /// In en, this message translates to:
  /// **'Exit recorded. Re-entry allowed'**
  String get exitDone;

  /// No description provided for @exitDenied.
  ///
  /// In en, this message translates to:
  /// **'Exit refused'**
  String get exitDenied;

  /// No description provided for @exitUnknown.
  ///
  /// In en, this message translates to:
  /// **'Exit not confirmed'**
  String get exitUnknown;

  /// No description provided for @exitRetry.
  ///
  /// In en, this message translates to:
  /// **'Check your connection, sync entries and scan again in Exit mode.'**
  String get exitRetry;

  /// No description provided for @scanModeInstant.
  ///
  /// In en, this message translates to:
  /// **'Instant'**
  String get scanModeInstant;

  /// No description provided for @scanModeInstantHint.
  ///
  /// In en, this message translates to:
  /// **'A green result closes by itself and scanning continues.'**
  String get scanModeInstantHint;

  /// No description provided for @scanModeConfirm.
  ///
  /// In en, this message translates to:
  /// **'With confirmation'**
  String get scanModeConfirm;

  /// No description provided for @scanModeConfirmHint.
  ///
  /// In en, this message translates to:
  /// **'Every result stays on screen until you tap it.'**
  String get scanModeConfirmHint;

  /// No description provided for @scanModeCheckOnly.
  ///
  /// In en, this message translates to:
  /// **'Check only'**
  String get scanModeCheckOnly;

  /// No description provided for @scanModeCheckOnlyHint.
  ///
  /// In en, this message translates to:
  /// **'Tickets are checked but NOT marked as entered.'**
  String get scanModeCheckOnlyHint;

  /// No description provided for @scanModeButton.
  ///
  /// In en, this message translates to:
  /// **'Mode: {mode}'**
  String scanModeButton(String mode);

  /// No description provided for @checkOnlyBanner.
  ///
  /// In en, this message translates to:
  /// **'CHECK ONLY. Not marked as entered.'**
  String get checkOnlyBanner;

  /// No description provided for @resultValidCheckOnly.
  ///
  /// In en, this message translates to:
  /// **'TICKET VALID'**
  String get resultValidCheckOnly;

  /// No description provided for @scanManualButton.
  ///
  /// In en, this message translates to:
  /// **'Enter code'**
  String get scanManualButton;

  /// No description provided for @scanManualTitle.
  ///
  /// In en, this message translates to:
  /// **'Enter the code on the ticket'**
  String get scanManualTitle;

  /// No description provided for @scanManualField.
  ///
  /// In en, this message translates to:
  /// **'Ticket code'**
  String get scanManualField;

  /// No description provided for @scanManualSubmit.
  ///
  /// In en, this message translates to:
  /// **'Check'**
  String get scanManualSubmit;

  /// No description provided for @orgSwitcherTitle.
  ///
  /// In en, this message translates to:
  /// **'Organizations'**
  String get orgSwitcherTitle;

  /// No description provided for @orgConnectAnother.
  ///
  /// In en, this message translates to:
  /// **'Connect another organization'**
  String get orgConnectAnother;

  /// No description provided for @scanManualBusy.
  ///
  /// In en, this message translates to:
  /// **'Another scan is being processed, so the code {code} was not sent. It is kept.'**
  String scanManualBusy(String code);

  /// No description provided for @scanManualBusyAgain.
  ///
  /// In en, this message translates to:
  /// **'Enter again'**
  String get scanManualBusyAgain;

  /// No description provided for @scanTorch.
  ///
  /// In en, this message translates to:
  /// **'Torch'**
  String get scanTorch;

  /// No description provided for @scanCameraErrorTitle.
  ///
  /// In en, this message translates to:
  /// **'The camera is not available'**
  String get scanCameraErrorTitle;

  /// No description provided for @scanCameraDenied.
  ///
  /// In en, this message translates to:
  /// **'Camera access was refused. Allow it in the phone settings, or enter codes by hand.'**
  String get scanCameraDenied;

  /// No description provided for @scanCameraFailed.
  ///
  /// In en, this message translates to:
  /// **'The camera could not start. You can still enter codes by hand.'**
  String get scanCameraFailed;

  /// No description provided for @scanOpenSettings.
  ///
  /// In en, this message translates to:
  /// **'Open settings'**
  String get scanOpenSettings;

  /// No description provided for @scanCameraRetry.
  ///
  /// In en, this message translates to:
  /// **'Try the camera again'**
  String get scanCameraRetry;

  /// No description provided for @reasonExitDisabled.
  ///
  /// In en, this message translates to:
  /// **'Exit is not enabled for this session'**
  String get reasonExitDisabled;

  /// No description provided for @refundPending.
  ///
  /// In en, this message translates to:
  /// **'Refund in progress. Do not admit. Contact the organizer.'**
  String get refundPending;

  /// No description provided for @nonAdmitting.
  ///
  /// In en, this message translates to:
  /// **'This code is for merchandise. Ask for the event admission ticket.'**
  String get nonAdmitting;

  /// No description provided for @pairAfterScan.
  ///
  /// In en, this message translates to:
  /// **'Close the session and open the link again to connect another organization.'**
  String get pairAfterScan;

  /// No description provided for @retryRejected.
  ///
  /// In en, this message translates to:
  /// **'Send again'**
  String get retryRejected;

  /// No description provided for @reasonNotInside.
  ///
  /// In en, this message translates to:
  /// **'This ticket has not entered'**
  String get reasonNotInside;

  /// No description provided for @reasonOther.
  ///
  /// In en, this message translates to:
  /// **'Refused by the server'**
  String get reasonOther;

  /// No description provided for @scanNotConfirmedTitle.
  ///
  /// In en, this message translates to:
  /// **'NOT CONFIRMED'**
  String get scanNotConfirmedTitle;

  /// No description provided for @scanNotConfirmedBody.
  ///
  /// In en, this message translates to:
  /// **'No connection. The scan was not confirmed. Scan again.'**
  String get scanNotConfirmedBody;

  /// No description provided for @scanNotConfirmedAgain.
  ///
  /// In en, this message translates to:
  /// **'Scan again'**
  String get scanNotConfirmedAgain;

  /// No description provided for @passClosedTitle.
  ///
  /// In en, this message translates to:
  /// **'This pass is closed'**
  String get passClosedTitle;

  /// No description provided for @passClosedBody.
  ///
  /// In en, this message translates to:
  /// **'Your pass expired or the organizer closed it. Scanning has stopped. Ask the organizer to extend your pass or issue a new one. To reconnect, open their link or enter the 8-character code.'**
  String get passClosedBody;

  /// No description provided for @passClosedBanner.
  ///
  /// In en, this message translates to:
  /// **'Your pass expired or was closed. Ask the organizer to extend it or issue a new pass.'**
  String get passClosedBanner;

  /// No description provided for @undoLast.
  ///
  /// In en, this message translates to:
  /// **'Last: {label} admitted'**
  String undoLast(String label);

  /// No description provided for @undoButton.
  ///
  /// In en, this message translates to:
  /// **'Undo'**
  String get undoButton;

  /// No description provided for @undoConfirmTitle.
  ///
  /// In en, this message translates to:
  /// **'Undo this entry?'**
  String get undoConfirmTitle;

  /// No description provided for @undoConfirmBody.
  ///
  /// In en, this message translates to:
  /// **'{label} will be marked as not entered.'**
  String undoConfirmBody(String label);

  /// No description provided for @undoConfirmYes.
  ///
  /// In en, this message translates to:
  /// **'Undo entry'**
  String get undoConfirmYes;

  /// No description provided for @undoDone.
  ///
  /// In en, this message translates to:
  /// **'Entry undone.'**
  String get undoDone;

  /// No description provided for @undoTooLate.
  ///
  /// In en, this message translates to:
  /// **'Too late to undo this entry.'**
  String get undoTooLate;

  /// No description provided for @undoNotYours.
  ///
  /// In en, this message translates to:
  /// **'This entry was made by another controller.'**
  String get undoNotYours;

  /// No description provided for @undoNothing.
  ///
  /// In en, this message translates to:
  /// **'Nothing to undo.'**
  String get undoNothing;

  /// No description provided for @undoOther.
  ///
  /// In en, this message translates to:
  /// **'Could not undo this entry.'**
  String get undoOther;

  /// No description provided for @overrideNotAllowed.
  ///
  /// In en, this message translates to:
  /// **'This device may not decide on this ticket.'**
  String get overrideNotAllowed;

  /// No description provided for @resultByPhone.
  ///
  /// In en, this message translates to:
  /// **'Decided by this phone'**
  String get resultByPhone;

  /// No description provided for @syncNoticeRefused.
  ///
  /// In en, this message translates to:
  /// **'This phone let in {ticket}, but the server refused it: {reason}'**
  String syncNoticeRefused(String ticket, String reason);

  /// No description provided for @syncNoticeConflict.
  ///
  /// In en, this message translates to:
  /// **'Another entry of {ticket} came first. The server counts that one.'**
  String syncNoticeConflict(String ticket);

  /// No description provided for @syncNoticeOk.
  ///
  /// In en, this message translates to:
  /// **'Got it'**
  String get syncNoticeOk;

  /// No description provided for @scanNotSavedNotice.
  ///
  /// In en, this message translates to:
  /// **'This scan could not be saved on the phone. Keep the app open until the phone is online.'**
  String get scanNotSavedNotice;

  /// No description provided for @unpairUnsentBody.
  ///
  /// In en, this message translates to:
  /// **'{count, plural, one{1 scan was not sent. Disconnect anyway?} other{{count} scans were not sent. Disconnect anyway?}}'**
  String unpairUnsentBody(int count);

  /// No description provided for @leaveQueueTitle.
  ///
  /// In en, this message translates to:
  /// **'Scans not uploaded'**
  String get leaveQueueTitle;

  /// No description provided for @leaveQueueBody.
  ///
  /// In en, this message translates to:
  /// **'{count, plural, one{1 scan is saved on this phone and not uploaded yet. It is safe, but the organizer will not see it until the phone is online.} other{{count} scans are saved on this phone and not uploaded yet. They are safe, but the organizer will not see them until the phone is online.}}'**
  String leaveQueueBody(int count);

  /// No description provided for @leaveStay.
  ///
  /// In en, this message translates to:
  /// **'Stay'**
  String get leaveStay;

  /// No description provided for @leaveAnyway.
  ///
  /// In en, this message translates to:
  /// **'Leave anyway'**
  String get leaveAnyway;

  /// No description provided for @repairUnsentBody.
  ///
  /// In en, this message translates to:
  /// **'{count, plural, one{1 scan of this organization was not sent. Connect anyway? It will be lost.} other{{count} scans of this organization were not sent. Connect anyway? They will be lost.}}'**
  String repairUnsentBody(int count);

  /// No description provided for @pairErrorUnsentKept.
  ///
  /// In en, this message translates to:
  /// **'Not connected: this phone still has scans of this organization that were not sent. Connect again when it is online.'**
  String get pairErrorUnsentKept;

  /// No description provided for @notAcceptedNotice.
  ///
  /// In en, this message translates to:
  /// **'{count, plural, one{1 scan was not accepted by the server. It is kept on this phone.} other{{count} scans were not accepted by the server. They are kept on this phone.}}'**
  String notAcceptedNotice(int count);

  /// No description provided for @syncNoticeAdmittedByServer.
  ///
  /// In en, this message translates to:
  /// **'This phone refused {ticket}, but the server let it in.'**
  String syncNoticeAdmittedByServer(String ticket);

  /// No description provided for @setAsideNotice.
  ///
  /// In en, this message translates to:
  /// **'{count, plural, one{1 saved scan file could not be opened. Its scans were not uploaded.} other{{count} saved scan files could not be opened. Their scans were not uploaded.}}'**
  String setAsideNotice(int count);

  /// No description provided for @syncNoticeUndoRefused.
  ///
  /// In en, this message translates to:
  /// **'The server did not accept undoing the entry of {ticket}: the ticket stays entered.'**
  String syncNoticeUndoRefused(String ticket);

  /// No description provided for @resultTimeSuspect.
  ///
  /// In en, this message translates to:
  /// **'Clock not verified: the entry time may be wrong.'**
  String get resultTimeSuspect;

  /// No description provided for @orderNotEntered.
  ///
  /// In en, this message translates to:
  /// **'{count, plural, one{{count} more ticket of the order has not entered} other{{count} more tickets of the order have not entered}}'**
  String orderNotEntered(int count);

  /// No description provided for @reasonNotRecorded.
  ///
  /// In en, this message translates to:
  /// **'This phone could not record the entry. Scan again or check on another phone.'**
  String get reasonNotRecorded;

  /// No description provided for @scanCopyExpired.
  ///
  /// In en, this message translates to:
  /// **'Offline copy expired'**
  String get scanCopyExpired;

  /// No description provided for @scanClockUntrusted.
  ///
  /// In en, this message translates to:
  /// **'Phone clock is unreliable. Connect to verify the time.'**
  String get scanClockUntrusted;

  /// No description provided for @scanRefreshCopy.
  ///
  /// In en, this message translates to:
  /// **'Refresh copy'**
  String get scanRefreshCopy;

  /// No description provided for @offlineOffBackup.
  ///
  /// In en, this message translates to:
  /// **'Offline mode is off: this phone could not keep its saved scans out of backups. Scanning works only with a connection.'**
  String get offlineOffBackup;

  /// No description provided for @notAcceptedShow.
  ///
  /// In en, this message translates to:
  /// **'Show'**
  String get notAcceptedShow;

  /// No description provided for @notAcceptedTitle.
  ///
  /// In en, this message translates to:
  /// **'Scans not accepted'**
  String get notAcceptedTitle;

  /// No description provided for @notAcceptedIntro.
  ///
  /// In en, this message translates to:
  /// **'The server did not accept these scans. They stay on this phone until you delete them. While they are here, the phone stays connected to this organization.'**
  String get notAcceptedIntro;

  /// No description provided for @notAcceptedEmpty.
  ///
  /// In en, this message translates to:
  /// **'No scans here.'**
  String get notAcceptedEmpty;

  /// No description provided for @notAcceptedPhone.
  ///
  /// In en, this message translates to:
  /// **'Phone: {verdict}'**
  String notAcceptedPhone(String verdict);

  /// No description provided for @notAcceptedServer.
  ///
  /// In en, this message translates to:
  /// **'Server: {reason}'**
  String notAcceptedServer(String reason);

  /// No description provided for @phoneVerdictAdmitted.
  ///
  /// In en, this message translates to:
  /// **'let in'**
  String get phoneVerdictAdmitted;

  /// No description provided for @phoneVerdictRefused.
  ///
  /// In en, this message translates to:
  /// **'refused'**
  String get phoneVerdictRefused;

  /// No description provided for @phoneVerdictNeedsDecision.
  ///
  /// In en, this message translates to:
  /// **'not in the list'**
  String get phoneVerdictNeedsDecision;

  /// No description provided for @phoneVerdictOther.
  ///
  /// In en, this message translates to:
  /// **'other'**
  String get phoneVerdictOther;

  /// No description provided for @notAcceptedDelete.
  ///
  /// In en, this message translates to:
  /// **'Delete these scans'**
  String get notAcceptedDelete;

  /// No description provided for @notAcceptedDeleteBody.
  ///
  /// In en, this message translates to:
  /// **'{count, plural, one{Delete 1 scan? It is not sent to the server and cannot be restored.} other{Delete {count} scans? They are not sent to the server and cannot be restored.}}'**
  String notAcceptedDeleteBody(int count);

  /// No description provided for @notAcceptedDeleteYes.
  ///
  /// In en, this message translates to:
  /// **'Delete'**
  String get notAcceptedDeleteYes;

  /// No description provided for @keptTitle.
  ///
  /// In en, this message translates to:
  /// **'Scans on this phone will be deleted'**
  String get keptTitle;

  /// No description provided for @keptNotAccepted.
  ///
  /// In en, this message translates to:
  /// **'{count, plural, one{1 scan was not accepted by the server.} other{{count} scans were not accepted by the server.}}'**
  String keptNotAccepted(int count);

  /// No description provided for @keptUnreadable.
  ///
  /// In en, this message translates to:
  /// **'{count, plural, one{1 saved scan file cannot be read on this phone.} other{{count} saved scan files cannot be read on this phone.}}'**
  String keptUnreadable(int count);

  /// No description provided for @keptUnknown.
  ///
  /// In en, this message translates to:
  /// **'The phone could not check its saved scans. Some may not have reached the server.'**
  String get keptUnknown;

  /// No description provided for @keptQuestion.
  ///
  /// In en, this message translates to:
  /// **'They are deleted if you continue. Continue anyway?'**
  String get keptQuestion;

  /// No description provided for @keptContinue.
  ///
  /// In en, this message translates to:
  /// **'Continue'**
  String get keptContinue;

  /// No description provided for @undoNotRecorded.
  ///
  /// In en, this message translates to:
  /// **'This phone could not record the undo. The entry still counts. Try again.'**
  String get undoNotRecorded;

  /// No description provided for @guestsUnavailable.
  ///
  /// In en, this message translates to:
  /// **'The guest list is not available here: this phone has no guest names.'**
  String get guestsUnavailable;

  /// No description provided for @guestsNoCopy.
  ///
  /// In en, this message translates to:
  /// **'This session\'s list is not on the phone yet. Connect to the internet and open it again.'**
  String get guestsNoCopy;

  /// No description provided for @guestRefunded.
  ///
  /// In en, this message translates to:
  /// **'Refunded'**
  String get guestRefunded;

  /// No description provided for @undoMark.
  ///
  /// In en, this message translates to:
  /// **'Undo mark'**
  String get undoMark;

  /// No description provided for @markRefusedUsed.
  ///
  /// In en, this message translates to:
  /// **'Already entered.'**
  String get markRefusedUsed;

  /// No description provided for @markRefusedInvalid.
  ///
  /// In en, this message translates to:
  /// **'This ticket is cancelled or refunded.'**
  String get markRefusedInvalid;

  /// No description provided for @markRefusedOther.
  ///
  /// In en, this message translates to:
  /// **'The mark was not accepted.'**
  String get markRefusedOther;

  /// No description provided for @markFailed.
  ///
  /// In en, this message translates to:
  /// **'Could not mark this guest. Try again.'**
  String get markFailed;

  /// No description provided for @markNotRecorded.
  ///
  /// In en, this message translates to:
  /// **'This phone could not record the mark. Try again.'**
  String get markNotRecorded;

  /// No description provided for @summaryUpdatedAt.
  ///
  /// In en, this message translates to:
  /// **'Updated {time}'**
  String summaryUpdatedAt(String time);

  /// No description provided for @summaryNoCopy.
  ///
  /// In en, this message translates to:
  /// **'This phone has no copy of the session yet. Connect to the internet to download it.'**
  String get summaryNoCopy;

  /// No description provided for @summaryGateUnknown.
  ///
  /// In en, this message translates to:
  /// **'Entrance not known'**
  String get summaryGateUnknown;

  /// No description provided for @summaryNoCategory.
  ///
  /// In en, this message translates to:
  /// **'No category'**
  String get summaryNoCategory;

  /// No description provided for @summaryRecentEmpty.
  ///
  /// In en, this message translates to:
  /// **'Nobody has entered yet.'**
  String get summaryRecentEmpty;

  /// No description provided for @summarySearchHint.
  ///
  /// In en, this message translates to:
  /// **'Find a guest: name, order or ticket'**
  String get summarySearchHint;

  /// No description provided for @summarySearchAction.
  ///
  /// In en, this message translates to:
  /// **'Open the guest list'**
  String get summarySearchAction;

  /// No description provided for @conflictsTitle.
  ///
  /// In en, this message translates to:
  /// **'Conflicts'**
  String get conflictsTitle;

  /// No description provided for @summaryConflictsOpenHint.
  ///
  /// In en, this message translates to:
  /// **'Tickets that went in more than once'**
  String get summaryConflictsOpenHint;

  /// No description provided for @conflictsMore.
  ///
  /// In en, this message translates to:
  /// **'{count}+ conflicts'**
  String conflictsMore(int count);

  /// No description provided for @conflictsUnavailable.
  ///
  /// In en, this message translates to:
  /// **'Conflicts are shown on the organizer\'s device only.'**
  String get conflictsUnavailable;

  /// No description provided for @conflictsSessionGone.
  ///
  /// In en, this message translates to:
  /// **'This session is no longer available to this device.'**
  String get conflictsSessionGone;

  /// No description provided for @conflictsLoadedAt.
  ///
  /// In en, this message translates to:
  /// **'List loaded at {time}'**
  String conflictsLoadedAt(String time);

  /// No description provided for @conflictsOfflineAt.
  ///
  /// In en, this message translates to:
  /// **'No connection. List loaded at {time}'**
  String conflictsOfflineAt(String time);

  /// No description provided for @conflictsCut.
  ///
  /// In en, this message translates to:
  /// **'Showing the first {count} conflicts.'**
  String conflictsCut(int count);

  /// No description provided for @conflictsFirst.
  ///
  /// In en, this message translates to:
  /// **'First entry'**
  String get conflictsFirst;

  /// No description provided for @conflictsSecond.
  ///
  /// In en, this message translates to:
  /// **'Second entry'**
  String get conflictsSecond;

  /// No description provided for @conflictsSourceArenaApp.
  ///
  /// In en, this message translates to:
  /// **'Arena app'**
  String get conflictsSourceArenaApp;

  /// No description provided for @conflictsSourceMacs.
  ///
  /// In en, this message translates to:
  /// **'MACS'**
  String get conflictsSourceMacs;

  /// No description provided for @conflictsSourceArenaScanner.
  ///
  /// In en, this message translates to:
  /// **'Arena scanner'**
  String get conflictsSourceArenaScanner;

  /// No description provided for @conflictsSourceLegacy.
  ///
  /// In en, this message translates to:
  /// **'Old scanner'**
  String get conflictsSourceLegacy;

  /// No description provided for @conflictsMarkOffline.
  ///
  /// In en, this message translates to:
  /// **'Offline'**
  String get conflictsMarkOffline;

  /// No description provided for @conflictsMarkTimeSuspect.
  ///
  /// In en, this message translates to:
  /// **'Time not trusted'**
  String get conflictsMarkTimeSuspect;

  /// No description provided for @settingsAppearance.
  ///
  /// In en, this message translates to:
  /// **'Appearance'**
  String get settingsAppearance;

  /// No description provided for @themeSystem.
  ///
  /// In en, this message translates to:
  /// **'Same as the phone'**
  String get themeSystem;

  /// No description provided for @themeLight.
  ///
  /// In en, this message translates to:
  /// **'Light'**
  String get themeLight;

  /// No description provided for @themeDark.
  ///
  /// In en, this message translates to:
  /// **'Dark'**
  String get themeDark;

  /// No description provided for @settingsHelp.
  ///
  /// In en, this message translates to:
  /// **'Help'**
  String get settingsHelp;

  /// No description provided for @settingsSendLog.
  ///
  /// In en, this message translates to:
  /// **'Send log'**
  String get settingsSendLog;

  /// No description provided for @settingsWriteSupport.
  ///
  /// In en, this message translates to:
  /// **'Write to support'**
  String get settingsWriteSupport;

  /// No description provided for @settingsLogHint.
  ///
  /// In en, this message translates to:
  /// **'The log has no ticket codes, guest names, e-mail addresses or tokens. You choose where to send it.'**
  String get settingsLogHint;

  /// No description provided for @logShareSubject.
  ///
  /// In en, this message translates to:
  /// **'Arena MACS log'**
  String get logShareSubject;

  /// No description provided for @logShareFailed.
  ///
  /// In en, this message translates to:
  /// **'Could not open the share menu.'**
  String get logShareFailed;

  /// No description provided for @supportNoAddress.
  ///
  /// In en, this message translates to:
  /// **'The support address is not set in this version of the app.'**
  String get supportNoAddress;

  /// No description provided for @supportMailSubject.
  ///
  /// In en, this message translates to:
  /// **'Arena MACS: help needed'**
  String get supportMailSubject;

  /// No description provided for @supportMailIntro.
  ///
  /// In en, this message translates to:
  /// **'Describe what happened:'**
  String get supportMailIntro;

  /// No description provided for @supportMailFailed.
  ///
  /// In en, this message translates to:
  /// **'No mail app was found on this phone.'**
  String get supportMailFailed;

  /// No description provided for @organizerPinTitle.
  ///
  /// In en, this message translates to:
  /// **'Organizer PIN'**
  String get organizerPinTitle;

  /// No description provided for @organizerPinPrompt.
  ///
  /// In en, this message translates to:
  /// **'Enter the organizer PIN to leave this controller pass.'**
  String get organizerPinPrompt;

  /// No description provided for @organizerPinCurrent.
  ///
  /// In en, this message translates to:
  /// **'Current PIN'**
  String get organizerPinCurrent;

  /// No description provided for @organizerPinNew.
  ///
  /// In en, this message translates to:
  /// **'New PIN'**
  String get organizerPinNew;

  /// No description provided for @organizerPinRepeat.
  ///
  /// In en, this message translates to:
  /// **'Repeat new PIN'**
  String get organizerPinRepeat;

  /// No description provided for @organizerPinSixDigits.
  ///
  /// In en, this message translates to:
  /// **'Use a six-digit PIN.'**
  String get organizerPinSixDigits;

  /// No description provided for @organizerPinMismatch.
  ///
  /// In en, this message translates to:
  /// **'The new PINs do not match.'**
  String get organizerPinMismatch;

  /// No description provided for @organizerPinWrong.
  ///
  /// In en, this message translates to:
  /// **'The PIN could not be verified.'**
  String get organizerPinWrong;

  /// No description provided for @organizerPinLocked.
  ///
  /// In en, this message translates to:
  /// **'Too many attempts. Try again later.'**
  String get organizerPinLocked;

  /// No description provided for @organizerPinUnavailable.
  ///
  /// In en, this message translates to:
  /// **'Could not access the PIN on this phone.'**
  String get organizerPinUnavailable;

  /// No description provided for @organizerPinForgot.
  ///
  /// In en, this message translates to:
  /// **'Forgot PIN'**
  String get organizerPinForgot;

  /// No description provided for @organizerPinRequired.
  ///
  /// In en, this message translates to:
  /// **'Enter the organizer PIN to continue.'**
  String get organizerPinRequired;

  /// No description provided for @pairErrorStoragePending.
  ///
  /// In en, this message translates to:
  /// **'This pairing is still being saved. You can keep scanning in the organization already in use.'**
  String get pairErrorStoragePending;

  /// No description provided for @organizationSelectionPending.
  ///
  /// In en, this message translates to:
  /// **'The organization is still switching. Keep the phone with you until this message closes.'**
  String get organizationSelectionPending;

  /// No description provided for @organizationSelectionFailed.
  ///
  /// In en, this message translates to:
  /// **'Could not save your choice of organization. Try again.'**
  String get organizationSelectionFailed;

  /// No description provided for @organizationRefreshUncertain.
  ///
  /// In en, this message translates to:
  /// **'The last sign-in could not be confirmed. Ask your organizer for a new pairing code. Pending scans are still on this phone. Review the saved scans warning before pairing again.'**
  String get organizationRefreshUncertain;

  /// No description provided for @keptRevokedRecords.
  ///
  /// In en, this message translates to:
  /// **'{count, plural, one{1 entry record did not reach the server (organization {org}, phone revoked).} other{{count} entry records did not reach the server (organization {org}, phone revoked).}}'**
  String keptRevokedRecords(int count, String org);

  /// No description provided for @keptRevokedFilesOnly.
  ///
  /// In en, this message translates to:
  /// **'Organization {org} revoked this phone. Saved entry records are still on it.'**
  String keptRevokedFilesOnly(String org);

  /// No description provided for @keptRevokedHint.
  ///
  /// In en, this message translates to:
  /// **'This phone can no longer upload them. Send the export to your organizer.'**
  String get keptRevokedHint;

  /// No description provided for @keptRevokedExport.
  ///
  /// In en, this message translates to:
  /// **'Send export'**
  String get keptRevokedExport;

  /// No description provided for @keptRevokedExportSubject.
  ///
  /// In en, this message translates to:
  /// **'Arena scanner: entry records not delivered to the server'**
  String get keptRevokedExportSubject;

  /// No description provided for @keptRevokedClear.
  ///
  /// In en, this message translates to:
  /// **'Clear'**
  String get keptRevokedClear;

  /// No description provided for @keptRevokedClearTitle.
  ///
  /// In en, this message translates to:
  /// **'Delete the entry records?'**
  String get keptRevokedClearTitle;

  /// No description provided for @keptRevokedClearBody.
  ///
  /// In en, this message translates to:
  /// **'{count, plural, one{1 entry record will be deleted from this phone for good. Send the export first.} other{{count} entry records will be deleted from this phone for good. Send the export first.}}'**
  String keptRevokedClearBody(int count);

  /// No description provided for @keptRevokedClearConfirm.
  ///
  /// In en, this message translates to:
  /// **'Delete'**
  String get keptRevokedClearConfirm;

  /// No description provided for @keptRevokedClearFailed.
  ///
  /// In en, this message translates to:
  /// **'The records were not deleted.'**
  String get keptRevokedClearFailed;

  /// No description provided for @scanReadyNext.
  ///
  /// In en, this message translates to:
  /// **'Ready to scan'**
  String get scanReadyNext;

  /// No description provided for @scanRestartHeld.
  ///
  /// In en, this message translates to:
  /// **'Camera restarted. Move the ticket out of view for a second, then show it again.'**
  String get scanRestartHeld;

  /// No description provided for @scanDirectionHeld.
  ///
  /// In en, this message translates to:
  /// **'Direction changed. Move the ticket out of view for a second, then show it again.'**
  String get scanDirectionHeld;

  /// No description provided for @scanRemoveTicket.
  ///
  /// In en, this message translates to:
  /// **'Ticket already checked. Move it out of view.'**
  String get scanRemoveTicket;

  /// No description provided for @scanCheckingTicket.
  ///
  /// In en, this message translates to:
  /// **'Checking ticket…'**
  String get scanCheckingTicket;

  /// No description provided for @organizerPinForgotHelp.
  ///
  /// In en, this message translates to:
  /// **'The organizer knows the PIN. If it is forgotten, the organizer revokes this phone in the bot: “Controllers” → the device. This phone cannot be disconnected without the PIN.'**
  String get organizerPinForgotHelp;
}

class _AppLocalizationsDelegate
    extends LocalizationsDelegate<AppLocalizations> {
  const _AppLocalizationsDelegate();

  @override
  Future<AppLocalizations> load(Locale locale) {
    return SynchronousFuture<AppLocalizations>(lookupAppLocalizations(locale));
  }

  @override
  bool isSupported(Locale locale) =>
      <String>['cs', 'en', 'es', 'he', 'ru'].contains(locale.languageCode);

  @override
  bool shouldReload(_AppLocalizationsDelegate old) => false;
}

AppLocalizations lookupAppLocalizations(Locale locale) {
  // Lookup logic when only language code is specified.
  switch (locale.languageCode) {
    case 'cs':
      return AppLocalizationsCs();
    case 'en':
      return AppLocalizationsEn();
    case 'es':
      return AppLocalizationsEs();
    case 'he':
      return AppLocalizationsHe();
    case 'ru':
      return AppLocalizationsRu();
  }

  throw FlutterError(
      'AppLocalizations.delegate failed to load unsupported locale "$locale". This is likely '
      'an issue with the localizations generation tool. Please file an issue '
      'on GitHub with a reproducible sample app and the gen-l10n configuration '
      'that was used.');
}
