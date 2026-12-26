// ignore: unused_import
import 'package:intl/intl.dart' as intl;
import 'app_localizations.dart';

// ignore_for_file: type=lint

/// The translations for Russian (`ru`).
class AppLocalizationsRu extends AppLocalizations {
  AppLocalizationsRu([String locale = 'ru']) : super(locale);

  @override
  String get appTitle => 'Arena MACS';

  @override
  String get navSessions => 'Сеансы';

  @override
  String get navControllers => 'Контролёры';

  @override
  String get navSettings => 'Настройки';

  @override
  String get pairTitle => 'Привяжите телефон';

  @override
  String get pairSubtitle =>
      'Откройте ссылку из Telegram или введите код из 8 знаков.';

  @override
  String get pairFieldLabel => 'Ссылка или код';

  @override
  String get pairButton => 'Привязать';

  @override
  String get pairErrorInvalid => 'Ссылка или код недействительны.';

  @override
  String get pairDemoHint =>
      'Пробные коды: ORG00001 (организатор), CTL00001 (контролёр).';

  @override
  String get sessionsTitle => 'Сеансы';

  @override
  String get tabToday => 'Сегодня';

  @override
  String get tabUpcoming => 'Предстоящие';

  @override
  String get tabPast => 'Прошедшие';

  @override
  String get searchSessionsHint => 'Поиск по названию или площадке';

  @override
  String get sessionsEmpty => 'Здесь нет сеансов.';

  @override
  String sessionsReceivedAt(String time) {
    return 'Нет связи. Список получен в $time';
  }

  @override
  String get sessionCancelled => 'Отменён';

  @override
  String get sessionsHasMore =>
      'Показаны 200 сеансов, ближайших к сегодняшнему дню.';

  @override
  String sessionEnteredOfTotal(int entered, int total) {
    return 'Вошли $entered из $total';
  }

  @override
  String get scanTitle => 'Сканирование';

  @override
  String get scanCameraPlaceholder =>
      'Здесь будет изображение камеры. В этой сборке камера не подключена.';

  @override
  String scanEnteredOfTotal(int entered, int total) {
    return 'Вошли $entered из $total';
  }

  @override
  String get connOnline => 'На связи';

  @override
  String get connOffline => 'Нет связи';

  @override
  String get connSyncing => 'Синхронизация';

  @override
  String unsyncedScans(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count скана не отправлено',
      many: '$count сканов не отправлено',
      few: '$count скана не отправлено',
      one: '1 скан не отправлен',
      zero: 'Все сканы отправлены',
    );
    return '$_temp0';
  }

  @override
  String get reasonWrongSession => 'Билет на другой сеанс';

  @override
  String enteredAt(String time) {
    return 'Вошёл в $time';
  }

  @override
  String get vipBadge => 'VIP';

  @override
  String get dismissResult => 'Нажмите, чтобы продолжить';

  @override
  String get demoSectionTitle => 'Пробные сканы (без камеры)';

  @override
  String get demoValid => 'Действительный билет';

  @override
  String get demoVip => 'VIP-билет';

  @override
  String get demoUsed => 'Билет уже использован';

  @override
  String get demoInvalid => 'Неизвестный код';

  @override
  String get guestsTitle => 'Список гостей';

  @override
  String get multipleCodes =>
      'В кадре разные коды. Ничего не отмечено. Оставьте в кадре один билет и повторите попытку.';

  @override
  String get privateTicketSearch => 'Номер билета или штрихкод';

  @override
  String get guestsSearchHint => 'Имя, номер заказа или билета';

  @override
  String get filterNotEntered => 'Не вошли';

  @override
  String get filterVip => 'VIP';

  @override
  String get guestsEmpty => 'Гостей не найдено.';

  @override
  String get guestInside => 'Внутри';

  @override
  String get guestExited => 'Вышел';

  @override
  String get guestEntered => 'Вошёл';

  @override
  String get guestNotEntered => 'Не вошёл';

  @override
  String get guestCancelled => 'Отменён';

  @override
  String get markEntered => 'Отметить вход';

  @override
  String markedSnack(String name) {
    return '$name: вход отмечен';
  }

  @override
  String orderLabel(String order) {
    return 'Заказ $order';
  }

  @override
  String ticketLabel(String ticket) {
    return 'Билет $ticket';
  }

  @override
  String get summaryTitle => 'Сводка сеанса';

  @override
  String get summaryByCategory => 'По категориям';

  @override
  String get summaryByGate => 'По входам';

  @override
  String get summaryRecent => 'Последние сканы';

  @override
  String summaryConflicts(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count конфликта',
      many: '$count конфликтов',
      few: '$count конфликта',
      one: '1 конфликт',
      zero: 'Конфликтов нет',
    );
    return '$_temp0';
  }

  @override
  String get openGuests => 'Список гостей';

  @override
  String get openScan => 'Сканировать';

  @override
  String get openSummary => 'Сводка';

  @override
  String get controllersTitle => 'Контролёры';

  @override
  String get controllersBotInstructions =>
      'Если функция включена, выберите ту же организацию в Telegram-боте организатора и откройте карточку мероприятия → «Продажи и заказы» → «Контролёры». Выберите пропуск, чтобы посмотреть или отозвать его устройства. Названия пунктов зависят от языка бота.';

  @override
  String get devicesSection => 'Устройства';

  @override
  String passValidUntil(String date) {
    return 'Действует до $date';
  }

  @override
  String get passGuestList => 'Видит список гостей';

  @override
  String get passEnabled => 'Включён';

  @override
  String get passDisabled => 'Выключен';

  @override
  String deviceLastSeen(String time) {
    return 'Был на связи $time';
  }

  @override
  String get devicesNone => 'Устройств пока нет.';

  @override
  String get settingsTitle => 'Настройки';

  @override
  String get settingsSignedInAs => 'Вход выполнен как';

  @override
  String get roleOrganizer => 'Организатор';

  @override
  String get roleController => 'Контролёр';

  @override
  String get settingsSound => 'Звук';

  @override
  String get settingsLanguage => 'Язык';

  @override
  String get languageSystem => 'Как в системе';

  @override
  String get settingsMyDevices => 'Мои устройства';

  @override
  String get settingsUnpair => 'Удалить данные и отвязать телефон';

  @override
  String get unpairConfirmTitle => 'Удалить данные и отвязать телефон?';

  @override
  String get unpairEraseFailed =>
      'Телефон не смог удалить все локальные данные. Попробуйте удалить их снова.';

  @override
  String get unpairConfirmBody =>
      'Все организации, подключённые к этому телефону, будут отключены, а их данные удалены с телефона: сохранённые сканы, копия сеансов и вход. Чтобы подключиться снова, понадобится новая ссылка или код.';

  @override
  String get cancel => 'Отмена';

  @override
  String get confirm => 'Отвязать';

  @override
  String get resultAdmitted => 'ВХОД РАЗРЕШЁН';

  @override
  String get resultRefused => 'ВХОД ЗАПРЕЩЁН';

  @override
  String get resultNeedsDecision => 'НЕТ В СПИСКЕ';

  @override
  String get resultNotInTheList => 'НЕТ В СПИСКЕ';

  @override
  String get decisionHint =>
      'Нет в загруженном списке и нет связи. Решаете вы.';

  @override
  String get admitButton => 'Впустить';

  @override
  String get refuseButton => 'Отказать';

  @override
  String get reasonUsed => 'Уже прошёл';

  @override
  String usedGate(String gate) {
    return 'Вход: $gate';
  }

  @override
  String usedBy(String name) {
    return 'Контролёр: $name';
  }

  @override
  String get reasonRefunded => 'Билет возвращён';

  @override
  String get reasonCancelled => 'Билет отменён';

  @override
  String reasonWrongGate(String gate) {
    return 'Другой вход. Нужен: $gate';
  }

  @override
  String reasonGateNotOpen(String time) {
    return 'Вход откроется в $time';
  }

  @override
  String get entryWait =>
      'Проход не засчитан. Пока не пропускайте гостя. После открытия проверьте билет ещё раз. Если вход уже должен быть открыт, свяжитесь с организатором и обновите данные сеанса.';

  @override
  String get entryHelpTitle => 'Как проверять билеты';

  @override
  String get entryHelpBody =>
      'Проверьте название и дату сеанса. Наведите камеру на код билета или найдите гостя в списке и нажмите «Отметить». Пропускайте гостя только после подтверждения прохода. В режиме «Только проверка» проход не записывается.';

  @override
  String get venueClock => 'Время площадки';

  @override
  String get defaultRule => 'Вход за час до начала по умолчанию';

  @override
  String get entryDefault => 'Вход по умолчанию';

  @override
  String get entryScheduled => 'Вход с';

  @override
  String get reasonGateNotOpenNoTime => 'Вход ещё не открыт';

  @override
  String get reasonSample => 'Образец билета, недействителен';

  @override
  String get reasonUnknown => 'Неизвестный код';

  @override
  String ticketInOrder(int n, int total) {
    return 'Билет $n из $total в заказе';
  }

  @override
  String offlineSince(String time) {
    return 'Без связи с $time';
  }

  @override
  String get syncNow => 'Выгрузить сейчас';

  @override
  String get loadError => 'Не удалось загрузить. Проверьте связь и повторите.';

  @override
  String get retry => 'Повторить';

  @override
  String get demoOffline => 'Имитировать отсутствие связи';

  @override
  String get demoRefunded => 'Возвращённый билет';

  @override
  String get demoCancelled => 'Отменённый билет';

  @override
  String get demoWrongSession => 'Другой сеанс';

  @override
  String get demoWrongGate => 'Другой вход';

  @override
  String get demoNotOpen => 'Вход не открыт';

  @override
  String get demoSample => 'Образец билета';

  @override
  String get settingsScanTest => 'Тест сканера';

  @override
  String get scanTestTitle => 'Тест сканера';

  @override
  String get scanTestAccepted => 'Чтений';

  @override
  String get scanTestLast => 'Последние чтения';

  @override
  String get scanTestNothing => 'Наведите камеру на код.';

  @override
  String get scanTestReset => 'Сброс';

  @override
  String get scanTestTorch => 'Фонарик';

  @override
  String get scanTestCopyReport => 'Скопировать отчёт';

  @override
  String get scanTestReportCopied => 'Отчёт скопирован';

  @override
  String get scanTestUnavailable =>
      'Тест сканера недоступен на этой платформе.';

  @override
  String get scanTestClassValid => 'Верный EAN-13';

  @override
  String get scanTestClassBadChecksum => 'Неверная контрольная цифра';

  @override
  String get scanTestClassTruncated => 'Обрезанный';

  @override
  String get scanTestClassOther => 'Другой код';

  @override
  String scanTestStats(
      String unique, String perMinute, String median, String p95) {
    return 'Уникальных $unique · $perMinute в мин · медиана $median мс · p95 $p95 мс';
  }

  @override
  String scanTestCameraError(String error) {
    return 'Ошибка камеры: $error';
  }

  @override
  String get pairErrorCodeNotFound => 'Код не подошёл. Попросите новую ссылку.';

  @override
  String get pairErrorPassFull =>
      'Пропуск уже занят на всех устройствах. Попросите организатора освободить место.';

  @override
  String get pairErrorTooMany =>
      'Слишком много попыток. Подождите немного и повторите.';

  @override
  String pairErrorTooManyWait(int seconds) {
    return 'Слишком много попыток. Повторите через $seconds с.';
  }

  @override
  String get pairErrorNetwork =>
      'Нет связи с сервером. Проверьте соединение и повторите.';

  @override
  String get pairControllerNameLabel =>
      'Ваше имя (для контролёров, необязательно)';

  @override
  String get pairRevoked =>
      'Этот телефон отключён. Подключите его снова по новой ссылке или коду.';

  @override
  String get notAvailableYet => 'Появится со следующим обновлением сервера.';

  @override
  String get pairErrorBadResponse =>
      'Сервер прислал ответ, который приложение не может прочитать. Повторите позже.';

  @override
  String pairRevokedBy(String org) {
    return 'Организация «$org» отключила этот телефон. Подключите его снова по новой ссылке или коду.';
  }

  @override
  String get pairOtherOrgsTitle => 'Телефон по-прежнему подключён к:';

  @override
  String pairOpenOrg(String org) {
    return 'Открыть $org';
  }

  @override
  String get pairAnotherTitle => 'Подключить ещё одну организацию?';

  @override
  String get pairAnotherBody =>
      'Телефон уже подключён. Ссылка добавит ещё одну организацию, текущая останется.';

  @override
  String get pairAnotherConfirm => 'Подключить';

  @override
  String get scanModeTitle => 'Режим сканирования';

  @override
  String get entryMode => 'Вход';

  @override
  String get uniqueEntriesHint =>
      'Счётчик показывает, сколько билетов использовали хотя бы раз. При выходе он не уменьшается.';

  @override
  String get entryExitHint =>
      'Нажмите на сеанс, чтобы выбрать «Вход» или «Выход».';

  @override
  String get exitMode => 'Выход';

  @override
  String get exitOnline => 'Выход · Только онлайн';

  @override
  String get exitHint =>
      'Сканируйте билет, когда гость уходит. После подтверждения он сможет войти снова. Для входа вернитесь в обычный режим.';

  @override
  String get exitDone => 'Выход отмечен. Можно войти снова';

  @override
  String get exitDenied => 'Выход не отмечен';

  @override
  String get exitUnknown => 'Выход не подтверждён';

  @override
  String get exitRetry =>
      'Проверьте связь и синхронизируйте проходы. Снова отсканируйте билет в режиме «Выход».';

  @override
  String get scanModeInstant => 'Мгновенный';

  @override
  String get scanModeInstantHint =>
      'Зелёный результат закрывается сам, сканирование продолжается.';

  @override
  String get scanModeConfirm => 'С подтверждением';

  @override
  String get scanModeConfirmHint =>
      'Каждый результат остаётся на экране, пока вы не нажмёте.';

  @override
  String get scanModeCheckOnly => 'Только проверка';

  @override
  String get scanModeCheckOnlyHint =>
      'Билеты проверяются, но вход по ним НЕ отмечается.';

  @override
  String scanModeButton(String mode) {
    return 'Режим: $mode';
  }

  @override
  String get checkOnlyBanner => 'ТОЛЬКО ПРОВЕРКА. Вход не отмечен.';

  @override
  String get resultValidCheckOnly => 'БИЛЕТ ДЕЙСТВИТЕЛЕН';

  @override
  String get scanManualButton => 'Ввести код';

  @override
  String get scanManualTitle => 'Введите код с билета';

  @override
  String get scanManualField => 'Код с билета';

  @override
  String get scanManualSubmit => 'Проверить';

  @override
  String get orgSwitcherTitle => 'Организации';

  @override
  String get orgConnectAnother => 'Подключить другую организацию';

  @override
  String scanManualBusy(String code) {
    return 'Сейчас обрабатывается другой скан, поэтому код $code не отправлен. Он сохранён.';
  }

  @override
  String get scanManualBusyAgain => 'Ввести снова';

  @override
  String get scanTorch => 'Фонарик';

  @override
  String get scanCameraErrorTitle => 'Камера недоступна';

  @override
  String get scanCameraDenied =>
      'Доступ к камере отклонён. Разрешите его в настройках телефона или вводите коды вручную.';

  @override
  String get scanCameraFailed =>
      'Камера не запустилась. Коды по-прежнему можно вводить вручную.';

  @override
  String get scanOpenSettings => 'Открыть настройки';

  @override
  String get scanCameraRetry => 'Запустить камеру снова';

  @override
  String get reasonExitDisabled => 'Выход для этого сеанса не включён';

  @override
  String get refundPending =>
      'Идёт возврат денег. Не пропускайте гостя. Обратитесь к организатору.';

  @override
  String get nonAdmitting =>
      'Это товар, а не входной билет. Попросите гостя показать билет на мероприятие.';

  @override
  String get pairAfterScan =>
      'Закройте сеанс и откройте ссылку ещё раз, чтобы подключить другую организацию.';

  @override
  String get retryRejected => 'Отправить ещё раз';

  @override
  String get reasonNotInside => 'Этот билет не входил';

  @override
  String get reasonOther => 'Сервер отказал во входе';

  @override
  String get scanNotConfirmedTitle => 'НЕ ПОДТВЕРЖДЕНО';

  @override
  String get scanNotConfirmedBody =>
      'Нет связи. Скан не подтверждён. Отсканируйте ещё раз.';

  @override
  String get scanNotConfirmedAgain => 'Сканировать снова';

  @override
  String get passClosedTitle => 'Пропуск закрыт';

  @override
  String get passClosedBody =>
      'Срок пропуска истёк или организатор закрыл доступ. Сканирование остановлено. Попросите организатора продлить пропуск или выдать новый. Для подключения откройте ссылку от организатора или введите код из 8 символов.';

  @override
  String get passClosedBanner =>
      'Срок пропуска истёк или доступ закрыт. Попросите организатора продлить пропуск или выдать новый.';

  @override
  String undoLast(String label) {
    return 'Последний: $label, вход разрешён';
  }

  @override
  String get undoButton => 'Отменить';

  @override
  String get undoConfirmTitle => 'Отменить этот вход?';

  @override
  String undoConfirmBody(String label) {
    return 'Билет $label будет отмечен как не вошедший.';
  }

  @override
  String get undoConfirmYes => 'Отменить вход';

  @override
  String get undoDone => 'Вход отменён.';

  @override
  String get undoTooLate => 'Слишком поздно отменять этот вход.';

  @override
  String get undoNotYours => 'Этот вход отметил другой сканер.';

  @override
  String get undoNothing => 'Отменять нечего.';

  @override
  String get undoOther => 'Не удалось отменить вход.';

  @override
  String get overrideNotAllowed =>
      'Это устройство не может решать по этому билету.';

  @override
  String get resultByPhone => 'Решил этот телефон';

  @override
  String syncNoticeRefused(String ticket, String reason) {
    return 'Этот телефон пропустил $ticket, но сервер отказал: $reason';
  }

  @override
  String syncNoticeConflict(String ticket) {
    return 'Раньше был другой вход по $ticket. Сервер считает его.';
  }

  @override
  String get syncNoticeOk => 'Понятно';

  @override
  String get scanNotSavedNotice =>
      'Этот скан не удалось сохранить на телефоне. Не закрывайте приложение, пока телефон не выйдет на связь.';

  @override
  String unpairUnsentBody(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count скана не отправлено. Всё равно отвязать?',
      many: '$count сканов не отправлено. Всё равно отвязать?',
      few: '$count скана не отправлены. Всё равно отвязать?',
      one: '$count скан не отправлен. Всё равно отвязать?',
    );
    return '$_temp0';
  }

  @override
  String get leaveQueueTitle => 'Сканы не отправлены';

  @override
  String leaveQueueBody(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other:
          '$count скана сохранены на этом телефоне и ещё не отправлены. Они не пропадут, но организатор не увидит их, пока телефон не выйдет на связь.',
      many:
          '$count сканов сохранены на этом телефоне и ещё не отправлены. Они не пропадут, но организатор не увидит их, пока телефон не выйдет на связь.',
      few:
          '$count скана сохранены на этом телефоне и ещё не отправлены. Они не пропадут, но организатор не увидит их, пока телефон не выйдет на связь.',
      one:
          '1 скан сохранён на этом телефоне и ещё не отправлен. Он не пропадёт, но организатор не увидит его, пока телефон не выйдет на связь.',
    );
    return '$_temp0';
  }

  @override
  String get leaveStay => 'Остаться';

  @override
  String get leaveAnyway => 'Всё равно выйти';

  @override
  String repairUnsentBody(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other:
          '$count скана этой организации не отправлено. Всё равно подключить? Они пропадут.',
      many:
          '$count сканов этой организации не отправлено. Всё равно подключить? Они пропадут.',
      few:
          '$count скана этой организации не отправлены. Всё равно подключить? Они пропадут.',
      one:
          '$count скан этой организации не отправлен. Всё равно подключить? Он пропадёт.',
    );
    return '$_temp0';
  }

  @override
  String get pairErrorUnsentKept =>
      'Не подключено: на телефоне есть неотправленные сканы этой организации. Подключите снова, когда появится связь.';

  @override
  String notAcceptedNotice(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'Сервер не принял $count скана. Они сохранены на телефоне.',
      many: 'Сервер не принял $count сканов. Они сохранены на телефоне.',
      few: 'Сервер не принял $count скана. Они сохранены на телефоне.',
      one: 'Сервер не принял $count скан. Он сохранён на телефоне.',
    );
    return '$_temp0';
  }

  @override
  String syncNoticeAdmittedByServer(String ticket) {
    return 'Телефон отказал $ticket, а сервер пропустил.';
  }

  @override
  String setAsideNotice(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other:
          '$count файла сохранённых сканов не открылись. Их сканы не выгружены.',
      many:
          '$count файлов сохранённых сканов не открылись. Их сканы не выгружены.',
      few:
          '$count файла сохранённых сканов не открылись. Их сканы не выгружены.',
      one:
          '$count файл сохранённых сканов не открылся. Его сканы не выгружены.',
    );
    return '$_temp0';
  }

  @override
  String syncNoticeUndoRefused(String ticket) {
    return 'Сервер не принял отмену входа по $ticket: билет остаётся отмеченным.';
  }

  @override
  String get resultTimeSuspect =>
      'Часы телефона не сверены: время входа может быть неточным.';

  @override
  String orderNotEntered(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'Ещё $count билета заказа не входили',
      many: 'Ещё $count билетов заказа не входили',
      few: 'Ещё $count билета заказа не входили',
      one: 'Ещё $count билет заказа не входил',
    );
    return '$_temp0';
  }

  @override
  String get reasonNotRecorded =>
      'Телефон не смог записать вход. Отсканируйте ещё раз или проверьте на другом телефоне.';

  @override
  String get scanCopyExpired => 'Офлайн-копия устарела';

  @override
  String get scanClockUntrusted =>
      'Часы телефона ненадёжны. Подключитесь к сети, чтобы сверить время.';

  @override
  String get scanRefreshCopy => 'Обновить копию';

  @override
  String get offlineOffBackup =>
      'Офлайн-режим выключен: телефон не смог исключить сохранённые сканы из резервных копий. Сканирование работает только при связи.';

  @override
  String get notAcceptedShow => 'Показать';

  @override
  String get notAcceptedTitle => 'Сканы, не принятые сервером';

  @override
  String get notAcceptedIntro =>
      'Сервер не принял эти сканы. Они хранятся на телефоне, пока вы их не удалите. Пока они здесь, телефон остаётся привязан к этой организации.';

  @override
  String get notAcceptedEmpty => 'Сканов нет.';

  @override
  String notAcceptedPhone(String verdict) {
    return 'Телефон: $verdict';
  }

  @override
  String notAcceptedServer(String reason) {
    return 'Сервер: $reason';
  }

  @override
  String get phoneVerdictAdmitted => 'впустил';

  @override
  String get phoneVerdictRefused => 'отказал';

  @override
  String get phoneVerdictNeedsDecision => 'нет в списке';

  @override
  String get phoneVerdictOther => 'другое';

  @override
  String get notAcceptedDelete => 'Удалить эти сканы';

  @override
  String notAcceptedDeleteBody(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other:
          'Удалить $count скана? Они не будут отправлены на сервер, восстановить их нельзя.',
      many:
          'Удалить $count сканов? Они не будут отправлены на сервер, восстановить их нельзя.',
      few:
          'Удалить $count скана? Они не будут отправлены на сервер, восстановить их нельзя.',
      one:
          'Удалить $count скан? Он не будет отправлен на сервер, восстановить его нельзя.',
    );
    return '$_temp0';
  }

  @override
  String get notAcceptedDeleteYes => 'Удалить';

  @override
  String get keptTitle => 'Сканы на телефоне будут удалены';

  @override
  String keptNotAccepted(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'Сервер не принял $count скана.',
      many: 'Сервер не принял $count сканов.',
      few: 'Сервер не принял $count скана.',
      one: 'Сервер не принял $count скан.',
    );
    return '$_temp0';
  }

  @override
  String keptUnreadable(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count файла сохранённых сканов не читаются на этом телефоне.',
      many: '$count файлов сохранённых сканов не читаются на этом телефоне.',
      few: '$count файла сохранённых сканов не читаются на этом телефоне.',
      one: '$count файл сохранённых сканов не читается на этом телефоне.',
    );
    return '$_temp0';
  }

  @override
  String get keptUnknown =>
      'Телефон не смог проверить сохранённые сканы. Часть из них могла не дойти до сервера.';

  @override
  String get keptQuestion =>
      'Если продолжить, они будут удалены. Всё равно продолжить?';

  @override
  String get keptContinue => 'Продолжить';

  @override
  String get undoNotRecorded =>
      'Телефон не смог записать отмену. Вход по-прежнему засчитан. Попробуйте ещё раз.';

  @override
  String get guestsUnavailable =>
      'Список гостей здесь недоступен: на этом телефоне нет имён гостей.';

  @override
  String get guestsNoCopy =>
      'Список этого сеанса ещё не на телефоне. Подключитесь к интернету и откройте его снова.';

  @override
  String get guestRefunded => 'Возврат';

  @override
  String get undoMark => 'Отменить отметку';

  @override
  String get markRefusedUsed => 'Уже прошёл.';

  @override
  String get markRefusedInvalid => 'Билет отменён или возвращён.';

  @override
  String get markRefusedOther => 'Отметка не принята.';

  @override
  String get markFailed => 'Не удалось отметить гостя. Попробуйте ещё раз.';

  @override
  String get markNotRecorded =>
      'Телефон не смог записать отметку. Попробуйте ещё раз.';

  @override
  String summaryUpdatedAt(String time) {
    return 'Обновлено в $time';
  }

  @override
  String get summaryNoCopy =>
      'На этом телефоне ещё нет копии сеанса. Подключитесь к интернету, чтобы скачать её.';

  @override
  String get summaryGateUnknown => 'Вход не указан';

  @override
  String get summaryNoCategory => 'Без категории';

  @override
  String get summaryRecentEmpty => 'Пока никто не вошёл.';

  @override
  String get summarySearchHint => 'Найти гостя: имя, заказ или билет';

  @override
  String get summarySearchAction => 'Открыть список гостей';

  @override
  String get conflictsTitle => 'Конфликты';

  @override
  String get summaryConflictsOpenHint =>
      'Билеты, по которым прошли больше одного раза';

  @override
  String conflictsMore(int count) {
    return '$count+ конфликтов';
  }

  @override
  String get conflictsUnavailable =>
      'Конфликты видны только на устройстве организатора.';

  @override
  String get conflictsSessionGone =>
      'Этот сеанс больше недоступен этому устройству.';

  @override
  String conflictsLoadedAt(String time) {
    return 'Список загружен в $time';
  }

  @override
  String conflictsOfflineAt(String time) {
    return 'Нет связи. Список загружен в $time';
  }

  @override
  String conflictsCut(int count) {
    return 'Показаны первые $count конфликтов.';
  }

  @override
  String get conflictsFirst => 'Первый проход';

  @override
  String get conflictsSecond => 'Второй проход';

  @override
  String get conflictsSourceArenaApp => 'Приложение Arena';

  @override
  String get conflictsSourceMacs => 'MACS';

  @override
  String get conflictsSourceArenaScanner => 'Сканер Arena';

  @override
  String get conflictsSourceLegacy => 'Старый сканер';

  @override
  String get conflictsMarkOffline => 'Без связи';

  @override
  String get conflictsMarkTimeSuspect => 'Время не подтверждено';

  @override
  String get settingsAppearance => 'Оформление';

  @override
  String get themeSystem => 'Как на телефоне';

  @override
  String get themeLight => 'Светлая';

  @override
  String get themeDark => 'Тёмная';

  @override
  String get settingsHelp => 'Помощь';

  @override
  String get settingsSendLog => 'Отправить журнал';

  @override
  String get settingsWriteSupport => 'Написать в поддержку';

  @override
  String get settingsLogHint =>
      'В журнале нет номеров билетов, имён гостей, адресов почты и ключей доступа. Куда отправить его, решаете вы.';

  @override
  String get logShareSubject => 'Журнал Arena MACS';

  @override
  String get logShareFailed => 'Не удалось открыть меню «Поделиться».';

  @override
  String get supportNoAddress =>
      'В этой версии приложения не указан адрес поддержки.';

  @override
  String get supportMailSubject => 'Arena MACS: нужна помощь';

  @override
  String get supportMailIntro => 'Опишите, что произошло:';

  @override
  String get supportMailFailed => 'На телефоне не найдено почтовое приложение.';

  @override
  String get organizerPinTitle => 'PIN организатора';

  @override
  String get organizerPinPrompt =>
      'Введите PIN организатора, чтобы выйти из пропуска контролёра.';

  @override
  String get organizerPinCurrent => 'Текущий PIN';

  @override
  String get organizerPinNew => 'Новый PIN';

  @override
  String get organizerPinRepeat => 'Повторите новый PIN';

  @override
  String get organizerPinSixDigits => 'Введите шестизначный PIN.';

  @override
  String get organizerPinMismatch => 'Новые PIN-коды не совпадают.';

  @override
  String get organizerPinWrong => 'Не удалось подтвердить PIN.';

  @override
  String get organizerPinLocked => 'Слишком много попыток. Повторите позже.';

  @override
  String get organizerPinUnavailable =>
      'Не удалось открыть хранилище PIN на телефоне.';

  @override
  String get organizerPinForgot => 'Забыл PIN';

  @override
  String get organizerPinRequired =>
      'Введите PIN организатора, чтобы продолжить.';

  @override
  String get pairErrorStoragePending =>
      'Новая привязка ещё сохраняется. Можно продолжать сканирование в текущей организации.';

  @override
  String get organizationSelectionPending =>
      'Организация ещё переключается. Не передавайте телефон, пока это сообщение не закроется.';

  @override
  String get organizationSelectionFailed =>
      'Не удалось сохранить выбор организации. Повторите попытку.';

  @override
  String get organizationRefreshUncertain =>
      'Не удалось подтвердить последний вход. Попросите у организатора новый код привязки. Неотправленные сканы остались на телефоне. Перед повторной привязкой прочтите предупреждение о сохранённых сканах.';

  @override
  String keptRevokedRecords(int count, String org) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other:
          '$count записи о входах не дошли до сервера (организация «$org», телефон отозван).',
      many:
          '$count записей о входах не дошли до сервера (организация «$org», телефон отозван).',
      few:
          '$count записи о входах не дошли до сервера (организация «$org», телефон отозван).',
      one:
          '$count запись о входе не дошла до сервера (организация «$org», телефон отозван).',
    );
    return '$_temp0';
  }

  @override
  String keptRevokedFilesOnly(String org) {
    return 'Организация «$org» отозвала этот телефон. На нём остались сохранённые записи о входах.';
  }

  @override
  String get keptRevokedHint =>
      'С этого телефона их уже не выгрузить на сервер. Отправьте выгрузку организатору.';

  @override
  String get keptRevokedExport => 'Отправить выгрузку';

  @override
  String get keptRevokedExportSubject =>
      'Arena: записи о входах, не дошедшие до сервера';

  @override
  String get keptRevokedClear => 'Очистить';

  @override
  String get keptRevokedClearTitle => 'Удалить записи о входах?';

  @override
  String keptRevokedClearBody(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other:
          '$count записи о входах будут удалены с телефона навсегда. Сначала отправьте выгрузку.',
      many:
          '$count записей о входах будут удалены с телефона навсегда. Сначала отправьте выгрузку.',
      few:
          '$count записи о входах будут удалены с телефона навсегда. Сначала отправьте выгрузку.',
      one:
          '$count запись о входе будет удалена с телефона навсегда. Сначала отправьте выгрузку.',
    );
    return '$_temp0';
  }

  @override
  String get keptRevokedClearConfirm => 'Удалить';

  @override
  String get keptRevokedClearFailed => 'Записи не удалены.';

  @override
  String get scanReadyNext => 'Готов к сканированию';

  @override
  String get scanRestartHeld =>
      'Камера снова включена. Уберите билет из кадра на секунду, затем покажите снова.';

  @override
  String get scanDirectionHeld =>
      'Направление изменено. Уберите билет из кадра на секунду, затем покажите снова.';

  @override
  String get scanRemoveTicket => 'Билет уже проверен. Уберите его из кадра.';

  @override
  String get scanCheckingTicket => 'Проверяем билет…';

  @override
  String get organizerPinForgotHelp =>
      'PIN знает организатор. Если PIN забыт, организатор отзывает этот телефон в боте: «Контролёры» → устройство. Отвязать телефон без PIN нельзя.';
}
