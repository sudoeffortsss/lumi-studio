import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show Clipboard, ClipboardData;
import 'package:flutter_animate/flutter_animate.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../l10n/app_localizations.dart';
import '../data/archetype_repository.dart';
import '../state/locale_notifier.dart';
import '../data/look_bundle_repository.dart';
import 'feedback_survey_screen.dart';
import '../state/entitlement_store.dart';
import '../state/profile_store.dart';
import '../state/results_store.dart';
// Re-activated 2026-06-05: always-on "Buy Credits" settings entry opens this
// window (App Review 2.1(b): consumable IAPs were otherwise unreachable).
import '../ui/credit_pack_floating_window.dart';
import '../ui/creator_handles_sheet.dart';
import '../ui/dimension_rings.dart';
import '../ui/frosted_card.dart';
import '../ui/glass_chip.dart';
import '../ui/glow_backdrop.dart';
import '../ui/lumi_top_banner.dart';
import '../ui/dev_only.dart';
import '../ui/restart_widget.dart';
import '../ui/tokens.dart';
import '../services/app_review.dart';
import '../services/legal_launcher.dart';
// Re-activated 2026-06-05: always-on "Upgrade" settings entry opens the real
// paywall (App Review 2.1(b): subscription IAPs were otherwise unreachable).
import 'paywall_screen.dart';
import 'profile/identity_block.dart';
import 'profile/personas.dart';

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
  /// `IdentityBlock` doesn't re-sign the selfie URL on every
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
                        IdentityBlock(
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
                    child: PersonasExplorer(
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
                        'v1.0.4',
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
                // Deep-links to the App Store review page. The native
                // in-app prompt fires automatically on a "like" (see
                // AppReview); this row is the always-available manual
                // path for users who want to leave a written review.
                _SettingsRow(
                  icon: Icons.star_outline_rounded,
                  label: AppLocalizations.of(context)!.profileRateLumiLabel,
                  onTap: () {
                    Navigator.of(sheetCtx).pop();
                    AppReview.openStoreListing();
                  },
                ),
                _SettingsDivider(),
                // Lets a creator leave a handle to be contacted.
                _SettingsRow(
                  icon: Icons.alternate_email,
                  label: AppLocalizations.of(context)!.profileCreatorRowLabel,
                  onTap: () {
                    Navigator.of(sheetCtx).pop();
                    showCreatorHandlesSheet(context);
                  },
                ),
                // Always-on IAP entry points (added 2026-06-05 for App
                // Review Guideline 2.1(b)). The subscription paywall and
                // the PAYG credit window are otherwise only reachable
                // after exhausting the free-generation trial, so App
                // Review could not locate the In-App Purchases. Upgrade
                // is hidden for active subscribers; Buy Credits is always
                // available (consumables work without a subscription).
                if (!EntitlementScope.of(context).isPro) ...[
                  _SettingsDivider(),
                  _SettingsRow(
                    icon: Icons.workspace_premium_outlined,
                    label: AppLocalizations.of(context)!.profileUpgradeRowLabel,
                    onTap: () {
                      Navigator.of(sheetCtx).pop();
                      PaywallScreen.show(context);
                    },
                  ),
                ],
                _SettingsDivider(),
                _SettingsRow(
                  icon: Icons.add_shopping_cart_outlined,
                  label: AppLocalizations.of(context)!.profileBuyCreditsRowLabel,
                  onTap: () {
                    Navigator.of(sheetCtx).pop();
                    CreditPackFloatingWindow.show(
                      context,
                      // Proactive store entry — the user chose to buy, they
                      // didn't hit a cap. If the offering fails to load this
                      // routes to the network-error capsule, not "Daily limit
                      // reached" (the `reason` below is only consulted by the
                      // legacy cap-hit fallback, which proactive=true skips).
                      proactive: true,
                      reason: EntitlementReason.dailyCapHit,
                      titleOverride:
                          AppLocalizations.of(context)!.creditPackStoreTitle,
                      subtitleOverride: AppLocalizations.of(context)!
                          .creditPackStoreSubtitle,
                    );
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
                // DEV-ONLY: open the in-trial feedback survey for
                // on-device testing before its production trigger is
                // wired. Tree-shaken in release (DevOnly).
                DevOnly(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      _SettingsDivider(),
                      _SettingsRow(
                        icon: Icons.rate_review_outlined,
                        label: 'Open feedback survey (dev)',
                        onTap: () {
                          Navigator.of(sheetCtx).pop();
                          FeedbackSurveyScreen.show(context);
                        },
                      ),
                    ],
                  ),
                ),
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

    // 1. Server-side delete. When it fails, some photos can be gone, but
    //    the account is still there — dismiss the spinner, tell the user,
    //    leave them signed in to retry.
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

  /// Destructive rows (Delete account) render the icon + label in
  /// `brand.error`. Only the icon + text are tinted — the row
  /// background is untouched, identical to every other settings row.
  final bool destructive;

  const _SettingsRow({
    required this.icon,
    required this.label,
    required this.onTap,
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
                    14,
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
