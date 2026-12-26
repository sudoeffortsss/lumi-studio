import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:intl/intl.dart' as intl;

import 'app_localizations_en.dart';
import 'app_localizations_es.dart';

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

  static AppLocalizations? of(BuildContext context) {
    return Localizations.of<AppLocalizations>(context, AppLocalizations);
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
    Locale('en'),
    Locale('es'),
  ];

  /// App title shown in the OS task switcher (Android) / a11y label (iOS). Used by MaterialApp.onGenerateTitle.
  ///
  /// In en, this message translates to:
  /// **'Lumi Studio'**
  String get appTitle;

  /// Default 2-line paywall headline. The second line gets the brand-accent color treatment. Newline is intentional — translators should keep the line break.
  ///
  /// In en, this message translates to:
  /// **'Become your\nmost radiant'**
  String get paywallHeadlineDefault;

  /// All-caps eyebrow label rendered under the mascot. Brand name — translators should keep 'LUMI QUEEN' as-is even in es.
  ///
  /// In en, this message translates to:
  /// **'LUMI QUEEN'**
  String get paywallLumiQueenLabel;

  /// Top-bar text link, opens the Restore Purchases flow. Required by Apple 3.1.2.
  ///
  /// In en, this message translates to:
  /// **'Restore'**
  String get paywallRestoreLink;

  /// Slim centered link under the paywall CTA. Opens the App Store offer-code redemption sheet (creator codes).
  ///
  /// In en, this message translates to:
  /// **'Have a promo code?'**
  String get paywallRedeemCodeLink;

  /// Success capsule shown after an offer code is redeemed and the pro entitlement activates.
  ///
  /// In en, this message translates to:
  /// **'Code redeemed. Welcome to Lumi Queen!'**
  String get paywallCodeRedeemed;

  /// Top-bar text link, opens the Terms of Service screen. Required by Apple 3.1.2.
  ///
  /// In en, this message translates to:
  /// **'Terms'**
  String get paywallTermsLink;

  /// Top-bar text link, opens the Privacy Policy screen. Required by Apple 3.1.2.
  ///
  /// In en, this message translates to:
  /// **'Privacy'**
  String get paywallPrivacyLink;

  /// App bar title for the Terms of Service screen. Shared across paywall + onboarding link callers.
  ///
  /// In en, this message translates to:
  /// **'Terms of Service'**
  String get legalTermsOfServiceTitle;

  /// App bar title for the Privacy Policy screen. Shared across paywall + onboarding link callers.
  ///
  /// In en, this message translates to:
  /// **'Privacy Policy'**
  String get legalPrivacyPolicyTitle;

  /// Annual subscription tier label (eyebrow text on the tier row).
  ///
  /// In en, this message translates to:
  /// **'Annual'**
  String get paywallPlanAnnual;

  /// Monthly subscription tier label.
  ///
  /// In en, this message translates to:
  /// **'Monthly'**
  String get paywallPlanMonthly;

  /// Weekly subscription tier label.
  ///
  /// In en, this message translates to:
  /// **'Weekly'**
  String get paywallPlanWeekly;

  /// Suffix appended to the price on the yearly tier card (e.g. $59.99/year).
  ///
  /// In en, this message translates to:
  /// **'/year'**
  String get paywallCadenceSuffixYearly;

  /// Suffix appended to the price on the monthly tier card.
  ///
  /// In en, this message translates to:
  /// **'/month'**
  String get paywallCadenceSuffixMonthly;

  /// Suffix appended to the price on the weekly tier card.
  ///
  /// In en, this message translates to:
  /// **'/week'**
  String get paywallCadenceSuffixWeekly;

  /// Subordinate billing disclosure inside the annual tier card. Used as fallback when per-month equivalent isn't available.
  ///
  /// In en, this message translates to:
  /// **'Billed annually · cancel anytime'**
  String get paywallBilledAnnually;

  /// Subordinate billing disclosure inside the monthly tier card.
  ///
  /// In en, this message translates to:
  /// **'Billed monthly · cancel anytime'**
  String get paywallBilledMonthly;

  /// Subordinate billing disclosure inside the weekly tier card.
  ///
  /// In en, this message translates to:
  /// **'Billed weekly · cancel anytime'**
  String get paywallBilledWeekly;

  /// Annual tier subordinate copy showing the per-month equivalent price.
  ///
  /// In en, this message translates to:
  /// **'Just {amount}/month, billed annually'**
  String paywallMonthlyEquiv(String amount);

  /// Savings badge on the yearly tier (vs. paying monthly for a full year).
  ///
  /// In en, this message translates to:
  /// **'SAVE {percent}%'**
  String paywallSaveBadge(int percent);

  /// Primary CTA at bottom of paywall when no tier is currently resolved (fallback label).
  ///
  /// In en, this message translates to:
  /// **'Continue'**
  String get paywallContinueButton;

  /// Primary CTA at bottom of paywall, includes the selected tier's name.
  ///
  /// In en, this message translates to:
  /// **'Continue with {planName}'**
  String paywallContinueWithPlan(String planName);

  /// Centered disclaimer below the Continue button when yearly is the selected tier.
  ///
  /// In en, this message translates to:
  /// **'{price} billed yearly · cancel anytime'**
  String paywallDisclaimerYearly(String price);

  /// Centered disclaimer below the Continue button when monthly is the selected tier.
  ///
  /// In en, this message translates to:
  /// **'{price} billed monthly · cancel anytime'**
  String paywallDisclaimerMonthly(String price);

  /// Centered disclaimer below the Continue button when weekly is the selected tier.
  ///
  /// In en, this message translates to:
  /// **'{price} billed weekly · cancel anytime'**
  String paywallDisclaimerWeekly(String price);

  /// Shown in place of the tier list when RevenueCat fails to return offerings (timeout or error).
  ///
  /// In en, this message translates to:
  /// **'Couldn\'t load subscription options. Check your connection and try again.'**
  String get paywallLoadError;

  /// Shown on the paywall and for 'Buy generation credits' when the build has no store connection, as in the browser demo.
  ///
  /// In en, this message translates to:
  /// **'Purchases are turned off in this demo.'**
  String get purchasesOff;

  /// Shown when RC returned offerings but no usable packages found. Primarily a dev-misconfig signal — Apple reviewer should never see this on a properly configured build.
  ///
  /// In en, this message translates to:
  /// **'No subscription products available. Make sure your products are configured in App Store Connect AND attached to an Offering in RevenueCat.'**
  String get paywallNoProductsError;

  /// Retry button label inside the error state.
  ///
  /// In en, this message translates to:
  /// **'Try again'**
  String get paywallTryAgain;

  /// Snackbar shown immediately after a successful subscription purchase.
  ///
  /// In en, this message translates to:
  /// **'Welcome to Lumi Queen'**
  String get paywallWelcomeQueen;

  /// Capsule after a subscription purchase ended in an error. The error does not prove that nothing was paid, so it must not invite a second try right away.
  ///
  /// In en, this message translates to:
  /// **'That didn\'t go through. If Apple did charge you, your plan will start by itself.'**
  String get paywallPurchaseFailed;

  /// Capsule when a purchase needs somebody else's approval first, such as a parent (Apple's Ask to Buy). Used for credit packs and for subscriptions.
  ///
  /// In en, this message translates to:
  /// **'Waiting for approval. You\'ll get it as soon as it\'s approved.'**
  String get purchaseAwaitingApproval;

  /// Snackbar shown after a successful Restore Purchases that re-entitles the user. The sparkle emoji is intentional — keep it.
  ///
  /// In en, this message translates to:
  /// **'Subscription restored ✨'**
  String get paywallSubscriptionRestored;

  /// Snackbar shown when Restore returns OK but no entitled subscription was found on the Apple ID.
  ///
  /// In en, this message translates to:
  /// **'No prior subscription found on this Apple ID.'**
  String get paywallNoPriorSubscription;

  /// Fallback snackbar text when Restore returns an unrecognized error.
  ///
  /// In en, this message translates to:
  /// **'Restore failed'**
  String get paywallRestoreFailed;

  /// Top capsule shown when saving the display name fails (usually a connection drop, e.g. airplane mode). Matches the deleteAccountFailed / *LoadError 'Check your connection and try again.' phrasing. No exception placeholder — the raw error is dev-only (debugPrint).
  ///
  /// In en, this message translates to:
  /// **'Couldn\'t save your name. Check your connection and try again.'**
  String get onboardingNameSaveError;

  /// First part of the conversational greeting on the Name screen. Followed by the brand name 'Lumi' (rendered in accent color, NOT localized) and the suffix punctuation. Keep the trailing space.
  ///
  /// In en, this message translates to:
  /// **'Hi, I\'m '**
  String get onboardingNameGreetingPrefix;

  /// Trailing punctuation after the brand name in the Name-screen greeting. Most Latin-alphabet languages keep '.'; CJK languages may swap to '。'.
  ///
  /// In en, this message translates to:
  /// **'.'**
  String get onboardingNameGreetingSuffix;

  /// The actual prompt asking for the user's display name, rendered below the greeting line.
  ///
  /// In en, this message translates to:
  /// **'What shall we call you?'**
  String get onboardingNameQuestion;

  /// TextField hint text inside the glass-pill input on the Name screen.
  ///
  /// In en, this message translates to:
  /// **'Your name'**
  String get onboardingNamePlaceholder;

  /// First line of the Selfie screen title (rendered above the viewfinder). Trailing comma intentional — line 2 continues the sentence.
  ///
  /// In en, this message translates to:
  /// **'Now smile,'**
  String get selfieTitleLine1;

  /// Second line of the Selfie screen title, continuing line 1.
  ///
  /// In en, this message translates to:
  /// **'I\'ll paint you.'**
  String get selfieTitleLine2;

  /// Shown when the device exposes no usable camera at all (rare on phones, common on some simulators).
  ///
  /// In en, this message translates to:
  /// **'No camera available on this device.'**
  String get selfieErrorNoCamera;

  /// Shown when camera initialization throws (denied permission, simulator failure, etc). Shared between onboarding_selfie and try_on screens — harmonized 2026-05-12 to drop the 'and tap Retake' phrasing since try_on has no Retake button at this state.
  ///
  /// In en, this message translates to:
  /// **'Camera unavailable. Check permissions in Settings.'**
  String get selfieErrorCameraUnavailable;

  /// Shown when CameraController.takePicture() throws.
  ///
  /// In en, this message translates to:
  /// **'Capture failed. Try again.'**
  String get selfieErrorCaptureFailed;

  /// In-frame viewfinder placeholder shown when the camera can't start (permission denied, or no camera on a simulator). Replaces a blank frame with an icon + this guidance. Shared between onboarding_selfie and try_on screens.
  ///
  /// In en, this message translates to:
  /// **'Camera is off. Turn it on in Settings, or pick a photo from your album below.'**
  String get selfieCameraOffHint;

  /// Shown when iOS gallery picker reports a PlatformException for denied photo-library permission.
  ///
  /// In en, this message translates to:
  /// **'Photo access denied. Check Settings.'**
  String get selfieErrorPhotoAccessDenied;

  /// Shown when the gallery picker fails for any reason other than permission denial.
  ///
  /// In en, this message translates to:
  /// **'Couldn\'t open library. Try again.'**
  String get selfieErrorGalleryOpen;

  /// Shown when ML Kit's on-device face detection finds no face in the selected/captured image. Forces a retake before upload.
  ///
  /// In en, this message translates to:
  /// **'No face detected. Please retake with your face clearly visible.'**
  String get selfieErrorNoFaceDetected;

  /// Shown when the selfie upload to Supabase Storage throws.
  ///
  /// In en, this message translates to:
  /// **'Upload failed. Please try again.'**
  String get selfieErrorUploadFailed;

  /// Shown when upload succeeds but the subsequent ProfileStore.save() fails — partial-failure state.
  ///
  /// In en, this message translates to:
  /// **'Saved upload but profile update failed. Try again.'**
  String get selfieErrorProfileUpdate;

  /// Shown when LookBundleScope hasn't loaded the user's primary template by the time they finished onboarding selfie. Indicates a slow backend / cache state.
  ///
  /// In en, this message translates to:
  /// **'Look library isn\'t ready yet. Try again from the Gallery.'**
  String get selfieErrorLibraryNotReady;

  /// Single-line greeting at the top of the Home screen, above the user's display name.
  ///
  /// In en, this message translates to:
  /// **'Hello'**
  String get homeGreeting;

  /// Replacement for the user's display name when they haven't set one. Renders as the second line of the greeting (e.g. 'Hello / there').
  ///
  /// In en, this message translates to:
  /// **'there'**
  String get homeNameFallback;

  /// Soft-grey lead of the home headline. Followed in-line by homeHeadlineSuffix (rendered in full-strength ink) to make a two-tone phrase. Keep the trailing space.
  ///
  /// In en, this message translates to:
  /// **'Let\'s explore your '**
  String get homeHeadlinePrefix;

  /// Full-strength ink portion of the home headline (the part that pops). Joined inline with homeHeadlinePrefix.
  ///
  /// In en, this message translates to:
  /// **'beauty secrets'**
  String get homeHeadlineSuffix;

  /// All-caps eyebrow above the daily look hero card.
  ///
  /// In en, this message translates to:
  /// **'TODAY\'S EDIT'**
  String get homeTodaysEditEyebrow;

  /// Small all-caps-ish label next to the arrow chip on the Today's Edit card. Tapping (or tapping anywhere on the card) opens the per-template try-on.
  ///
  /// In en, this message translates to:
  /// **'Try this on'**
  String get homeTodaysEditCta;

  /// Eyebrow on the first-run empty-state card (shown when the user hasn't completed the quiz yet).
  ///
  /// In en, this message translates to:
  /// **'NO PERSONA YET'**
  String get homeEmptyPersonaEyebrow;

  /// Title of the first-run empty-state card.
  ///
  /// In en, this message translates to:
  /// **'Take the quiz'**
  String get homeEmptyPersonaTitle;

  /// Body copy of the first-run empty-state card, explaining what the quiz does.
  ///
  /// In en, this message translates to:
  /// **'Six quick questions to surface your current beauty persona.'**
  String get homeEmptyPersonaBody;

  /// Primary CTA on the first-run empty-state card.
  ///
  /// In en, this message translates to:
  /// **'Start the quiz'**
  String get homeEmptyPersonaCta;

  /// Eyebrow above the horizontal strip of the user's 3 most-recent generations.
  ///
  /// In en, this message translates to:
  /// **'RECENT CREATIONS'**
  String get homeRecentCreationsEyebrow;

  /// Right-aligned link next to RECENT CREATIONS eyebrow. Tap routes to the Wardrobe tab.
  ///
  /// In en, this message translates to:
  /// **'View all'**
  String get homeViewAll;

  /// Eyebrow above the horizontal strip of Sephora products recommended by the latest generation.
  ///
  /// In en, this message translates to:
  /// **'RECENT PRODUCTS'**
  String get homeRecentProductsEyebrow;

  /// Tap-through label inside each product card on the RECENT PRODUCTS strip. Opens the Sephora purchase link in an external browser. Arrow character is intentional (matches existing visual).
  ///
  /// In en, this message translates to:
  /// **'Shop →'**
  String get homeShopArrow;

  /// All-caps eyebrow above the Gallery tab title.
  ///
  /// In en, this message translates to:
  /// **'GALLERY'**
  String get galleryEyebrow;

  /// Title of the Gallery tab. Also used inside the empty-state card when the look library hasn't loaded.
  ///
  /// In en, this message translates to:
  /// **'All looks'**
  String get galleryTitle;

  /// Body of the empty-state card on the Gallery tab when the LookBundle repository has 0 entries (asset registration regression or repository failure).
  ///
  /// In en, this message translates to:
  /// **'Looks haven\'t loaded yet. Pull to refresh or restart the app.'**
  String get galleryEmptyError;

  /// All-caps eyebrow above the Wardrobe tab title.
  ///
  /// In en, this message translates to:
  /// **'WARDROBE'**
  String get wardrobeEyebrow;

  /// Title of the Wardrobe tab (the user's personal portfolio of generations).
  ///
  /// In en, this message translates to:
  /// **'Your creations'**
  String get wardrobeTitle;

  /// Snackbar shown when the user taps a creation thumbnail but the LookBundleRepository hasn't resolved the underlying template yet.
  ///
  /// In en, this message translates to:
  /// **'Look details aren\'t ready yet. Restart the app.'**
  String get wardrobeOpenError;

  /// Snackbar shown when toggling the favorite heart on a creation fails (backend write threw).
  ///
  /// In en, this message translates to:
  /// **'Save failed. Try again.'**
  String get wardrobeFavoriteSaveFailed;

  /// Confirmation dialog title for deleting a generation from the user's library.
  ///
  /// In en, this message translates to:
  /// **'Delete this creation?'**
  String get wardrobeDeleteDialogTitle;

  /// Confirmation dialog body explaining the destructive action.
  ///
  /// In en, this message translates to:
  /// **'This removes the photo from your library. You can\'t undo this.'**
  String get wardrobeDeleteDialogBody;

  /// Cancel action on the delete-creation dialog. Phrased as 'Keep' rather than 'Cancel' to read as the safer option.
  ///
  /// In en, this message translates to:
  /// **'Keep'**
  String get wardrobeDeleteDialogKeep;

  /// Destructive confirm action on the delete-creation dialog.
  ///
  /// In en, this message translates to:
  /// **'Delete'**
  String get wardrobeDeleteDialogConfirm;

  /// Snackbar shown when delete request fails (backend write threw).
  ///
  /// In en, this message translates to:
  /// **'Delete failed. Try again.'**
  String get wardrobeDeleteFailed;

  /// Title of the empty-state card on the Wardrobe tab when the user hasn't generated any photos yet.
  ///
  /// In en, this message translates to:
  /// **'No creations yet'**
  String get wardrobeEmptyTitle;

  /// Body of the empty-state card on the Wardrobe tab, pointing the user toward the Gallery.
  ///
  /// In en, this message translates to:
  /// **'Try a look from the Gallery. Every generation lands here.'**
  String get wardrobeEmptyBody;

  /// Reusable 'Close' label for bottom-sheet dismiss buttons across the app (Profile feedback sheet, Persona detail sheet, etc.).
  ///
  /// In en, this message translates to:
  /// **'Close'**
  String get commonClose;

  /// Reusable 'Done' label for the button that dismisses a completed flow (feedback survey thank-you screen, etc.).
  ///
  /// In en, this message translates to:
  /// **'Done'**
  String get commonDone;

  /// Title in the top bar of the feedback survey screen.
  ///
  /// In en, this message translates to:
  /// **'Quick feedback'**
  String get surveyTitle;

  /// Placeholder for the free-text field revealed under an 'Other' option in the feedback survey.
  ///
  /// In en, this message translates to:
  /// **'Please specify'**
  String get surveyOtherHint;

  /// SnackBar shown when submitting the feedback survey fails (network error or backend unreachable).
  ///
  /// In en, this message translates to:
  /// **'Could not send. Check your connection and try again.'**
  String get surveySendFailed;

  /// Fail-soft state shown when the feedback survey content cannot be loaded from either the backend or the bundled asset.
  ///
  /// In en, this message translates to:
  /// **'Feedback is unavailable right now.'**
  String get surveyUnavailable;

  /// Shown on the survey thank-you screen when the user submits the full survey a second (or later) time. The one-time +10-look bonus was already granted on their first submission, so nothing is granted now, but the note is still stored and welcomed.
  ///
  /// In en, this message translates to:
  /// **'You have already completed this survey. Thank you, we still read every note you send.'**
  String get surveyAlreadyDone;

  /// Headline on the full-screen re-engagement wall shown once on the Home tab after the user's first generation, inviting them into the one-time feedback survey.
  ///
  /// In en, this message translates to:
  /// **'Get 10 free looks'**
  String get reengagementWallTitle;

  /// Subline under the re-engagement wall headline. Promises the one-time +10-free-looks reward granted on completing the full survey.
  ///
  /// In en, this message translates to:
  /// **'Answer a few quick questions about what we can improve, and they are on us.'**
  String get reengagementWallBody;

  /// Primary button on the re-engagement wall; opens the full feedback survey.
  ///
  /// In en, this message translates to:
  /// **'Start'**
  String get reengagementWallStartCta;

  /// Secondary text button on the re-engagement wall; dismisses it without opening the survey.
  ///
  /// In en, this message translates to:
  /// **'Maybe later'**
  String get reengagementWallLaterCta;

  /// Prompt on the small quick-feedback capsule shown on the result page (FullLookScreen) after a generation. Followed by inline thumbs up/down. This is pure product feedback and grants NO reward.
  ///
  /// In en, this message translates to:
  /// **'Like this look?'**
  String get resultFeedbackPrompt;

  /// Accessibility label for the thumbs-up button on the result-page quick-feedback capsule.
  ///
  /// In en, this message translates to:
  /// **'I like this look'**
  String get resultFeedbackThumbsUp;

  /// Accessibility label for the thumbs-down button on the result-page quick-feedback capsule.
  ///
  /// In en, this message translates to:
  /// **'I do not like this look'**
  String get resultFeedbackThumbsDown;

  /// Text-link on the result-page quick-feedback capsule that opens a compact free-text field to add a written note.
  ///
  /// In en, this message translates to:
  /// **'Tell us more'**
  String get resultFeedbackTellMore;

  /// Brief confirmation shown after the user submits a result-page quick-feedback note or sentiment. No reward is involved.
  ///
  /// In en, this message translates to:
  /// **'Thanks for the note'**
  String get resultFeedbackThanks;

  /// Transient capsule toast shown after the user taps the support email in the Profile feedback sheet to copy it to the clipboard.
  ///
  /// In en, this message translates to:
  /// **'Email copied'**
  String get emailCopied;

  /// All-caps eyebrow at the top of the Settings bottom-sheet on Profile.
  ///
  /// In en, this message translates to:
  /// **'SETTINGS'**
  String get profileSettingsEyebrow;

  /// Settings row label that opens the feedback sheet.
  ///
  /// In en, this message translates to:
  /// **'Send feedback'**
  String get profileSendFeedbackLabel;

  /// Settings row label that deep-links to the App Store review page.
  ///
  /// In en, this message translates to:
  /// **'Rate Lumi'**
  String get profileRateLumiLabel;

  /// All-caps eyebrow at the top of the feedback sheet.
  ///
  /// In en, this message translates to:
  /// **'SEND FEEDBACK'**
  String get profileFeedbackEyebrow;

  /// Body copy of the feedback sheet, encouraging the user to send feedback. Followed by the support email address.
  ///
  /// In en, this message translates to:
  /// **'Tell us what works, what breaks, what looks off. Every note shapes the next version.'**
  String get profileFeedbackBody;

  /// Soft greeting above the archetype title on the Identity block. The name placeholder is the user's display name (or 'there' fallback via homeNameFallback when unset).
  ///
  /// In en, this message translates to:
  /// **'Hello, {name}'**
  String profileHelloName(String name);

  /// Body of the empty-state card on Profile when the user hasn't completed the quiz. Different from homeEmptyPersonaBody in that it mentions the 8-identity mapping (Profile context). Eyebrow reuses homeEmptyPersonaEyebrow ('NO PERSONA YET').
  ///
  /// In en, this message translates to:
  /// **'Take the quiz to surface your beauty persona. Six quick questions to map you onto one of eight identities.'**
  String get profileNoPersonaBody;

  /// All-caps eyebrow above the horizontal persona-explorer strip on Profile.
  ///
  /// In en, this message translates to:
  /// **'BEAUTY PERSONAS'**
  String get profileBeautyPersonasEyebrow;

  /// Tiny all-caps badge overlaid on the user's own persona card (the one hoisted to position 0 in the persona explorer). Use a very short translation.
  ///
  /// In en, this message translates to:
  /// **'YOU'**
  String get profileYouBadge;

  /// Eyebrow above the archetype title in the persona detail sheet, shown only when viewing your own persona.
  ///
  /// In en, this message translates to:
  /// **'YOU ARE'**
  String get profileYouAreEyebrow;

  /// All-caps eyebrow above the signature-looks carousel in the persona detail sheet. Pluralized — singular when an archetype owns 1 template, plural for 2 (γ cardinality).
  ///
  /// In en, this message translates to:
  /// **'{count, plural, =1{SIGNATURE LOOK} other{SIGNATURE LOOKS}}'**
  String profileSignatureLooks(int count);

  /// Top capsule shown when the user hits their daily generation cap (different limits per subscription tier). Kept short for single-line fit in the LumiCapsule pill. Used as fallback when V1.0.1 PAYG floating window can't render (e.g. Apple IAP review pending).
  ///
  /// In en, this message translates to:
  /// **'Daily limit reached. Resets tomorrow.'**
  String get capDailyHit;

  /// Top capsule shown when a yearly subscriber hits their period (monthly window) generation cap. Used as fallback when V1.0.1 PAYG floating window can't render.
  ///
  /// In en, this message translates to:
  /// **'Monthly limit reached. Resets soon.'**
  String get capPeriodHit;

  /// V1.0.1 PAYG floating window title when user hit daily cap. Kept brief — the window's subtitle softens the message.
  ///
  /// In en, this message translates to:
  /// **'Today\'s looks used up'**
  String get creditPackTitleDailyCap;

  /// V1.0.1 PAYG floating window title when subscriber hit their period cap (weekly/monthly/yearly window depending on tier).
  ///
  /// In en, this message translates to:
  /// **'Period limit reached'**
  String get creditPackTitlePeriodCap;

  /// V1.0.1 PAYG floating window subtitle when daily cap hit. Two paths offered: wait or buy.
  ///
  /// In en, this message translates to:
  /// **'Resets tomorrow, or unlock more now'**
  String get creditPackSubtitleDailyCap;

  /// PAYG-first trial wall (2026-07-08): credit-pack window title when a free user exhausts the lifetime trial. Neutral, no scolding.
  ///
  /// In en, this message translates to:
  /// **'Your free looks are used up'**
  String get creditPackTitleTrialOver;

  /// Trial wall subtitle. Says that no subscription is needed.
  ///
  /// In en, this message translates to:
  /// **'Keep creating right away with a pack. No subscription needed.'**
  String get creditPackSubtitleTrialOver;

  /// Ghost link under the trial-wall credit-pack CTA. Closes the window and opens the subscription paywall.
  ///
  /// In en, this message translates to:
  /// **'See subscription plans'**
  String get creditPackSeeAllPlans;

  /// Credit-pack window title when opened from the Profile store entry (not a cap hit).
  ///
  /// In en, this message translates to:
  /// **'Buy generation credits'**
  String get creditPackStoreTitle;

  /// Credit-pack window subtitle when opened from the Profile store entry.
  ///
  /// In en, this message translates to:
  /// **'Add more looks anytime. No subscription required.'**
  String get creditPackStoreSubtitle;

  /// Top capsule shown when the user proactively taps the Profile 'Buy generation credits' store entry but the RevenueCat credit-pack offering returns no usable packages (transient network / IAP availability). Distinct from the cap-hit message — the user has NOT hit any limit; the packs just failed to load.
  ///
  /// In en, this message translates to:
  /// **'Couldn\'t load credit packs. Check your connection and try again.'**
  String get creditPackLoadError;

  /// V1.0.1 PAYG floating window subtitle when period cap hit. Two paths: PAYG packs or tier upgrade via Adjust plan link.
  ///
  /// In en, this message translates to:
  /// **'Unlock more now, or adjust your plan'**
  String get creditPackSubtitlePeriodCap;

  /// DEPRECATED V1.0.1 (still in ARB for backward-compat). Replaced by creditPackUnitLabel + the tile's big number rendering. Kept defined so older client builds don't crash on missing key.
  ///
  /// In en, this message translates to:
  /// **'{count} more'**
  String creditPackUnit(int count);

  /// V1.0.1 PAYG floating window tile label rendered BELOW the big credit count number. The number itself (5/20/50) is in the tile's hero text; this is just the unit word. Keep short — 'looks' or 'tries' style. NOTE: the ES value 'looks' is DELIBERATE, not untranslated — 'look(s)' is the standard Spanish beauty-industry loanword and app_es.arb uses it consistently elsewhere (audited 2026-07-09).
  ///
  /// In en, this message translates to:
  /// **'looks'**
  String get creditPackUnitLabel;

  /// V1.0.1 PAYG floating window primary CTA button label. Reflects the currently-selected tile's credit count so the user has explicit feedback about what they're about to buy. Mirrors paywallContinueWithPlan pattern.
  ///
  /// In en, this message translates to:
  /// **'Continue with {count} looks'**
  String creditPackContinueWith(int count);

  /// DEPRECATED 2026-05-15. Replaced by creditPackSaveBadge (math-derived SAVE X%, matches paywallSaveBadge pattern). Kept in ARB for backward-compat — Apple sometimes flags subjective 'Best value' language, factual 'SAVE X%' is safer.
  ///
  /// In en, this message translates to:
  /// **'Best value'**
  String get creditPackBestValue;

  /// V1.0.1 PAYG pill badge on the recommended (Large) credit pack tile. Mirrors paywallSaveBadge pattern. Percent computed from per-look pricing (Large $0.20/look vs Small $0.40/look = 50% off per look). Currently hardcoded to 50 in CreditPackFloatingWindow.recommendedSavingsPercent; update there if prices change. Client-side only — Apple display name should remain neutral.
  ///
  /// In en, this message translates to:
  /// **'SAVE {percent}%'**
  String creditPackSaveBadge(int percent);

  /// V1.0.1 PAYG floating window secondary link at bottom. Routes to PaywallScreen with upgrade-ladder restriction so the user can upgrade their subscription tier instead of buying credits.
  ///
  /// In en, this message translates to:
  /// **'Adjust plan'**
  String get creditPackAdjustPlan;

  /// Success capsule shown after a successful credit pack purchase. count is the number granted (5, 20, 50).
  ///
  /// In en, this message translates to:
  /// **'Added {count} credits'**
  String creditPackPurchaseSuccess(int count);

  /// Fallback success capsule when client doesn't know the credit count for the purchased SKU.
  ///
  /// In en, this message translates to:
  /// **'Credits added'**
  String get creditPackPurchaseSuccessGeneric;

  /// Shown inside the credit pack window when a purchase ended in an error. The error does not prove that nothing was paid, so it must not invite a second try right away.
  ///
  /// In en, this message translates to:
  /// **'That didn\'t go through. If Apple did charge you, your credits will appear by themselves.'**
  String get creditPackPurchaseError;

  /// Shown when Apple confirmed the credit-pack charge but our backend hasn't recorded it yet (transient). Reassures the user it succeeded; credits land via the server reconcile. Must NOT say 'failed' — that would invite a double purchase.
  ///
  /// In en, this message translates to:
  /// **'Purchase complete — your credits will appear in a moment.'**
  String get creditPackServerProcessing;

  /// Persistent top banner shown while the device is offline. Reassures the user that queued writes (e.g. the quiz result) will sync on reconnect.
  ///
  /// In en, this message translates to:
  /// **'No connection — your changes will sync when you\'re back online.'**
  String get offlineBanner;

  /// Compact selfie setup hint (one item in the caption strip) — glasses reflect light and hide the eye area.
  ///
  /// In en, this message translates to:
  /// **'Remove glasses'**
  String get selfieGuideGlasses;

  /// Compact selfie setup hint — sweep bangs/hair off the forehead and face.
  ///
  /// In en, this message translates to:
  /// **'Hair back'**
  String get selfieGuideHair;

  /// Compact selfie setup hint — shoot in good, even light (avoid dim rooms / harsh shadows).
  ///
  /// In en, this message translates to:
  /// **'Good light'**
  String get selfieGuideLighting;

  /// Soft, advisory post-capture nudge shown when the taken selfie is under-lit. Never blocks continuing; suggests retaking in brighter light.
  ///
  /// In en, this message translates to:
  /// **'Looks a little dark, try brighter light'**
  String get selfieHintDim;

  /// Live capture-guidance status line: no face detected yet / stream warming up. One line, non-directional.
  ///
  /// In en, this message translates to:
  /// **'Fit your face in the oval'**
  String get selfieLiveSearching;

  /// Live capture-guidance status line: the detected face is too small in the frame.
  ///
  /// In en, this message translates to:
  /// **'Move a little closer'**
  String get selfieLiveMoveCloser;

  /// Live capture-guidance status line: the detected face fills too much of the frame.
  ///
  /// In en, this message translates to:
  /// **'Move back a little'**
  String get selfieLiveMoveBack;

  /// Live capture-guidance status line: the face is off-center. Deliberately non-directional (front-camera mirror-safe).
  ///
  /// In en, this message translates to:
  /// **'Center your face'**
  String get selfieLiveCenter;

  /// Live capture-guidance status line: the head is turned or tilted too far.
  ///
  /// In en, this message translates to:
  /// **'Look straight ahead'**
  String get selfieLiveLookStraight;

  /// Live capture-guidance status line: the scene is too dim for a good result.
  ///
  /// In en, this message translates to:
  /// **'Find more light'**
  String get selfieLiveTooDark;

  /// Live capture-guidance status line: all checks pass (face framed, centered, straight, well-lit). The oval turns apricot; the user taps to capture (auto-capture is off).
  ///
  /// In en, this message translates to:
  /// **'Looks great, tap to capture'**
  String get selfieLiveHoldStill;

  /// Accessibility (VoiceOver) label for the auto-capture toggle chip on the selfie screen. Not shown visually.
  ///
  /// In en, this message translates to:
  /// **'Auto capture'**
  String get selfieToggleAuto;

  /// Accessibility (VoiceOver) label for the fill-light (screen-flash) toggle chip on the selfie screen. Not shown visually.
  ///
  /// In en, this message translates to:
  /// **'Fill light'**
  String get selfieToggleFlash;

  /// Profile screen membership pill rendered under the user's greeting for active subscribers. Brand wordmark — NOT translated in any locale (kept 'Lumi Queen' even in es), same policy as paywallLumiQueenLabel.
  ///
  /// In en, this message translates to:
  /// **'Lumi Queen'**
  String get profileLumiQueenBadge;

  /// Profile screen subtle line shown under the archetype title when the user has PAYG credits remaining. Only rendered when count > 0 (most users never see this — default balance is 0).
  ///
  /// In en, this message translates to:
  /// **'{count} Queen Looks available'**
  String profileCreditBalance(int count);

  /// Paywall headline override shown to weekly subscribers when they hit their period cap. Pushes them up the upgrade ladder.
  ///
  /// In en, this message translates to:
  /// **'Loving Lumi? Get more with Monthly or Yearly'**
  String get capUpgradePromptWeekly;

  /// Paywall headline override shown to monthly subscribers when they hit their period cap. The $60/year saving figure is intentionally part of the EN string; localizers should keep the actual figure (it's the price differential we advertise on the paywall).
  ///
  /// In en, this message translates to:
  /// **'You\'re a Lumi power user! Save \$60/year with Annual'**
  String get capUpgradePromptMonthly;

  /// Snackbar shown when toggling the favorite heart on a generation fails on the Full Look screen.
  ///
  /// In en, this message translates to:
  /// **'Save failed. Try again.'**
  String get fullLookSaveFailed;

  /// Title text appended to the share intent when the user taps Share on a generation. The middle-dot separator (·) is intentional and used elsewhere in the app.
  ///
  /// In en, this message translates to:
  /// **'My Lumi Studio look · {lookTitle}'**
  String fullLookShareTitle(String lookTitle);

  /// Snackbar shown when the iOS share sheet throws (rare — usually a debounce-race issue).
  ///
  /// In en, this message translates to:
  /// **'Share failed. Try again.'**
  String get fullLookShareFailed;

  /// Shimmer placeholder text during the selfie upload phase (before Gemini starts generating).
  ///
  /// In en, this message translates to:
  /// **'Uploading your selfie…'**
  String get fullLookUploadingSelfie;

  /// Shimmer placeholder text during the Gemini generation phase (after upload, before the result image is ready). Casual phrasing intentional — users wait ~10-15s here.
  ///
  /// In en, this message translates to:
  /// **'Looking like this on you takes a sec…'**
  String get fullLookGenerating;

  /// Hero-area headline when /api/generate failed (Gemini error, network drop, or entitlement 402). Replaces the previous template-model-image fallback which misled users into thinking the AI had returned a stranger's face.
  ///
  /// In en, this message translates to:
  /// **'Couldn\'t create your look'**
  String get fullLookGenerationFailed;

  /// Hero-area subheadline below fullLookGenerationFailed — instructs the user to tap the placeholder to re-fire /api/generate.
  ///
  /// In en, this message translates to:
  /// **'Tap to try again'**
  String get fullLookGenerationFailedRetry;

  /// Section header above the 4-swatch palette dots on the Full Look bottom panel. Each swatch represents one anatomy area (Brows/Eyes/Cheeks/Lips).
  ///
  /// In en, this message translates to:
  /// **'Signature Palette'**
  String get fullLookSignaturePalette;

  /// Section header above the application-steps list on the Full Look bottom panel (4 per-anatomy how-to rows).
  ///
  /// In en, this message translates to:
  /// **'How to Wear It'**
  String get fullLookHowToWearIt;

  /// Section header above the Sephora shade-precise product cards on the Full Look bottom panel. Walks anatomy-by-anatomy (Brows → Eyes → Cheeks → Lips).
  ///
  /// In en, this message translates to:
  /// **'Shop the Vibe'**
  String get fullLookShopTheVibe;

  /// All-caps eyebrow at the top of the per-template Try On selfie screen, above the chosen look's title.
  ///
  /// In en, this message translates to:
  /// **'Try on'**
  String get tryOnEyebrow;

  /// Trial-warning hint shown when the user has <=2 generations remaining in their free trial. Singular form (1) adds 'make it count' urgency; plural form just shows the count.
  ///
  /// In en, this message translates to:
  /// **'{count, plural, =1{1 free try left, make it count} other{{count} free tries left}}'**
  String tryOnFreeTriesLeft(int count);

  /// Reusable 'Cancel' label for dialogs and bottom sheets across the app (selfie picker, AI consent dialog, etc.).
  ///
  /// In en, this message translates to:
  /// **'Cancel'**
  String get commonCancel;

  /// Shown on the legal screen (Terms of Service / Privacy Policy) when reading the asset file throws.
  ///
  /// In en, this message translates to:
  /// **'Couldn\'t load the document. Pull down to retry.'**
  String get legalLoadError;

  /// First option in the selfie source picker bottom sheet — opens the camera.
  ///
  /// In en, this message translates to:
  /// **'Take a photo'**
  String get selfiePickerCamera;

  /// Second option in the selfie source picker bottom sheet — opens the photo library.
  ///
  /// In en, this message translates to:
  /// **'Choose from library'**
  String get selfiePickerLibrary;

  /// Title of the one-time-per-session consent dialog shown before a selfie is sent to Gemini. Required by Apple Guideline 5.1.2(i).
  ///
  /// In en, this message translates to:
  /// **'AI Processing Notice'**
  String get aiConsentTitle;

  /// Headline paragraph of the consent dialog. Names Google + Gemini explicitly (required by 5.1.2(i)).
  ///
  /// In en, this message translates to:
  /// **'To create your virtual makeup look, Lumi sends your photo to Google for processing by the Gemini AI model.'**
  String get aiConsentBody1;

  /// Secondary clarifying paragraph addressing the most common 'is my photo used for training' concern.
  ///
  /// In en, this message translates to:
  /// **'Your photo is used only to generate this result. Google does not use it to train its general AI models under our current agreement.'**
  String get aiConsentBody2;

  /// Inline link inside the consent dialog that opens the Privacy Policy in a new screen.
  ///
  /// In en, this message translates to:
  /// **'View Privacy Policy'**
  String get aiConsentPrivacyLink;

  /// Primary CTA on the consent dialog. Apple requires an affirmative-tap consent action.
  ///
  /// In en, this message translates to:
  /// **'I Agree, Continue'**
  String get aiConsentAgree;

  /// Label for the Presence ring (one of 3 PSR dimensions) in the result + profile dimension cards.
  ///
  /// In en, this message translates to:
  /// **'Presence'**
  String get dimensionPresence;

  /// Label for the Softness ring.
  ///
  /// In en, this message translates to:
  /// **'Softness'**
  String get dimensionSoftness;

  /// Label for the Refinement ring.
  ///
  /// In en, this message translates to:
  /// **'Refinement'**
  String get dimensionRefinement;

  /// Status text in the persistent generation banner (overlay above MaterialApp) during selfie upload phase.
  ///
  /// In en, this message translates to:
  /// **'Uploading selfie…'**
  String get generationBannerUploading;

  /// Status text in the generation banner during Gemini generation phase.
  ///
  /// In en, this message translates to:
  /// **'Creating your look…'**
  String get generationBannerCreating;

  /// Status text in the generation banner when the result image is ready. Tap-to-resume to FullLookScreen.
  ///
  /// In en, this message translates to:
  /// **'Your look is ready'**
  String get generationBannerReady;

  /// Status text in the generation banner on failure.
  ///
  /// In en, this message translates to:
  /// **'Generation failed'**
  String get generationBannerFailed;

  /// Row label in the Profile Settings sheet that opens the language switcher.
  ///
  /// In en, this message translates to:
  /// **'Language'**
  String get settingsLanguageRow;

  /// All-caps eyebrow at the top of the language picker bottom sheet.
  ///
  /// In en, this message translates to:
  /// **'LANGUAGE'**
  String get languageEyebrow;

  /// First option in the language picker — follow the device's OS-level language preference. Picked when no manual override is set.
  ///
  /// In en, this message translates to:
  /// **'System default'**
  String get languageSystemDefault;

  /// Label next to the progress bar at the top of the Quiz screen.
  ///
  /// In en, this message translates to:
  /// **'Question {current} of {total}'**
  String quizProgressLabel(int current, int total);

  /// Snackbar shown when LookBundleScope has no template for the user's archetype at the moment they tap the result CTA. Fires from two paths (_openLook + _pushFullLook) — same copy both times.
  ///
  /// In en, this message translates to:
  /// **'Look library isn\'t ready. Pull to refresh or restart.'**
  String get resultLibraryNotReady;

  /// All-caps eyebrow label above the persona name on the Hero card. Use existing all-caps tradition in the target locale where appropriate.
  ///
  /// In en, this message translates to:
  /// **'YOUR PERSONA'**
  String get resultYourPersonaEyebrow;

  /// All-caps eyebrow label above the about-you paragraph in the FrostedCard.
  ///
  /// In en, this message translates to:
  /// **'ABOUT YOU'**
  String get resultAboutYouEyebrow;

  /// Primary CTA on the result screen when the user just finished the quiz (isFreshResult=true). Pushes the selfie capture screen.
  ///
  /// In en, this message translates to:
  /// **'Try this look on me'**
  String get resultCtaTryLookOnMe;

  /// Secondary action under the primary CTA on a fresh result screen. Exits the post-quiz flow into MainShell without capturing a selfie — the persona is still saved.
  ///
  /// In en, this message translates to:
  /// **'Maybe later'**
  String get resultCtaMaybeLater;

  /// Primary CTA on the result screen when viewing a past result from history (isFreshResult=false). Reuses the stored selfie and jumps to FullLookScreen.
  ///
  /// In en, this message translates to:
  /// **'Get your full look'**
  String get resultCtaGetFullLook;

  /// Locale-aware display label for the 'Brows' anatomy area. Used by localizedAnatomyLabel() helper in full_look/labels.dart. Internal anchor keys / DB palette[].name / application_steps[].label all stay English ('Brows') as the canonical lookup key; this string is only for render-time display.
  ///
  /// In en, this message translates to:
  /// **'Brows'**
  String get anatomyBrows;

  /// Locale-aware display label for the 'Eyes' anatomy area. See anatomyBrows for the architecture note.
  ///
  /// In en, this message translates to:
  /// **'Eyes'**
  String get anatomyEyes;

  /// Locale-aware display label for the 'Cheeks' anatomy area. See anatomyBrows for the architecture note.
  ///
  /// In en, this message translates to:
  /// **'Cheeks'**
  String get anatomyCheeks;

  /// Locale-aware display label for the 'Lips' anatomy area. See anatomyBrows for the architecture note.
  ///
  /// In en, this message translates to:
  /// **'Lips'**
  String get anatomyLips;

  /// Floating pill label shown over the user's pre-makeup selfie when they swipe/hold to peek the comparison on FullLookScreen. All-caps treatment is intentional (matches existing letterSpacing 3.0 eyebrow style).
  ///
  /// In en, this message translates to:
  /// **'BEFORE'**
  String get fullLookBeforeBadge;

  /// Left pole label on the quiz dot-scale slider. Rendered under the leftmost (smallest) dot — represents the 0-value answer. Counterpart: quizSliderStopHigh.
  ///
  /// In en, this message translates to:
  /// **'Not me at all'**
  String get quizSliderStopLow;

  /// Right pole label on the quiz dot-scale slider. Rendered under the rightmost (largest) dot — represents the 4-value answer. Counterpart: quizSliderStopLow.
  ///
  /// In en, this message translates to:
  /// **'Exactly me'**
  String get quizSliderStopHigh;

  /// Q1 of 6 — Presence dimension (positive scoring).
  ///
  /// In en, this message translates to:
  /// **'I like makeup that makes a statement. A bold lip, a graphic eye, a real moment.'**
  String get quizPrompt01;

  /// Q2 of 6 — Softness dimension (positive scoring).
  ///
  /// In en, this message translates to:
  /// **'Blurred edges, dewy glow, and romantic finishes feel the most like me.'**
  String get quizPrompt02;

  /// Q3 of 6 — Refinement dimension (positive scoring).
  ///
  /// In en, this message translates to:
  /// **'I gravitate toward polished, intentional, quietly expensive finishes.'**
  String get quizPrompt03;

  /// Q4 of 6 — Presence dimension (NEGATIVE scoring, score = 4 − user value).
  ///
  /// In en, this message translates to:
  /// **'I prefer makeup nobody notices. Like I just happen to look well-rested.'**
  String get quizPrompt04;

  /// Q5 of 6 — Softness dimension (negative scoring).
  ///
  /// In en, this message translates to:
  /// **'I like a sharp contour, a defined brow, and crisp, graphic edges.'**
  String get quizPrompt05;

  /// Q6 of 6 — Refinement dimension (negative scoring).
  ///
  /// In en, this message translates to:
  /// **'I would rather look undone or a little rule-breaking than too perfect.'**
  String get quizPrompt06;

  /// Destructive row at the bottom of the Profile Settings sheet. Opens the delete-account confirmation dialog. Apple Guideline 5.1.1(v).
  ///
  /// In en, this message translates to:
  /// **'Delete account'**
  String get profileDeleteAccountLabel;

  /// Title of the account-deletion confirmation dialog.
  ///
  /// In en, this message translates to:
  /// **'Delete account?'**
  String get deleteAccountDialogTitle;

  /// Body of the account-deletion confirmation dialog. Three paragraphs: (1) what is permanently erased, (2) unused PAYG credits are forfeited (consumables are not Apple-restorable), (3) the subscription is billed by Apple and must be cancelled separately in iOS Settings. Keep the blank-line paragraph breaks and the arrow characters.
  ///
  /// In en, this message translates to:
  /// **'This permanently deletes your account and everything in it: your looks, quiz results, and photos. This can\'t be undone.\n\nAny unused credits will be lost and can\'t be restored.\n\nYour subscription is billed separately by Apple. Deleting your account does not cancel it. Cancel anytime in Settings → Apple ID → Subscriptions.'**
  String get deleteAccountDialogBody;

  /// Destructive confirm button on the account-deletion dialog. Cancel action reuses commonCancel.
  ///
  /// In en, this message translates to:
  /// **'Delete account'**
  String get deleteAccountDialogConfirm;

  /// Capsule toast shown when DELETE /api/account fails. Nothing was removed; the user stays signed in and can retry.
  ///
  /// In en, this message translates to:
  /// **'Couldn\'t delete your account. Check your connection and try again.'**
  String get deleteAccountFailed;

  /// Capsule toast shown in the rare case the account was deleted server-side but a fresh anonymous session could not be created (offline). A manual relaunch recovers. 'Lumi Studio' is the brand name — keep it untranslated.
  ///
  /// In en, this message translates to:
  /// **'Your account was deleted. Please close and reopen Lumi Studio.'**
  String get deleteAccountRestartHint;

  /// Reusable 'Save' label for primary CTAs in forms / editing sheets across the app.
  ///
  /// In en, this message translates to:
  /// **'Save'**
  String get commonSave;

  /// Settings sheet row that opens the creator-handles capture sheet.
  ///
  /// In en, this message translates to:
  /// **'For creators'**
  String get profileCreatorRowLabel;

  /// Settings sheet row (shown to non-subscribers) that opens the subscription paywall.
  ///
  /// In en, this message translates to:
  /// **'Upgrade to Lumi Queen'**
  String get profileUpgradeRowLabel;

  /// Settings sheet row that opens the credit-pack purchase window directly.
  ///
  /// In en, this message translates to:
  /// **'Buy generation credits'**
  String get profileBuyCreditsRowLabel;

  /// All-caps eyebrow at the top of the creator-handles sheet.
  ///
  /// In en, this message translates to:
  /// **'FOR CREATORS'**
  String get creatorSheetEyebrow;

  /// Title of the Home reward card, shown directly above the suggestion box while the one-time +10-free-looks survey reward is still claimable. Matches the re-engagement wall title. Tapping opens the full survey.
  ///
  /// In en, this message translates to:
  /// **'Get 10 free looks'**
  String get homeEarnLooksCardTitle;

  /// Body of the Home reward card. Promises the one-time +10 free looks in exchange for completing the survey. Echoes the re-engagement wall body.
  ///
  /// In en, this message translates to:
  /// **'Answer a few quick questions, and they are on us.'**
  String get homeEarnLooksCardBody;

  /// Title of the permanent suggestion-box card on the Home tab, directly above the 'For creators' card. Tapping it opens the short daily suggestion form (not the long diagnostic survey).
  ///
  /// In en, this message translates to:
  /// **'What should Lumi build next?'**
  String get homeSuggestionCardTitle;

  /// Body of the Home suggestion-box card. This card is always the neutral suggestion box now (the +10 reward ask moved to the separate homeEarnLooks card), so this copy must NOT promise free looks.
  ///
  /// In en, this message translates to:
  /// **'Tell us what to build next. We read every note.'**
  String get homeSuggestionCardBody;

  /// Title of the soft, dismissible 'For creators' card on the Home tab. A self-selecting question so creators tap and non-creators scroll past.
  ///
  /// In en, this message translates to:
  /// **'Are you a creator?'**
  String get creatorCardTitle;

  /// One-line body of the Home 'For creators' card. A teaser; the full pitch lives in the creator sheet it opens. Keep it short, one or two lines.
  ///
  /// In en, this message translates to:
  /// **'We partner with creators on paid collaborations. Tap to introduce yourself.'**
  String get creatorCardBody;

  /// Body copy of the creator-handles sheet. Mentions paid collaborations and revenue share. Keep to 2 sentences.
  ///
  /// In en, this message translates to:
  /// **'Lumi partners with beauty creators on paid collaborations and revenue share. Add your handle and our team will reach out.'**
  String get creatorSheetBody;

  /// Placeholder text inside the handle TextField on the creator sheet. Shown after a permanent '@' prefix, so the field reads '@ username'.
  ///
  /// In en, this message translates to:
  /// **'username'**
  String get creatorSheetHandleHint;

  /// Label for the last chip in the creator-sheet platform picker (TikTok / Instagram / YouTube / Other). Picking it reveals a free-text field for any other platform. Keep very short — it is a chip.
  ///
  /// In en, this message translates to:
  /// **'Other'**
  String get creatorPlatformOther;

  /// Placeholder for the free-text field shown after the user picks the 'Other' platform chip. They type the platform name (e.g. Pinterest, Threads).
  ///
  /// In en, this message translates to:
  /// **'Platform'**
  String get creatorPlatformHint;

  /// Capsule toast confirming the user's social handles were saved.
  ///
  /// In en, this message translates to:
  /// **'Thanks, saved'**
  String get creatorHandlesSaved;

  /// Capsule toast shown when saving the social handles fails (network error or backend unreachable).
  ///
  /// In en, this message translates to:
  /// **'Couldn\'t save. Try again.'**
  String get creatorHandlesSaveFailed;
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
      <String>['en', 'es'].contains(locale.languageCode);

  @override
  bool shouldReload(_AppLocalizationsDelegate old) => false;
}

AppLocalizations lookupAppLocalizations(Locale locale) {
  // Lookup logic when only language code is specified.
  switch (locale.languageCode) {
    case 'en':
      return AppLocalizationsEn();
    case 'es':
      return AppLocalizationsEs();
  }

  throw FlutterError(
    'AppLocalizations.delegate failed to load unsupported locale "$locale". This is likely '
    'an issue with the localizations generation tool. Please file an issue '
    'on GitHub with a reproducible sample app and the gen-l10n configuration '
    'that was used.',
  );
}
