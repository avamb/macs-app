// ignore: unused_import
import 'package:intl/intl.dart' as intl;
import 'app_localizations.dart';

// ignore_for_file: type=lint

/// The translations for Czech (`cs`).
class AppLocalizationsCs extends AppLocalizations {
  AppLocalizationsCs([String locale = 'cs']) : super(locale);

  @override
  String get appTitle => 'Arena: kontrola vstupu';

  @override
  String get navSessions => 'Představení';

  @override
  String get navControllers => 'Kontroloři';

  @override
  String get navSettings => 'Nastavení';

  @override
  String get pairTitle => 'Propojte tento telefon';

  @override
  String get pairSubtitle =>
      'Otevřete odkaz z Telegramu nebo zadejte 8místný kód.';

  @override
  String get pairFieldLabel => 'Odkaz nebo kód';

  @override
  String get pairButton => 'Propojit';

  @override
  String get pairErrorInvalid => 'Odkaz nebo kód není platný.';

  @override
  String get pairDemoHint =>
      'Zkušební kódy: ORG00001 (organizátor), CTL00001 (kontrolor).';

  @override
  String get sessionsTitle => 'Představení';

  @override
  String get tabToday => 'Dnes';

  @override
  String get tabUpcoming => 'Nadcházející';

  @override
  String get tabPast => 'Proběhlá';

  @override
  String get searchSessionsHint => 'Hledat podle názvu nebo místa';

  @override
  String get sessionsEmpty => 'Žádná představení.';

  @override
  String sessionEnteredOfTotal(int entered, int total) {
    return 'Vstoupilo $entered z $total';
  }

  @override
  String get scanTitle => 'Skenování';

  @override
  String get scanCameraPlaceholder =>
      'Zde se zobrazí kamera. V této verzi není připojena.';

  @override
  String scanEnteredOfTotal(int entered, int total) {
    return 'Vstoupilo $entered z $total';
  }

  @override
  String get connOnline => 'Online';

  @override
  String get connOffline => 'Offline';

  @override
  String get connSyncing => 'Synchronizace';

  @override
  String unsyncedScans(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count skenování neodesláno',
      few: '$count skenování neodeslána',
      one: '1 skenování neodesláno',
      zero: 'Všechna skenování odeslána',
    );
    return '$_temp0';
  }

  @override
  String get resultValid => 'VSTUP POVOLEN';

  @override
  String get resultInvalid => 'ZAMÍTNUTO';

  @override
  String get resultUsed => 'JIŽ POUŽITO';

  @override
  String get reasonNotFound => 'Vstupenka nenalezena';

  @override
  String get reasonWrongSession => 'Vstupenka je na jiné představení';

  @override
  String get reasonRevoked => 'Vstupenka byla zrušena nebo vrácena';

  @override
  String enteredAt(String time) {
    return 'Vstoupil v $time';
  }

  @override
  String get vipBadge => 'VIP';

  @override
  String get dismissResult => 'Klepnutím pokračujte';

  @override
  String get demoSectionTitle => 'Zkušební skeny (bez kamery)';

  @override
  String get demoValid => 'Platná vstupenka';

  @override
  String get demoVip => 'VIP vstupenka';

  @override
  String get demoUsed => 'Použitá vstupenka';

  @override
  String get demoInvalid => 'Neznámý kód';

  @override
  String get guestsTitle => 'Seznam hostů';

  @override
  String get guestsSearchHint => 'Jméno, objednávka nebo číslo vstupenky';

  @override
  String get filterNotEntered => 'Nevstoupili';

  @override
  String get filterVip => 'VIP';

  @override
  String get guestsEmpty => 'Žádní hosté.';

  @override
  String get guestEntered => 'Vstoupil';

  @override
  String get guestNotEntered => 'Nevstoupil';

  @override
  String get guestCancelled => 'Zrušeno';

  @override
  String get markEntered => 'Označit vstup';

  @override
  String markedSnack(String name) {
    return '$name: vstup označen';
  }

  @override
  String orderLabel(String order) {
    return 'Objednávka $order';
  }

  @override
  String ticketLabel(String ticket) {
    return 'Vstupenka $ticket';
  }

  @override
  String get summaryTitle => 'Přehled představení';

  @override
  String get summaryByCategory => 'Podle kategorie';

  @override
  String get summaryByGate => 'Podle vchodu';

  @override
  String get summaryRecent => 'Poslední skeny';

  @override
  String summaryConflicts(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count konfliktů',
      few: '$count konflikty',
      one: '1 konflikt',
      zero: 'Žádné konflikty',
    );
    return '$_temp0';
  }

  @override
  String get openGuests => 'Seznam hostů';

  @override
  String get openScan => 'Skenovat';

  @override
  String get openSummary => 'Přehled';

  @override
  String get controllersTitle => 'Kontroloři';

  @override
  String get passesSection => 'Propustky';

  @override
  String get devicesSection => 'Zařízení';

  @override
  String passValidUntil(String date) {
    return 'Platí do $date';
  }

  @override
  String get passGuestList => 'Vidí seznam hostů';

  @override
  String get passEnabled => 'Zapnuto';

  @override
  String get passDisabled => 'Vypnuto';

  @override
  String deviceLastSeen(String time) {
    return 'Naposledy online $time';
  }

  @override
  String get devicesNone => 'Zatím žádná zařízení.';

  @override
  String get settingsTitle => 'Nastavení';

  @override
  String get settingsSignedInAs => 'Přihlášen jako';

  @override
  String get roleOrganizer => 'Organizátor';

  @override
  String get roleController => 'Kontrolor';

  @override
  String get settingsSound => 'Zvuk';

  @override
  String get settingsLanguage => 'Jazyk';

  @override
  String get languageSystem => 'Podle systému';

  @override
  String get settingsMyDevices => 'Moje zařízení';

  @override
  String get settingsUnpair => 'Odpojit tento telefon';

  @override
  String get unpairConfirmTitle => 'Odpojit tento telefon?';

  @override
  String get unpairConfirmBody =>
      'Pro opětovné připojení budete potřebovat nový odkaz nebo kód.';

  @override
  String get cancel => 'Zrušit';

  @override
  String get confirm => 'Odpojit';
}
