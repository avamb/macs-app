// ignore: unused_import
import 'package:intl/intl.dart' as intl;
import 'app_localizations.dart';

// ignore_for_file: type=lint

/// The translations for Czech (`cs`).
class AppLocalizationsCs extends AppLocalizations {
  AppLocalizationsCs([String locale = 'cs']) : super(locale);

  @override
  String get appTitle => 'Arena MACS';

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
  String sessionsReceivedAt(String time) {
    return 'Bez připojení. Seznam přijat v $time';
  }

  @override
  String get sessionCancelled => 'Zrušeno';

  @override
  String get sessionsHasMore => 'Zobrazeno 200 představení nejbližších dnešku.';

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
  String get reasonWrongSession => 'Vstupenka je na jiné představení';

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
  String get multipleCodes =>
      'V záběru jsou různé kódy. Nic se nezapsalo. Nechte v záběru jednu vstupenku a zkuste to znovu.';

  @override
  String get privateTicketSearch => 'Číslo vstupenky nebo čárový kód';

  @override
  String get guestsSearchHint => 'Jméno, objednávka nebo číslo vstupenky';

  @override
  String get filterNotEntered => 'Nevstoupili';

  @override
  String get filterVip => 'VIP';

  @override
  String get guestsEmpty => 'Žádní hosté.';

  @override
  String get guestInside => 'Uvnitř';

  @override
  String get guestExited => 'Odešel';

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
  String get controllersBotInstructions =>
      'Je-li funkce zapnuta, vyberte v telegramovém botu pro pořadatele stejnou organizaci a otevřete akci → Sales and orders → Controllers. Vyberte průkaz a zobrazte nebo odeberte jeho zařízení. Názvy položek závisí na jazyce bota.';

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
  String get settingsUnpair => 'Smazat data a odpojit telefon';

  @override
  String get unpairConfirmTitle => 'Smazat data a odpojit telefon?';

  @override
  String get unpairEraseFailed =>
      'Telefon nemohl smazat všechna místní data. Zkuste je smazat znovu.';

  @override
  String get unpairConfirmBody =>
      'Všechny organizace připojené k tomuto telefonu budou odpojeny a jejich data se z telefonu smažou: uložená skenování, kopie představení a přihlášení. Pro opětovné připojení budete potřebovat nový odkaz nebo kód.';

  @override
  String get cancel => 'Zrušit';

  @override
  String get confirm => 'Odpojit';

  @override
  String get resultAdmitted => 'VSTUP POVOLEN';

  @override
  String get resultRefused => 'VSTUP ZAMÍTNUT';

  @override
  String get resultNeedsDecision => 'VSTUPENKA NENÍ V SEZNAMU';

  @override
  String get resultNotInTheList => 'NENÍ V SEZNAMU';

  @override
  String get decisionHint =>
      'Není ve staženém seznamu a chybí připojení. Rozhodujete vy.';

  @override
  String get admitButton => 'Pustit dál';

  @override
  String get refuseButton => 'Odmítnout';

  @override
  String get reasonUsed => 'Již vstoupil';

  @override
  String usedGate(String gate) {
    return 'Vchod: $gate';
  }

  @override
  String usedBy(String name) {
    return 'Kontrolor: $name';
  }

  @override
  String get reasonRefunded => 'Vstupenka byla vrácena';

  @override
  String get reasonCancelled => 'Vstupenka byla zrušena';

  @override
  String reasonWrongGate(String gate) {
    return 'Jiný vchod. Použijte: $gate';
  }

  @override
  String reasonGateNotOpen(String time) {
    return 'Vchod se otevře v $time';
  }

  @override
  String get entryWait =>
      'Vstup nebyl zaznamenán. Požádejte hosta, aby počkal. Po otevření vstupenku znovu zkontrolujte. Pokud už mělo být otevřeno, kontaktujte pořadatele a obnovte údaje.';

  @override
  String get entryHelpTitle => 'Jak kontrolovat vstupenky';

  @override
  String get entryHelpBody =>
      'Ověřte název a datum akce. Naskenujte kód nebo vyhledejte hosta a označte příchod. Vpusťte ho až po potvrzení vstupu. Režim kontroly vstup nezaznamenává.';

  @override
  String get venueClock => 'Místní čas místa konání';

  @override
  String get defaultRule => 'Standardně hodinu před začátkem';

  @override
  String get entryDefault => 'Výchozí čas vstupu';

  @override
  String get entryScheduled => 'Otevření vstupu';

  @override
  String get reasonGateNotOpenNoTime => 'Vchod ještě není otevřen';

  @override
  String get reasonSample => 'Ukázková vstupenka, neplatná';

  @override
  String get reasonUnknown => 'Neznámý kód';

  @override
  String ticketInOrder(int n, int total) {
    return 'Vstupenka $n z $total v objednávce';
  }

  @override
  String offlineSince(String time) {
    return 'Bez připojení od $time';
  }

  @override
  String get syncNow => 'Odeslat nyní';

  @override
  String get loadError =>
      'Načtení se nezdařilo. Zkontrolujte připojení a zkuste to znovu.';

  @override
  String get retry => 'Zkusit znovu';

  @override
  String get demoOffline => 'Simulovat výpadek připojení';

  @override
  String get demoRefunded => 'Vrácená vstupenka';

  @override
  String get demoCancelled => 'Zrušená vstupenka';

  @override
  String get demoWrongSession => 'Jiné představení';

  @override
  String get demoWrongGate => 'Jiný vchod';

  @override
  String get demoNotOpen => 'Vchod není otevřen';

  @override
  String get demoSample => 'Ukázková vstupenka';

  @override
  String get settingsScanTest => 'Test čtečky';

  @override
  String get scanTestTitle => 'Test čtečky';

  @override
  String get scanTestAccepted => 'Přečteno';

  @override
  String get scanTestLast => 'Poslední čtení';

  @override
  String get scanTestNothing => 'Zamiřte kameru na kód.';

  @override
  String get scanTestReset => 'Vynulovat';

  @override
  String get scanTestTorch => 'Svítilna';

  @override
  String get scanTestCopyReport => 'Zkopírovat zprávu';

  @override
  String get scanTestReportCopied => 'Zpráva zkopírována';

  @override
  String get scanTestUnavailable =>
      'Test čtečky není na této platformě dostupný.';

  @override
  String get scanTestClassValid => 'Platný EAN-13';

  @override
  String get scanTestClassBadChecksum => 'Chybná kontrolní číslice';

  @override
  String get scanTestClassTruncated => 'Zkrácený';

  @override
  String get scanTestClassOther => 'Jiný kód';

  @override
  String scanTestStats(
      String unique, String perMinute, String median, String p95) {
    return 'Unikátních $unique · $perMinute za min · medián $median ms · p95 $p95 ms';
  }

  @override
  String scanTestCameraError(String error) {
    return 'Chyba kamery: $error';
  }

  @override
  String get pairErrorCodeNotFound => 'Kód nefunguje. Požádejte o nový odkaz.';

  @override
  String get pairErrorPassFull =>
      'Propustka je už obsazena na všech zařízeních. Požádejte organizátora o uvolnění místa.';

  @override
  String get pairErrorTooMany =>
      'Příliš mnoho pokusů. Chvíli počkejte a zkuste to znovu.';

  @override
  String pairErrorTooManyWait(int seconds) {
    return 'Příliš mnoho pokusů. Zkuste to znovu za $seconds s.';
  }

  @override
  String get pairErrorNetwork =>
      'Server není dostupný. Zkontrolujte připojení a zkuste to znovu.';

  @override
  String get pairControllerNameLabel =>
      'Vaše jméno (pro kontrolory, nepovinné)';

  @override
  String get pairRevoked =>
      'Tento telefon byl odpojen. Připojte jej znovu novým odkazem nebo kódem.';

  @override
  String get notAvailableYet => 'Objeví se s příští aktualizací serveru.';

  @override
  String get pairErrorBadResponse =>
      'Server poslal odpověď, kterou aplikace nedokáže přečíst. Zkuste to později.';

  @override
  String pairRevokedBy(String org) {
    return 'Organizace $org odpojila tento telefon. Připojte jej znovu novým odkazem nebo kódem.';
  }

  @override
  String get pairOtherOrgsTitle => 'Telefon je stále připojen k:';

  @override
  String pairOpenOrg(String org) {
    return 'Otevřít $org';
  }

  @override
  String get pairAnotherTitle => 'Připojit další organizaci?';

  @override
  String get pairAnotherBody =>
      'Telefon je už připojen. Odkaz přidá další organizaci, současná zůstane.';

  @override
  String get pairAnotherConfirm => 'Připojit';

  @override
  String get scanModeTitle => 'Režim skenování';

  @override
  String get entryMode => 'Vstup';

  @override
  String get uniqueEntriesHint =>
      'Každá vstupenka se počítá jednou. Odchod počet nesnižuje.';

  @override
  String get entryExitHint => 'Klepněte na akci a vyberte Vstup nebo Odchod.';

  @override
  String get exitMode => 'Odchod';

  @override
  String get exitOnline => 'Odchod · Pouze online';

  @override
  String get exitHint =>
      'Při odchodu načtěte vstupenku. Potvrzený odchod umožní nový vstup. Pro vstup přepněte režim zpět.';

  @override
  String get exitDone => 'Odchod zaznamenán. Lze znovu vstoupit';

  @override
  String get exitDenied => 'Odchod zamítnut';

  @override
  String get exitUnknown => 'Odchod nepotvrzen';

  @override
  String get exitRetry =>
      'Zkontrolujte připojení, synchronizujte vstupy a znovu načtěte vstupenku v režimu Odchod.';

  @override
  String get scanModeInstant => 'Okamžitý';

  @override
  String get scanModeInstantHint =>
      'Zelený výsledek se zavře sám a skenování pokračuje.';

  @override
  String get scanModeConfirm => 'S potvrzením';

  @override
  String get scanModeConfirmHint =>
      'Každý výsledek zůstane na obrazovce, dokud na něj neklepnete.';

  @override
  String get scanModeCheckOnly => 'Jen kontrola';

  @override
  String get scanModeCheckOnlyHint =>
      'Vstupenky se zkontrolují, ale NEoznačí se jako použité.';

  @override
  String scanModeButton(String mode) {
    return 'Režim: $mode';
  }

  @override
  String get checkOnlyBanner => 'JEN KONTROLA. Vstup není označen.';

  @override
  String get resultValidCheckOnly => 'VSTUPENKA PLATNÁ';

  @override
  String get scanManualButton => 'Zadat kód';

  @override
  String get scanManualTitle => 'Zadejte kód ze vstupenky';

  @override
  String get scanManualField => 'Kód vstupenky';

  @override
  String get scanManualSubmit => 'Zkontrolovat';

  @override
  String get orgSwitcherTitle => 'Organizace';

  @override
  String get orgConnectAnother => 'Připojit další organizaci';

  @override
  String scanManualBusy(String code) {
    return 'Právě se zpracovává jiné skenování, proto kód $code nebyl odeslán. Zůstává uložen.';
  }

  @override
  String get scanManualBusyAgain => 'Zadat znovu';

  @override
  String get scanTorch => 'Svítilna';

  @override
  String get scanCameraErrorTitle => 'Kamera není dostupná';

  @override
  String get scanCameraDenied =>
      'Přístup ke kameře byl odepřen. Povolte ho v nastavení telefonu, nebo zadávejte kódy ručně.';

  @override
  String get scanCameraFailed =>
      'Kameru se nepodařilo spustit. Kódy můžete stále zadávat ručně.';

  @override
  String get scanOpenSettings => 'Otevřít nastavení';

  @override
  String get scanCameraRetry => 'Zkusit kameru znovu';

  @override
  String get reasonExitDisabled => 'Východ není pro toto představení zapnutý';

  @override
  String get refundPending =>
      'Probíhá vrácení peněz. Nepouštějte hosta dovnitř. Kontaktujte pořadatele.';

  @override
  String get nonAdmitting =>
      'Toto je kód zboží. Požádejte o vstupenku na akci.';

  @override
  String get pairAfterScan =>
      'Zavřete akci a znovu otevřete odkaz pro připojení jiné organizace.';

  @override
  String get retryRejected => 'Odeslat znovu';

  @override
  String get reasonNotInside => 'S touto vstupenkou ještě nikdo nevstoupil';

  @override
  String get reasonOther => 'Server vstup odmítl';

  @override
  String get scanNotConfirmedTitle => 'NEPOTVRZENO';

  @override
  String get scanNotConfirmedBody =>
      'Žádné připojení. Sken nebyl potvrzen. Naskenujte znovu.';

  @override
  String get scanNotConfirmedAgain => 'Skenovat znovu';

  @override
  String get passClosedTitle => 'Propustka je uzavřena';

  @override
  String get passClosedBody =>
      'Platnost průkazu vypršela nebo ho pořadatel deaktivoval. Skenování je zastaveno. Požádejte pořadatele o prodloužení platnosti nebo o nový průkaz. Pro opětovné připojení otevřete odkaz od pořadatele nebo zadejte osmimístný kód.';

  @override
  String get passClosedBanner =>
      'Platnost průkazu vypršela nebo byl deaktivován. Požádejte pořadatele o prodloužení nebo o nový průkaz.';

  @override
  String undoLast(String label) {
    return 'Poslední: $label, vstup povolen';
  }

  @override
  String get undoButton => 'Vrátit';

  @override
  String get undoConfirmTitle => 'Vrátit tento vstup?';

  @override
  String undoConfirmBody(String label) {
    return 'Vstupenka $label bude označena jako nevstoupivší.';
  }

  @override
  String get undoConfirmYes => 'Vrátit vstup';

  @override
  String get undoDone => 'Vstup vrácen.';

  @override
  String get undoTooLate => 'Je příliš pozdě vrátit tento vstup.';

  @override
  String get undoNotYours => 'Tento vstup zaznamenal jiný skener.';

  @override
  String get undoNothing => 'Není co vracet.';

  @override
  String get undoOther => 'Vstup se nepodařilo vrátit.';

  @override
  String get overrideNotAllowed =>
      'Toto zařízení nemůže o této vstupence rozhodovat.';

  @override
  String get resultByPhone => 'Rozhodl tento telefon';

  @override
  String syncNoticeRefused(String ticket, String reason) {
    return 'Tento telefon pustil $ticket, ale server to odmítl: $reason';
  }

  @override
  String syncNoticeConflict(String ticket) {
    return 'Dřív proběhl jiný vstup $ticket. Server počítá ten.';
  }

  @override
  String get syncNoticeOk => 'Rozumím';

  @override
  String get scanNotSavedNotice =>
      'Toto skenování se nepodařilo uložit v telefonu. Nechte aplikaci otevřenou, dokud se telefon nepřipojí.';

  @override
  String unpairUnsentBody(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count skenování nebylo odesláno. Přesto odpojit?',
      many: '$count skenování nebylo odesláno. Přesto odpojit?',
      few: '$count skenování nebyla odeslána. Přesto odpojit?',
      one: '$count skenování nebylo odesláno. Přesto odpojit?',
    );
    return '$_temp0';
  }

  @override
  String get leaveQueueTitle => 'Neodeslaná skenování';

  @override
  String leaveQueueBody(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other:
          '$count skenování je uloženo v tomto telefonu a ještě nebylo odesláno. Neztratí se, ale pořadatel je neuvidí, dokud se telefon nepřipojí.',
      many:
          '$count skenování je uloženo v tomto telefonu a ještě nebylo odesláno. Neztratí se, ale pořadatel je neuvidí, dokud se telefon nepřipojí.',
      few:
          '$count skenování jsou uložena v tomto telefonu a ještě nebyla odeslána. Neztratí se, ale pořadatel je neuvidí, dokud se telefon nepřipojí.',
      one:
          '1 skenování je uloženo v tomto telefonu a ještě nebylo odesláno. Neztratí se, ale pořadatel ho neuvidí, dokud se telefon nepřipojí.',
    );
    return '$_temp0';
  }

  @override
  String get leaveStay => 'Zůstat';

  @override
  String get leaveAnyway => 'Přesto odejít';

  @override
  String repairUnsentBody(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other:
          '$count skenování této organizace nebylo odesláno. Přesto připojit? Ztratí se.',
      many:
          '$count skenování této organizace nebylo odesláno. Přesto připojit? Ztratí se.',
      few:
          '$count skenování této organizace nebyla odeslána. Přesto připojit? Ztratí se.',
      one:
          '$count skenování této organizace nebylo odesláno. Přesto připojit? Ztratí se.',
    );
    return '$_temp0';
  }

  @override
  String get pairErrorUnsentKept =>
      'Nepřipojeno: v telefonu jsou neodeslaná skenování této organizace. Připojte znovu, až bude spojení.';

  @override
  String notAcceptedNotice(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'Server nepřijal $count skenování. Jsou uložena v telefonu.',
      many: 'Server nepřijal $count skenování. Jsou uložena v telefonu.',
      few: 'Server nepřijal $count skenování. Jsou uložena v telefonu.',
      one: 'Server nepřijal $count skenování. Je uloženo v telefonu.',
    );
    return '$_temp0';
  }

  @override
  String syncNoticeAdmittedByServer(String ticket) {
    return 'Telefon $ticket odmítl, ale server ho pustil dovnitř.';
  }

  @override
  String setAsideNotice(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other:
          '$count souborů uložených skenování nešlo otevřít. Jejich skenování nebyla nahrána.',
      many:
          '$count souborů uložených skenování nešlo otevřít. Jejich skenování nebyla nahrána.',
      few:
          '$count soubory uložených skenování nešly otevřít. Jejich skenování nebyla nahrána.',
      one:
          '$count soubor uložených skenování nešel otevřít. Jeho skenování nebyla nahrána.',
    );
    return '$_temp0';
  }

  @override
  String syncNoticeUndoRefused(String ticket) {
    return 'Server nepřijal zrušení vstupu $ticket: vstupenka zůstává označená.';
  }

  @override
  String get resultTimeSuspect =>
      'Hodiny nejsou ověřeny: čas vstupu může být nepřesný.';

  @override
  String orderNotEntered(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'Další $count vstupenek z objednávky ještě nevstoupilo',
      many: 'Další $count vstupenky z objednávky ještě nevstoupily',
      few: 'Další $count vstupenky z objednávky ještě nevstoupily',
      one: 'Další $count vstupenka z objednávky ještě nevstoupila',
    );
    return '$_temp0';
  }

  @override
  String get reasonNotRecorded =>
      'Telefon nemohl vstup zaznamenat. Naskenujte znovu nebo ověřte na jiném telefonu.';

  @override
  String get scanCopyExpired => 'Platnost offline kopie vypršela';

  @override
  String get scanClockUntrusted =>
      'Čas telefonu není spolehlivý. Připojte se k síti a ověřte čas.';

  @override
  String get scanRefreshCopy => 'Obnovit kopii';

  @override
  String get offlineOffBackup =>
      'Offline režim je vypnutý: telefon nedokázal vyřadit uložená skenování ze záloh. Skenovat lze jen s připojením.';

  @override
  String get notAcceptedShow => 'Zobrazit';

  @override
  String get notAcceptedTitle => 'Nepřijatá skenování';

  @override
  String get notAcceptedIntro =>
      'Server tato skenování nepřijal. Zůstanou v telefonu, dokud je nesmažete. Dokud tu jsou, telefon zůstává připojen k této organizaci.';

  @override
  String get notAcceptedEmpty => 'Žádná skenování.';

  @override
  String notAcceptedPhone(String verdict) {
    return 'Telefon: $verdict';
  }

  @override
  String notAcceptedServer(String reason) {
    return 'Server: $reason';
  }

  @override
  String get phoneVerdictAdmitted => 'vpustil';

  @override
  String get phoneVerdictRefused => 'odmítl';

  @override
  String get phoneVerdictNeedsDecision => 'není v seznamu';

  @override
  String get phoneVerdictOther => 'jiné';

  @override
  String get notAcceptedDelete => 'Smazat tato skenování';

  @override
  String notAcceptedDeleteBody(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other:
          'Smazat $count skenování? Nebudou odeslána na server a nelze je obnovit.',
      many:
          'Smazat $count skenování? Nebudou odeslána na server a nelze je obnovit.',
      few:
          'Smazat $count skenování? Nebudou odeslána na server a nelze je obnovit.',
      one:
          'Smazat $count skenování? Nebude odesláno na server a nelze ho obnovit.',
    );
    return '$_temp0';
  }

  @override
  String get notAcceptedDeleteYes => 'Smazat';

  @override
  String get keptTitle => 'Skenování v telefonu budou smazána';

  @override
  String keptNotAccepted(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'Server nepřijal $count skenování.',
      many: 'Server nepřijal $count skenování.',
      few: 'Server nepřijal $count skenování.',
      one: 'Server nepřijal $count skenování.',
    );
    return '$_temp0';
  }

  @override
  String keptUnreadable(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other:
          '$count souborů uložených skenování nelze v tomto telefonu přečíst.',
      many:
          '$count souborů uložených skenování nelze v tomto telefonu přečíst.',
      few: '$count soubory uložených skenování nelze v tomto telefonu přečíst.',
      one: '$count soubor uložených skenování nelze v tomto telefonu přečíst.',
    );
    return '$_temp0';
  }

  @override
  String get keptUnknown =>
      'Telefon nedokázal zkontrolovat uložená skenování. Některá se možná nedostala na server.';

  @override
  String get keptQuestion =>
      'Pokud budete pokračovat, smažou se. Přesto pokračovat?';

  @override
  String get keptContinue => 'Pokračovat';

  @override
  String get undoNotRecorded =>
      'Telefon nemohl zaznamenat zrušení. Vstup stále platí. Zkuste to znovu.';

  @override
  String get guestsUnavailable =>
      'Seznam hostů zde není dostupný: tento telefon nemá jména hostů.';

  @override
  String get guestsNoCopy =>
      'Seznam tohoto představení ještě není v telefonu. Připojte se k internetu a otevřete ho znovu.';

  @override
  String get guestRefunded => 'Vráceno';

  @override
  String get undoMark => 'Zrušit označení';

  @override
  String get markRefusedUsed => 'Už vstoupil.';

  @override
  String get markRefusedInvalid => 'Vstupenka je zrušená nebo vrácená.';

  @override
  String get markRefusedOther => 'Označení nebylo přijato.';

  @override
  String get markFailed => 'Hosta se nepodařilo označit. Zkuste to znovu.';

  @override
  String get markNotRecorded =>
      'Telefon nemohl označení zaznamenat. Zkuste to znovu.';

  @override
  String summaryUpdatedAt(String time) {
    return 'Aktualizováno v $time';
  }

  @override
  String get summaryNoCopy =>
      'Tento telefon zatím nemá kopii představení. Připojte se k internetu a stáhněte ji.';

  @override
  String get summaryGateUnknown => 'Vstup neznámý';

  @override
  String get summaryNoCategory => 'Bez kategorie';

  @override
  String get summaryRecentEmpty => 'Zatím nikdo nevstoupil.';

  @override
  String get summarySearchHint =>
      'Najít hosta: jméno, objednávka nebo vstupenka';

  @override
  String get summarySearchAction => 'Otevřít seznam hostů';

  @override
  String get conflictsTitle => 'Konflikty';

  @override
  String get summaryConflictsOpenHint => 'Vstupenky, které prošly víckrát';

  @override
  String conflictsMore(int count) {
    return '$count+ konfliktů';
  }

  @override
  String get conflictsUnavailable => 'Konflikty vidí jen zařízení pořadatele.';

  @override
  String get conflictsSessionGone =>
      'Toto představení už pro toto zařízení není dostupné.';

  @override
  String conflictsLoadedAt(String time) {
    return 'Seznam načten v $time';
  }

  @override
  String conflictsOfflineAt(String time) {
    return 'Bez připojení. Seznam načten v $time';
  }

  @override
  String conflictsCut(int count) {
    return 'Zobrazeno prvních $count konfliktů.';
  }

  @override
  String get conflictsFirst => 'První vstup';

  @override
  String get conflictsSecond => 'Druhý vstup';

  @override
  String get conflictsSourceArenaApp => 'Aplikace Arena';

  @override
  String get conflictsSourceMacs => 'MACS';

  @override
  String get conflictsSourceArenaScanner => 'Skener Arena';

  @override
  String get conflictsSourceLegacy => 'Starý skener';

  @override
  String get conflictsMarkOffline => 'Offline';

  @override
  String get conflictsMarkTimeSuspect => 'Čas není ověřen';

  @override
  String get settingsAppearance => 'Vzhled';

  @override
  String get themeSystem => 'Podle telefonu';

  @override
  String get themeLight => 'Světlý';

  @override
  String get themeDark => 'Tmavý';

  @override
  String get settingsHelp => 'Nápověda';

  @override
  String get settingsSendLog => 'Odeslat záznam';

  @override
  String get settingsWriteSupport => 'Napsat podpoře';

  @override
  String get settingsLogHint =>
      'Záznam neobsahuje čísla vstupenek, jména hostů, e-mailové adresy ani přístupové klíče. Kam ho pošlete, rozhodujete vy.';

  @override
  String get logShareSubject => 'Záznam Arena MACS';

  @override
  String get logShareFailed => 'Nabídku sdílení se nepodařilo otevřít.';

  @override
  String get supportNoAddress =>
      'V této verzi aplikace není nastavena adresa podpory.';

  @override
  String get supportMailSubject => 'Arena MACS: potřebuji pomoc';

  @override
  String get supportMailIntro => 'Popište, co se stalo:';

  @override
  String get supportMailFailed =>
      'V telefonu nebyla nalezena e-mailová aplikace.';

  @override
  String get organizerPinTitle => 'PIN pořadatele';

  @override
  String get organizerPinPrompt =>
      'Pro opuštění průkazu kontrolora zadejte PIN pořadatele.';

  @override
  String get organizerPinCurrent => 'Stávající PIN';

  @override
  String get organizerPinNew => 'Nový PIN';

  @override
  String get organizerPinRepeat => 'Zopakujte nový PIN';

  @override
  String get organizerPinSixDigits => 'Zadejte šestimístný PIN.';

  @override
  String get organizerPinMismatch => 'Nové kódy PIN se neshodují.';

  @override
  String get organizerPinWrong => 'PIN se nepodařilo ověřit.';

  @override
  String get organizerPinLocked => 'Příliš mnoho pokusů. Zkuste to později.';

  @override
  String get organizerPinUnavailable => 'PIN v tomto telefonu není dostupný.';

  @override
  String get organizerPinForgot => 'Zapomenutý PIN';

  @override
  String get organizerPinRequired => 'Pro pokračování zadejte PIN pořadatele.';

  @override
  String get pairErrorStoragePending =>
      'Párování se stále ukládá. V právě vybrané organizaci můžete dál skenovat.';

  @override
  String get organizationSelectionPending =>
      'Organizace se stále přepíná. Nepředávejte telefon, dokud tato zpráva nezmizí.';

  @override
  String get organizationSelectionFailed =>
      'Výběr organizace se nepodařilo uložit. Zkuste to znovu.';

  @override
  String get organizationRefreshUncertain =>
      'Poslední přihlášení se nepodařilo ověřit. Požádejte organizátora o nový párovací kód. Neodeslané skeny zůstaly v telefonu. Před novým párováním si přečtěte upozornění na uložené skeny.';

  @override
  String keptRevokedRecords(int count, String org) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other:
          '$count záznamů o vstupech se nedostalo na server (organizace $org, telefon odvolán).',
      many:
          '$count záznamů o vstupech se nedostalo na server (organizace $org, telefon odvolán).',
      few:
          '$count záznamy o vstupech se nedostaly na server (organizace $org, telefon odvolán).',
      one:
          '$count záznam o vstupu se nedostal na server (organizace $org, telefon odvolán).',
    );
    return '$_temp0';
  }

  @override
  String keptRevokedFilesOnly(String org) {
    return 'Organizace $org odvolala tento telefon. Uložené záznamy o vstupech v něm zůstaly.';
  }

  @override
  String get keptRevokedHint =>
      'Z tohoto telefonu je už na server nahrát nelze. Pošlete export organizátorovi.';

  @override
  String get keptRevokedExport => 'Odeslat export';

  @override
  String get keptRevokedExportSubject =>
      'Arena: záznamy o vstupech, které se nedostaly na server';

  @override
  String get keptRevokedClear => 'Vymazat';

  @override
  String get keptRevokedClearTitle => 'Smazat záznamy o vstupech?';

  @override
  String keptRevokedClearBody(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other:
          '$count záznamů o vstupech bude z telefonu natrvalo smazáno. Nejdřív odešlete export.',
      many:
          '$count záznamů o vstupech bude z telefonu natrvalo smazáno. Nejdřív odešlete export.',
      few:
          '$count záznamy o vstupech budou z telefonu natrvalo smazány. Nejdřív odešlete export.',
      one:
          '$count záznam o vstupu bude z telefonu natrvalo smazán. Nejdřív odešlete export.',
    );
    return '$_temp0';
  }

  @override
  String get keptRevokedClearConfirm => 'Smazat';

  @override
  String get keptRevokedClearFailed => 'Záznamy nebyly smazány.';

  @override
  String get scanReadyNext => 'Připraveno ke skenování';

  @override
  String get scanRestartHeld =>
      'Kamera je opět zapnutá. Dejte vstupenku na sekundu mimo záběr a pak ji ukažte znovu.';

  @override
  String get scanDirectionHeld =>
      'Směr změněn. Dejte vstupenku na sekundu mimo záběr a pak ji ukažte znovu.';

  @override
  String get scanRemoveTicket =>
      'Vstupenka už byla zkontrolována. Dejte ji mimo záběr.';

  @override
  String get scanCheckingTicket => 'Kontroluji vstupenku…';

  @override
  String get organizerPinForgotHelp =>
      'PIN zná organizátor. Pokud je zapomenutý, organizátor odvolá tento telefon v botu: „Kontroloři“ → zařízení. Bez PIN telefon odpojit nelze.';
}
