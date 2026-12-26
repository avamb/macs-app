// ignore: unused_import
import 'package:intl/intl.dart' as intl;
import 'app_localizations.dart';

// ignore_for_file: type=lint

/// The translations for Spanish Castilian (`es`).
class AppLocalizationsEs extends AppLocalizations {
  AppLocalizationsEs([String locale = 'es']) : super(locale);

  @override
  String get appTitle => 'Arena MACS';

  @override
  String get navSessions => 'Sesiones';

  @override
  String get navControllers => 'Controladores';

  @override
  String get navSettings => 'Ajustes';

  @override
  String get pairTitle => 'Vincula este teléfono';

  @override
  String get pairSubtitle =>
      'Abre el enlace de Telegram o introduce el código de 8 caracteres.';

  @override
  String get pairFieldLabel => 'Enlace o código';

  @override
  String get pairButton => 'Vincular';

  @override
  String get pairErrorInvalid => 'Este enlace o código no es válido.';

  @override
  String get pairDemoHint =>
      'Códigos de prueba: ORG00001 (organizador), CTL00001 (controlador).';

  @override
  String get sessionsTitle => 'Sesiones';

  @override
  String get tabToday => 'Hoy';

  @override
  String get tabUpcoming => 'Próximas';

  @override
  String get tabPast => 'Pasadas';

  @override
  String get searchSessionsHint => 'Buscar por nombre o recinto';

  @override
  String get sessionsEmpty => 'No hay sesiones aquí.';

  @override
  String sessionsReceivedAt(String time) {
    return 'Sin conexión. Lista recibida a las $time';
  }

  @override
  String get sessionCancelled => 'Cancelada';

  @override
  String get sessionsHasMore =>
      'Se muestran las 200 sesiones más cercanas a hoy.';

  @override
  String sessionEnteredOfTotal(int entered, int total) {
    return 'Han entrado $entered de $total';
  }

  @override
  String get scanTitle => 'Escaneo';

  @override
  String get scanCameraPlaceholder =>
      'Aquí aparecerá la cámara. En esta versión no está conectada.';

  @override
  String scanEnteredOfTotal(int entered, int total) {
    return 'Entradas $entered de $total';
  }

  @override
  String get connOnline => 'En línea';

  @override
  String get connOffline => 'Sin conexión';

  @override
  String get connSyncing => 'Sincronizando';

  @override
  String unsyncedScans(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count escaneos sin sincronizar',
      one: '1 escaneo sin sincronizar',
      zero: 'Todos los escaneos sincronizados',
    );
    return '$_temp0';
  }

  @override
  String get reasonWrongSession => 'La entrada es de otra sesión';

  @override
  String enteredAt(String time) {
    return 'Entró a las $time';
  }

  @override
  String get vipBadge => 'VIP';

  @override
  String get dismissResult => 'Toca para continuar';

  @override
  String get demoSectionTitle => 'Escaneos de prueba (sin cámara)';

  @override
  String get demoValid => 'Entrada válida';

  @override
  String get demoVip => 'Entrada VIP';

  @override
  String get demoUsed => 'Entrada usada';

  @override
  String get demoInvalid => 'Código desconocido';

  @override
  String get guestsTitle => 'Lista de invitados';

  @override
  String get multipleCodes =>
      'Hay códigos distintos. No se registró nada. Deja una sola entrada en la imagen y vuelve a intentarlo.';

  @override
  String get privateTicketSearch => 'Número de entrada o código de barras';

  @override
  String get guestsSearchHint => 'Nombre, pedido o número de entrada';

  @override
  String get filterNotEntered => 'Sin entrar';

  @override
  String get filterVip => 'VIP';

  @override
  String get guestsEmpty => 'No hay invitados.';

  @override
  String get guestInside => 'Dentro';

  @override
  String get guestExited => 'Ha salido';

  @override
  String get guestEntered => 'Entró';

  @override
  String get guestNotEntered => 'Sin entrar';

  @override
  String get guestCancelled => 'Cancelada';

  @override
  String get markEntered => 'Marcar entrada';

  @override
  String markedSnack(String name) {
    return '$name: entrada marcada';
  }

  @override
  String orderLabel(String order) {
    return 'Pedido $order';
  }

  @override
  String ticketLabel(String ticket) {
    return 'Entrada $ticket';
  }

  @override
  String get summaryTitle => 'Resumen de la sesión';

  @override
  String get summaryByCategory => 'Por categoría';

  @override
  String get summaryByGate => 'Por entrada';

  @override
  String get summaryRecent => 'Últimos escaneos';

  @override
  String summaryConflicts(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count conflictos',
      one: '1 conflicto',
      zero: 'Sin conflictos',
    );
    return '$_temp0';
  }

  @override
  String get openGuests => 'Lista de invitados';

  @override
  String get openScan => 'Escanear';

  @override
  String get openSummary => 'Resumen';

  @override
  String get controllersTitle => 'Controladores';

  @override
  String get controllersBotInstructions =>
      'Cuando la función esté activada, selecciona la misma organización en el bot de Telegram para organizadores y abre el evento → Ventas y pedidos → Controladores. Selecciona un pase para ver o revocar sus dispositivos. Los nombres del menú dependen del idioma del bot.';

  @override
  String get devicesSection => 'Dispositivos';

  @override
  String passValidUntil(String date) {
    return 'Válido hasta $date';
  }

  @override
  String get passGuestList => 'Puede ver la lista de invitados';

  @override
  String get passEnabled => 'Activado';

  @override
  String get passDisabled => 'Desactivado';

  @override
  String deviceLastSeen(String time) {
    return 'Visto por última vez $time';
  }

  @override
  String get devicesNone => 'Aún no hay dispositivos.';

  @override
  String get settingsTitle => 'Ajustes';

  @override
  String get settingsSignedInAs => 'Sesión iniciada como';

  @override
  String get roleOrganizer => 'Organizador';

  @override
  String get roleController => 'Controlador';

  @override
  String get settingsSound => 'Sonido';

  @override
  String get settingsLanguage => 'Idioma';

  @override
  String get languageSystem => 'Del sistema';

  @override
  String get settingsMyDevices => 'Mis dispositivos';

  @override
  String get settingsUnpair => 'Borrar datos y desvincular este teléfono';

  @override
  String get unpairConfirmTitle => '¿Borrar datos y desvincular este teléfono?';

  @override
  String get unpairEraseFailed =>
      'El teléfono no pudo borrar todos los datos locales. Intenta borrarlos de nuevo.';

  @override
  String get unpairConfirmBody =>
      'Todas las organizaciones vinculadas a este teléfono se desconectan y sus datos se borran del teléfono: escaneos guardados, la copia de las sesiones y el acceso. Necesitarás un nuevo enlace o código para volver a vincularlo.';

  @override
  String get cancel => 'Cancelar';

  @override
  String get confirm => 'Desvincular';

  @override
  String get resultAdmitted => 'ENTRADA VÁLIDA';

  @override
  String get resultRefused => 'ENTRADA DENEGADA';

  @override
  String get resultNeedsDecision => 'NO ESTÁ EN LA LISTA';

  @override
  String get resultNotInTheList => 'NO ESTÁ EN LA LISTA';

  @override
  String get decisionHint =>
      'No está en la lista descargada y no hay conexión. Decides tú.';

  @override
  String get admitButton => 'Dejar pasar';

  @override
  String get refuseButton => 'Rechazar';

  @override
  String get reasonUsed => 'Ya entró';

  @override
  String usedGate(String gate) {
    return 'Acceso: $gate';
  }

  @override
  String usedBy(String name) {
    return 'Control: $name';
  }

  @override
  String get reasonRefunded => 'La entrada fue reembolsada';

  @override
  String get reasonCancelled => 'La entrada fue cancelada';

  @override
  String reasonWrongGate(String gate) {
    return 'Acceso incorrecto. Usa: $gate';
  }

  @override
  String reasonGateNotOpen(String time) {
    return 'El acceso abre a las $time';
  }

  @override
  String get entryWait =>
      'Entrada no registrada. Pide al visitante que espere. Vuelve a comprobar el billete al abrir las puertas. Si ya deberían estar abiertas, contacta con el organizador y actualiza la sesión.';

  @override
  String get entryHelpTitle => 'Cómo comprobar entradas';

  @override
  String get entryHelpBody =>
      'Comprueba la sesión y la fecha. Escanea el código o busca al visitante en la lista y marca la entrada. Deja pasar solo después de confirmar el acceso. El modo de consulta no registra la entrada.';

  @override
  String get venueClock => 'Hora local del recinto';

  @override
  String get defaultRule => 'Por defecto, una hora antes del inicio';

  @override
  String get entryDefault => 'Hora de acceso predeterminada';

  @override
  String get entryScheduled => 'Apertura de puertas';

  @override
  String get reasonGateNotOpenNoTime => 'El acceso aún no está abierto';

  @override
  String get reasonSample => 'Entrada de muestra, no válida';

  @override
  String get reasonUnknown => 'Código desconocido';

  @override
  String ticketInOrder(int n, int total) {
    return 'Entrada $n de $total del pedido';
  }

  @override
  String offlineSince(String time) {
    return 'Sin conexión desde las $time';
  }

  @override
  String get syncNow => 'Subir ahora';

  @override
  String get loadError =>
      'No se pudo cargar. Comprueba la conexión e inténtalo de nuevo.';

  @override
  String get retry => 'Reintentar';

  @override
  String get demoOffline => 'Simular falta de conexión';

  @override
  String get demoRefunded => 'Entrada reembolsada';

  @override
  String get demoCancelled => 'Entrada cancelada';

  @override
  String get demoWrongSession => 'Otra sesión';

  @override
  String get demoWrongGate => 'Otro acceso';

  @override
  String get demoNotOpen => 'Acceso cerrado';

  @override
  String get demoSample => 'Entrada de muestra';

  @override
  String get settingsScanTest => 'Prueba del escáner';

  @override
  String get scanTestTitle => 'Prueba del escáner';

  @override
  String get scanTestAccepted => 'Lecturas';

  @override
  String get scanTestLast => 'Últimas lecturas';

  @override
  String get scanTestNothing => 'Apunta la cámara a un código.';

  @override
  String get scanTestReset => 'Reiniciar';

  @override
  String get scanTestTorch => 'Linterna';

  @override
  String get scanTestCopyReport => 'Copiar informe';

  @override
  String get scanTestReportCopied => 'Informe copiado';

  @override
  String get scanTestUnavailable =>
      'La prueba del escáner no está disponible en esta plataforma.';

  @override
  String get scanTestClassValid => 'EAN-13 válido';

  @override
  String get scanTestClassBadChecksum => 'Dígito de control incorrecto';

  @override
  String get scanTestClassTruncated => 'Truncado';

  @override
  String get scanTestClassOther => 'Otro código';

  @override
  String scanTestStats(
      String unique, String perMinute, String median, String p95) {
    return 'Únicos $unique · $perMinute por min · mediana $median ms · p95 $p95 ms';
  }

  @override
  String scanTestCameraError(String error) {
    return 'Error de cámara: $error';
  }

  @override
  String get pairErrorCodeNotFound =>
      'El código no funcionó. Pide un enlace nuevo.';

  @override
  String get pairErrorPassFull =>
      'Este pase ya está en uso en todos sus dispositivos. Pide al organizador que libere un lugar.';

  @override
  String get pairErrorTooMany =>
      'Demasiados intentos. Espera un poco e inténtalo de nuevo.';

  @override
  String pairErrorTooManyWait(int seconds) {
    return 'Demasiados intentos. Inténtalo de nuevo en $seconds s.';
  }

  @override
  String get pairErrorNetwork =>
      'No hay conexión con el servidor. Revisa la conexión e inténtalo de nuevo.';

  @override
  String get pairControllerNameLabel =>
      'Tu nombre (para los controladores, opcional)';

  @override
  String get pairRevoked =>
      'Este teléfono se desconectó. Vuelve a conectarlo con un enlace o código nuevo.';

  @override
  String get notAvailableYet =>
      'Aparecerá con la próxima actualización del servidor.';

  @override
  String get pairErrorBadResponse =>
      'El servidor envió una respuesta que la aplicación no puede leer. Inténtalo más tarde.';

  @override
  String pairRevokedBy(String org) {
    return 'La organización $org desconectó este teléfono. Vuelve a conectarlo con un enlace o código nuevo.';
  }

  @override
  String get pairOtherOrgsTitle => 'Este teléfono sigue conectado a:';

  @override
  String pairOpenOrg(String org) {
    return 'Abrir $org';
  }

  @override
  String get pairAnotherTitle => '¿Conectar otra organización?';

  @override
  String get pairAnotherBody =>
      'Este teléfono ya está conectado. El enlace añade otra organización; la actual se queda.';

  @override
  String get pairAnotherConfirm => 'Conectar';

  @override
  String get scanModeTitle => 'Modo de escaneo';

  @override
  String get entryMode => 'Entrada';

  @override
  String get uniqueEntriesHint =>
      'Cada entrada se cuenta una vez. Las salidas no reducen el total.';

  @override
  String get entryExitHint => 'Toca la sesión para elegir Entrada o Salida.';

  @override
  String get exitMode => 'Salida';

  @override
  String get exitOnline => 'Salida · Solo en línea';

  @override
  String get exitHint =>
      'Escanea cuando el visitante salga. Una salida confirmada permite volver a entrar. Cambia al modo de entrada para admitir visitantes.';

  @override
  String get exitDone => 'Salida registrada. Puede volver a entrar';

  @override
  String get exitDenied => 'Salida denegada';

  @override
  String get exitUnknown => 'Salida sin confirmar';

  @override
  String get exitRetry =>
      'Comprueba la conexión, sincroniza los accesos y vuelve a escanear en modo Salida.';

  @override
  String get scanModeInstant => 'Instantáneo';

  @override
  String get scanModeInstantHint =>
      'Un resultado verde se cierra solo y el escaneo continúa.';

  @override
  String get scanModeConfirm => 'Con confirmación';

  @override
  String get scanModeConfirmHint =>
      'Cada resultado queda en pantalla hasta que lo toques.';

  @override
  String get scanModeCheckOnly => 'Solo comprobar';

  @override
  String get scanModeCheckOnlyHint =>
      'Las entradas se comprueban, pero NO se registra la entrada.';

  @override
  String scanModeButton(String mode) {
    return 'Modo: $mode';
  }

  @override
  String get checkOnlyBanner => 'SOLO COMPROBACIÓN. No se marca la entrada.';

  @override
  String get resultValidCheckOnly => 'ENTRADA VÁLIDA';

  @override
  String get scanManualButton => 'Introducir código';

  @override
  String get scanManualTitle => 'Introduce el código de la entrada';

  @override
  String get scanManualField => 'Código de la entrada';

  @override
  String get scanManualSubmit => 'Comprobar';

  @override
  String get orgSwitcherTitle => 'Organizaciones';

  @override
  String get orgConnectAnother => 'Conectar otra organización';

  @override
  String scanManualBusy(String code) {
    return 'Se está procesando otro escaneo, así que el código $code no se envió. Sigue guardado.';
  }

  @override
  String get scanManualBusyAgain => 'Introducir de nuevo';

  @override
  String get scanTorch => 'Linterna';

  @override
  String get scanCameraErrorTitle => 'La cámara no está disponible';

  @override
  String get scanCameraDenied =>
      'Se denegó el acceso a la cámara. Permítelo en los ajustes del teléfono o introduce los códigos a mano.';

  @override
  String get scanCameraFailed =>
      'La cámara no pudo iniciarse. Aún puedes introducir los códigos a mano.';

  @override
  String get scanOpenSettings => 'Abrir ajustes';

  @override
  String get scanCameraRetry => 'Probar la cámara otra vez';

  @override
  String get reasonExitDisabled => 'La salida no está activada en esta sesión';

  @override
  String get refundPending =>
      'Reembolso en curso. No permitas el acceso. Contacta con el organizador.';

  @override
  String get nonAdmitting => 'Es un producto. Pide la entrada del evento.';

  @override
  String get pairAfterScan =>
      'Cierra la sesión del evento y vuelve a abrir el enlace para conectar otra organización.';

  @override
  String get retryRejected => 'Volver a enviar';

  @override
  String get reasonNotInside => 'Esta entrada no ha entrado';

  @override
  String get reasonOther => 'Rechazada por el servidor';

  @override
  String get scanNotConfirmedTitle => 'NO CONFIRMADO';

  @override
  String get scanNotConfirmedBody =>
      'Sin conexión. El escaneo no se confirmó. Escanea de nuevo.';

  @override
  String get scanNotConfirmedAgain => 'Escanear de nuevo';

  @override
  String get passClosedTitle => 'Este pase está cerrado';

  @override
  String get passClosedBody =>
      'El pase ha caducado o el organizador lo ha desactivado. El escaneo se ha detenido. Pide al organizador que amplíe el pase o emita uno nuevo. Para volver a conectarte, abre su enlace o introduce el código de 8 caracteres.';

  @override
  String get passClosedBanner =>
      'El pase ha caducado o se ha desactivado. Pide al organizador que lo amplíe o emita uno nuevo.';

  @override
  String undoLast(String label) {
    return 'Última: $label admitida';
  }

  @override
  String get undoButton => 'Deshacer';

  @override
  String get undoConfirmTitle => '¿Deshacer esta entrada?';

  @override
  String undoConfirmBody(String label) {
    return 'La entrada $label se marcará como no ingresada.';
  }

  @override
  String get undoConfirmYes => 'Deshacer entrada';

  @override
  String get undoDone => 'Entrada deshecha.';

  @override
  String get undoTooLate => 'Es demasiado tarde para deshacer esta entrada.';

  @override
  String get undoNotYours => 'Esta entrada la registró otro escáner.';

  @override
  String get undoNothing => 'No hay nada que deshacer.';

  @override
  String get undoOther => 'No se pudo deshacer la entrada.';

  @override
  String get overrideNotAllowed =>
      'Este dispositivo no puede decidir sobre esta entrada.';

  @override
  String get resultByPhone => 'Decidido por este teléfono';

  @override
  String syncNoticeRefused(String ticket, String reason) {
    return 'Este teléfono dejó pasar $ticket, pero el servidor lo rechazó: $reason';
  }

  @override
  String syncNoticeConflict(String ticket) {
    return 'Hubo otra entrada de $ticket antes. El servidor cuenta esa.';
  }

  @override
  String get syncNoticeOk => 'Entendido';

  @override
  String get scanNotSavedNotice =>
      'Este escaneo no se pudo guardar en el teléfono. Mantén la app abierta hasta que haya conexión.';

  @override
  String unpairUnsentBody(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count escaneos no se enviaron. ¿Desvincular de todos modos?',
      one: '1 escaneo no se envió. ¿Desvincular de todos modos?',
    );
    return '$_temp0';
  }

  @override
  String get leaveQueueTitle => 'Escaneos sin enviar';

  @override
  String leaveQueueBody(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other:
          '$count escaneos están guardados en este teléfono y aún no se han enviado. No se pierden, pero el organizador no los verá hasta que el teléfono tenga conexión.',
      one:
          '1 escaneo está guardado en este teléfono y aún no se ha enviado. No se pierde, pero el organizador no lo verá hasta que el teléfono tenga conexión.',
    );
    return '$_temp0';
  }

  @override
  String get leaveStay => 'Quedarse';

  @override
  String get leaveAnyway => 'Salir de todos modos';

  @override
  String repairUnsentBody(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other:
          '$count escaneos de esta organización no se enviaron. ¿Conectar de todos modos? Se perderán.',
      one:
          '1 escaneo de esta organización no se envió. ¿Conectar de todos modos? Se perderá.',
    );
    return '$_temp0';
  }

  @override
  String get pairErrorUnsentKept =>
      'No conectado: este teléfono aún tiene escaneos de esta organización sin enviar. Vuelve a conectar cuando haya conexión.';

  @override
  String notAcceptedNotice(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other:
          'El servidor no aceptó $count escaneos. Se guardan en este teléfono.',
      one: 'El servidor no aceptó 1 escaneo. Se guarda en este teléfono.',
    );
    return '$_temp0';
  }

  @override
  String syncNoticeAdmittedByServer(String ticket) {
    return 'Este teléfono rechazó $ticket, pero el servidor lo dejó entrar.';
  }

  @override
  String setAsideNotice(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other:
          'No se pudieron abrir $count archivos de escaneos guardados. Sus escaneos no se subieron.',
      one:
          'No se pudo abrir 1 archivo de escaneos guardados. Sus escaneos no se subieron.',
    );
    return '$_temp0';
  }

  @override
  String syncNoticeUndoRefused(String ticket) {
    return 'El servidor no aceptó deshacer la entrada de $ticket: la entrada sigue marcada.';
  }

  @override
  String get resultTimeSuspect =>
      'Reloj sin verificar: la hora de entrada puede ser inexacta.';

  @override
  String orderNotEntered(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'Faltan por entrar $count entradas más del pedido',
      one: 'Falta por entrar $count entrada más del pedido',
    );
    return '$_temp0';
  }

  @override
  String get reasonNotRecorded =>
      'Este teléfono no pudo registrar la entrada. Escanea de nuevo o compruébalo en otro teléfono.';

  @override
  String get scanCopyExpired => 'La copia sin conexión ha caducado';

  @override
  String get scanClockUntrusted =>
      'La hora del teléfono no es fiable. Conéctate para verificarla.';

  @override
  String get scanRefreshCopy => 'Actualizar copia';

  @override
  String get offlineOffBackup =>
      'El modo sin conexión está desactivado: este teléfono no pudo excluir los escaneos guardados de las copias de seguridad. Solo se puede escanear con conexión.';

  @override
  String get notAcceptedShow => 'Ver';

  @override
  String get notAcceptedTitle => 'Escaneos no aceptados';

  @override
  String get notAcceptedIntro =>
      'El servidor no aceptó estos escaneos. Se quedan en este teléfono hasta que los borres. Mientras estén aquí, el teléfono sigue vinculado a esta organización.';

  @override
  String get notAcceptedEmpty => 'No hay escaneos.';

  @override
  String notAcceptedPhone(String verdict) {
    return 'Teléfono: $verdict';
  }

  @override
  String notAcceptedServer(String reason) {
    return 'Servidor: $reason';
  }

  @override
  String get phoneVerdictAdmitted => 'dejó pasar';

  @override
  String get phoneVerdictRefused => 'rechazó';

  @override
  String get phoneVerdictNeedsDecision => 'no está en la lista';

  @override
  String get phoneVerdictOther => 'otro';

  @override
  String get notAcceptedDelete => 'Borrar estos escaneos';

  @override
  String notAcceptedDeleteBody(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other:
          '¿Borrar $count escaneos? No se envían al servidor y no se pueden recuperar.',
      one:
          '¿Borrar 1 escaneo? No se envía al servidor y no se puede recuperar.',
    );
    return '$_temp0';
  }

  @override
  String get notAcceptedDeleteYes => 'Borrar';

  @override
  String get keptTitle => 'Se borrarán escaneos de este teléfono';

  @override
  String keptNotAccepted(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'El servidor no aceptó $count escaneos.',
      one: 'El servidor no aceptó 1 escaneo.',
    );
    return '$_temp0';
  }

  @override
  String keptUnreadable(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other:
          '$count archivos de escaneos guardados no se pueden leer en este teléfono.',
      one: '1 archivo de escaneos guardados no se puede leer en este teléfono.',
    );
    return '$_temp0';
  }

  @override
  String get keptUnknown =>
      'El teléfono no pudo comprobar sus escaneos guardados. Puede que algunos no hayan llegado al servidor.';

  @override
  String get keptQuestion =>
      'Se borran si continúas. ¿Continuar de todos modos?';

  @override
  String get keptContinue => 'Continuar';

  @override
  String get undoNotRecorded =>
      'Este teléfono no pudo registrar la anulación. La entrada sigue contando. Inténtalo de nuevo.';

  @override
  String get guestsUnavailable =>
      'La lista de invitados no está disponible aquí: este teléfono no tiene los nombres.';

  @override
  String get guestsNoCopy =>
      'La lista de esta sesión aún no está en el teléfono. Conéctate a internet y ábrela de nuevo.';

  @override
  String get guestRefunded => 'Reembolsada';

  @override
  String get undoMark => 'Deshacer marca';

  @override
  String get markRefusedUsed => 'Ya ha entrado.';

  @override
  String get markRefusedInvalid => 'Esta entrada está cancelada o reembolsada.';

  @override
  String get markRefusedOther => 'No se aceptó la marca.';

  @override
  String get markFailed => 'No se pudo marcar al invitado. Inténtalo de nuevo.';

  @override
  String get markNotRecorded =>
      'Este teléfono no pudo registrar la marca. Inténtalo de nuevo.';

  @override
  String summaryUpdatedAt(String time) {
    return 'Actualizado a las $time';
  }

  @override
  String get summaryNoCopy =>
      'Este teléfono aún no tiene copia de la sesión. Conéctese a internet para descargarla.';

  @override
  String get summaryGateUnknown => 'Acceso no indicado';

  @override
  String get summaryNoCategory => 'Sin categoría';

  @override
  String get summaryRecentEmpty => 'Todavía no ha entrado nadie.';

  @override
  String get summarySearchHint => 'Buscar invitado: nombre, pedido o entrada';

  @override
  String get summarySearchAction => 'Abrir la lista de invitados';

  @override
  String get conflictsTitle => 'Conflictos';

  @override
  String get summaryConflictsOpenHint => 'Entradas que pasaron más de una vez';

  @override
  String conflictsMore(int count) {
    return '$count+ conflictos';
  }

  @override
  String get conflictsUnavailable =>
      'Los conflictos solo se ven en el dispositivo del organizador.';

  @override
  String get conflictsSessionGone =>
      'Esta sesión ya no está disponible para este dispositivo.';

  @override
  String conflictsLoadedAt(String time) {
    return 'Lista cargada a las $time';
  }

  @override
  String conflictsOfflineAt(String time) {
    return 'Sin conexión. Lista cargada a las $time';
  }

  @override
  String conflictsCut(int count) {
    return 'Se muestran los primeros $count conflictos.';
  }

  @override
  String get conflictsFirst => 'Primer acceso';

  @override
  String get conflictsSecond => 'Segundo acceso';

  @override
  String get conflictsSourceArenaApp => 'App Arena';

  @override
  String get conflictsSourceMacs => 'MACS';

  @override
  String get conflictsSourceArenaScanner => 'Escáner Arena';

  @override
  String get conflictsSourceLegacy => 'Escáner antiguo';

  @override
  String get conflictsMarkOffline => 'Sin conexión';

  @override
  String get conflictsMarkTimeSuspect => 'Hora no verificada';

  @override
  String get settingsAppearance => 'Apariencia';

  @override
  String get themeSystem => 'Como el teléfono';

  @override
  String get themeLight => 'Claro';

  @override
  String get themeDark => 'Oscuro';

  @override
  String get settingsHelp => 'Ayuda';

  @override
  String get settingsSendLog => 'Enviar registro';

  @override
  String get settingsWriteSupport => 'Escribir a soporte';

  @override
  String get settingsLogHint =>
      'El registro no contiene códigos de entradas, nombres de invitados, correos ni claves de acceso. Tú eliges adónde enviarlo.';

  @override
  String get logShareSubject => 'Registro de Arena MACS';

  @override
  String get logShareFailed => 'No se pudo abrir el menú de compartir.';

  @override
  String get supportNoAddress =>
      'Esta versión de la aplicación no tiene una dirección de soporte.';

  @override
  String get supportMailSubject => 'Arena MACS: necesito ayuda';

  @override
  String get supportMailIntro => 'Describe lo que ha pasado:';

  @override
  String get supportMailFailed =>
      'No se encontró ninguna aplicación de correo en este teléfono.';

  @override
  String get organizerPinTitle => 'PIN del organizador';

  @override
  String get organizerPinPrompt =>
      'Introduce el PIN del organizador para salir de este pase de control.';

  @override
  String get organizerPinCurrent => 'PIN actual';

  @override
  String get organizerPinNew => 'Nuevo PIN';

  @override
  String get organizerPinRepeat => 'Repite el nuevo PIN';

  @override
  String get organizerPinSixDigits => 'Introduce un PIN de seis dígitos.';

  @override
  String get organizerPinMismatch => 'Los nuevos PIN no coinciden.';

  @override
  String get organizerPinWrong => 'No se pudo verificar el PIN.';

  @override
  String get organizerPinLocked =>
      'Demasiados intentos. Vuelve a intentarlo más tarde.';

  @override
  String get organizerPinUnavailable =>
      'No se pudo acceder al PIN en este teléfono.';

  @override
  String get organizerPinForgot => 'Olvidé el PIN';

  @override
  String get organizerPinRequired =>
      'Introduce el PIN del organizador para continuar.';

  @override
  String get pairErrorStoragePending =>
      'La vinculación todavía se está guardando. Puedes seguir escaneando en la organización actual.';

  @override
  String get organizationSelectionPending =>
      'La organización todavía está cambiando. Conserva el teléfono hasta que desaparezca este mensaje.';

  @override
  String get organizationSelectionFailed =>
      'No se pudo guardar la organización elegida. Vuelve a intentarlo.';

  @override
  String get organizationRefreshUncertain =>
      'No se pudo confirmar el último inicio de sesión. Pide a la organización un código de vinculación nuevo. Los escaneos pendientes siguen en el teléfono. Lee el aviso sobre los escaneos guardados antes de volver a vincularlo.';

  @override
  String keptRevokedRecords(int count, String org) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other:
          '$count registros de entrada no llegaron al servidor (organización $org, teléfono revocado).',
      one:
          '1 registro de entrada no llegó al servidor (organización $org, teléfono revocado).',
    );
    return '$_temp0';
  }

  @override
  String keptRevokedFilesOnly(String org) {
    return 'La organización $org revocó este teléfono. Siguen en él registros de entrada guardados.';
  }

  @override
  String get keptRevokedHint =>
      'Este teléfono ya no puede subirlos. Envía la exportación a tu organizador.';

  @override
  String get keptRevokedExport => 'Enviar exportación';

  @override
  String get keptRevokedExportSubject =>
      'Arena: registros de entrada que no llegaron al servidor';

  @override
  String get keptRevokedClear => 'Borrar';

  @override
  String get keptRevokedClearTitle => '¿Eliminar los registros de entrada?';

  @override
  String keptRevokedClearBody(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other:
          '$count registros de entrada se eliminarán de este teléfono para siempre. Envía antes la exportación.',
      one:
          '1 registro de entrada se eliminará de este teléfono para siempre. Envía antes la exportación.',
    );
    return '$_temp0';
  }

  @override
  String get keptRevokedClearConfirm => 'Eliminar';

  @override
  String get keptRevokedClearFailed => 'Los registros no se eliminaron.';

  @override
  String get scanReadyNext => 'Listo para escanear';

  @override
  String get scanRestartHeld =>
      'Cámara reactivada. Retira la entrada del encuadre un segundo y vuelve a mostrarla.';

  @override
  String get scanDirectionHeld =>
      'Cambio de dirección. Retira la entrada del encuadre un segundo y vuelve a mostrarla.';

  @override
  String get scanRemoveTicket =>
      'Entrada ya comprobada. Retírala del encuadre.';

  @override
  String get scanCheckingTicket => 'Comprobando la entrada…';

  @override
  String get organizerPinForgotHelp =>
      'El organizador conoce el PIN. Si se olvidó, el organizador revoca este teléfono en el bot: «Controladores» → el dispositivo. Sin el PIN no se puede desconectar este teléfono.';
}
