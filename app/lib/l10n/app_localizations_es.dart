// ignore: unused_import
import 'package:intl/intl.dart' as intl;
import 'app_localizations.dart';

// ignore_for_file: type=lint

/// The translations for Spanish Castilian (`es`).
class AppLocalizationsEs extends AppLocalizations {
  AppLocalizationsEs([String locale = 'es']) : super(locale);

  @override
  String get appTitle => 'Lumi Studio';

  @override
  String get paywallHeadlineDefault => 'Conviértete en tu\nmejor versión';

  @override
  String get paywallLumiQueenLabel => 'LUMI QUEEN';

  @override
  String get paywallRestoreLink => 'Restaurar';

  @override
  String get paywallRedeemCodeLink => '¿Tienes un código promocional?';

  @override
  String get paywallCodeRedeemed =>
      'Código canjeado. ¡Bienvenida a Lumi Queen!';

  @override
  String get paywallTermsLink => 'Términos';

  @override
  String get paywallPrivacyLink => 'Privacidad';

  @override
  String get legalTermsOfServiceTitle => 'Términos del Servicio';

  @override
  String get legalPrivacyPolicyTitle => 'Política de Privacidad';

  @override
  String get paywallPlanAnnual => 'Anual';

  @override
  String get paywallPlanMonthly => 'Mensual';

  @override
  String get paywallPlanWeekly => 'Semanal';

  @override
  String get paywallCadenceSuffixYearly => '/año';

  @override
  String get paywallCadenceSuffixMonthly => '/mes';

  @override
  String get paywallCadenceSuffixWeekly => '/semana';

  @override
  String get paywallBilledAnnually =>
      'Facturado anualmente · cancela cuando quieras';

  @override
  String get paywallBilledMonthly =>
      'Facturado mensualmente · cancela cuando quieras';

  @override
  String get paywallBilledWeekly =>
      'Facturado semanalmente · cancela cuando quieras';

  @override
  String paywallMonthlyEquiv(String amount) {
    return 'Solo $amount/mes, facturado anualmente';
  }

  @override
  String paywallSaveBadge(int percent) {
    return 'AHORRA $percent%';
  }

  @override
  String get paywallContinueButton => 'Continuar';

  @override
  String paywallContinueWithPlan(String planName) {
    return 'Continuar con $planName';
  }

  @override
  String paywallDisclaimerYearly(String price) {
    return '$price facturado anualmente · cancela cuando quieras';
  }

  @override
  String paywallDisclaimerMonthly(String price) {
    return '$price facturado mensualmente · cancela cuando quieras';
  }

  @override
  String paywallDisclaimerWeekly(String price) {
    return '$price facturado semanalmente · cancela cuando quieras';
  }

  @override
  String get paywallLoadError =>
      'No se pudieron cargar las opciones de suscripción. Revisa tu conexión e inténtalo de nuevo.';

  @override
  String get purchasesOff => 'Las compras están desactivadas en esta demo.';

  @override
  String get paywallNoProductsError =>
      'No hay productos de suscripción disponibles. Asegúrate de que tus productos estén configurados en App Store Connect Y vinculados a una Oferta en RevenueCat.';

  @override
  String get paywallTryAgain => 'Inténtalo de nuevo';

  @override
  String get paywallWelcomeQueen => 'Bienvenida a Lumi Queen';

  @override
  String get paywallPurchaseFailed =>
      'No se completó. Si Apple te cobró, tu plan empezará solo.';

  @override
  String get purchaseAwaitingApproval =>
      'Esperando aprobación. Lo recibirás en cuanto se apruebe.';

  @override
  String get paywallSubscriptionRestored => 'Suscripción restaurada ✨';

  @override
  String get paywallNoPriorSubscription =>
      'No se encontró una suscripción previa en este Apple ID.';

  @override
  String get paywallRestoreFailed => 'No se pudo restaurar';

  @override
  String get onboardingNameSaveError =>
      'No se pudo guardar tu nombre. Revisa tu conexión e inténtalo de nuevo.';

  @override
  String get onboardingNameGreetingPrefix => 'Hola, soy ';

  @override
  String get onboardingNameGreetingSuffix => '.';

  @override
  String get onboardingNameQuestion => '¿Cómo te llamamos?';

  @override
  String get onboardingNamePlaceholder => 'Tu nombre';

  @override
  String get selfieTitleLine1 => 'Ahora sonríe,';

  @override
  String get selfieTitleLine2 => 'te voy a pintar.';

  @override
  String get selfieErrorNoCamera =>
      'No hay cámara disponible en este dispositivo.';

  @override
  String get selfieErrorCameraUnavailable =>
      'Cámara no disponible. Revisa los permisos en Ajustes.';

  @override
  String get selfieErrorCaptureFailed =>
      'No se pudo capturar. Inténtalo de nuevo.';

  @override
  String get selfieCameraOffHint =>
      'La cámara está desactivada. Actívala en Ajustes, o elige una foto de tu álbum abajo.';

  @override
  String get selfieErrorPhotoAccessDenied =>
      'Acceso a fotos denegado. Revisa Ajustes.';

  @override
  String get selfieErrorGalleryOpen =>
      'No se pudo abrir la galería. Inténtalo de nuevo.';

  @override
  String get selfieErrorNoFaceDetected =>
      'No se detectó un rostro. Vuelve a tomar la foto con tu cara claramente visible.';

  @override
  String get selfieErrorUploadFailed => 'Subida fallida. Inténtalo de nuevo.';

  @override
  String get selfieErrorProfileUpdate =>
      'Se subió la foto pero falló la actualización del perfil. Inténtalo de nuevo.';

  @override
  String get selfieErrorLibraryNotReady =>
      'La galería de looks aún no está lista. Inténtalo de nuevo desde la Galería.';

  @override
  String get homeGreeting => 'Hola';

  @override
  String get homeNameFallback => 'guapa';

  @override
  String get homeHeadlinePrefix => 'Exploremos tus ';

  @override
  String get homeHeadlineSuffix => 'secretos de belleza';

  @override
  String get homeTodaysEditEyebrow => 'EDICIÓN DE HOY';

  @override
  String get homeTodaysEditCta => 'Pruébatelo';

  @override
  String get homeEmptyPersonaEyebrow => 'AÚN SIN PERSONA';

  @override
  String get homeEmptyPersonaTitle => 'Haz el quiz';

  @override
  String get homeEmptyPersonaBody =>
      'Seis preguntas rápidas para descubrir tu persona de belleza actual.';

  @override
  String get homeEmptyPersonaCta => 'Empezar el quiz';

  @override
  String get homeRecentCreationsEyebrow => 'CREACIONES RECIENTES';

  @override
  String get homeViewAll => 'Ver todo';

  @override
  String get homeRecentProductsEyebrow => 'PRODUCTOS RECIENTES';

  @override
  String get homeShopArrow => 'Comprar →';

  @override
  String get galleryEyebrow => 'GALERÍA';

  @override
  String get galleryTitle => 'Todos los looks';

  @override
  String get galleryEmptyError =>
      'Los looks aún no han cargado. Desliza para refrescar o reinicia la app.';

  @override
  String get wardrobeEyebrow => 'ARMARIO';

  @override
  String get wardrobeTitle => 'Tus creaciones';

  @override
  String get wardrobeOpenError =>
      'Los detalles del look aún no están listos. Reinicia la app.';

  @override
  String get wardrobeFavoriteSaveFailed =>
      'No se pudo guardar. Inténtalo de nuevo.';

  @override
  String get wardrobeDeleteDialogTitle => '¿Eliminar esta creación?';

  @override
  String get wardrobeDeleteDialogBody =>
      'Esto elimina la foto de tu biblioteca. No se puede deshacer.';

  @override
  String get wardrobeDeleteDialogKeep => 'Mantener';

  @override
  String get wardrobeDeleteDialogConfirm => 'Eliminar';

  @override
  String get wardrobeDeleteFailed => 'No se pudo eliminar. Inténtalo de nuevo.';

  @override
  String get wardrobeEmptyTitle => 'Aún sin creaciones';

  @override
  String get wardrobeEmptyBody =>
      'Prueba un look desde la Galería. Cada creación queda aquí.';

  @override
  String get commonClose => 'Cerrar';

  @override
  String get commonDone => 'Listo';

  @override
  String get surveyTitle => 'Comentarios rápidos';

  @override
  String get surveyOtherHint => 'Cuéntanos más';

  @override
  String get surveySendFailed =>
      'No se pudo enviar. Revisa tu conexión e inténtalo de nuevo.';

  @override
  String get surveyUnavailable =>
      'Los comentarios no están disponibles ahora mismo.';

  @override
  String get surveyAlreadyDone =>
      'Ya completaste esta encuesta. Gracias, seguimos leyendo cada nota que envías.';

  @override
  String get reengagementWallTitle => 'Consigue 10 looks gratis';

  @override
  String get reengagementWallBody =>
      'Responde unas preguntas rápidas sobre qué podemos mejorar y te los regalamos.';

  @override
  String get reengagementWallStartCta => 'Empezar';

  @override
  String get reengagementWallLaterCta => 'Quizás más tarde';

  @override
  String get resultFeedbackPrompt => '¿Te gusta este look?';

  @override
  String get resultFeedbackThumbsUp => 'Me gusta este look';

  @override
  String get resultFeedbackThumbsDown => 'No me gusta este look';

  @override
  String get resultFeedbackTellMore => 'Cuéntanos más';

  @override
  String get resultFeedbackThanks => 'Gracias por tu nota';

  @override
  String get emailCopied => 'Correo copiado';

  @override
  String get profileSettingsEyebrow => 'AJUSTES';

  @override
  String get profileSendFeedbackLabel => 'Enviar comentarios';

  @override
  String get profileRateLumiLabel => 'Valora Lumi';

  @override
  String get profileFeedbackEyebrow => 'ENVIAR COMENTARIOS';

  @override
  String get profileFeedbackBody =>
      'Cuéntanos qué funciona, qué falla, qué se ve raro. Cada nota da forma a la próxima versión.';

  @override
  String profileHelloName(String name) {
    return 'Hola, $name';
  }

  @override
  String get profileNoPersonaBody =>
      'Haz el quiz para descubrir tu persona de belleza. Seis preguntas rápidas para ubicarte en una de ocho identidades.';

  @override
  String get profileBeautyPersonasEyebrow => 'PERSONAS DE BELLEZA';

  @override
  String get profileYouBadge => 'TÚ';

  @override
  String get profileYouAreEyebrow => 'ERES';

  @override
  String profileSignatureLooks(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'LOOKS INSIGNIA',
      one: 'LOOK INSIGNIA',
    );
    return '$_temp0';
  }

  @override
  String get capDailyHit => 'Límite diario alcanzado. Vuelve mañana.';

  @override
  String get capPeriodHit => 'Límite mensual alcanzado. Vuelve pronto.';

  @override
  String get creditPackTitleDailyCap => 'Looks de hoy agotados';

  @override
  String get creditPackTitlePeriodCap => 'Límite del período alcanzado';

  @override
  String get creditPackSubtitleDailyCap =>
      'Se reinicia mañana, o desbloquea más ahora';

  @override
  String get creditPackTitleTrialOver => 'Tus looks gratis se agotaron';

  @override
  String get creditPackSubtitleTrialOver =>
      'Sigue creando al instante con un paquete. Sin suscripción.';

  @override
  String get creditPackSeeAllPlans => 'Ver planes de suscripción';

  @override
  String get creditPackStoreTitle => 'Comprar créditos';

  @override
  String get creditPackStoreSubtitle =>
      'Añade más looks cuando quieras. Sin suscripción.';

  @override
  String get creditPackLoadError =>
      'No se pudieron cargar los paquetes de créditos. Revisa tu conexión e inténtalo de nuevo.';

  @override
  String get creditPackSubtitlePeriodCap =>
      'Desbloquea más ahora, o ajusta tu plan';

  @override
  String creditPackUnit(int count) {
    return '$count más';
  }

  @override
  String get creditPackUnitLabel => 'looks';

  @override
  String creditPackContinueWith(int count) {
    return 'Continuar con $count looks';
  }

  @override
  String get creditPackBestValue => 'Mejor valor';

  @override
  String creditPackSaveBadge(int percent) {
    return 'AHORRA $percent%';
  }

  @override
  String get creditPackAdjustPlan => 'Ajustar plan';

  @override
  String creditPackPurchaseSuccess(int count) {
    return '$count créditos añadidos';
  }

  @override
  String get creditPackPurchaseSuccessGeneric => 'Créditos añadidos';

  @override
  String get creditPackPurchaseError =>
      'No se completó. Si Apple te cobró, tus créditos aparecerán solos.';

  @override
  String get creditPackServerProcessing =>
      'Compra completada: tus créditos aparecerán en un momento.';

  @override
  String get offlineBanner =>
      'Sin conexión: tus cambios se sincronizarán cuando vuelvas a estar en línea.';

  @override
  String get selfieGuideGlasses => 'Sin gafas';

  @override
  String get selfieGuideHair => 'Pelo atrás';

  @override
  String get selfieGuideLighting => 'Buena luz';

  @override
  String get selfieHintDim => 'Se ve un poco oscuro: prueba con más luz';

  @override
  String get selfieLiveSearching => 'Encaja tu cara en el óvalo';

  @override
  String get selfieLiveMoveCloser => 'Acércate un poco';

  @override
  String get selfieLiveMoveBack => 'Aléjate un poco';

  @override
  String get selfieLiveCenter => 'Centra tu cara';

  @override
  String get selfieLiveLookStraight => 'Mira al frente';

  @override
  String get selfieLiveTooDark => 'Busca más luz';

  @override
  String get selfieLiveHoldStill => 'Se ve genial, toca para capturar';

  @override
  String get selfieToggleAuto => 'Captura automática';

  @override
  String get selfieToggleFlash => 'Luz de relleno';

  @override
  String get profileLumiQueenBadge => 'Lumi Queen';

  @override
  String profileCreditBalance(int count) {
    return '$count Queen Looks disponibles';
  }

  @override
  String get capUpgradePromptWeekly =>
      '¿Te encanta Lumi? Obtén más con Mensual o Anual';

  @override
  String get capUpgradePromptMonthly =>
      '¡Eres una power user de Lumi! Ahorra \$60/año con Anual';

  @override
  String get fullLookSaveFailed => 'No se pudo guardar. Inténtalo de nuevo.';

  @override
  String fullLookShareTitle(String lookTitle) {
    return 'Mi look de Lumi Studio · $lookTitle';
  }

  @override
  String get fullLookShareFailed => 'No se pudo compartir. Inténtalo de nuevo.';

  @override
  String get fullLookUploadingSelfie => 'Subiendo tu selfie…';

  @override
  String get fullLookGenerating => 'Verte así toma un segundo…';

  @override
  String get fullLookGenerationFailed => 'No pudimos crear tu look';

  @override
  String get fullLookGenerationFailedRetry => 'Toca para intentar de nuevo';

  @override
  String get fullLookSignaturePalette => 'Paleta Insignia';

  @override
  String get fullLookHowToWearIt => 'Cómo Usarlo';

  @override
  String get fullLookShopTheVibe => 'Compra el Vibe';

  @override
  String get tryOnEyebrow => 'Pruébatelo';

  @override
  String tryOnFreeTriesLeft(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'Te quedan $count pruebas gratis',
      one: 'Te queda 1 prueba gratis, aprovéchala',
    );
    return '$_temp0';
  }

  @override
  String get commonCancel => 'Cancelar';

  @override
  String get legalLoadError =>
      'No se pudo cargar el documento. Desliza hacia abajo para reintentar.';

  @override
  String get selfiePickerCamera => 'Tomar foto';

  @override
  String get selfiePickerLibrary => 'Elegir de la galería';

  @override
  String get aiConsentTitle => 'Aviso de Procesamiento con IA';

  @override
  String get aiConsentBody1 =>
      'Para crear tu look de maquillaje virtual, Lumi envía tu foto a Google para procesarla con el modelo de IA Gemini.';

  @override
  String get aiConsentBody2 =>
      'Tu foto se usa solo para generar este resultado. Google no la usa para entrenar sus modelos generales de IA bajo nuestro acuerdo actual.';

  @override
  String get aiConsentPrivacyLink => 'Ver Política de Privacidad';

  @override
  String get aiConsentAgree => 'Acepto, Continuar';

  @override
  String get dimensionPresence => 'Presencia';

  @override
  String get dimensionSoftness => 'Suavidad';

  @override
  String get dimensionRefinement => 'Refinamiento';

  @override
  String get generationBannerUploading => 'Subiendo selfie…';

  @override
  String get generationBannerCreating => 'Creando tu look…';

  @override
  String get generationBannerReady => 'Tu look está listo';

  @override
  String get generationBannerFailed => 'Generación fallida';

  @override
  String get settingsLanguageRow => 'Idioma';

  @override
  String get languageEyebrow => 'IDIOMA';

  @override
  String get languageSystemDefault => 'Predeterminado del sistema';

  @override
  String quizProgressLabel(int current, int total) {
    return 'Pregunta $current de $total';
  }

  @override
  String get resultLibraryNotReady =>
      'La galería de looks no está lista. Desliza para refrescar o reinicia.';

  @override
  String get resultYourPersonaEyebrow => 'TU PERSONA';

  @override
  String get resultAboutYouEyebrow => 'SOBRE TI';

  @override
  String get resultCtaTryLookOnMe => 'Pruébame este look';

  @override
  String get resultCtaMaybeLater => 'Tal vez después';

  @override
  String get resultCtaGetFullLook => 'Ver tu look completo';

  @override
  String get anatomyBrows => 'Cejas';

  @override
  String get anatomyEyes => 'Ojos';

  @override
  String get anatomyCheeks => 'Mejillas';

  @override
  String get anatomyLips => 'Labios';

  @override
  String get fullLookBeforeBadge => 'ANTES';

  @override
  String get quizSliderStopLow => 'Para nada yo';

  @override
  String get quizSliderStopHigh => 'Exactamente yo';

  @override
  String get quizPrompt01 =>
      'Me gusta el maquillaje que hace una declaración. Un labio audaz, un ojo gráfico, un momento real.';

  @override
  String get quizPrompt02 =>
      'Bordes difuminados, glow dewy y acabados románticos son lo que más me identifica.';

  @override
  String get quizPrompt03 =>
      'Me inclino hacia acabados pulidos, intencionales, silenciosamente caros.';

  @override
  String get quizPrompt04 =>
      'Prefiero un maquillaje que nadie note. Como si solo me viera bien descansada.';

  @override
  String get quizPrompt05 =>
      'Me gusta un contorno definido, una ceja marcada y bordes nítidos y gráficos.';

  @override
  String get quizPrompt06 =>
      'Prefiero verme casual o un poco rompe-reglas que demasiado perfecta.';

  @override
  String get profileDeleteAccountLabel => 'Eliminar cuenta';

  @override
  String get deleteAccountDialogTitle => '¿Eliminar cuenta?';

  @override
  String get deleteAccountDialogBody =>
      'Esto elimina permanentemente tu cuenta y todo lo que contiene: tus looks, resultados del quiz y fotos. No se puede deshacer.\n\nLos créditos sin usar se perderán y no se pueden restaurar.\n\nApple cobra tu suscripción por separado. Eliminar tu cuenta no la cancela. Cancélala cuando quieras en Ajustes → ID de Apple → Suscripciones.';

  @override
  String get deleteAccountDialogConfirm => 'Eliminar cuenta';

  @override
  String get deleteAccountFailed =>
      'No se pudo eliminar tu cuenta. Revisa tu conexión e inténtalo de nuevo.';

  @override
  String get deleteAccountRestartHint =>
      'Tu cuenta fue eliminada. Cierra y vuelve a abrir Lumi Studio.';

  @override
  String get commonSave => 'Guardar';

  @override
  String get profileCreatorRowLabel => 'Para creadoras';

  @override
  String get profileUpgradeRowLabel => 'Hazte Lumi Queen';

  @override
  String get profileBuyCreditsRowLabel => 'Comprar créditos';

  @override
  String get creatorSheetEyebrow => 'PARA CREADORAS';

  @override
  String get homeEarnLooksCardTitle => 'Consigue 10 looks gratis';

  @override
  String get homeEarnLooksCardBody =>
      'Responde unas preguntas rápidas y te los regalamos.';

  @override
  String get homeSuggestionCardTitle => '¿Qué debería crear Lumi ahora?';

  @override
  String get homeSuggestionCardBody =>
      'Cuéntanos qué crear a continuación. Leemos cada nota.';

  @override
  String get creatorCardTitle => '¿Eres creadora?';

  @override
  String get creatorCardBody =>
      'Trabajamos con creadoras en colaboraciones pagadas. Toca para presentarte.';

  @override
  String get creatorSheetBody =>
      'Lumi colabora con creadoras de belleza en colaboraciones pagadas y reparto de ingresos. Añade tu cuenta y nuestro equipo te contactará.';

  @override
  String get creatorSheetHandleHint => 'usuario';

  @override
  String get creatorPlatformOther => 'Otra';

  @override
  String get creatorPlatformHint => 'Plataforma';

  @override
  String get creatorHandlesSaved => 'Gracias, guardado';

  @override
  String get creatorHandlesSaveFailed =>
      'No se pudo guardar. Inténtalo de nuevo.';
}
