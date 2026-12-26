// ignore: unused_import
import 'package:intl/intl.dart' as intl;
import 'app_localizations.dart';

// ignore_for_file: type=lint

/// The translations for Hebrew (`he`).
class AppLocalizationsHe extends AppLocalizations {
  AppLocalizationsHe([String locale = 'he']) : super(locale);

  @override
  String get appTitle => 'Arena MACS';

  @override
  String get navSessions => 'מופעים';

  @override
  String get navControllers => 'בודקים';

  @override
  String get navSettings => 'הגדרות';

  @override
  String get pairTitle => 'חיבור הטלפון';

  @override
  String get pairSubtitle => 'פתחו את הקישור מטלגרם או הזינו קוד בן 8 תווים.';

  @override
  String get pairFieldLabel => 'קישור או קוד';

  @override
  String get pairButton => 'חבר';

  @override
  String get pairErrorInvalid => 'הקישור או הקוד אינם תקינים.';

  @override
  String get pairDemoHint => 'קודי הדגמה: ORG00001 (מארגן), CTL00001 (בודק).';

  @override
  String get sessionsTitle => 'מופעים';

  @override
  String get tabToday => 'היום';

  @override
  String get tabUpcoming => 'בקרוב';

  @override
  String get tabPast => 'עברו';

  @override
  String get searchSessionsHint => 'חיפוש לפי שם או אולם';

  @override
  String get sessionsEmpty => 'אין כאן מופעים.';

  @override
  String sessionsReceivedAt(String time) {
    return 'אין חיבור. הרשימה התקבלה ב-$time';
  }

  @override
  String get sessionCancelled => 'בוטל';

  @override
  String get sessionsHasMore => 'מוצגים 200 המופעים הקרובים ביותר להיום.';

  @override
  String sessionEnteredOfTotal(int entered, int total) {
    return 'נכנסו $entered מתוך $total';
  }

  @override
  String get scanTitle => 'סריקה';

  @override
  String get scanCameraPlaceholder =>
      'תצוגת המצלמה תופיע כאן. בגרסה זו המצלמה אינה מחוברת.';

  @override
  String scanEnteredOfTotal(int entered, int total) {
    return 'נכנסו $entered מתוך $total';
  }

  @override
  String get connOnline => 'מחובר';

  @override
  String get connOffline => 'לא מחובר';

  @override
  String get connSyncing => 'מסנכרן';

  @override
  String unsyncedScans(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count סריקות לא סונכרנו',
      one: 'סריקה אחת לא סונכרנה',
      zero: 'כל הסריקות סונכרנו',
    );
    return '$_temp0';
  }

  @override
  String get reasonWrongSession => 'הכרטיס למופע אחר';

  @override
  String enteredAt(String time) {
    return 'נכנס ב-$time';
  }

  @override
  String get vipBadge => 'VIP';

  @override
  String get dismissResult => 'הקישו להמשך';

  @override
  String get demoSectionTitle => 'סריקות הדגמה (ללא מצלמה)';

  @override
  String get demoValid => 'כרטיס תקין';

  @override
  String get demoVip => 'כרטיס VIP';

  @override
  String get demoUsed => 'כרטיס שנוצל';

  @override
  String get demoInvalid => 'קוד לא מוכר';

  @override
  String get guestsTitle => 'רשימת אורחים';

  @override
  String get multipleCodes =>
      'זוהו קודים שונים. לא נרשם דבר. השאירו כרטיס אחד בתמונה ונסו שוב.';

  @override
  String get privateTicketSearch => 'מספר כרטיס או ברקוד';

  @override
  String get guestsSearchHint => 'שם, הזמנה או מספר כרטיס';

  @override
  String get filterNotEntered => 'לא נכנסו';

  @override
  String get filterVip => 'VIP';

  @override
  String get guestsEmpty => 'לא נמצאו אורחים.';

  @override
  String get guestInside => 'בפנים';

  @override
  String get guestExited => 'יצא';

  @override
  String get guestEntered => 'נכנס';

  @override
  String get guestNotEntered => 'לא נכנס';

  @override
  String get guestCancelled => 'בוטל';

  @override
  String get markEntered => 'סמן כנכנס';

  @override
  String markedSnack(String name) {
    return '$name סומן כנכנס';
  }

  @override
  String orderLabel(String order) {
    return 'הזמנה $order';
  }

  @override
  String ticketLabel(String ticket) {
    return 'כרטיס $ticket';
  }

  @override
  String get summaryTitle => 'סיכום המופע';

  @override
  String get summaryByCategory => 'לפי קטגוריה';

  @override
  String get summaryByGate => 'לפי כניסה';

  @override
  String get summaryRecent => 'סריקות אחרונות';

  @override
  String summaryConflicts(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count התנגשויות',
      one: 'התנגשות אחת',
      zero: 'אין התנגשויות',
    );
    return '$_temp0';
  }

  @override
  String get openGuests => 'רשימת אורחים';

  @override
  String get openScan => 'סרוק';

  @override
  String get openSummary => 'סיכום';

  @override
  String get controllersTitle => 'בודקים';

  @override
  String get controllersBotInstructions =>
      'כשהתכונה פעילה, בחרו את אותו ארגון בבוט הטלגרם למארגנים ופתחו את האירוע → Sales and orders → Controllers. בחרו אישור כדי לראות או לבטל את המכשירים שלו. שמות הפריטים תלויים בשפת הבוט.';

  @override
  String get devicesSection => 'מכשירים';

  @override
  String passValidUntil(String date) {
    return 'בתוקף עד $date';
  }

  @override
  String get passGuestList => 'יכול לראות את רשימת האורחים';

  @override
  String get passEnabled => 'פעיל';

  @override
  String get passDisabled => 'כבוי';

  @override
  String deviceLastSeen(String time) {
    return 'נראה לאחרונה $time';
  }

  @override
  String get devicesNone => 'אין מכשירים עדיין.';

  @override
  String get settingsTitle => 'הגדרות';

  @override
  String get settingsSignedInAs => 'מחובר בתור';

  @override
  String get roleOrganizer => 'מארגן';

  @override
  String get roleController => 'בודק';

  @override
  String get settingsSound => 'צליל';

  @override
  String get settingsLanguage => 'שפה';

  @override
  String get languageSystem => 'ברירת מחדל של המערכת';

  @override
  String get settingsMyDevices => 'המכשירים שלי';

  @override
  String get settingsUnpair => 'מחק נתונים ונתק את הטלפון';

  @override
  String get unpairConfirmTitle => 'למחוק את הנתונים ולנתק את הטלפון?';

  @override
  String get unpairEraseFailed =>
      'הטלפון לא הצליח למחוק את כל הנתונים המקומיים. נסו למחוק אותם שוב.';

  @override
  String get unpairConfirmBody =>
      'כל הארגונים המחוברים לטלפון זה ינותקו והנתונים שלהם יימחקו מהטלפון: סריקות שמורות, עותק המופעים וההתחברות. תצטרכו קישור או קוד חדשים כדי להתחבר שוב.';

  @override
  String get cancel => 'ביטול';

  @override
  String get confirm => 'נתק';

  @override
  String get resultAdmitted => 'כניסה מאושרת';

  @override
  String get resultRefused => 'הכניסה נדחתה';

  @override
  String get resultNeedsDecision => 'הכרטיס אינו ברשימה';

  @override
  String get resultNotInTheList => 'לא נמצא ברשימה';

  @override
  String get decisionHint => 'לא ברשימה שהורדה ואין חיבור. ההחלטה בידיכם.';

  @override
  String get admitButton => 'להכניס';

  @override
  String get refuseButton => 'לסרב';

  @override
  String get reasonUsed => 'כבר נכנס';

  @override
  String usedGate(String gate) {
    return 'כניסה: $gate';
  }

  @override
  String usedBy(String name) {
    return 'סורק: $name';
  }

  @override
  String get reasonRefunded => 'הכרטיס הוחזר';

  @override
  String get reasonCancelled => 'הכרטיס בוטל';

  @override
  String reasonWrongGate(String gate) {
    return 'כניסה לא נכונה. יש להשתמש ב: $gate';
  }

  @override
  String reasonGateNotOpen(String time) {
    return 'הכניסה נפתחת ב-$time';
  }

  @override
  String get entryWait =>
      'הכניסה לא נרשמה. בקשו מהאורח להמתין ובדקו שוב לאחר פתיחת הדלתות. אם הכניסה כבר אמורה להיות פתוחה, פנו למארגן ורעננו את הנתונים.';

  @override
  String get entryHelpTitle => 'איך בודקים כרטיסים';

  @override
  String get entryHelpBody =>
      'בדקו את השם והתאריך של האירוע. סרקו את הקוד או מצאו את האורח ברשימה וסמנו כניסה. אפשרו כניסה רק אחרי אישור. מצב בדיקה בלבד אינו רושם כניסה.';

  @override
  String get venueClock => 'זמן מקומי באולם';

  @override
  String get defaultRule => 'ברירת המחדל היא שעה לפני ההתחלה';

  @override
  String get entryDefault => 'שעת כניסה כברירת מחדל';

  @override
  String get entryScheduled => 'פתיחת דלתות';

  @override
  String get reasonGateNotOpenNoTime => 'הכניסה עדיין לא נפתחה';

  @override
  String get reasonSample => 'כרטיס לדוגמה, לא תקף';

  @override
  String get reasonUnknown => 'קוד לא מוכר';

  @override
  String ticketInOrder(int n, int total) {
    return 'כרטיס $n מתוך $total בהזמנה';
  }

  @override
  String offlineSince(String time) {
    return 'אין חיבור מאז $time';
  }

  @override
  String get syncNow => 'להעלות עכשיו';

  @override
  String get loadError => 'הטעינה נכשלה. בדקו את החיבור ונסו שוב.';

  @override
  String get retry => 'ניסיון חוזר';

  @override
  String get demoOffline => 'הדמיית אובדן חיבור';

  @override
  String get demoRefunded => 'כרטיס שהוחזר';

  @override
  String get demoCancelled => 'כרטיס שבוטל';

  @override
  String get demoWrongSession => 'מופע אחר';

  @override
  String get demoWrongGate => 'כניסה אחרת';

  @override
  String get demoNotOpen => 'הכניסה לא פתוחה';

  @override
  String get demoSample => 'כרטיס לדוגמה';

  @override
  String get settingsScanTest => 'בדיקת סורק';

  @override
  String get scanTestTitle => 'בדיקת סורק';

  @override
  String get scanTestAccepted => 'קריאות';

  @override
  String get scanTestLast => 'קריאות אחרונות';

  @override
  String get scanTestNothing => 'כוונו את המצלמה אל קוד.';

  @override
  String get scanTestReset => 'איפוס';

  @override
  String get scanTestTorch => 'פנס';

  @override
  String get scanTestCopyReport => 'העתקת דוח';

  @override
  String get scanTestReportCopied => 'הדוח הועתק';

  @override
  String get scanTestUnavailable => 'בדיקת הסורק אינה זמינה בפלטפורמה זו.';

  @override
  String get scanTestClassValid => 'EAN-13 תקין';

  @override
  String get scanTestClassBadChecksum => 'ספרת ביקורת שגויה';

  @override
  String get scanTestClassTruncated => 'קטוע';

  @override
  String get scanTestClassOther => 'קוד אחר';

  @override
  String scanTestStats(
      String unique, String perMinute, String median, String p95) {
    return 'ייחודיים $unique · $perMinute לדקה · חציון $median מ״ש · p95 $p95 מ״ש';
  }

  @override
  String scanTestCameraError(String error) {
    return 'שגיאת מצלמה: $error';
  }

  @override
  String get pairErrorCodeNotFound => 'הקוד לא התקבל. בקשו קישור חדש.';

  @override
  String get pairErrorPassFull => 'ההרשאה כבר בשימוש בכל המכשירים המותרים.';

  @override
  String get pairErrorTooMany => 'יותר מדי ניסיונות. המתינו מעט ונסו שוב.';

  @override
  String pairErrorTooManyWait(int seconds) {
    return 'יותר מדי ניסיונות. נסו שוב בעוד $seconds שנ\'.';
  }

  @override
  String get pairErrorNetwork => 'אין חיבור לשרת. בדקו את החיבור ונסו שוב.';

  @override
  String get pairControllerNameLabel => 'השם שלכם (לבודקים, לא חובה)';

  @override
  String get pairRevoked => 'הטלפון נותק. חברו אותו שוב עם קישור או קוד חדשים.';

  @override
  String get notAvailableYet => 'יופיע בעדכון השרת הבא.';

  @override
  String get pairErrorBadResponse =>
      'השרת שלח תשובה שהאפליקציה לא יכולה לקרוא. נסו שוב מאוחר יותר.';

  @override
  String pairRevokedBy(String org) {
    return 'הארגון $org ניתק את הטלפון. חברו אותו שוב עם קישור או קוד חדשים.';
  }

  @override
  String get pairOtherOrgsTitle => 'הטלפון עדיין מחובר אל:';

  @override
  String pairOpenOrg(String org) {
    return 'פתיחת $org';
  }

  @override
  String get pairAnotherTitle => 'לחבר ארגון נוסף?';

  @override
  String get pairAnotherBody =>
      'הטלפון כבר מחובר. הקישור יוסיף ארגון נוסף, הנוכחי יישאר.';

  @override
  String get pairAnotherConfirm => 'חיבור';

  @override
  String get scanModeTitle => 'מצב סריקה';

  @override
  String get entryMode => 'כניסה';

  @override
  String get uniqueEntriesHint =>
      'כל כרטיס נספר פעם אחת. יציאה אינה מורידה את המספר.';

  @override
  String get entryExitHint => 'לחצו על האירוע כדי לבחור כניסה או יציאה.';

  @override
  String get exitMode => 'יציאה';

  @override
  String get exitOnline => 'יציאה · בחיבור לרשת בלבד';

  @override
  String get exitHint =>
      'סרקו את הכרטיס כשהאורח יוצא. אישור היציאה מאפשר כניסה חוזרת. כדי להכניס אורחים חזרו למצב כניסה.';

  @override
  String get exitDone => 'היציאה נרשמה. ניתן להיכנס שוב';

  @override
  String get exitDenied => 'היציאה נדחתה';

  @override
  String get exitUnknown => 'היציאה לא אושרה';

  @override
  String get exitRetry =>
      'בדקו את החיבור, סנכרנו את הכניסות וסרקו שוב במצב יציאה.';

  @override
  String get scanModeInstant => 'מיידי';

  @override
  String get scanModeInstantHint => 'תוצאה ירוקה נסגרת מעצמה והסריקה נמשכת.';

  @override
  String get scanModeConfirm => 'עם אישור';

  @override
  String get scanModeConfirmHint => 'כל תוצאה נשארת על המסך עד שתלחצו עליה.';

  @override
  String get scanModeCheckOnly => 'בדיקה בלבד';

  @override
  String get scanModeCheckOnlyHint => 'הכרטיסים נבדקים אך לא מסומנים ככניסה.';

  @override
  String scanModeButton(String mode) {
    return 'מצב: $mode';
  }

  @override
  String get checkOnlyBanner => 'בדיקה בלבד. הכניסה לא סומנה.';

  @override
  String get resultValidCheckOnly => 'הכרטיס תקף';

  @override
  String get scanManualButton => 'הזנת קוד';

  @override
  String get scanManualTitle => 'הקלדת הקוד שעל הכרטיס';

  @override
  String get scanManualField => 'קוד הכרטיס';

  @override
  String get scanManualSubmit => 'בדיקה';

  @override
  String get orgSwitcherTitle => 'ארגונים';

  @override
  String get orgConnectAnother => 'חיבור ארגון נוסף';

  @override
  String scanManualBusy(String code) {
    return 'סריקה אחרת מתעבדת כרגע, ולכן הקוד $code לא נשלח. הוא נשמר.';
  }

  @override
  String get scanManualBusyAgain => 'להזין שוב';

  @override
  String get scanTorch => 'פנס';

  @override
  String get scanCameraErrorTitle => 'המצלמה אינה זמינה';

  @override
  String get scanCameraDenied =>
      'הגישה למצלמה נדחתה. אשרו אותה בהגדרות הטלפון או הזינו קודים ידנית.';

  @override
  String get scanCameraFailed =>
      'המצלמה לא הופעלה. אפשר עדיין להזין קודים ידנית.';

  @override
  String get scanOpenSettings => 'פתיחת הגדרות';

  @override
  String get scanCameraRetry => 'נסו שוב את המצלמה';

  @override
  String get reasonExitDisabled => 'היציאה אינה מופעלת באירוע זה';

  @override
  String get refundPending => 'ההחזר בטיפול. אין לאפשר כניסה. פנו למארגן.';

  @override
  String get nonAdmitting => 'זהו קוד למוצר. בקשו את כרטיס הכניסה לאירוע.';

  @override
  String get pairAfterScan =>
      'סגרו את האירוע ופתחו שוב את הקישור לחיבור ארגון אחר.';

  @override
  String get retryRejected => 'שליחה חוזרת';

  @override
  String get reasonNotInside => 'הכרטיס הזה לא נכנס';

  @override
  String get reasonOther => 'השרת דחה את הכרטיס';

  @override
  String get scanNotConfirmedTitle => 'לא אושר';

  @override
  String get scanNotConfirmedBody => 'אין חיבור. הסריקה לא אושרה. סרקו שוב.';

  @override
  String get scanNotConfirmedAgain => 'סרקו שוב';

  @override
  String get passClosedTitle => 'ההרשאה נסגרה';

  @override
  String get passClosedBody =>
      'תוקף האישור פג או שהמארגן ביטל אותו. הסריקה נעצרה. יש לבקש מהמארגן להאריך את תוקף האישור או להנפיק אישור חדש. כדי להתחבר מחדש יש לפתוח את הקישור מהמארגן או להזין את הקוד בן 8 התווים.';

  @override
  String get passClosedBanner =>
      'תוקף האישור פג או שהגישה נסגרה. יש לבקש מהמארגן להאריך את התוקף או להנפיק אישור חדש.';

  @override
  String undoLast(String label) {
    return 'אחרון: $label אושרה כניסה';
  }

  @override
  String get undoButton => 'ביטול';

  @override
  String get undoConfirmTitle => 'לבטל את הכניסה?';

  @override
  String undoConfirmBody(String label) {
    return 'הכרטיס $label יסומן כלא נכנס.';
  }

  @override
  String get undoConfirmYes => 'ביטול כניסה';

  @override
  String get undoDone => 'הכניסה בוטלה.';

  @override
  String get undoTooLate => 'מאוחר מדי לבטל כניסה זו.';

  @override
  String get undoNotYours => 'הכניסה הזו נרשמה על ידי סורק אחר.';

  @override
  String get undoNothing => 'אין מה לבטל.';

  @override
  String get undoOther => 'לא ניתן היה לבטל את הכניסה.';

  @override
  String get overrideNotAllowed => 'המכשיר הזה אינו רשאי להחליט לגבי הכרטיס.';

  @override
  String get resultByPhone => 'הטלפון הזה החליט';

  @override
  String syncNoticeRefused(String ticket, String reason) {
    return 'הטלפון הזה הכניס את $ticket, אבל השרת סירב: $reason';
  }

  @override
  String syncNoticeConflict(String ticket) {
    return 'הייתה כניסה קודמת של $ticket. השרת סופר אותה.';
  }

  @override
  String get syncNoticeOk => 'הבנתי';

  @override
  String get scanNotSavedNotice =>
      'לא ניתן היה לשמור את הסריקה הזו בטלפון. השאירו את האפליקציה פתוחה עד שהטלפון יתחבר.';

  @override
  String unpairUnsentBody(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count סריקות לא נשלחו. לנתק בכל זאת?',
      one: 'סריקה אחת לא נשלחה. לנתק בכל זאת?',
    );
    return '$_temp0';
  }

  @override
  String get leaveQueueTitle => 'סריקות שלא נשלחו';

  @override
  String leaveQueueBody(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other:
          '$count סריקות שמורות בטלפון הזה ועדיין לא נשלחו. הן לא יאבדו, אבל המארגן לא יראה אותן עד שהטלפון יתחבר.',
      one:
          'סריקה אחת שמורה בטלפון הזה ועדיין לא נשלחה. היא לא תאבד, אבל המארגן לא יראה אותה עד שהטלפון יתחבר.',
    );
    return '$_temp0';
  }

  @override
  String get leaveStay => 'להישאר';

  @override
  String get leaveAnyway => 'לצאת בכל זאת';

  @override
  String repairUnsentBody(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count סריקות של הארגון הזה לא נשלחו. להתחבר בכל זאת? הן יאבדו.',
      one: 'סריקה אחת של הארגון הזה לא נשלחה. להתחבר בכל זאת? היא תאבד.',
    );
    return '$_temp0';
  }

  @override
  String get pairErrorUnsentKept =>
      'לא חובר: בטלפון יש סריקות של הארגון הזה שלא נשלחו. התחברו שוב כשיהיה חיבור.';

  @override
  String notAcceptedNotice(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'השרת לא קיבל $count סריקות. הן שמורות בטלפון.',
      one: 'השרת לא קיבל סריקה אחת. היא שמורה בטלפון.',
    );
    return '$_temp0';
  }

  @override
  String syncNoticeAdmittedByServer(String ticket) {
    return 'הטלפון סירב ל-$ticket, אבל השרת הכניס אותו.';
  }

  @override
  String setAsideNotice(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count קובצי סריקות שמורים לא נפתחו. הסריקות שבהם לא הועלו.',
      one: 'קובץ סריקות שמור אחד לא נפתח. הסריקות שבו לא הועלו.',
    );
    return '$_temp0';
  }

  @override
  String syncNoticeUndoRefused(String ticket) {
    return 'השרת לא קיבל את ביטול הכניסה של $ticket: הכרטיס נשאר מסומן כנכנס.';
  }

  @override
  String get resultTimeSuspect =>
      'השעון לא אומת: זמן הכניסה עשוי להיות לא מדויק.';

  @override
  String orderNotEntered(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'עוד $count כרטיסים מההזמנה לא נכנסו',
      one: 'עוד כרטיס $count מההזמנה לא נכנס',
    );
    return '$_temp0';
  }

  @override
  String get reasonNotRecorded =>
      'הטלפון לא הצליח לרשום את הכניסה. סרקו שוב או בדקו בטלפון אחר.';

  @override
  String get scanCopyExpired => 'תוקף העותק הלא מקוון פג';

  @override
  String get scanClockUntrusted =>
      'השעה בטלפון אינה אמינה. התחברו לרשת כדי לאמת את השעה.';

  @override
  String get scanRefreshCopy => 'רענון העותק';

  @override
  String get offlineOffBackup =>
      'מצב לא מקוון כבוי: הטלפון לא הצליח להוציא את הסריקות השמורות מהגיבויים. אפשר לסרוק רק עם חיבור.';

  @override
  String get notAcceptedShow => 'הצג';

  @override
  String get notAcceptedTitle => 'סריקות שלא התקבלו';

  @override
  String get notAcceptedIntro =>
      'השרת לא קיבל את הסריקות האלה. הן נשמרות בטלפון עד שתמחקו אותן. כל עוד הן כאן, הטלפון נשאר מחובר לארגון הזה.';

  @override
  String get notAcceptedEmpty => 'אין סריקות.';

  @override
  String notAcceptedPhone(String verdict) {
    return 'טלפון: $verdict';
  }

  @override
  String notAcceptedServer(String reason) {
    return 'שרת: $reason';
  }

  @override
  String get phoneVerdictAdmitted => 'הכניס';

  @override
  String get phoneVerdictRefused => 'דחה';

  @override
  String get phoneVerdictNeedsDecision => 'לא ברשימה';

  @override
  String get phoneVerdictOther => 'אחר';

  @override
  String get notAcceptedDelete => 'מחק את הסריקות האלה';

  @override
  String notAcceptedDeleteBody(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'למחוק $count סריקות? הן לא יישלחו לשרת ואי אפשר לשחזר אותן.',
      one: 'למחוק סריקה אחת? היא לא תישלח לשרת ואי אפשר לשחזר אותה.',
    );
    return '$_temp0';
  }

  @override
  String get notAcceptedDeleteYes => 'מחק';

  @override
  String get keptTitle => 'סריקות בטלפון יימחקו';

  @override
  String keptNotAccepted(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'השרת לא קיבל $count סריקות.',
      one: 'השרת לא קיבל סריקה אחת.',
    );
    return '$_temp0';
  }

  @override
  String keptUnreadable(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count קובצי סריקות שמורים לא ניתנים לקריאה בטלפון הזה.',
      one: 'קובץ סריקות שמור אחד לא ניתן לקריאה בטלפון הזה.',
    );
    return '$_temp0';
  }

  @override
  String get keptUnknown =>
      'הטלפון לא הצליח לבדוק את הסריקות השמורות. ייתכן שחלקן לא הגיעו לשרת.';

  @override
  String get keptQuestion => 'הן יימחקו אם תמשיכו. להמשיך בכל זאת?';

  @override
  String get keptContinue => 'המשך';

  @override
  String get undoNotRecorded =>
      'הטלפון לא הצליח לרשום את הביטול. הכניסה עדיין נספרת. נסו שוב.';

  @override
  String get guestsUnavailable =>
      'רשימת האורחים אינה זמינה כאן: בטלפון הזה אין שמות אורחים.';

  @override
  String get guestsNoCopy =>
      'הרשימה של המופע הזה עדיין לא בטלפון. התחברו לאינטרנט ופתחו שוב.';

  @override
  String get guestRefunded => 'הוחזר כסף';

  @override
  String get undoMark => 'בטל סימון';

  @override
  String get markRefusedUsed => 'כבר נכנס.';

  @override
  String get markRefusedInvalid => 'הכרטיס בוטל או הוחזר.';

  @override
  String get markRefusedOther => 'הסימון לא התקבל.';

  @override
  String get markFailed => 'לא ניתן היה לסמן את האורח. נסו שוב.';

  @override
  String get markNotRecorded => 'הטלפון לא הצליח לרשום את הסימון. נסו שוב.';

  @override
  String summaryUpdatedAt(String time) {
    return 'עודכן ב-$time';
  }

  @override
  String get summaryNoCopy =>
      'בטלפון הזה עדיין אין עותק של המופע. התחברו לאינטרנט כדי להוריד אותו.';

  @override
  String get summaryGateUnknown => 'כניסה לא ידועה';

  @override
  String get summaryNoCategory => 'ללא קטגוריה';

  @override
  String get summaryRecentEmpty => 'עדיין אף אחד לא נכנס.';

  @override
  String get summarySearchHint => 'חיפוש אורח: שם, הזמנה או כרטיס';

  @override
  String get summarySearchAction => 'פתיחת רשימת האורחים';

  @override
  String get conflictsTitle => 'התנגשויות';

  @override
  String get summaryConflictsOpenHint => 'כרטיסים שנכנסו יותר מפעם אחת';

  @override
  String conflictsMore(int count) {
    return '$count+ התנגשויות';
  }

  @override
  String get conflictsUnavailable => 'התנגשויות מוצגות רק במכשיר של המארגן.';

  @override
  String get conflictsSessionGone => 'המופע הזה כבר אינו זמין למכשיר הזה.';

  @override
  String conflictsLoadedAt(String time) {
    return 'הרשימה נטענה ב-$time';
  }

  @override
  String conflictsOfflineAt(String time) {
    return 'אין חיבור. הרשימה נטענה ב-$time';
  }

  @override
  String conflictsCut(int count) {
    return 'מוצגות $count ההתנגשויות הראשונות.';
  }

  @override
  String get conflictsFirst => 'כניסה ראשונה';

  @override
  String get conflictsSecond => 'כניסה שנייה';

  @override
  String get conflictsSourceArenaApp => 'אפליקציית Arena';

  @override
  String get conflictsSourceMacs => 'MACS';

  @override
  String get conflictsSourceArenaScanner => 'סורק Arena';

  @override
  String get conflictsSourceLegacy => 'סורק ישן';

  @override
  String get conflictsMarkOffline => 'ללא חיבור';

  @override
  String get conflictsMarkTimeSuspect => 'השעה לא מאומתת';

  @override
  String get settingsAppearance => 'מראה';

  @override
  String get themeSystem => 'כמו בטלפון';

  @override
  String get themeLight => 'בהיר';

  @override
  String get themeDark => 'כהה';

  @override
  String get settingsHelp => 'עזרה';

  @override
  String get settingsSendLog => 'שליחת יומן';

  @override
  String get settingsWriteSupport => 'כתיבה לתמיכה';

  @override
  String get settingsLogHint =>
      'היומן אינו כולל מספרי כרטיסים, שמות אורחים, כתובות דוא\"ל או מפתחות גישה. אתם בוחרים לאן לשלוח אותו.';

  @override
  String get logShareSubject => 'יומן Arena MACS';

  @override
  String get logShareFailed => 'לא ניתן היה לפתוח את תפריט השיתוף.';

  @override
  String get supportNoAddress => 'בגרסה זו של האפליקציה לא הוגדרה כתובת תמיכה.';

  @override
  String get supportMailSubject => 'Arena MACS: נדרשת עזרה';

  @override
  String get supportMailIntro => 'תארו מה קרה:';

  @override
  String get supportMailFailed => 'לא נמצאה אפליקציית דוא\"ל בטלפון.';

  @override
  String get organizerPinTitle => 'קוד המארגן';

  @override
  String get organizerPinPrompt =>
      'יש להזין את קוד המארגן כדי לצאת מהרשאת הבקר.';

  @override
  String get organizerPinCurrent => 'הקוד הנוכחי';

  @override
  String get organizerPinNew => 'קוד חדש';

  @override
  String get organizerPinRepeat => 'הזינו שוב את הקוד החדש';

  @override
  String get organizerPinSixDigits => 'יש להזין קוד בן שש ספרות.';

  @override
  String get organizerPinMismatch => 'הקודים החדשים אינם זהים.';

  @override
  String get organizerPinWrong => 'לא ניתן לאמת את הקוד.';

  @override
  String get organizerPinLocked => 'יותר מדי ניסיונות. נסו שוב מאוחר יותר.';

  @override
  String get organizerPinUnavailable => 'לא ניתן לגשת לקוד בטלפון הזה.';

  @override
  String get organizerPinForgot => 'שכחתם את הקוד?';

  @override
  String get organizerPinRequired => 'יש להזין את קוד המארגן כדי להמשיך.';

  @override
  String get pairErrorStoragePending =>
      'השיוך עדיין נשמר. אפשר להמשיך לסרוק בארגון הנוכחי.';

  @override
  String get organizationSelectionPending =>
      'המעבר לארגון עוד מתבצע. אל תעבירו את הטלפון עד שההודעה תיסגר.';

  @override
  String get organizationSelectionFailed =>
      'לא ניתן לשמור את בחירת הארגון. נסו שוב.';

  @override
  String get organizationRefreshUncertain =>
      'לא ניתן לאמת את הכניסה האחרונה. בקשו מהמארגנים קוד שיוך חדש. הסריקות שממתינות לשליחה עדיין בטלפון. לפני השיוך מחדש, קראו את האזהרה על הסריקות השמורות.';

  @override
  String keptRevokedRecords(int count, String org) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count רשומות כניסה לא הגיעו לשרת (הארגון $org, הטלפון בוטל).',
      one: 'רשומת כניסה אחת לא הגיעה לשרת (הארגון $org, הטלפון בוטל).',
    );
    return '$_temp0';
  }

  @override
  String keptRevokedFilesOnly(String org) {
    return 'הארגון $org ביטל את הטלפון הזה. נשארו בו רשומות כניסה שמורות.';
  }

  @override
  String get keptRevokedHint =>
      'הטלפון הזה כבר לא יכול להעלות אותן. שלחו את הייצוא למארגן.';

  @override
  String get keptRevokedExport => 'שליחת ייצוא';

  @override
  String get keptRevokedExportSubject => 'Arena: רשומות כניסה שלא הגיעו לשרת';

  @override
  String get keptRevokedClear => 'ניקוי';

  @override
  String get keptRevokedClearTitle => 'למחוק את רשומות הכניסה?';

  @override
  String keptRevokedClearBody(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count רשומות כניסה יימחקו מהטלפון לצמיתות. שלחו קודם את הייצוא.',
      one: 'רשומת כניסה אחת תימחק מהטלפון לצמיתות. שלחו קודם את הייצוא.',
    );
    return '$_temp0';
  }

  @override
  String get keptRevokedClearConfirm => 'מחיקה';

  @override
  String get keptRevokedClearFailed => 'הרשומות לא נמחקו.';

  @override
  String get scanReadyNext => 'מוכן לסריקה';

  @override
  String get scanRestartHeld =>
      'המצלמה הופעלה מחדש. יש להרחיק את הכרטיס מהמצלמה לשנייה ואז להציגו שוב.';

  @override
  String get scanDirectionHeld =>
      'הכיוון השתנה. יש להרחיק את הכרטיס מהמצלמה לשנייה ואז להציגו שוב.';

  @override
  String get scanRemoveTicket => 'הכרטיס כבר נבדק. יש להרחיק אותו מהמצלמה.';

  @override
  String get scanCheckingTicket => 'בודקים את הכרטיס…';

  @override
  String get organizerPinForgotHelp =>
      'המארגן יודע את הקוד. אם הקוד נשכח, המארגן מבטל את הטלפון הזה בבוט: „בודקים“ ← המכשיר. אי אפשר לנתק את הטלפון בלי הקוד.';
}
