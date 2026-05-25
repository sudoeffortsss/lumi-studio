import 'dart:ui';

import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show Clipboard, ClipboardData;
import 'package:flutter_animate/flutter_animate.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../l10n/app_localizations.dart';
import '../data/archetype_repository.dart';
import '../state/locale_notifier.dart';
import '../data/look_bundle_repository.dart';
import '../models/archetype_bundle.dart';
import '../models/look_bundle.dart';
import '../models/persona_result.dart';
import '../state/entitlement_store.dart';
import '../state/profile_store.dart';
import '../state/results_store.dart';
// Commented out 2026-05-24 with the DevOnly settings block (see
// _openSettingsSheet). Restore these alongside that block.
// import '../dev/panel_showcase.dart';
// import '../dev/screenshot_showcase.dart';
// import '../ui/credit_pack_floating_window.dart';
import '../ui/crown_icon.dart';
import '../ui/dimension_rings.dart';
import '../ui/frosted_card.dart';
import '../ui/glass_chip.dart';
import '../ui/glow_backdrop.dart';
import '../ui/lumi.dart';
import '../ui/lumi_top_banner.dart';
// Commented out 2026-05-24 with the DevOnly settings block.
// import '../ui/dev_only.dart';
import '../ui/page_indicator.dart';
import '../ui/pill_button.dart';
import '../ui/pinned_image.dart';
import '../ui/restart_widget.dart';
import '../ui/smart_look_image.dart';
import '../ui/tokens.dart';
import '../services/face_detection_service.dart';
import '../services/legal_launcher.dart';
import '../services/selfie_picker.dart';
import '../services/selfie_uploader.dart';
// Commented out 2026-05-24 with the DevOnly settings block.
// import 'paywall_screen.dart';
import 'try_on_selfie_screen.dart';

/// Profile — the user's "current identity" home in Lumi Studio.
///
/// Composition (top → bottom):
///
///   1. **Identity card** — onboarding selfie + name + archetype
///      title in Playfair italic. The
///      archetype is *who you are in this app*, so it gets the
///      hero typography.
///
///   2. **DimensionRings** — same 3-ring widget ResultScreen uses
///      (extracted to `lib/app/ui/dimension_rings.dart` for shared
///      use). Presence / Softness / Refinement % matches what the
///      user saw at quiz finish — Profile is the durable home for
///      that snapshot.
///
///   3. **About You** — archetype.aboutYou italic prose, fully
///      rendered (≤ 200 chars; no truncation expander). FrostedCard
///      surface matches DimensionRings so the two read as one
///      continuous identity panel.
///
/// Top-right corner: GlassChip with a settings cog. Tap opens a
/// bottom-sheet containing Terms of Service / Privacy Policy /
/// Send feedback — collapsing what was previously a body-level
/// settings list into a chrome-level affordance, freeing the body
/// for identity content only.
///
/// Past results live on HomeScreen (top-3 teaser); deliberately not
/// duplicated here so Profile stays a single-page identity portrait
/// rather than a scrollable history.
///
/// The Settings sheet (cog, top-right) also carries the destructive
/// "Delete account" action — Apple Guideline 5.1.1(v). It calls
/// `DELETE /api/account`, then signs into a fresh anonymous identity
/// and reboots the app via `RestartWidget`. There is still no plain
/// "sign out": anonymous Supabase auth has no signout that doesn't
/// strand the user's data.
class ProfileScreen extends StatefulWidget {
  const ProfileScreen({super.key});

  @override
  State<ProfileScreen> createState() => _ProfileScreenState();
}

class _ProfileScreenState extends State<ProfileScreen>
    with AutomaticKeepAliveClientMixin {
  /// Keep this tab mounted across PageView swipes so the inner
  /// `_IdentityBlock` doesn't re-sign the selfie URL on every
  /// return — the cached _signedUrl survives.
  @override
  bool get wantKeepAlive => true;

  @override
  Widget build(BuildContext context) {
    super.build(context);
    final results = ResultsScope.of(context);
    final profile = ProfileScope.of(context).profile;
    final latest = results.latest;

    return Scaffold(
      body: Stack(
        fit: StackFit.expand,
        children: [
          const GlowBackdrop(),
          // Edge-to-edge: SafeArea(top: false) lets scroll content go
          // behind the status bar. The first sliver's height = status-
          // bar inset + 80pt (the existing settings-chip clearance) so
          // the identity block stays in the same visual spot.
          SafeArea(
            top: false,
            child: CustomScrollView(
              physics: const BouncingScrollPhysics(),
              slivers: [
                SliverToBoxAdapter(
                  child: SizedBox(
                    height: MediaQuery.of(context).padding.top + 80,
                  ),
                ),
                SliverToBoxAdapter(
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(
                      AppSpace.xl,
                      0,
                      AppSpace.xl,
                      0,
                    ),
                    child:
                        _IdentityBlock(
                              displayName: profile.displayName,
                              selfiePath: profile.onboardingSelfiePath,
                              latest: latest,
                            )
                            .animate()
                            .fadeIn(duration: 360.ms)
                            .slideY(
                              begin: 0.04,
                              end: 0,
                              duration: 360.ms,
                              curve: Curves.easeOut,
                            ),
                  ),
                ),
                if (latest != null) ...[
                  SliverToBoxAdapter(
                    child: Padding(
                      padding: const EdgeInsets.fromLTRB(
                        AppSpace.xl,
                        AppSpace.xl,
                        AppSpace.xl,
                        0,
                      ),
                      child: DimensionRings(
                        result: latest,
                      ).animate().fadeIn(delay: 80.ms, duration: 360.ms),
                    ),
                  ),
                  SliverToBoxAdapter(
                    child: Padding(
                      padding: const EdgeInsets.fromLTRB(
                        AppSpace.xl,
                        AppSpace.lg,
                        AppSpace.xl,
                        0,
                      ),
                      child: _AboutYouCard(
                        archetypeId: latest.archetypeId,
                      ).animate().fadeIn(delay: 140.ms, duration: 360.ms),
                    ),
                  ),
                  SliverToBoxAdapter(
                    child: _PersonasExplorer(
                      yourArchetypeId: latest.archetypeId,
                    ).animate().fadeIn(delay: 200.ms, duration: 360.ms),
                  ),
                ] else
                  SliverToBoxAdapter(
                    child: Padding(
                      padding: const EdgeInsets.fromLTRB(
                        AppSpace.xl,
                        AppSpace.xl,
                        AppSpace.xl,
                        0,
                      ),
                      child: _NoPersonaYet(),
                    ),
                  ),
                // Past generations live on the Wardrobe tab now —
                // moved out of Profile on 2026-04-28 so the identity
                // portrait stays calm. See `wardrobe_screen.dart`.
                // Reserve clearance for the persistent GlassNavBar.
                const SliverToBoxAdapter(child: SizedBox(height: 112)),
              ],
            ),
          ),
          // Floating top-right settings affordance. Pixel-matched to
          // the GlassNavBar's inactive nav chip — same 64pt size,
          // same 30pt white icon, same `fillAlpha: 0.10` pebble
          // (default). Reads as the 4th glass-chip member of the
          // shell, just docked top-right instead of bottom-center.
          SafeArea(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(
                AppSpace.lg,
                AppSpace.sm,
                AppSpace.lg,
                0,
              ),
              child: Align(
                alignment: Alignment.topRight,
                child: GlassChip(
                  icon: Icons.settings_outlined,
                  onTap: () => _openSettingsSheet(context),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  /// Bottom-sheet settings menu — opened by the top-right glass
  /// cog. Deliberately a sheet (not a pushed screen) because the
  /// content is shallow: 3 rows that each navigate elsewhere or
  /// surface a small modal. A full screen would feel oversized.
  void _openSettingsSheet(BuildContext context) {
    showModalBottomSheet(
      context: context,
      backgroundColor: Colors.transparent,
      isScrollControlled: true,
      builder: (sheetCtx) => SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(
            AppSpace.lg,
            AppSpace.md,
            AppSpace.lg,
            AppSpace.lg,
          ),
          child: SolidCard(
            padding: EdgeInsets.zero,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(
                    AppSpace.lg,
                    AppSpace.lg,
                    AppSpace.lg,
                    AppSpace.sm,
                  ),
                  child: Row(
                    children: [
                      Text(
                        AppLocalizations.of(context)!.profileSettingsEyebrow,
                        style: AppText.eyebrow(),
                      ),
                      const Spacer(),
                      // Brand name + version — both intentionally kept
                      // English (trademark + tech detail; localizing
                      // would just add noise).
                      Text(
                        'v1.0.0',
                        style: AppText.label().copyWith(
                          color: brand.inkSoft.withValues(alpha: 0.6),
                          letterSpacing: 0.4,
                        ),
                      ),
                    ],
                  ),
                ),
                _SettingsRow(
                  icon: Icons.description_outlined,
                  label: AppLocalizations.of(context)!.legalTermsOfServiceTitle,
                  onTap: () {
                    Navigator.of(sheetCtx).pop();
                    LegalLauncher.open(
                      context,
                      document: LegalDocument.terms,
                    );
                  },
                ),
                _SettingsDivider(),
                _SettingsRow(
                  icon: Icons.lock_outline_rounded,
                  label: AppLocalizations.of(context)!.legalPrivacyPolicyTitle,
                  onTap: () {
                    Navigator.of(sheetCtx).pop();
                    LegalLauncher.open(
                      context,
                      document: LegalDocument.privacy,
                    );
                  },
                ),
                _SettingsDivider(),
                _SettingsRow(
                  icon: Icons.language_rounded,
                  label: AppLocalizations.of(context)!.settingsLanguageRow,
                  onTap: () {
                    Navigator.of(sheetCtx).pop();
                    _showLanguageSheet(context);
                  },
                ),
                _SettingsDivider(),
                _SettingsRow(
                  icon: Icons.mail_outline_rounded,
                  label: AppLocalizations.of(context)!.profileSendFeedbackLabel,
                  onTap: () {
                    Navigator.of(sheetCtx).pop();
                    _showFeedbackSheet(context);
                  },
                ),
                _SettingsDivider(),
                // Lets a creator leave a handle to be contacted.
                _SettingsRow(
                  icon: Icons.alternate_email,
                  label: AppLocalizations.of(context)!.profileCreatorRowLabel,
                  fontSize: 13,
                  onTap: () {
                    Navigator.of(sheetCtx).pop();
                    _showCreatorHandlesSheet(context);
                  },
                ),
                _SettingsDivider(),
                // Apple Guideline 5.1.1(v): account deletion must be
                // reachable from within the app. Icon + label render in
                // red (brand.error) to flag it as destructive; the row
                // background stays the normal settings-card surface.
                _SettingsRow(
                  icon: Icons.delete_outline_rounded,
                  label: AppLocalizations.of(context)!.profileDeleteAccountLabel,
                  destructive: true,
                  onTap: () {
                    Navigator.of(sheetCtx).pop();
                    _confirmAndDeleteAccount(context);
                  },
                ),
                // ── DEV-ONLY settings entries (Preview Paywall / PAYG
                // windows / Screenshot + Panel showcases) — commented
                // out 2026-05-24. They sit inside
                // DevOnly so they never showed in release anyway;
                // commenting also hides them in debug while testing via
                // `flutter run`. The 5 imports they need are commented
                // out at the top of the file. To restore: un-comment
                // this block and those imports together.
                /*
                // DevOnly: launches PaywallScreen in mock mode for
                // capturing the App Store Connect review screenshot.
                // Tree-shaken in release builds — invisible to real
                // users. Once ASC products are Approved + RC fetches
                // them, this entry becomes redundant (real paywall
                // works) and the entry can be deleted.
                DevOnly(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      _SettingsDivider(),
                      _SettingsRow(
                        icon: Icons.photo_camera_outlined,
                        label: 'Preview Paywall (dev — for ASC screenshot)',
                        onTap: () {
                          Navigator.of(sheetCtx).pop();
                          PaywallScreen.showMock(context);
                        },
                      ),
                      _SettingsDivider(),
                      // V1.0.1 PAYG: same pattern as Preview Paywall
                      // above. Two variants (daily / period cap) because
                      // ASC may want a screenshot per IAP review and the
                      // copy differs. Tile taps in mock mode are no-ops
                      // so this can't trigger an accidental purchase.
                      _SettingsRow(
                        icon: Icons.add_shopping_cart_outlined,
                        label: 'Preview PAYG window · daily cap (dev — ASC)',
                        onTap: () {
                          Navigator.of(sheetCtx).pop();
                          CreditPackFloatingWindow.showMock(
                            context,
                            reason: EntitlementReason.dailyCapHit,
                          );
                        },
                      ),
                      _SettingsDivider(),
                      _SettingsRow(
                        icon: Icons.add_shopping_cart_outlined,
                        label: 'Preview PAYG window · period cap (dev — ASC)',
                        onTap: () {
                          Navigator.of(sheetCtx).pop();
                          CreditPackFloatingWindow.showMock(
                            context,
                            reason: EntitlementReason.periodCapHit,
                          );
                        },
                      ),
                      _SettingsDivider(),
                      // Screenshot Showcase entry — opens a list of 10
                      // marketing-style App Store screenshot views.
                      // Run on the iPhone 14 Pro Max simulator, tap
                      // through each, Cmd+S captures. See
                      // lib/app/dev/screenshot_showcase.dart for
                      // architecture + slot definitions. Tree-shaken
                      // in release builds.
                      ScreenshotShowcaseEntry(
                        onBeforeNavigate: () =>
                            Navigator.of(sheetCtx).pop(),
                      ),
                      _SettingsDivider(),
                      // Panel Showcase — stacks the 5 FullLookScreen
                      // bottom panels (one per dimension→template
                      // mapping) so one pass can be screenshotted and sliced
                      // into per-template PNGs for the
                      // App Preview video builder. See
                      // lib/app/dev/panel_showcase.dart.
                      PanelShowcaseEntry(
                        onBeforeNavigate: () =>
                            Navigator.of(sheetCtx).pop(),
                      ),
                    ],
                  ),
                ),
                */
              ],
            ),
          ),
        ),
      ),
    );
  }

  /// Language switcher sheet. 3 options: System default (= no override,
  /// follow OS) / English / Español. Native language names ("English" /
  /// "Español") are intentionally NOT localized — iOS Settings does the
  /// same. After selecting, refreshes the archetype + look-bundle
  /// repositories so server-driven content (Channel B) re-fetches in
  /// the new locale immediately.
  void _showLanguageSheet(BuildContext context) {
    showModalBottomSheet(
      context: context,
      backgroundColor: Colors.transparent,
      builder: (sheetCtx) {
        final localeNotifier = LocaleScope.of(context);
        final current = localeNotifier.override;
        Future<void> pick(String? code) async {
          Navigator.of(sheetCtx).pop();
          await localeNotifier.setOverride(code);
          if (!context.mounted) return;
          // Re-fetch server-driven content so cached EN data doesn't
          // linger after the switch. Fire-and-forget — repos handle
          // their own error fallbacks.
          ArchetypeScope.of(context).refresh();
          LookBundleScope.of(context).refresh();
        }

        return SafeArea(
          top: false,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(
              AppSpace.lg,
              AppSpace.md,
              AppSpace.lg,
              AppSpace.lg,
            ),
            child: SolidCard(
              padding: EdgeInsets.zero,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Padding(
                    padding: const EdgeInsets.fromLTRB(
                      AppSpace.lg,
                      AppSpace.lg,
                      AppSpace.lg,
                      AppSpace.sm,
                    ),
                    child: Row(
                      children: [
                        Text(
                          AppLocalizations.of(context)!.languageEyebrow,
                          style: AppText.eyebrow(),
                        ),
                      ],
                    ),
                  ),
                  _LanguageRow(
                    label: AppLocalizations.of(context)!.languageSystemDefault,
                    selected: current == null,
                    onTap: () => pick(null),
                  ),
                  _SettingsDivider(),
                  // Native names — NOT localized by design (iOS Settings
                  // convention: a Spanish speaker sees "English" and
                  // "Español" so they recognize their target language).
                  _LanguageRow(
                    label: 'English',
                    selected: current == 'en',
                    onTap: () => pick('en'),
                  ),
                  _SettingsDivider(),
                  _LanguageRow(
                    label: 'Español',
                    selected: current == 'es',
                    onTap: () => pick('es'),
                  ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }

  /// Feedback hint sheet. Avoids `url_launcher` dep — just shows the
  /// support email so the user can copy-paste.
  void _showFeedbackSheet(BuildContext context) {
    showModalBottomSheet(
      context: context,
      backgroundColor: Colors.transparent,
      builder: (ctx) => SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(
            AppSpace.lg,
            AppSpace.md,
            AppSpace.lg,
            AppSpace.lg,
          ),
          child: SolidCard(
            padding: const EdgeInsets.all(AppSpace.xl),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  AppLocalizations.of(context)!.profileFeedbackEyebrow,
                  style: AppText.eyebrow(),
                ),
                const SizedBox(height: AppSpace.sm),
                Text(
                  AppLocalizations.of(context)!.profileFeedbackBody,
                  style: AppText.bodySoft(),
                ),
                const SizedBox(height: AppSpace.md),
                // Support email kept verbatim — brand contact info, not
                // user-facing prose. Translators leave as-is.
                GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTap: () {
                    Clipboard.setData(
                      const ClipboardData(text: 'customer@lumistudio.live'),
                    );
                    LumiNotifications.show(
                      context,
                      AppLocalizations.of(context)!.emailCopied,
                      icon: Icons.check_rounded,
                    );
                  },
                  child: Text(
                    'customer@lumistudio.live',
                    style: appText(
                      16,
                      FontWeight.w600,
                      color: brand.accentHi,
                      letterSpacing: 0.2,
                    ),
                  ),
                ),
                const SizedBox(height: AppSpace.lg),
                Align(
                  alignment: Alignment.centerRight,
                  child: TextButton(
                    onPressed: () => Navigator.of(ctx).pop(),
                    child: Text(
                      AppLocalizations.of(context)!.commonClose,
                      style: AppText.labelStrong().copyWith(
                        color: brand.inkSoft,
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  /// Opens the "Are you a creator?" sheet — an optional capture point
  /// for the user's Instagram / TikTok handles. A filled handle is the
  /// signal that a Lumi user is a content creator worth reaching out
  /// to (distribution, not profile display).
  void _showCreatorHandlesSheet(BuildContext context) {
    showModalBottomSheet(
      context: context,
      backgroundColor: Colors.transparent,
      isScrollControlled: true,
      builder: (_) => const _CreatorHandlesSheet(),
    );
  }

  /// Apple Guideline 5.1.1(v) account deletion. Confirms with a
  /// destructive dialog (the dialog body carries the forfeited-credits
  /// and separately-billed-subscription warnings), calls the backend,
  /// then swaps to a fresh anonymous identity and reboots the app so
  /// no data from the deleted account survives into the new session.
  Future<void> _confirmAndDeleteAccount(BuildContext context) async {
    final l10n = AppLocalizations.of(context)!;

    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        // Force the dialog to the exact settings-card white. Without
        // this, Material 3 paints an elevation surfaceTint from the
        // theme's primary (the vivid orange brand.accent), which gives
        // the dialog a warm "reddish" wash — visibly different from the
        // plain white SolidCard surfaces used everywhere else.
        backgroundColor: brand.card,
        surfaceTintColor: Colors.transparent,
        title: Text(l10n.deleteAccountDialogTitle),
        content: Text(l10n.deleteAccountDialogBody),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: Text(l10n.commonCancel),
          ),
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            style: TextButton.styleFrom(foregroundColor: brand.error),
            child: Text(l10n.deleteAccountDialogConfirm),
          ),
        ],
      ),
    );
    if (confirmed != true || !context.mounted) return;

    // Block the UI while the delete + identity-swap runs — also stops
    // a double-tap from firing a second DELETE.
    showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (_) => PopScope(
        canPop: false,
        child: Center(
          child: CircularProgressIndicator(color: brand.accent),
        ),
      ),
    );

    // 1. Server-side delete. On failure nothing was removed — dismiss
    //    the spinner, tell the user, leave them signed in to retry.
    try {
      await ProfileScope.of(context).deleteAccount();
    } catch (_) {
      if (!context.mounted) return;
      Navigator.of(context, rootNavigator: true).pop();
      LumiNotifications.show(
        context,
        l10n.deleteAccountFailed,
        icon: Icons.error_outline_rounded,
      );
      return;
    }

    // 2. Account is gone server-side. Swap to a fresh anonymous
    //    identity so the rebooted app boots clean. signInAnonymously
    //    is critical: main() does not re-run on a RestartWidget
    //    reboot, so without a valid session here the new _boot() and
    //    onboarding would have no JWT.
    try {
      final auth = Supabase.instance.client.auth;
      try {
        await auth.signOut();
      } catch (_) {
        // Local session of an already-deleted user — ignore.
      }
      await auth.signInAnonymously();
    } catch (_) {
      // Rare: account is gone but a new session could not be created
      // (offline). A manual relaunch recovers — main() signs in anon
      // on a null session.
      if (!context.mounted) return;
      Navigator.of(context, rootNavigator: true).pop();
      LumiNotifications.show(
        context,
        l10n.deleteAccountRestartHint,
        icon: Icons.check_rounded,
      );
      return;
    }

    // 3. Full reboot. The progress dialog and every store are torn
    //    down with the old tree; _boot() re-runs against the new
    //    identity and SplashScreen routes into onboarding.
    if (!context.mounted) return;
    RestartWidget.restart(context);
  }
}

// ── Identity block ─────────────────────────────────────────────────

/// Raw avatar + name + one descriptive line, on the cream backdrop.
/// **No card wrapper** — the identity moment IS the page hero, and
/// boxing it into a SolidCard made it read as just-another-section.
/// Stacked vertically, centred:
///
///   [ Avatar 88px, no card ]
///   Hello, {name}            ← Urbanist 14, soft
///   {Archetype Title}        ← Playfair italic accentHi 32pt
///
/// Falls back gracefully when the user has no archetype yet (e.g.
/// pre-quiz): name shows, the title slot collapses, and the empty
/// state copy slots in below via `_NoPersonaYet`.
class _IdentityBlock extends StatefulWidget {
  final String? displayName;
  final String? selfiePath;
  final PersonaResult? latest;
  const _IdentityBlock({
    required this.displayName,
    required this.selfiePath,
    required this.latest,
  });

  @override
  State<_IdentityBlock> createState() => _IdentityBlockState();
}

class _IdentityBlockState extends State<_IdentityBlock> {
  String? _signedUrl;
  String? _signedForPath;

  /// Bounded retry counter for [CachedNetworkImage] failures after a sign
  /// — guards against an infinite re-sign loop when the underlying
  /// storage object is genuinely missing (Lumi fallback wins after
  /// the cap). Reset whenever the source path changes.
  int _retryCount = 0;
  bool _signing = false;
  static const int _maxRetries = 2;

  /// True while a tap-to-change avatar upload is in flight — drives
  /// the spinner overlay and blocks a second tap.
  bool _savingAvatar = false;

  /// Pin the avatar bitmap in `PaintingBinding.imageCache` so the
  /// Wardrobe tab's thumbnail flood can't push it out under LRU
  /// pressure. Without this, swiping Profile → Wardrobe → Profile
  /// surfaces the Lumi fallback for a beat while the avatar re-
  /// decodes — exactly the "again disappeared" symptom users see.
  /// Pinning is refreshed every time `_signedUrl` changes; detached
  /// in [dispose].
  final PinnedImage _avatarPin = PinnedImage();

  /// Long-lived signed URL TTL — 24h. The original 3600s was the
  /// silent root cause of "avatar disappeared after a while": once an
  /// hour rolled over, the URL stopped resolving and [CachedNetworkImage]
  /// fell to `errorWidget`; with no `didChangeDependencies` change to
  /// trigger a re-sign, the failure stuck. Cold launches always re-
  /// sign anyway, so 24h is comfortably inside the safe window.
  static const int _signTtlSeconds = 60 * 60 * 24;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final path = widget.selfiePath;
    if (path == null || path.isEmpty) return;
    if (path == _signedForPath && _signedUrl != null) return;
    _signedForPath = path;
    _retryCount = 0;
    _fetchSignedUrl(path);
  }

  @override
  void didUpdateWidget(_IdentityBlock oldWidget) {
    super.didUpdateWidget(oldWidget);
    // The parent rebuilds us with a fresh selfiePath after the avatar
    // is changed (ProfileStore.save → ProfileScreen rebuilds). Re-sign
    // so the avatar reflects the new photo. No setState needed — a
    // build is already in flight, so the field writes feed straight
    // into it; _fetchSignedUrl's own setState lands when the URL
    // resolves.
    if (widget.selfiePath == oldWidget.selfiePath) return;
    final path = widget.selfiePath;
    if (path == null || path.isEmpty) {
      _signedUrl = null;
      _signedForPath = null;
    } else if (path != _signedForPath) {
      _signedForPath = path;
      _retryCount = 0;
      _fetchSignedUrl(path);
    }
  }

  /// Sign the user_uploads object and store the result. Failures are
  /// silent — falls back to the Lumi mascot avatar so the card still
  /// renders. The dev sentinel `dev/skipped.jpg` will always 404 here,
  /// which is fine: dev users see the mascot on Profile.
  Future<void> _fetchSignedUrl(String path) async {
    if (_signing) return;
    _signing = true;
    try {
      final url = await Supabase.instance.client.storage
          .from('user_uploads')
          .createSignedUrl(path, _signTtlSeconds);
      if (!mounted || _signedForPath != path) return;
      setState(() => _signedUrl = url);
      // Re-pin against the freshly-signed URL. PaintingBinding's
      // imageCache keys by URL, so a re-signed token is a new entry
      // — the previous pin auto-detaches inside `pin()`.
      _avatarPin.pin(url);
    } catch (e) {
      debugPrint('Profile selfie sign failed for $path: $e');
    } finally {
      _signing = false;
    }
  }

  @override
  void dispose() {
    _avatarPin.unpin();
    super.dispose();
  }

  /// Called from `_Avatar`'s `errorWidget` when the signed URL fails to
  /// resolve (transient network blip, cached failure from a previously
  /// expired URL). Issues a fresh sign so the next paint hits a new
  /// URL — a re-signed token is what gets us past the cached-failure
  /// entry. Capped at [_maxRetries] so a missing storage object can't
  /// ping-pong forever.
  void _onAvatarLoadFailed() {
    final path = widget.selfiePath;
    if (path == null || path.isEmpty) return;
    if (_retryCount >= _maxRetries) return;
    _retryCount++;
    _fetchSignedUrl(path);
  }

  /// Tap-to-change the Profile avatar. Picks a new selfie (camera /
  /// library), validates it has a face — the avatar doubles as the
  /// generation reference selfie — uploads it, then saves it as the
  /// profile selfie. ProfileStore.save notifies, the parent rebuilds,
  /// and didUpdateWidget re-signs the new photo.
  Future<void> _changeAvatar() async {
    if (_savingAvatar) return;
    final l10n = AppLocalizations.of(context)!;
    final file = await SelfiePicker.pick(context);
    if (file == null || !mounted) return;
    // The avatar doubles as the generation reference selfie, so it
    // has to be a real face.
    final hasFace = await FaceDetectionService.hasFace(file.path);
    if (!mounted) return;
    if (!hasFace) {
      LumiNotifications.show(
        context,
        l10n.selfieErrorNoFaceDetected,
        icon: Icons.error_outline_rounded,
      );
      return;
    }
    setState(() => _savingAvatar = true);
    try {
      final path = await uploadSelfieToSupabase(file, prefix: 'avatar');
      if (!mounted) return;
      await ProfileScope.of(context).save(onboardingSelfiePath: path);
    } catch (e) {
      debugPrint('avatar change failed: $e');
      if (mounted) {
        LumiNotifications.show(
          context,
          l10n.selfieErrorUploadFailed,
          icon: Icons.error_outline_rounded,
        );
      }
    } finally {
      if (mounted) setState(() => _savingAvatar = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final name = (widget.displayName != null && widget.displayName!.isNotEmpty)
        ? widget.displayName!
        : l10n.homeNameFallback;
    final bundle = widget.latest != null
        ? ArchetypeScope.of(context).bundle(widget.latest!.archetypeId)
        : null;
    final archetypeTitle = bundle?.title ?? '—';

    // V1.0.1: surface subscription status + PAYG credit balance under
    // the persona block. EntitlementScope already exists higher in the
    // tree (MainShell). isPro covers both RC SDK and backend reason
    // mirrors; creditBalance is 0 by default so the balance line just
    // collapses out of the layout for users who never bought PAYG.
    final entitlement = EntitlementScope.of(context);
    final isPro = entitlement.isPro;
    final creditBalance = entitlement.creditBalance;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.center,
      children: [
        SizedBox(
          width: 88,
          height: 88,
          child: Stack(
            children: [
              GestureDetector(
                onTap: _savingAvatar ? null : _changeAvatar,
                behavior: HitTestBehavior.opaque,
                child: _Avatar(
                  signedUrl: _signedUrl,
                  onLoadFailed: _onAvatarLoadFailed,
                ),
              ),
              // Camera badge — signals the avatar is tappable to swap
              // the photo (standard "change profile picture" affordance).
              Positioned(
                right: 2,
                bottom: 2,
                child: Container(
                  width: 26,
                  height: 26,
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    color: brand.accentHi,
                    shape: BoxShape.circle,
                    border: Border.all(color: brand.card, width: 2),
                  ),
                  child: const Icon(
                    Icons.camera_alt_rounded,
                    size: 13,
                    color: Colors.white,
                  ),
                ),
              ),
              // Upload-in-flight overlay.
              if (_savingAvatar)
                const Positioned.fill(
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      color: Color(0x66000000),
                    ),
                    child: Center(
                      child: SizedBox(
                        width: 22,
                        height: 22,
                        child: CircularProgressIndicator(
                          strokeWidth: 2.5,
                          color: Colors.white,
                        ),
                      ),
                    ),
                  ),
                ),
            ],
          ),
        ),
        const SizedBox(height: AppSpace.md),
        Text(
          l10n.profileHelloName(name),
          style: AppText.bodySoft().copyWith(
            fontSize: 14,
            color: brand.inkSoft,
            letterSpacing: 0.2,
          ),
        ),
        // Lumi Queen membership badge — only for active subscribers.
        // Sits between the "Hello, name" greeting and the credit /
        // identity stack so the membership status feels like part of
        // the user's identity card.
        if (isPro) ...[
          const SizedBox(height: AppSpace.xs),
          _LumiQueenBadge(label: l10n.profileLumiQueenBadge),
        ],
        // Credit balance — only renders when user has PAYG credits.
        // Sits directly under the Lumi Queen pill and ABOVE the
        // persona title (2026-05-17): the membership + credit
        // info stack reads as one "account status" cluster, then
        // the persona title is the visual hero below.
        if (creditBalance > 0) ...[
          const SizedBox(height: AppSpace.xs),
          Text(
            l10n.profileCreditBalance(creditBalance),
            style: AppText.label().copyWith(
              color: brand.inkSoft,
              fontSize: 13,
              letterSpacing: 0.2,
            ),
          ),
        ],
        const SizedBox(height: AppSpace.xs),
        // The "one line" identity moment — archetype title in
        // Playfair italic, with ink color so it reads as identity text
        // rather than an orange accent label.
        FittedBox(
          fit: BoxFit.scaleDown,
          child: Text(
            archetypeTitle,
            maxLines: 1,
            softWrap: false,
            textAlign: TextAlign.center,
            style: appText(
              32,
              FontWeight.w900,
              fontFamily: fontPlayfair,
              color: brand.ink,
              height: 1.05,
              letterSpacing: -0.4,
              fontStyle: FontStyle.italic,
            ),
          ),
        ),
      ],
    );
  }
}

/// V1.0.1 Profile screen: small apricot-tinted pill rendered below
/// the user's greeting to surface "Lumi Queen" membership status.
/// Only mounted when EntitlementScope says isPro. Crown icon matches
/// the paywall's branding glyph; copy comes from ARB so localization
/// works (the brand wordmark "Lumi Queen" is intentionally NOT
/// translated — kept English even in es locale, same policy as
/// paywallLumiQueenLabel).
class _LumiQueenBadge extends StatelessWidget {
  final String label;
  const _LumiQueenBadge({required this.label});

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
      decoration: BoxDecoration(
        color: brand.accentHi.withValues(alpha: 0.12),
        border: Border.all(
          color: brand.accentHi.withValues(alpha: 0.5),
          width: 1,
        ),
        borderRadius: BorderRadius.circular(AppRadius.pill),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          CrownIcon(size: 12, color: brand.accent),
          const SizedBox(width: 5),
          Text(
            label,
            style: AppText.labelStrong().copyWith(
              color: brand.accent,
              fontSize: 11,
              letterSpacing: 0.5,
              height: 1.0,
            ),
          ),
        ],
      ),
    );
  }
}

class _Avatar extends StatelessWidget {
  final String? signedUrl;
  final VoidCallback? onLoadFailed;
  const _Avatar({required this.signedUrl, this.onLoadFailed});

  /// Mascot shown when there's no real selfie (user skipped the
  /// onboarding capture) or a photo URL fails to load. Bare Lumi face:
  /// no stardust halo, no ring. The face is round and carries its own
  /// soft shadow, so it stands on its own without a frame.
  static const Widget _fallback = Center(
    child: Lumi(
      size: 88,
      mascotSize: 88,
      tilt: 0,
      lockGaze: true,
      blinkSpeed: 1.0,
      showHalo: false,
    ),
  );

  @override
  Widget build(BuildContext context) {
    // Empty avatar — user skipped the onboarding selfie. Just the bare
    // mascot face: NO framing circle and NO stardust. The bordered
    // container below exists to crop a real photo; stacked around the
    // mascot's own round face (plus its stardust ring) it read as a
    // cluttered double ring.
    if (signedUrl == null) {
      return const SizedBox(width: 88, height: 88, child: _fallback);
    }

    // Real photo — framed circular avatar.
    return Container(
      width: 88,
      height: 88,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        color: brand.bg1,
        border: Border.all(
          color: brand.accent.withValues(alpha: 0.4),
          width: 1.4,
        ),
        boxShadow: [
          BoxShadow(
            color: brand.accent.withValues(alpha: 0.18),
            blurRadius: 14,
            offset: const Offset(0, 6),
          ),
        ],
      ),
      clipBehavior: Clip.antiAlias,
      child: CachedNetworkImage(
        imageUrl: signedUrl!,
        fit: BoxFit.cover,
        fadeInDuration: Duration.zero,
        placeholder: (_, _) => const SizedBox.expand(),
        errorWidget: (_, _, _) {
          // Defer past the build phase — calling back into the parent's
          // setState directly inside errorWidget would schedule a
          // rebuild during build. The post-frame callback fires after
          // this paint settles.
          final cb = onLoadFailed;
          if (cb != null) {
            WidgetsBinding.instance.addPostFrameCallback((_) => cb());
          }
          return _fallback;
        },
      ),
    );
  }
}

// ── About You ─────────────────────────────────────────────────────

/// Archetype's `aboutYou` paragraph, fully rendered. Wrapped in a
/// FrostedCard so the surface matches the DimensionRings card right
/// above — same blur, same hairline border, same tone — and the
/// two read as one continuous identity panel.
///
/// No "Read more" / "Show less" toggle: the text is short enough
/// (≤ 200 chars) that truncation gains nothing and the expander
/// just adds friction.
class _AboutYouCard extends StatelessWidget {
  final String archetypeId;
  const _AboutYouCard({required this.archetypeId});

  @override
  Widget build(BuildContext context) {
    final about =
        ArchetypeScope.of(context).bundle(archetypeId)?.aboutYou ?? '';
    if (about.isEmpty) return const SizedBox.shrink();
    return FrostedCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            AppLocalizations.of(context)!.resultAboutYouEyebrow,
            style: AppText.eyebrow(),
          ),
          const SizedBox(height: AppSpace.sm),
          Text(
            about,
            style: appText(
              14,
              FontWeight.w400,
              fontFamily: fontLora,
              color: brand.ink,
              height: 1.55,
              fontStyle: FontStyle.italic,
            ),
          ),
        ],
      ),
    );
  }
}

// ── Empty state (no quiz yet) ─────────────────────────────────────

class _NoPersonaYet extends StatelessWidget {
  @override
  Widget build(BuildContext context) {
    return FrostedCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            AppLocalizations.of(context)!.homeEmptyPersonaEyebrow,
            style: AppText.eyebrow(),
          ),
          const SizedBox(height: AppSpace.sm),
          Text(
            AppLocalizations.of(context)!.profileNoPersonaBody,
            style: AppText.bodySoft(),
          ),
        ],
      ),
    );
  }
}

// ── Settings rows (used inside the bottom-sheet) ──────────────────

class _SettingsRow extends StatelessWidget {
  final IconData icon;
  final String label;
  final VoidCallback onTap;

  /// Label font size — defaults to 14; the "For creators" row uses a
  /// slightly smaller size.
  final double fontSize;

  /// Destructive rows (Delete account) render the icon + label in
  /// `brand.error`. Only the icon + text are tinted — the row
  /// background is untouched, identical to every other settings row.
  final bool destructive;

  const _SettingsRow({
    required this.icon,
    required this.label,
    required this.onTap,
    this.fontSize = 14,
    this.destructive = false,
  });

  @override
  Widget build(BuildContext context) {
    final iconColor = destructive ? brand.error : brand.inkSoft;
    final labelColor = destructive ? brand.error : brand.ink;
    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(AppRadius.md),
        child: Padding(
          padding: const EdgeInsets.symmetric(
            horizontal: AppSpace.lg,
            vertical: AppSpace.md,
          ),
          child: Row(
            children: [
              Icon(icon, size: 20, color: iconColor),
              const SizedBox(width: AppSpace.md),
              Expanded(
                child: Text(
                  label,
                  style: appText(
                    fontSize,
                    FontWeight.w500,
                    color: labelColor,
                  ),
                ),
              ),
              Icon(Icons.chevron_right_rounded, size: 18, color: brand.inkSoft),
            ],
          ),
        ),
      ),
    );
  }
}

/// Language-picker row: label + optional check mark for the currently
/// selected language. Visually mirrors [_SettingsRow] (same Material +
/// InkWell + padding) but renders a checkmark trailing instead of the
/// chevron, so the user sees their current choice at a glance.
class _LanguageRow extends StatelessWidget {
  final String label;
  final bool selected;
  final VoidCallback onTap;
  const _LanguageRow({
    required this.label,
    required this.selected,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(AppRadius.md),
        child: Padding(
          padding: const EdgeInsets.symmetric(
            horizontal: AppSpace.lg,
            vertical: AppSpace.md,
          ),
          child: Row(
            children: [
              Expanded(
                child: Text(
                  label,
                  style: appText(
                    14,
                    FontWeight.w500,
                    color: brand.ink,
                  ),
                ),
              ),
              if (selected)
                Icon(Icons.check_rounded, size: 20, color: brand.accent),
            ],
          ),
        ),
      ),
    );
  }
}

class _SettingsDivider extends StatelessWidget {
  const _SettingsDivider();

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: AppSpace.lg),
      child: Container(height: 0.5, color: brand.ink.withValues(alpha: 0.08)),
    );
  }
}

/// Bottom sheet for capturing the user's creator identity — which
/// platform they create on plus their handle. Opened from the Settings
/// "Are you a creator?" row. Pre-fills from the server on open; the
/// primary CTA saves the (platform, handle) pair.
///
/// Platform selection is a row of animated chips (TikTok / Instagram /
/// YouTube / Other). Picking "Other" reveals a free-text field so the
/// user can name any platform. The Save CTA stays disabled until the
/// entry is valid.
///
/// Fail-soft: if the pre-fill GET fails (offline, or the backend
/// endpoint not yet deployed) the sheet still opens with defaults, so
/// the UI is fully testable independently of the backend.
class _CreatorHandlesSheet extends StatefulWidget {
  const _CreatorHandlesSheet();

  @override
  State<_CreatorHandlesSheet> createState() => _CreatorHandlesSheetState();
}

class _CreatorHandlesSheetState extends State<_CreatorHandlesSheet> {
  /// The three first-class platforms. Keys are what gets stored in
  /// users.social_platform; display names are brand names (not
  /// localized). "Other" is handled separately via [_otherKey].
  static const Map<String, String> _knownPlatforms = {
    'tiktok': 'TikTok',
    'instagram': 'Instagram',
    'youtube': 'YouTube',
  };
  static const String _otherKey = 'other';

  final _handle = TextEditingController();
  final _customPlatform = TextEditingController();

  /// The selected chip: a key from [_knownPlatforms], or [_otherKey].
  /// Defaults to TikTok — most LATAM beauty creators are TikTok-first.
  String _selected = 'tiktok';
  bool _loading = true;
  bool _saving = false;
  bool _didLoad = false;

  @override
  void initState() {
    super.initState();
    // Rebuild on every keystroke so the Save CTA enables/disables live.
    _handle.addListener(_onFieldChanged);
    _customPlatform.addListener(_onFieldChanged);
  }

  void _onFieldChanged() {
    if (mounted) setState(() {});
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // ProfileScope.of() is unsafe in initState; didChangeDependencies
    // is the first place inherited widgets are reachable.
    if (!_didLoad) {
      _didLoad = true;
      _load();
    }
  }

  Future<void> _load() async {
    try {
      final saved = await ProfileScope.of(context).loadCreatorHandle();
      if (!mounted) return;
      setState(() {
        if (saved.handle != null) _handle.text = saved.handle!;
        final p = saved.platform;
        if (p != null && _knownPlatforms.containsKey(p)) {
          _selected = p;
        } else if (p != null && p.isNotEmpty) {
          // A custom platform from a previous save → reopen on "Other".
          _selected = _otherKey;
          _customPlatform.text = p;
        }
        _loading = false;
      });
    } catch (_) {
      // Fail-soft: open with the default platform + empty handle.
      if (!mounted) return;
      setState(() => _loading = false);
    }
  }

  /// The platform string to persist: the chip key, or the typed custom
  /// platform when "Other" is selected.
  String get _resolvedPlatform =>
      _selected == _otherKey ? _customPlatform.text.trim() : _selected;

  /// Save is allowed only once the entry is complete: a handle, and —
  /// when "Other" is picked — a platform name to go with it.
  bool get _canSave {
    if (_loading || _saving) return false;
    if (_handle.text.trim().isEmpty) return false;
    if (_selected == _otherKey && _customPlatform.text.trim().isEmpty) {
      return false;
    }
    return true;
  }

  Future<void> _save() async {
    final l10n = AppLocalizations.of(context)!;
    setState(() => _saving = true);
    try {
      await ProfileScope.of(context).saveCreatorHandle(
        platform: _resolvedPlatform,
        handle: _handle.text.trim(),
      );
      if (!mounted) return;
      // Show the toast before popping — it lives in the app-level
      // banner, so it survives the sheet closing.
      LumiNotifications.show(
        context,
        l10n.creatorHandlesSaved,
        icon: Icons.check_rounded,
      );
      Navigator.of(context).pop();
    } catch (_) {
      if (!mounted) return;
      setState(() => _saving = false);
      LumiNotifications.show(
        context,
        l10n.creatorHandlesSaveFailed,
        icon: Icons.error_outline_rounded,
      );
    }
  }

  @override
  void dispose() {
    _handle.removeListener(_onFieldChanged);
    _customPlatform.removeListener(_onFieldChanged);
    _handle.dispose();
    _customPlatform.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final isOther = _selected == _otherKey;
    return SafeArea(
      top: false,
      child: Padding(
        padding: EdgeInsets.fromLTRB(
          AppSpace.lg,
          AppSpace.md,
          AppSpace.lg,
          AppSpace.lg + MediaQuery.of(context).viewInsets.bottom,
        ),
        child: SolidCard(
          padding: const EdgeInsets.all(AppSpace.xl),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(l10n.creatorSheetEyebrow, style: AppText.eyebrow()),
              const SizedBox(height: AppSpace.sm),
              // Body copy: black + light weight (2026-05-24).
              Text(
                l10n.creatorSheetBody,
                style: appText(
                  17,
                  FontWeight.w300,
                  color: brand.ink,
                  height: 1.45,
                ),
              ),
              const SizedBox(height: AppSpace.lg),
              // Platform picker — animated chips, all options visible
              // at once. No menu, no overlay.
              Wrap(
                spacing: AppSpace.sm,
                runSpacing: AppSpace.sm,
                children: [
                  for (final entry in _knownPlatforms.entries)
                    _PlatformChip(
                      label: entry.value,
                      selected: _selected == entry.key,
                      enabled: !_loading,
                      onTap: () => setState(() => _selected = entry.key),
                    ),
                  _PlatformChip(
                    label: l10n.creatorPlatformOther,
                    selected: isOther,
                    enabled: !_loading,
                    onTap: () => setState(() => _selected = _otherKey),
                  ),
                ],
              ),
              const SizedBox(height: AppSpace.md),
              // "Other" reveals a free-text platform field. AnimatedSize
              // makes the reveal smooth instead of a hard pop.
              AnimatedSize(
                duration: const Duration(milliseconds: 200),
                curve: Curves.easeOut,
                alignment: Alignment.topCenter,
                child: isOther
                    ? Padding(
                        padding: const EdgeInsets.only(bottom: AppSpace.md),
                        child: _SheetTextField(
                          controller: _customPlatform,
                          hint: l10n.creatorPlatformHint,
                          enabled: !_loading,
                          maxLength: 30,
                        ),
                      )
                    : const SizedBox(width: double.infinity),
              ),
              _SheetTextField(
                controller: _handle,
                hint: l10n.creatorSheetHandleHint,
                enabled: !_loading,
                prefixText: '@',
              ),
              const SizedBox(height: AppSpace.lg),
              PillButton(
                label: l10n.commonSave,
                onPressed: _canSave ? _save : null,
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// A single platform option in [_CreatorHandlesSheet]'s picker — a pill
/// that animates its fill + text colour on selection, so switching
/// platforms feels immediate instead of opening a menu.
class _PlatformChip extends StatelessWidget {
  final String label;
  final bool selected;
  final bool enabled;
  final VoidCallback onTap;

  const _PlatformChip({
    required this.label,
    required this.selected,
    required this.enabled,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: enabled ? onTap : null,
      behavior: HitTestBehavior.opaque,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 160),
        curve: Curves.easeOut,
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 9),
        decoration: BoxDecoration(
          color: selected
              ? brand.accentHi
              : brand.ink.withValues(alpha: 0.05),
          borderRadius: BorderRadius.circular(AppRadius.pill),
          // Border is always present; only its colour animates, so the
          // chip never changes size between states.
          border: Border.all(
            color: selected
                ? Colors.transparent
                : brand.ink.withValues(alpha: 0.08),
          ),
        ),
        child: AnimatedDefaultTextStyle(
          duration: const Duration(milliseconds: 160),
          style: appText(
            13,
            FontWeight.w600,
            color: selected ? Colors.white : brand.inkSoft,
          ),
          child: Text(label),
        ),
      ),
    );
  }
}

/// A filled, rounded text field for [_CreatorHandlesSheet]. Used for
/// both the handle (with an "@" prefix) and the "Other" platform name
/// (no prefix).
class _SheetTextField extends StatelessWidget {
  final TextEditingController controller;
  final String hint;
  final bool enabled;
  final String? prefixText;
  final int maxLength;

  const _SheetTextField({
    required this.controller,
    required this.hint,
    required this.enabled,
    this.prefixText,
    this.maxLength = 50,
  });

  @override
  Widget build(BuildContext context) {
    OutlineInputBorder borderless() => OutlineInputBorder(
          borderRadius: BorderRadius.circular(AppRadius.md),
          borderSide: BorderSide.none,
        );
    return TextField(
      controller: controller,
      enabled: enabled,
      autocorrect: false,
      enableSuggestions: false,
      maxLength: maxLength,
      cursorColor: brand.accentHi,
      style: appText(15, FontWeight.w600, color: brand.ink),
      decoration: InputDecoration(
        counterText: '',
        isDense: true,
        prefixText: prefixText,
        prefixStyle: appText(15, FontWeight.w600, color: brand.inkSoft),
        hintText: hint,
        hintStyle: appText(
          15,
          FontWeight.w400,
          color: brand.inkSoft.withValues(alpha: 0.6),
        ),
        contentPadding: const EdgeInsets.symmetric(
          horizontal: AppSpace.md,
          vertical: 14,
        ),
        filled: true,
        fillColor: brand.ink.withValues(alpha: 0.04),
        border: borderless(),
        enabledBorder: borderless(),
        // Match enabled so the brief pre-fill loading state is
        // visually identical to the idle field (no border flash).
        disabledBorder: borderless(),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(AppRadius.md),
          borderSide: BorderSide(
            color: brand.accentHi.withValues(alpha: 0.55),
            width: 1.5,
          ),
        ),
      ),
    );
  }
}

// _CreationsSection / _CreationThumb / _CreationViewer were lifted
// to `lib/app/screens/wardrobe_screen.dart` on 2026-04-28. Profile
// no longer renders the user's generation history — the Wardrobe
// tab owns that now (2-col grid + same bottom-sheet viewer).

// ── Personas Explorer ─────────────────────────────────────────────

/// Horizontal-scrolling strip of all 8 PSR archetypes. Lives below
/// About You on the Profile tab. The user's own archetype is hoisted
/// to position 0; the remaining 7 are discovery surface. Each card
/// uses the archetype's primary look as a thumbnail, then opens a
/// bottom-sheet with archetype copy + signature looks.
class _PersonasExplorer extends StatelessWidget {
  final String yourArchetypeId;
  const _PersonasExplorer({required this.yourArchetypeId});

  @override
  Widget build(BuildContext context) {
    final repo = ArchetypeScope.of(context);
    final all = repo.all;
    if (all.isEmpty) return const SizedBox.shrink();

    final list = all.toList();
    final yours = list.where((b) => b.id == yourArchetypeId).toList();
    final others = list.where((b) => b.id != yourArchetypeId).toList();
    final ordered = [...yours, ...others];

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(
            AppSpace.xl,
            AppSpace.lg,
            AppSpace.xl,
            AppSpace.sm,
          ),
          child: Text(
            AppLocalizations.of(context)!.profileBeautyPersonasEyebrow,
            style: AppText.eyebrow(),
          ),
        ),
        SizedBox(
          height: 232,
          child: ListView.separated(
            scrollDirection: Axis.horizontal,
            physics: const BouncingScrollPhysics(),
            padding: const EdgeInsets.symmetric(horizontal: AppSpace.xl),
            itemCount: ordered.length,
            separatorBuilder: (_, _) => const SizedBox(width: AppSpace.sm),
            itemBuilder: (context, i) => _PersonaCard(
              bundle: ordered[i],
              isYou: ordered[i].id == yourArchetypeId,
            ),
          ),
        ),
      ],
    );
  }
}

class _PersonaCard extends StatelessWidget {
  final ArchetypeBundle bundle;
  final bool isYou;
  const _PersonaCard({required this.bundle, required this.isYou});

  @override
  Widget build(BuildContext context) {
    final look = LookBundleScope.of(context).primaryBundleFor(bundle.id);

    return GestureDetector(
      onTap: () => _openDetail(context),
      behavior: HitTestBehavior.opaque,
      child: SizedBox(
        width: 176,
        child: Container(
          decoration: BoxDecoration(
            color: Colors.white.withValues(alpha: 0.86),
            borderRadius: BorderRadius.circular(AppRadius.md),
            border: Border.all(
              color: Colors.white.withValues(alpha: 0.7),
              width: 0.8,
            ),
            boxShadow: [
              BoxShadow(
                color: brand.ink.withValues(alpha: 0.08),
                blurRadius: 18,
                offset: const Offset(0, 8),
              ),
            ],
          ),
          clipBehavior: Clip.antiAlias,
          child: Stack(
            fit: StackFit.expand,
            children: [
              if (look != null)
                SmartLookImage(
                  look.imageAsset,
                  fit: BoxFit.cover,
                  alignment: Alignment.center,
                )
              else
                DecoratedBox(
                  decoration: BoxDecoration(
                    gradient: LinearGradient(
                      begin: Alignment.topLeft,
                      end: Alignment.bottomRight,
                      colors: [brand.accentHi, brand.accent],
                    ),
                  ),
                ),
              const Positioned.fill(
                child: IgnorePointer(
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      gradient: LinearGradient(
                        begin: Alignment.topCenter,
                        end: Alignment.bottomCenter,
                        stops: [0.58, 1],
                        colors: [Color(0x00000000), Color(0x55000000)],
                      ),
                    ),
                  ),
                ),
              ),
              if (isYou)
                Positioned(
                  top: AppSpace.sm,
                  right: AppSpace.sm,
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      gradient: LinearGradient(
                        colors: [brand.accentHi, brand.accent],
                      ),
                      borderRadius: BorderRadius.circular(AppRadius.pill),
                      boxShadow: [
                        BoxShadow(
                          color: brand.accent.withValues(alpha: 0.28),
                          blurRadius: 10,
                          offset: const Offset(0, 4),
                        ),
                      ],
                    ),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: AppSpace.sm,
                        vertical: AppSpace.xxs,
                      ),
                      child: Text(
                        AppLocalizations.of(context)!.profileYouBadge,
                        style: AppText.eyebrow().copyWith(
                          color: Colors.white,
                          fontSize: 9,
                          letterSpacing: 1.1,
                        ),
                      ),
                    ),
                  ),
                ),
              Positioned(
                left: 0,
                right: 0,
                bottom: 0,
                height: 68,
                child: ClipRect(
                  child: BackdropFilter(
                    filter: ImageFilter.blur(sigmaX: 18, sigmaY: 18),
                    child: DecoratedBox(
                      decoration: BoxDecoration(
                        color: Colors.white.withValues(alpha: 0.38),
                        border: Border(
                          top: BorderSide(
                            color: Colors.white.withValues(alpha: 0.42),
                            width: 0.6,
                          ),
                        ),
                      ),
                      child: Padding(
                        padding: const EdgeInsets.fromLTRB(
                          AppSpace.md,
                          AppSpace.xs,
                          AppSpace.md,
                          AppSpace.xs,
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            Text(
                              bundle.title,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: appText(
                                17,
                                FontWeight.w900,
                                fontFamily: fontPlayfair,
                                color: brand.ink,
                                height: 1.05,
                                letterSpacing: -0.3,
                                fontStyle: FontStyle.italic,
                              ),
                            ),
                            const SizedBox(height: AppSpace.xxs),
                            Text(
                              bundle.subtitle,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: AppText.label().copyWith(
                                color: brand.ink.withValues(alpha: 0.72),
                                height: 1.2,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  void _openDetail(BuildContext context) {
    showModalBottomSheet(
      context: context,
      backgroundColor: Colors.transparent,
      isScrollControlled: true,
      builder: (_) => _PersonaDetailSheet(bundle: bundle, isYou: isYou),
    );
  }
}

class _PersonaDetailSheet extends StatelessWidget {
  final ArchetypeBundle bundle;
  final bool isYou;
  const _PersonaDetailSheet({required this.bundle, required this.isYou});

  @override
  Widget build(BuildContext context) {
    final lookRepo = LookBundleScope.of(context);
    final looks = lookRepo.bundlesForArchetype(bundle.id);
    return DraggableScrollableSheet(
      initialChildSize: 0.92,
      minChildSize: 0.4,
      maxChildSize: 0.92,
      expand: false,
      builder: (sheetCtx, controller) => SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.all(AppSpace.lg),
          child: SolidCard(
            padding: EdgeInsets.zero,
            child: ListView(
              controller: controller,
              padding: const EdgeInsets.all(AppSpace.xl),
              children: [
                if (isYou)
                  Padding(
                    padding: const EdgeInsets.only(bottom: AppSpace.xs),
                    child: Text(
                      AppLocalizations.of(context)!.profileYouAreEyebrow,
                      style: AppText.eyebrow().copyWith(
                        color: brand.accentHi,
                        fontSize: 10,
                        letterSpacing: 1.6,
                      ),
                    ),
                  ),
                Text(
                  bundle.title,
                  style: appText(
                    32,
                    FontWeight.w900,
                    fontFamily: fontPlayfair,
                    color: brand.ink,
                    height: 1.05,
                    letterSpacing: -0.4,
                    fontStyle: FontStyle.italic,
                  ),
                ),
                const SizedBox(height: AppSpace.xs),
                Text(
                  bundle.subtitle,
                  style: AppText.bodySoft().copyWith(
                    fontSize: 14,
                    fontStyle: FontStyle.italic,
                  ),
                ),
                const SizedBox(height: AppSpace.lg),
                Text(
                  bundle.aboutYou,
                  style: appText(
                    14,
                    FontWeight.w400,
                    fontFamily: fontLora,
                    color: brand.ink,
                    height: 1.55,
                    fontStyle: FontStyle.italic,
                  ),
                ),
                if (looks.isNotEmpty) ...[
                  const SizedBox(height: AppSpace.xl),
                  Text(
                    AppLocalizations.of(
                      context,
                    )!.profileSignatureLooks(looks.length),
                    style: AppText.eyebrow().copyWith(color: brand.accentHi),
                  ),
                  const SizedBox(height: AppSpace.sm),
                  _PersonaLookCarousel(looks: looks),
                ],
                const SizedBox(height: AppSpace.lg),
                Align(
                  alignment: Alignment.centerRight,
                  child: TextButton(
                    onPressed: () => Navigator.of(sheetCtx).pop(),
                    child: Text(
                      AppLocalizations.of(context)!.commonClose,
                      style: AppText.labelStrong().copyWith(
                        color: brand.inkSoft,
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _PersonaLookCarousel extends StatefulWidget {
  final List<LookBundle> looks;
  const _PersonaLookCarousel({required this.looks});

  @override
  State<_PersonaLookCarousel> createState() => _PersonaLookCarouselState();
}

class _PersonaLookCarouselState extends State<_PersonaLookCarousel> {
  late final PageController _controller;
  int _index = 0;

  @override
  void initState() {
    super.initState();
    _controller = PageController();
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      children: [
        AspectRatio(
          aspectRatio: 0.78,
          child: PageView.builder(
            controller: _controller,
            physics: const BouncingScrollPhysics(),
            itemCount: widget.looks.length,
            onPageChanged: (i) => setState(() => _index = i),
            itemBuilder: (context, i) =>
                _PersonaLookTile(look: widget.looks[i]),
          ),
        ),
        if (widget.looks.length > 1) ...[
          const SizedBox(height: AppSpace.sm),
          PageDots(count: widget.looks.length, index: _index),
        ],
      ],
    );
  }
}

class _PersonaLookTile extends StatelessWidget {
  final LookBundle look;
  const _PersonaLookTile({required this.look});

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: () {
        // Do NOT pop the persona bottom-sheet before calling open().
        //
        // Previous version (2026-05-04 → 2026-05-17): popped first,
        // then called TryOnSelfieScreen.open(context, ...). The pop
        // detached the sheet's BuildContext → inside open() the
        // `if (!context.mounted) return;` guard tripped AFTER the
        // 800ms entitlement.refresh() await → cap-hit handling,
        // paywall routing, and CreditPackFloatingWindow never fired
        // from this tap surface. Other tap surfaces (Home, Gallery)
        // worked because they didn't pop anything before calling
        // open(). Caught 2026-05-17: hit cap, tapped persona
        // template, nothing happened.
        //
        // Fix: just don't pop the sheet. open() does its own routing
        // (TryOn push / PaywallScreen / CreditPackFloatingWindow).
        // The sheet stays visible underneath; for full-screen routes
        // (TryOn, Paywall) the new screen covers it cleanly; for the
        // dialog (floating window), the dialog scrim dims it which
        // reads as "the sheet is paused behind this question." When
        // the user dismisses the dialog or backs out of TryOn, the
        // sheet is still there. User closes it manually with the
        // sheet's own drag handle / outside-tap.
        TryOnSelfieScreen.open(context, templateId: look.id);
      },
      behavior: HitTestBehavior.opaque,
      child: ClipRRect(
        borderRadius: BorderRadius.circular(AppRadius.md),
        child: AspectRatio(
          aspectRatio: 0.78,
          child: Stack(
            fit: StackFit.expand,
            children: [
              SmartLookImage(
                look.imageAsset,
                fit: BoxFit.cover,
                alignment: const Alignment(0, -0.55),
              ),
              const Positioned.fill(
                child: IgnorePointer(
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      gradient: LinearGradient(
                        begin: Alignment.topCenter,
                        end: Alignment.bottomCenter,
                        stops: [0.55, 1.0],
                        colors: [Color(0x00000000), Color(0x88000000)],
                      ),
                    ),
                  ),
                ),
              ),
              Positioned(
                left: AppSpace.sm,
                right: AppSpace.sm,
                bottom: AppSpace.sm,
                child: Text(
                  look.title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: appText(
                    16,
                    FontWeight.w900,
                    fontFamily: fontPlayfair,
                    color: Colors.white,
                    letterSpacing: -0.2,
                    fontStyle: FontStyle.italic,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
