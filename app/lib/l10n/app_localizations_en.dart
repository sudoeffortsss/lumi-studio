// ignore: unused_import
import 'package:intl/intl.dart' as intl;
import 'app_localizations.dart';

// ignore_for_file: type=lint

/// The translations for English (`en`).
class AppLocalizationsEn extends AppLocalizations {
  AppLocalizationsEn([String locale = 'en']) : super(locale);

  @override
  String get appTitle => 'Lumi Studio';

  @override
  String get paywallHeadlineDefault => 'Become your\nmost radiant';

  @override
  String get paywallLumiQueenLabel => 'LUMI QUEEN';

  @override
  String get paywallRestoreLink => 'Restore';

  @override
  String get paywallRedeemCodeLink => 'Have a promo code?';

  @override
  String get paywallCodeRedeemed => 'Code redeemed. Welcome to Lumi Queen!';

  @override
  String get paywallTermsLink => 'Terms';

  @override
  String get paywallPrivacyLink => 'Privacy';

  @override
  String get legalTermsOfServiceTitle => 'Terms of Service';

  @override
  String get legalPrivacyPolicyTitle => 'Privacy Policy';

  @override
  String get paywallPlanAnnual => 'Annual';

  @override
  String get paywallPlanMonthly => 'Monthly';

  @override
  String get paywallPlanWeekly => 'Weekly';

  @override
  String get paywallCadenceSuffixYearly => '/year';

  @override
  String get paywallCadenceSuffixMonthly => '/month';

  @override
  String get paywallCadenceSuffixWeekly => '/week';

  @override
  String get paywallBilledAnnually => 'Billed annually · cancel anytime';

  @override
  String get paywallBilledMonthly => 'Billed monthly · cancel anytime';

  @override
  String get paywallBilledWeekly => 'Billed weekly · cancel anytime';

  @override
  String paywallMonthlyEquiv(String amount) {
    return 'Just $amount/month, billed annually';
  }

  @override
  String paywallSaveBadge(int percent) {
    return 'SAVE $percent%';
  }

  @override
  String get paywallContinueButton => 'Continue';

  @override
  String paywallContinueWithPlan(String planName) {
    return 'Continue with $planName';
  }

  @override
  String paywallDisclaimerYearly(String price) {
    return '$price billed yearly · cancel anytime';
  }

  @override
  String paywallDisclaimerMonthly(String price) {
    return '$price billed monthly · cancel anytime';
  }

  @override
  String paywallDisclaimerWeekly(String price) {
    return '$price billed weekly · cancel anytime';
  }

  @override
  String get paywallLoadError =>
      'Couldn\'t load subscription options. Check your connection and try again.';

  @override
  String get purchasesOff => 'Purchases are turned off in this demo.';

  @override
  String get paywallNoProductsError =>
      'No subscription products available. Make sure your products are configured in App Store Connect AND attached to an Offering in RevenueCat.';

  @override
  String get paywallTryAgain => 'Try again';

  @override
  String get paywallWelcomeQueen => 'Welcome to Lumi Queen';

  @override
  String get paywallPurchaseFailed =>
      'That didn\'t go through. If Apple did charge you, your plan will start by itself.';

  @override
  String get purchaseAwaitingApproval =>
      'Waiting for approval. You\'ll get it as soon as it\'s approved.';

  @override
  String get paywallSubscriptionRestored => 'Subscription restored ✨';

  @override
  String get paywallNoPriorSubscription =>
      'No prior subscription found on this Apple ID.';

  @override
  String get paywallRestoreFailed => 'Restore failed';

  @override
  String get onboardingNameSaveError =>
      'Couldn\'t save your name. Check your connection and try again.';

  @override
  String get onboardingNameGreetingPrefix => 'Hi, I\'m ';

  @override
  String get onboardingNameGreetingSuffix => '.';

  @override
  String get onboardingNameQuestion => 'What shall we call you?';

  @override
  String get onboardingNamePlaceholder => 'Your name';

  @override
  String get selfieTitleLine1 => 'Now smile,';

  @override
  String get selfieTitleLine2 => 'I\'ll paint you.';

  @override
  String get selfieErrorNoCamera => 'No camera available on this device.';

  @override
  String get selfieErrorCameraUnavailable =>
      'Camera unavailable. Check permissions in Settings.';

  @override
  String get selfieErrorCaptureFailed => 'Capture failed. Try again.';

  @override
  String get selfieCameraOffHint =>
      'Camera is off. Turn it on in Settings, or pick a photo from your album below.';

  @override
  String get selfieErrorPhotoAccessDenied =>
      'Photo access denied. Check Settings.';

  @override
  String get selfieErrorGalleryOpen => 'Couldn\'t open library. Try again.';

  @override
  String get selfieErrorNoFaceDetected =>
      'No face detected. Please retake with your face clearly visible.';

  @override
  String get selfieErrorUploadFailed => 'Upload failed. Please try again.';

  @override
  String get selfieErrorProfileUpdate =>
      'Saved upload but profile update failed. Try again.';

  @override
  String get selfieErrorLibraryNotReady =>
      'Look library isn\'t ready yet. Try again from the Gallery.';

  @override
  String get homeGreeting => 'Hello';

  @override
  String get homeNameFallback => 'there';

  @override
  String get homeHeadlinePrefix => 'Let\'s explore your ';

  @override
  String get homeHeadlineSuffix => 'beauty secrets';

  @override
  String get homeTodaysEditEyebrow => 'TODAY\'S EDIT';

  @override
  String get homeTodaysEditCta => 'Try this on';

  @override
  String get homeEmptyPersonaEyebrow => 'NO PERSONA YET';

  @override
  String get homeEmptyPersonaTitle => 'Take the quiz';

  @override
  String get homeEmptyPersonaBody =>
      'Six quick questions to surface your current beauty persona.';

  @override
  String get homeEmptyPersonaCta => 'Start the quiz';

  @override
  String get homeRecentCreationsEyebrow => 'RECENT CREATIONS';

  @override
  String get homeViewAll => 'View all';

  @override
  String get homeRecentProductsEyebrow => 'RECENT PRODUCTS';

  @override
  String get homeShopArrow => 'Shop →';

  @override
  String get galleryEyebrow => 'GALLERY';

  @override
  String get galleryTitle => 'All looks';

  @override
  String get galleryEmptyError =>
      'Looks haven\'t loaded yet. Pull to refresh or restart the app.';

  @override
  String get wardrobeEyebrow => 'WARDROBE';

  @override
  String get wardrobeTitle => 'Your creations';

  @override
  String get wardrobeOpenError =>
      'Look details aren\'t ready yet. Restart the app.';

  @override
  String get wardrobeFavoriteSaveFailed => 'Save failed. Try again.';

  @override
  String get wardrobeDeleteDialogTitle => 'Delete this creation?';

  @override
  String get wardrobeDeleteDialogBody =>
      'This removes the photo from your library. You can\'t undo this.';

  @override
  String get wardrobeDeleteDialogKeep => 'Keep';

  @override
  String get wardrobeDeleteDialogConfirm => 'Delete';

  @override
  String get wardrobeDeleteFailed => 'Delete failed. Try again.';

  @override
  String get wardrobeEmptyTitle => 'No creations yet';

  @override
  String get wardrobeEmptyBody =>
      'Try a look from the Gallery. Every generation lands here.';

  @override
  String get commonClose => 'Close';

  @override
  String get commonDone => 'Done';

  @override
  String get surveyTitle => 'Quick feedback';

  @override
  String get surveyOtherHint => 'Please specify';

  @override
  String get surveySendFailed =>
      'Could not send. Check your connection and try again.';

  @override
  String get surveyUnavailable => 'Feedback is unavailable right now.';

  @override
  String get surveyAlreadyDone =>
      'You have already completed this survey. Thank you, we still read every note you send.';

  @override
  String get reengagementWallTitle => 'Get 10 free looks';

  @override
  String get reengagementWallBody =>
      'Answer a few quick questions about what we can improve, and they are on us.';

  @override
  String get reengagementWallStartCta => 'Start';

  @override
  String get reengagementWallLaterCta => 'Maybe later';

  @override
  String get resultFeedbackPrompt => 'Like this look?';

  @override
  String get resultFeedbackThumbsUp => 'I like this look';

  @override
  String get resultFeedbackThumbsDown => 'I do not like this look';

  @override
  String get resultFeedbackTellMore => 'Tell us more';

  @override
  String get resultFeedbackThanks => 'Thanks for the note';

  @override
  String get emailCopied => 'Email copied';

  @override
  String get profileSettingsEyebrow => 'SETTINGS';

  @override
  String get profileSendFeedbackLabel => 'Send feedback';

  @override
  String get profileRateLumiLabel => 'Rate Lumi';

  @override
  String get profileFeedbackEyebrow => 'SEND FEEDBACK';

  @override
  String get profileFeedbackBody =>
      'Tell us what works, what breaks, what looks off. Every note shapes the next version.';

  @override
  String profileHelloName(String name) {
    return 'Hello, $name';
  }

  @override
  String get profileNoPersonaBody =>
      'Take the quiz to surface your beauty persona. Six quick questions to map you onto one of eight identities.';

  @override
  String get profileBeautyPersonasEyebrow => 'BEAUTY PERSONAS';

  @override
  String get profileYouBadge => 'YOU';

  @override
  String get profileYouAreEyebrow => 'YOU ARE';

  @override
  String profileSignatureLooks(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'SIGNATURE LOOKS',
      one: 'SIGNATURE LOOK',
    );
    return '$_temp0';
  }

  @override
  String get capDailyHit => 'Daily limit reached. Resets tomorrow.';

  @override
  String get capPeriodHit => 'Monthly limit reached. Resets soon.';

  @override
  String get creditPackTitleDailyCap => 'Today\'s looks used up';

  @override
  String get creditPackTitlePeriodCap => 'Period limit reached';

  @override
  String get creditPackSubtitleDailyCap =>
      'Resets tomorrow, or unlock more now';

  @override
  String get creditPackTitleTrialOver => 'Your free looks are used up';

  @override
  String get creditPackSubtitleTrialOver =>
      'Keep creating right away with a pack. No subscription needed.';

  @override
  String get creditPackSeeAllPlans => 'See subscription plans';

  @override
  String get creditPackStoreTitle => 'Buy generation credits';

  @override
  String get creditPackStoreSubtitle =>
      'Add more looks anytime. No subscription required.';

  @override
  String get creditPackLoadError =>
      'Couldn\'t load credit packs. Check your connection and try again.';

  @override
  String get creditPackSubtitlePeriodCap =>
      'Unlock more now, or adjust your plan';

  @override
  String creditPackUnit(int count) {
    return '$count more';
  }

  @override
  String get creditPackUnitLabel => 'looks';

  @override
  String creditPackContinueWith(int count) {
    return 'Continue with $count looks';
  }

  @override
  String get creditPackBestValue => 'Best value';

  @override
  String creditPackSaveBadge(int percent) {
    return 'SAVE $percent%';
  }

  @override
  String get creditPackAdjustPlan => 'Adjust plan';

  @override
  String creditPackPurchaseSuccess(int count) {
    return 'Added $count credits';
  }

  @override
  String get creditPackPurchaseSuccessGeneric => 'Credits added';

  @override
  String get creditPackPurchaseError =>
      'That didn\'t go through. If Apple did charge you, your credits will appear by themselves.';

  @override
  String get creditPackServerProcessing =>
      'Purchase complete — your credits will appear in a moment.';

  @override
  String get offlineBanner =>
      'No connection — your changes will sync when you\'re back online.';

  @override
  String get selfieGuideGlasses => 'Remove glasses';

  @override
  String get selfieGuideHair => 'Hair back';

  @override
  String get selfieGuideLighting => 'Good light';

  @override
  String get selfieHintDim => 'Looks a little dark, try brighter light';

  @override
  String get selfieLiveSearching => 'Fit your face in the oval';

  @override
  String get selfieLiveMoveCloser => 'Move a little closer';

  @override
  String get selfieLiveMoveBack => 'Move back a little';

  @override
  String get selfieLiveCenter => 'Center your face';

  @override
  String get selfieLiveLookStraight => 'Look straight ahead';

  @override
  String get selfieLiveTooDark => 'Find more light';

  @override
  String get selfieLiveHoldStill => 'Looks great, tap to capture';

  @override
  String get selfieToggleAuto => 'Auto capture';

  @override
  String get selfieToggleFlash => 'Fill light';

  @override
  String get profileLumiQueenBadge => 'Lumi Queen';

  @override
  String profileCreditBalance(int count) {
    return '$count Queen Looks available';
  }

  @override
  String get capUpgradePromptWeekly =>
      'Loving Lumi? Get more with Monthly or Yearly';

  @override
  String get capUpgradePromptMonthly =>
      'You\'re a Lumi power user! Save \$60/year with Annual';

  @override
  String get fullLookSaveFailed => 'Save failed. Try again.';

  @override
  String fullLookShareTitle(String lookTitle) {
    return 'My Lumi Studio look · $lookTitle';
  }

  @override
  String get fullLookShareFailed => 'Share failed. Try again.';

  @override
  String get fullLookUploadingSelfie => 'Uploading your selfie…';

  @override
  String get fullLookGenerating => 'Looking like this on you takes a sec…';

  @override
  String get fullLookGenerationFailed => 'Couldn\'t create your look';

  @override
  String get fullLookGenerationFailedRetry => 'Tap to try again';

  @override
  String get fullLookSignaturePalette => 'Signature Palette';

  @override
  String get fullLookHowToWearIt => 'How to Wear It';

  @override
  String get fullLookShopTheVibe => 'Shop the Vibe';

  @override
  String get tryOnEyebrow => 'Try on';

  @override
  String tryOnFreeTriesLeft(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count free tries left',
      one: '1 free try left, make it count',
    );
    return '$_temp0';
  }

  @override
  String get commonCancel => 'Cancel';

  @override
  String get legalLoadError =>
      'Couldn\'t load the document. Pull down to retry.';

  @override
  String get selfiePickerCamera => 'Take a photo';

  @override
  String get selfiePickerLibrary => 'Choose from library';

  @override
  String get aiConsentTitle => 'AI Processing Notice';

  @override
  String get aiConsentBody1 =>
      'To create your virtual makeup look, Lumi sends your photo to Google for processing by the Gemini AI model.';

  @override
  String get aiConsentBody2 =>
      'Your photo is used only to generate this result. Google does not use it to train its general AI models under our current agreement.';

  @override
  String get aiConsentPrivacyLink => 'View Privacy Policy';

  @override
  String get aiConsentAgree => 'I Agree, Continue';

  @override
  String get dimensionPresence => 'Presence';

  @override
  String get dimensionSoftness => 'Softness';

  @override
  String get dimensionRefinement => 'Refinement';

  @override
  String get generationBannerUploading => 'Uploading selfie…';

  @override
  String get generationBannerCreating => 'Creating your look…';

  @override
  String get generationBannerReady => 'Your look is ready';

  @override
  String get generationBannerFailed => 'Generation failed';

  @override
  String get settingsLanguageRow => 'Language';

  @override
  String get languageEyebrow => 'LANGUAGE';

  @override
  String get languageSystemDefault => 'System default';

  @override
  String quizProgressLabel(int current, int total) {
    return 'Question $current of $total';
  }

  @override
  String get resultLibraryNotReady =>
      'Look library isn\'t ready. Pull to refresh or restart.';

  @override
  String get resultYourPersonaEyebrow => 'YOUR PERSONA';

  @override
  String get resultAboutYouEyebrow => 'ABOUT YOU';

  @override
  String get resultCtaTryLookOnMe => 'Try this look on me';

  @override
  String get resultCtaMaybeLater => 'Maybe later';

  @override
  String get resultCtaGetFullLook => 'Get your full look';

  @override
  String get anatomyBrows => 'Brows';

  @override
  String get anatomyEyes => 'Eyes';

  @override
  String get anatomyCheeks => 'Cheeks';

  @override
  String get anatomyLips => 'Lips';

  @override
  String get fullLookBeforeBadge => 'BEFORE';

  @override
  String get quizSliderStopLow => 'Not me at all';

  @override
  String get quizSliderStopHigh => 'Exactly me';

  @override
  String get quizPrompt01 =>
      'I like makeup that makes a statement. A bold lip, a graphic eye, a real moment.';

  @override
  String get quizPrompt02 =>
      'Blurred edges, dewy glow, and romantic finishes feel the most like me.';

  @override
  String get quizPrompt03 =>
      'I gravitate toward polished, intentional, quietly expensive finishes.';

  @override
  String get quizPrompt04 =>
      'I prefer makeup nobody notices. Like I just happen to look well-rested.';

  @override
  String get quizPrompt05 =>
      'I like a sharp contour, a defined brow, and crisp, graphic edges.';

  @override
  String get quizPrompt06 =>
      'I would rather look undone or a little rule-breaking than too perfect.';

  @override
  String get profileDeleteAccountLabel => 'Delete account';

  @override
  String get deleteAccountDialogTitle => 'Delete account?';

  @override
  String get deleteAccountDialogBody =>
      'This permanently deletes your account and everything in it: your looks, quiz results, and photos. This can\'t be undone.\n\nAny unused credits will be lost and can\'t be restored.\n\nYour subscription is billed separately by Apple. Deleting your account does not cancel it. Cancel anytime in Settings → Apple ID → Subscriptions.';

  @override
  String get deleteAccountDialogConfirm => 'Delete account';

  @override
  String get deleteAccountFailed =>
      'Couldn\'t delete your account. Check your connection and try again.';

  @override
  String get deleteAccountRestartHint =>
      'Your account was deleted. Please close and reopen Lumi Studio.';

  @override
  String get commonSave => 'Save';

  @override
  String get profileCreatorRowLabel => 'For creators';

  @override
  String get profileUpgradeRowLabel => 'Upgrade to Lumi Queen';

  @override
  String get profileBuyCreditsRowLabel => 'Buy generation credits';

  @override
  String get creatorSheetEyebrow => 'FOR CREATORS';

  @override
  String get homeEarnLooksCardTitle => 'Get 10 free looks';

  @override
  String get homeEarnLooksCardBody =>
      'Answer a few quick questions, and they are on us.';

  @override
  String get homeSuggestionCardTitle => 'What should Lumi build next?';

  @override
  String get homeSuggestionCardBody =>
      'Tell us what to build next. We read every note.';

  @override
  String get creatorCardTitle => 'Are you a creator?';

  @override
  String get creatorCardBody =>
      'We partner with creators on paid collaborations. Tap to introduce yourself.';

  @override
  String get creatorSheetBody =>
      'Lumi partners with beauty creators on paid collaborations and revenue share. Add your handle and our team will reach out.';

  @override
  String get creatorSheetHandleHint => 'username';

  @override
  String get creatorPlatformOther => 'Other';

  @override
  String get creatorPlatformHint => 'Platform';

  @override
  String get creatorHandlesSaved => 'Thanks, saved';

  @override
  String get creatorHandlesSaveFailed => 'Couldn\'t save. Try again.';
}
