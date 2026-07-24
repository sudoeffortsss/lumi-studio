import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/foundation.dart' show kReleaseMode;
import 'package:flutter/material.dart';
import 'package:flutter_animate/flutter_animate.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:url_launcher/url_launcher.dart';
import '../../l10n/app_localizations.dart';
import '../data/look_bundle_repository.dart';
import '../models/generation_item.dart';
import '../models/look_bundle.dart';
import '../models/product_recommendation.dart';
import '../state/entitlement_store.dart';
import '../state/generations_store.dart';
import '../state/profile_store.dart';
import '../state/results_store.dart';
import '../ui/creator_handles_sheet.dart';
import '../ui/frosted_card.dart';
import '../ui/glass_chip.dart';
import '../ui/glow_backdrop.dart';
import '../ui/lumi.dart';
import '../ui/palette_dot.dart';
import '../ui/pill_button.dart';
import '../ui/reengagement_wall.dart';
import '../ui/smart_product_image.dart';
import '../ui/tokens.dart';
import 'feedback_survey_screen.dart';
import 'main_shell.dart';
import 'onboarding_name_screen.dart';
import 'quiz_screen.dart';
import 'try_on_selfie_screen.dart';

/// Home — Option A "Daily Look as Hero" layout.
///
///   1. [_Header]           — Lumi mascot + "Hello / name" greeting.
///   2. [_BigHeadline]      — brand line above the daily content.
///   3. [_TodaysLookCard]   — hero. Auto-rotating daily edit; the
///                            stickiness mechanism without streak guilt.
///   4. [_WardrobeSection]  — saved daily looks (empty state for now;
///                            persistence lands when backend wires up).
///   5. [_PastResultsSection] — quiz result history, demoted under the
///                            wardrobe so the daily content is the
///                            primary visual focus.
///
/// First-run (no persona yet) replaces today's look with a single CTA
/// to start the quiz.
class HomeScreen extends StatefulWidget {
  const HomeScreen({super.key});

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen>
    with AutomaticKeepAliveClientMixin {
  /// Keeps this State alive across PageView swipes — without it the
  /// StatefulWidget gets disposed when 2+ tabs away. Today's Edit pick
  /// is now deterministic via [LookBundleRepository.bundleForToday]
  /// (date+user keyed), so it would survive a dispose anyway, but the
  /// mixin still saves rebuilds of the rest of this screen's tree.
  @override
  bool get wantKeepAlive => true;

  // ── One-time re-engagement wall (first-survey nudge) ───────────────
  //
  // The +10-free-looks survey used to be pitched by a top capsule on
  // FullLookScreen. It now lives here as a full-screen wall shown ONCE
  // on Home, which naturally covers both cohorts:
  //   - existing user (already has generations) → shown at launch, the
  //     first time Today is the visible tab;
  //   - new user → after their first generation, the first time they
  //     land back on Today (fresh flow drops them on Gallery, so this
  //     fires when they switch to Today).
  //
  // Trigger = server signal `shouldPromptFeedback` (true once the user
  // has generated ≥1 time AND never submitted) AND the persisted
  // `firstFeedbackPromptShown` latch is still false. Two arming paths,
  // both funnelling into [_maybeShowWall]:
  //   1. [_onEntitlementChanged] listener — catches the flip to true
  //      while Today is already the visible tab (e.g. a boot / foreground
  //      refresh landing after this screen mounted).
  //   2. [build] visibility transition — catches Today *becoming* the
  //      visible tab while the signal is already true (the new-user
  //      Gallery→Today case).
  //
  // Guards: [_wallInFlight] stops rebuilds/notifies from double-opening;
  // `markFirstFeedbackPromptShown()` is awaited as part of showing so it
  // never re-fires across relaunch. Gated on [_todayIsVisible] so the
  // wall never pops over another tab.

  /// The EntitlementStore we're subscribed to. Read WITHOUT registering a
  /// build dependency (via `getElementForInheritedWidgetOfExactType`) so
  /// entitlement notifies don't rebuild this whole heavy screen — only the
  /// targeted [_onEntitlementChanged] listener runs.
  EntitlementStore? _entitlement;

  /// True while Today (tab 0) is the active shell tab. Recomputed in
  /// [build] from `MainShellController.activeIndex` (which registers a
  /// dependency, so a tab switch rebuilds this screen). Starts false so
  /// the first build that finds Today visible reads as a became-visible
  /// transition.
  bool _todayIsVisible = false;

  /// Per-State re-entry guard. The durable once-per-user latch is the
  /// persisted `firstFeedbackPromptShown`; this only stops a burst of
  /// rebuilds / notifies from stacking a second wall in the async gap
  /// before that latch lands.
  bool _wallInFlight = false;

  EntitlementStore? _readEntitlement() {
    final scope = context
        .getElementForInheritedWidgetOfExactType<EntitlementScope>()
        ?.widget as EntitlementScope?;
    return scope?.notifier;
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // Attach the entitlement listener once (and re-attach only if the
    // store instance ever swaps, which it doesn't in practice).
    final e = _readEntitlement();
    if (!identical(e, _entitlement)) {
      _entitlement?.removeListener(_onEntitlementChanged);
      _entitlement = e;
      _entitlement?.addListener(_onEntitlementChanged);
    }
  }

  @override
  void dispose() {
    _entitlement?.removeListener(_onEntitlementChanged);
    super.dispose();
  }

  void _onEntitlementChanged() => _maybeShowWall();

  /// Arm the one-time wall if every condition holds. Cheap + heavily
  /// guarded, so it's safe to call from both the entitlement listener and
  /// the build-time visibility transition.
  void _maybeShowWall() {
    if (!mounted || _wallInFlight || !_todayIsVisible) return;
    final e = _entitlement ?? _readEntitlement();
    if (e == null) return;
    if (!e.shouldPromptFeedback || e.firstFeedbackPromptShown) return;
    _wallInFlight = true;
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      if (!mounted) {
        _wallInFlight = false;
        return;
      }
      // Re-check after the frame: another surface may have shown /
      // submitted it, or the user may have swiped away, in the gap.
      if (!_todayIsVisible ||
          !e.shouldPromptFeedback ||
          e.firstFeedbackPromptShown) {
        _wallInFlight = false;
        return;
      }
      // Latch BEFORE showing so a kill/relaunch with the wall up can't
      // re-prompt — mirrors the FullLookScreen A-line contract it replaces.
      await e.markFirstFeedbackPromptShown();
      if (!mounted) {
        _wallInFlight = false;
        return;
      }
      await ReengagementWall.show(context);
      _wallInFlight = false;
    });
  }

  @override
  Widget build(BuildContext context) {
    super.build(context); // required by AutomaticKeepAliveClientMixin
    // Depend on the active tab so a switch to/from Today rebuilds here.
    // Null (outside MainShell — tests) reads as visible.
    final nowVisible =
        (MainShellController.maybeOf(context)?.activeIndex ?? 0) == 0;
    if (nowVisible && !_todayIsVisible) {
      // Today just became the visible tab — re-arm (post-frame so the
      // check runs after this build settles).
      WidgetsBinding.instance.addPostFrameCallback((_) => _maybeShowWall());
    }
    _todayIsVisible = nowVisible;
    final results = ResultsScope.of(context);
    final latest = results.latest;
    final profile = ProfileScope.of(context).profile;
    final lookBundles = LookBundleScope.of(context);
    // Deterministic per UTC-date + Supabase user — same look all day
    // on this device, rotates at UTC midnight, and a new template
    // INSERTed mid-day can surface here on the next foreground refresh
    // (catalog length changes → modulo index can land on the new row)
    // without any app rebuild. HomeScreen is subscribed to
    // LookBundleScope via `of(context)` above, so a `refresh()` notify
    // triggers a rebuild and this re-derives.
    final today = lookBundles.bundleForToday(
      userId: Supabase.instance.client.auth.currentSession?.user.id,
    );

    final gutter = Responsive.gutter(context);
    return Scaffold(
      body: Stack(
        fit: StackFit.expand,
        children: [
          const GlowBackdrop(),
          // Edge-to-edge: SafeArea(top: false) lets the scroll content
          // extend behind the iOS status bar. The first sliver gets a
          // top padding equal to `statusBarInset + AppSpace.md` so the
          // header lands in the same visual spot as before.
          SafeArea(
            top: false,
            child: CustomScrollView(
              slivers: [
                SliverToBoxAdapter(
                  child: Padding(
                    padding: EdgeInsets.fromLTRB(
                      gutter,
                      MediaQuery.of(context).padding.top + AppSpace.md,
                      gutter,
                      0,
                    ),
                    child: _Header(displayName: profile.displayName),
                  ),
                ),
                SliverToBoxAdapter(
                  child: Padding(
                    padding: EdgeInsets.fromLTRB(
                      gutter,
                      AppSpace.lg,
                      gutter,
                      0,
                    ),
                    child: const _BigHeadline(),
                  ),
                ),
                if (latest == null) ...[
                  SliverToBoxAdapter(
                    child: Padding(
                      padding: EdgeInsets.fromLTRB(
                        gutter,
                        AppSpace.lg,
                        gutter,
                        AppSpace.md,
                      ),
                      child: _EmptyHero(onStart: () => _openQuiz(context)),
                    ),
                  ),
                ] else if (today != null) ...[
                  SliverToBoxAdapter(
                    child: Padding(
                      padding: EdgeInsets.fromLTRB(
                        gutter,
                        AppSpace.lg,
                        gutter,
                        AppSpace.md,
                      ),
                      child:
                          _TodaysLookCard(
                                look: today,
                                // Tap-through routes to the same try-on
                                // capture flow Gallery uses — user lands in
                                // a viewfinder, snaps a selfie, the look's
                                // template id drives Gemini, then FullLook
                                // reveals the result. Same path keeps the
                                // mental model uniform: every "try this
                                // look" intent flows through one screen.
                                onTryOn: () =>
                                    _openTryOnForBundle(context, today.id),
                              )
                              .animate()
                              .fadeIn(duration: 320.ms)
                              .slideY(
                                begin: 0.04,
                                end: 0,
                                duration: 320.ms,
                                curve: Curves.easeOut,
                              ),
                    ),
                  ),
                ],
                // Suggestion box — permanent, non-dismissible entry to
                // the daily "what should we build next" note. Sits
                // directly above the creator card and deliberately
                // reuses its exact surface (FrostedCard, AppRadius.md,
                // same gutter + padding geometry) so the two read as
                // one card family rather than two stacked materials.
                const SliverToBoxAdapter(child: _SuggestionBoxCard()),
                // "For creators" nudge — a soft, dismissible card that
                // invites content creators to register their handle. It
                // hides itself entirely (zero-height) once dismissed or
                // once a handle is saved, so it costs nothing when gone.
                const SliverToBoxAdapter(child: _ForCreatorsCard()),
                // Recent creations peek — backward-looking 3-photo
                // strip. Mirror of forward-looking Today's Edit; the
                // two together turn Home into a daily time-axis. Hides
                // entirely when the user hasn't generated anything
                // yet (no dangling header). "View all" jumps to the
                // Wardrobe tab rather than pushing a separate route.
                const SliverToBoxAdapter(child: _RecentCreationsStrip()),
                // Product picks — surfaces the 3-4 Sephora products
                // recommended by the most recent generation. Hidden
                // until the user has completed at least one try-on.
                const SliverToBoxAdapter(child: _ProductPicksStrip()),
                const SliverToBoxAdapter(child: SizedBox(height: 112)),
              ],
            ),
          ),
        ],
      ),
    );
  }

  void _openQuiz(BuildContext context) {
    Navigator.of(
      context,
    ).push(MaterialPageRoute(builder: (_) => const QuizScreen()));
  }

  /// Open the per-template try-on capture screen for a Today's
  /// Edit tap. Mirrors Gallery's tap behaviour — viewfinder first,
  /// then generation, then FullLook — so the daily look ritual and
  /// the Gallery browse ritual share one flow.
  ///
  /// Goes through TryOnSelfieScreen.open so trial-exhausted users get
  /// the paywall on tap rather than a flicker of the camera screen.
  void _openTryOnForBundle(BuildContext context, String templateId) {
    TryOnSelfieScreen.open(context, templateId: templateId);
  }
}

/// Home suggestion-box card — the permanent entry point to the daily
/// "what should Lumi build next?" note. Opens the survey in
/// `suggestionOnly` mode (the single suggestion category + the free-text
/// box), NOT the full diagnostic audit — that longer form stays in
/// Settings where the user opts into it deliberately.
///
/// Always shown. Unlike [_ForCreatorsCard] this card is NOT dismissible
/// and carries no prefs state: the suggestion box is a standing invitation
/// and a user who skipped it yesterday may well have something to say
/// today. It therefore renders unconditionally — no null-while-loading
/// pass, no zero-height branch.
///
/// **Surface**: mirrors [_ForCreatorsCard] exactly — same FrostedCard,
/// same `AppRadius.md`, same gutter, same asymmetric padding, same 26pt
/// accent leading icon, same trailing 18pt `inkSoft` glyph inside an
/// `AppSpace.sm` pad. The two sit back to back, so any divergence in
/// opacity / radius / blur would fork them into two visibly different
/// materials. No new tone is introduced here; every value is lifted from
/// the sibling.
///
/// **Two states, one card (post-2026-07-21 re-scope).** The +10-free-looks
/// bonus is a ONE-TIME grant on the first completed FULL survey. So:
///   - before the survey is done → reward body + tap opens the FULL survey.
///   - after it's done            → neutral body + tap opens the suggestion box
///     (`suggestionOnly: true`), which never grants.
///
/// "Survey done" is derived from the SERVER signal
/// [EntitlementStore.shouldPromptFeedback], NOT the local
/// [EntitlementStore.firstFeedbackPromptShown] latch. Rationale: the +10 stays
/// claimable until `feedback_submitted_at` is set, and `shouldPromptFeedback`
/// is the server's own verdict that flips to false the instant that column is
/// stamped — so the reward line disappears exactly when the reward becomes
/// unclaimable, with no client arithmetic that could drift after the grant
/// lands on another device. `firstFeedbackPromptShown` is deliberately avoided:
/// it flips true merely on SHOWING the one-time capsule, which would hide a
/// still-claimable reward. (`shouldPromptFeedback` is also false for a brand-new
/// user who has not generated yet — there we conservatively show the neutral
/// copy, the safe direction: we never advertise a reward we can't confirm.)
class _SuggestionBoxCard extends StatelessWidget {
  const _SuggestionBoxCard();

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final gutter = Responsive.gutter(context);

    // maybeOf, not of: HomeScreen always has the scope under MainShell,
    // but a null store degrades to the neutral (no-promise) copy, which
    // is the safe direction — a missing scope must never invent a reward.
    // Either way this registers a dependency, so the copy + tap target flip
    // to neutral the moment the survey submission stamps feedback_submitted_at.
    final entitlement = EntitlementScope.maybeOf(context);
    final canEarnLook = entitlement?.shouldPromptFeedback ?? false;

    return Padding(
      padding: EdgeInsets.fromLTRB(gutter, 0, gutter, AppSpace.md),
      child: GestureDetector(
        // Reward state opens the FULL survey (the only path that grants the
        // one-time +10); neutral state opens the standing suggestion box.
        onTap: () =>
            FeedbackSurveyScreen.show(context, suggestionOnly: !canEarnLook),
        behavior: HitTestBehavior.opaque,
        child: FrostedCard(
          radius: AppRadius.md,
          // Identical geometry to _ForCreatorsCard: the tighter right
          // inset pairs with the trailing glyph's own AppSpace.sm pad so
          // both cards land their trailing icon on the same x.
          padding: const EdgeInsets.fromLTRB(
            AppSpace.md,
            AppSpace.md,
            AppSpace.xs,
            AppSpace.md,
          ),
          child: Row(
            children: [
              Icon(
                Icons.lightbulb_outline_rounded,
                size: 26,
                color: brand.accent,
              ),
              const SizedBox(width: AppSpace.md),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    // Text.rich for the same reason as the creator card:
                    // on a real iPhone a plain Text drifts our light
                    // weights heavier; span styles are composited in the
                    // engine and honour the requested weight.
                    Text.rich(
                      TextSpan(
                        text: l10n.homeSuggestionCardTitle,
                        style: appText(
                          15,
                          FontWeight.w500,
                          color: brand.ink,
                        ),
                      ),
                    ),
                    const SizedBox(height: 3),
                    Text.rich(
                      TextSpan(
                        text: canEarnLook
                            ? l10n.homeSuggestionCardBodyReward
                            : l10n.homeSuggestionCardBody,
                        style: appText(
                          12.5,
                          FontWeight.w400,
                          color: brand.ink,
                          height: 1.35,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              // Non-dismissible: where the creator card puts a ✕ with its
              // own gesture target, this slot is a passive chevron. Same
              // size / color / padding, so the two rows stay aligned; the
              // whole card is the tap target.
              Padding(
                padding: const EdgeInsets.all(AppSpace.sm),
                child: Icon(
                  Icons.chevron_right_rounded,
                  size: 18,
                  color: brand.inkSoft,
                ),
              ),
            ],
          ),
        ),
      ),
    ).animate().fadeIn(duration: 300.ms);
  }
}

/// Home "For creators" card — a soft, dismissible nudge inviting content
/// creators to register their handle so the team can reach out about
/// paid partnerships. Sits just below Today's Edit on the Today tab.
///
/// Deliberately NOT a blocking modal (2026-05-25 decision): a creator
/// self-selects and taps it; a non-creator scrolls past at zero cost.
/// Shown to every post-onboarding user until they either tap through and
/// save a handle or dismiss it with the ✕. State is one SharedPreferences
/// flag, [creatorCardDismissedPrefKey], shared with the creator-handle
/// sheet — so saving a handle from anywhere (here or the Settings row)
/// also retires this card.
class _ForCreatorsCard extends StatefulWidget {
  const _ForCreatorsCard();

  @override
  State<_ForCreatorsCard> createState() => _ForCreatorsCardState();
}

class _ForCreatorsCardState extends State<_ForCreatorsCard> {
  /// null while the pref is still being read (render nothing, no flash);
  /// true = dismissed or handle already saved (render nothing);
  /// false = show the card.
  bool? _dismissed;

  @override
  void initState() {
    super.initState();
    _loadDismissed();
  }

  Future<void> _loadDismissed() async {
    bool dismissed = false;
    try {
      final prefs = await SharedPreferences.getInstance();
      dismissed = prefs.getBool(creatorCardDismissedPrefKey) ?? false;
    } catch (_) {
      // Fail-soft: if prefs can't be read, show the card.
    }
    if (!mounted) return;
    setState(() => _dismissed = dismissed);
  }

  Future<void> _dismiss() async {
    setState(() => _dismissed = true);
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setBool(creatorCardDismissedPrefKey, true);
    } catch (_) {
      // Non-fatal: worst case the card returns on the next cold start.
    }
  }

  Future<void> _openSheet() async {
    final saved = await showCreatorHandlesSheet(context);
    // The sheet writes the dismiss flag itself on a successful save;
    // mirror it into local state so the card vanishes without a reload.
    if (saved == true && mounted) setState(() => _dismissed = true);
  }

  @override
  Widget build(BuildContext context) {
    // Still loading, or already resolved → occupy zero space.
    if (_dismissed != false) return const SizedBox.shrink();

    final l10n = AppLocalizations.of(context)!;
    final gutter = Responsive.gutter(context);
    return Padding(
      padding: EdgeInsets.fromLTRB(gutter, 0, gutter, AppSpace.md),
      child: GestureDetector(
        onTap: _openSheet,
        behavior: HitTestBehavior.opaque,
        child: FrostedCard(
          radius: AppRadius.md,
          // Tighter on the right so the dismiss ✕ (which carries its own
          // padding for a comfortable tap target) sits near the corner.
          padding: const EdgeInsets.fromLTRB(
            AppSpace.md,
            AppSpace.md,
            AppSpace.xs,
            AppSpace.md,
          ),
          child: Row(
            children: [
              Icon(
                Icons.alternate_email_rounded,
                size: 26,
                color: brand.accent,
              ),
              const SizedBox(width: AppSpace.md),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    // Text.rich, not plain Text: on a real iPhone a
                    // plain Text renders our light weights heavier than
                    // asked (it drifts toward the system font). Span
                    // styles are composited in the engine, which honours
                    // the weight — same fix as the onboarding title.
                    Text.rich(
                      TextSpan(
                        text: l10n.creatorCardTitle,
                        style: appText(
                          15,
                          FontWeight.w500,
                          color: brand.ink,
                        ),
                      ),
                    ),
                    const SizedBox(height: 3),
                    Text.rich(
                      TextSpan(
                        text: l10n.creatorCardBody,
                        style: appText(
                          12.5,
                          FontWeight.w400,
                          color: brand.ink,
                          height: 1.35,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              // Dismiss ✕ — its own gesture target, so tapping it closes
              // the card instead of falling through to _openSheet. The
              // generous padding gives it a comfortable tap target.
              GestureDetector(
                onTap: _dismiss,
                behavior: HitTestBehavior.opaque,
                child: Padding(
                  padding: const EdgeInsets.all(AppSpace.sm),
                  child: Icon(
                    Icons.close_rounded,
                    size: 18,
                    color: brand.inkSoft,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    ).animate().fadeIn(duration: 300.ms);
  }
}

class _Header extends StatelessWidget {
  final String? displayName;
  const _Header({this.displayName});

  @override
  Widget build(BuildContext context) {
    final name = (displayName != null && displayName!.isNotEmpty)
        ? displayName!
        : AppLocalizations.of(context)!.homeNameFallback;
    // Hidden dev affordance: double-tap Lumi → reset local profile +
    // jump back to onboarding. Replaces the visible "DEV · reset" pill
    // that used to live top-right of this header — 2026-04-29:
    // production-feeling home shouldn't carry dev chrome on the
    // happy-path screen. Wrapping branches on `kReleaseMode` (a const)
    // so release builds tree-shake the GestureDetector entirely; the
    // mascot ships as a passive visual element to end users with zero
    // chance of an accidental reset.
    const lumi = Lumi(size: 80, mascotSize: 65, dotStride: 2, tilt: -0.06);
    final Widget lumiSlot = kReleaseMode
        ? lumi
        : GestureDetector(
            // behavior: opaque so the double-tap is recognised even
            // when the user lands on the orbit-dot transparent ring,
            // not just the mascot face.
            behavior: HitTestBehavior.opaque,
            onDoubleTap: () => _devResetToOnboarding(context),
            child: lumi,
          );

    return Row(
      crossAxisAlignment: CrossAxisAlignment.center,
      children: [
        lumiSlot,
        const SizedBox(width: AppSpace.md),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                AppLocalizations.of(context)!.homeGreeting,
                style: AppText.body().copyWith(
                  fontSize: 16,
                  color: brand.inkSoft,
                  height: 1.2,
                ),
              ),
              const SizedBox(height: 2),
              Text(
                name,
                style: AppText.title().copyWith(fontSize: 22, height: 1.2),
              ),
            ],
          ),
        ),
      ],
    );
  }

  /// Wipe local onboarding state and jump to the name screen so the
  /// dev can re-walk the new-user flow without rebuilding. Mirrors
  /// what the deleted `_DevResetButton` did. Only ever called from
  /// the kDebugMode-gated double-tap on Lumi.
  void _devResetToOnboarding(BuildContext context) {
    // resetLocal is now async (writes to SharedPreferences to clear
    // the persisted AI consent flag). Fire-and-forget is fine here:
    // navigator.pushAndRemoveUntil happens synchronously and the
    // OnboardingNameScreen build doesn't depend on the cleared flag.
    // The flag clear lands ~1ms later, before the user reaches the
    // selfie screen via the onboarding flow.
    // ignore: discarded_futures
    ProfileScope.of(context).resetLocal();
    Navigator.of(context).pushAndRemoveUntil(
      MaterialPageRoute(builder: (_) => const OnboardingNameScreen()),
      (_) => false,
    );
  }
}

class _BigHeadline extends StatelessWidget {
  const _BigHeadline();

  @override
  Widget build(BuildContext context) {
    final base = appText(
      36,
      FontWeight.w300,
      height: 1.1,
      letterSpacing: -0.4,
    );
    return Text.rich(
      TextSpan(
        style: base.copyWith(color: brand.ink),
        children: [
          TextSpan(
            text: AppLocalizations.of(context)!.homeHeadlinePrefix,
            style: base.copyWith(color: brand.inkSoft),
          ),
          TextSpan(
            text: AppLocalizations.of(context)!.homeHeadlineSuffix,
          ),
        ],
      ),
    );
  }
}

/// Hero card of the home screen. Renders a `LookBundle` picked
/// randomly from `assets/look_bundles.json` once per app cold-start
/// (HomeScreen state caches the pick; rebuilds don't reshuffle).
///
/// Surface: FrostedCard — same translucent treatment as the
/// Wardrobe / About / past-results cards beneath. Visual unity
/// across Home; nothing reads as "another section in a different
/// material". Skeleton-tolerant: empty palette / tagline rows
/// collapse cleanly.
///
/// CTA tap routes to [TryOnSelfieScreen] (per-template viewfinder
/// → snap → Gemini), not FullLookScreen — the user's intent on
/// "Today's Edit" is to TRY this look, not browse it. Whole card
/// is also tappable so the user can hit anywhere within the
/// frosted body.
class _TodaysLookCard extends StatelessWidget {
  final LookBundle look;
  final VoidCallback onTryOn;
  const _TodaysLookCard({required this.look, required this.onTryOn});

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTryOn,
      behavior: HitTestBehavior.opaque,
      // Flat translucent white plate — no blur, no rim, no four-wall
      // gradient. 2026-04-28: the card should read as a
      // single uniform tone over the cream bg, not a recessed glass
      // slab. The faint white-α-0.45 wash gives the title + swatches
      // enough contrast against the GlowBackdrop without forking the
      // visual material into "another lens" the eye has to parse.
      child: Container(
        padding: const EdgeInsets.fromLTRB(
          AppSpace.xl,
          AppSpace.xl,
          AppSpace.xl,
          AppSpace.lg,
        ),
        decoration: BoxDecoration(
          color: Colors.white.withValues(alpha: 0.45),
          borderRadius: BorderRadius.circular(AppRadius.lg),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.center,
          children: [
            // Centered eyebrow — no decorative rule line; the three
            // text lines (eyebrow → title → tagline) read as a
            // single centered stack.
            Text(
              AppLocalizations.of(context)!.homeTodaysEditEyebrow,
              textAlign: TextAlign.center,
              style: AppText.eyebrow().copyWith(color: brand.accent),
            ),
            const SizedBox(height: AppSpace.md),
            // Hero title — Playfair italic in brand.ink (black, not
            // accentHi). Black reads more editorial than orange and
            // sits more naturally as the visual anchor when centered.
            Text(
              look.title,
              textAlign: TextAlign.center,
              style: appText(
                40,
                FontWeight.w900,
                fontFamily: fontPlayfair,
                color: brand.ink,
                height: 1.05,
                letterSpacing: -0.4,
                fontStyle: FontStyle.italic,
              ),
            ),
            if (look.tagline.isNotEmpty) ...[
              const SizedBox(height: AppSpace.xs),
              Text(
                look.tagline,
                textAlign: TextAlign.center,
                style: AppText.bodySoft().copyWith(
                  fontSize: 14,
                  fontStyle: FontStyle.italic,
                ),
              ),
            ],
            if (look.palette.isNotEmpty) ...[
              const SizedBox(height: AppSpace.xl),
              // Swatches bumped from 44 to 56 — the palette is one
              // of the card's two visual anchors (along with the
              // title); 44 was reading as decoration not content.
              // Size goes through `Responsive.size` (2026-05-21)
              // so it is exactly 56 on the iPhone-13 baseline and
              // scales up on larger iPhones — keeping `spaceBetween`
              // means the gaps scale by the same ratio rather than
              // ballooning while the dots stay small.
              //
              // Order: `paletteOrderedByAnatomy` (Brows → Eyes →
              // Cheeks → Lips) so this row's left-to-right colors
              // match the corresponding FullLook palette row position
              // for position, regardless of how the remote palette
              // happened to be serialised.
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  for (final s in paletteOrderedByAnatomy(look.palette))
                    PaletteDot(
                      color: s.color,
                      size: Responsive.size(context, 56),
                    ),
                ],
              ),
            ],
            const SizedBox(height: AppSpace.lg),
            // CTA row — "TRY THIS ON" label hugged tight to the left
            // edge of a small GlassChip arrow, both right-aligned as
            // a single unit. The chip uses the canonical glass-pebble
            // painter — same one the GlassNavBar inactive chips use,
            // fillAlpha 0.10 — so the affordance reads as part of the
            // same chip family the user navigates with at the foot of
            // the screen. 2026-04-28 v3: the spaceBetween
            // layout had the label drifting too far from the chip;
            // pulling them together as a label-action pair reads as
            // a single deliberate target rather than two unrelated
            // pieces of chrome at opposite corners.
            Row(
              mainAxisAlignment: MainAxisAlignment.end,
              crossAxisAlignment: CrossAxisAlignment.center,
              children: [
                Text(
                  AppLocalizations.of(context)!.homeTodaysEditCta,
                  style: appText(
                    12,
                    FontWeight.w700,
                    color: brand.ink.withValues(alpha: 0.78),
                    letterSpacing: 0.6,
                  ),
                ),
                const SizedBox(width: 6),
                // 44pt — a hair smaller than the 64pt nav default.
                // Same painter / proportions, just trimmed for inline
                // CTA scale. iconSize 26 keeps the icon-to-pebble
                // ratio (~0.46) identical to the nav inactive chip
                // (30 / 64 ≈ 0.47), so the chip family reads as one
                // thing at two sizes.
                GlassChip(
                  icon: Icons.arrow_forward_rounded,
                  size: 44,
                  iconSize: 20,
                  onTap: onTryOn,
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

/// Section eyebrow row — eyebrow text + optional count + optional
/// trailing affordance ("View all →" link). Used by the two
/// secondary Home sections (Recent creations / Personas).
class _SectionLabel extends StatelessWidget {
  final String label;
  final int? count;
  final Widget? trailing;
  const _SectionLabel({required this.label, this.count, this.trailing});

  @override
  Widget build(BuildContext context) {
    final gutter = Responsive.gutter(context);
    return Padding(
      padding: EdgeInsets.fromLTRB(
        gutter,
        AppSpace.lg,
        gutter,
        AppSpace.sm,
      ),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.baseline,
            textBaseline: TextBaseline.alphabetic,
            children: [
              Text(label, style: AppText.eyebrow()),
              if (count != null) ...[
                const SizedBox(width: AppSpace.sm),
                Text(
                  '$count',
                  style: AppText.label().copyWith(
                    color: brand.inkSoft.withValues(alpha: 0.6),
                    letterSpacing: 0.4,
                  ),
                ),
              ],
            ],
          ),
          if (trailing != null) trailing!,
        ],
      ),
    );
  }
}

class _EmptyHero extends StatelessWidget {
  final VoidCallback onStart;
  const _EmptyHero({required this.onStart});

  @override
  Widget build(BuildContext context) {
    return SolidCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            AppLocalizations.of(context)!.homeEmptyPersonaEyebrow,
            style: AppText.eyebrow(),
          ),
          const SizedBox(height: AppSpace.sm),
          Text(
            AppLocalizations.of(context)!.homeEmptyPersonaTitle,
            style: AppText.title(),
          ),
          const SizedBox(height: AppSpace.xs),
          Text(
            AppLocalizations.of(context)!.homeEmptyPersonaBody,
            style: AppText.bodySoft(),
          ),
          const SizedBox(height: AppSpace.lg),
          PillButton(
            label: AppLocalizations.of(context)!.homeEmptyPersonaCta,
            trailingIcon: Icons.arrow_forward_rounded,
            onPressed: onStart,
          ),
        ],
      ),
    );
  }
}

// ── Recent creations strip ────────────────────────────────────────

/// Horizontal strip of the user's 3 most-recent generations, with a
/// "View all" affordance that switches the bottom-nav to the
/// Wardrobe tab. Hidden entirely when the user has no creations
/// (no dangling section header on first run).
class _RecentCreationsStrip extends StatelessWidget {
  const _RecentCreationsStrip();

  @override
  Widget build(BuildContext context) {
    final store = GenerationsScope.of(context);
    final items = store.history;
    if (items.isEmpty) return const SizedBox.shrink();

    final preview = items.take(3).toList();
    final shell = MainShellController.maybeOf(context);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _SectionLabel(
          label: AppLocalizations.of(context)!.homeRecentCreationsEyebrow,
          count: items.length,
          trailing: shell == null
              ? null
              : GestureDetector(
                  onTap: () => shell.switchToTab(2),
                  behavior: HitTestBehavior.opaque,
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        AppLocalizations.of(context)!.homeViewAll,
                        style: AppText.labelStrong().copyWith(
                          color: brand.accent,
                          fontSize: 12,
                          letterSpacing: 0.4,
                        ),
                      ),
                      const SizedBox(width: 2),
                      Icon(
                        Icons.arrow_forward_rounded,
                        color: brand.accent,
                        size: 14,
                      ),
                    ],
                  ),
                ),
        ),
        SizedBox(
          height: 140,
          child: ListView.separated(
            scrollDirection: Axis.horizontal,
            physics: const BouncingScrollPhysics(),
            padding: EdgeInsets.symmetric(
              horizontal: Responsive.gutter(context),
            ),
            itemCount: preview.length,
            separatorBuilder: (_, _) => const SizedBox(width: AppSpace.sm),
            itemBuilder: (context, i) => _CreationThumb(item: preview[i]),
          ),
        ),
      ],
    );
  }
}

class _CreationThumb extends StatefulWidget {
  final GenerationItem item;
  const _CreationThumb({required this.item});

  @override
  State<_CreationThumb> createState() => _CreationThumbState();
}

class _CreationThumbState extends State<_CreationThumb> {
  /// Bounded retry counter for [CachedNetworkImage] failures — guards
  /// against a re-sign loop when the storage object is genuinely
  /// missing or the user is offline. Mirrors the [_IdentityBlockState]
  /// pattern in profile_screen.dart: a failed load sticks the failure
  /// and never retries on its own. On failure, `loadHistory()` re-
  /// fetches the row with a freshly-signed `imageUrl` so the next
  /// attempt has a valid source (the cacheKey, [item.id], is stable).
  /// Capped at 1 retry per URL to avoid spamming the API when the
  /// object is genuinely broken.
  int _retryCount = 0;
  static const int _maxRetries = 1;

  void _onLoadFailed() {
    if (_retryCount >= _maxRetries) return;
    if (!mounted) return;
    _retryCount++;
    // Defer past the build phase — `errorBuilder` fires inside the
    // image's paint pipeline; calling `loadHistory()` synchronously
    // would touch the inherited GenerationsStore during build. Post-
    // frame schedules the refresh after this paint settles.
    final store = GenerationsScope.of(context);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      store.loadHistory();
    });
  }

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: () {
        // Tap a thumbnail → jump to the Wardrobe tab where the user
        // can see the full grid + open the viewer. Cheaper than
        // duplicating the bottom-sheet viewer here.
        MainShellController.maybeOf(context)?.switchToTab(2);
      },
      behavior: HitTestBehavior.opaque,
      child: ClipRRect(
        borderRadius: BorderRadius.circular(AppRadius.md),
        child: SizedBox(
          width: 110,
          height: 140,
          child: Stack(
            fit: StackFit.expand,
            children: [
              const ColoredBox(color: Color(0xFFEFE9E0)),
              CachedNetworkImage(
                imageUrl: widget.item.imageUrl,
                // Stable cache key = the immutable generation id, not
                // the token-bearing signed URL — same fix as the
                // Wardrobe grid. Survives signed-URL re-minting (no
                // re-download / flash when loadHistory swaps URLs) and
                // gives this strip a real on-disk cache, which the old
                // Image.network had none of.
                cacheKey: widget.item.id,
                useOldImageOnUrlChange: true,
                fit: BoxFit.cover,
                alignment: const Alignment(0, -0.4),
                fadeInDuration: Duration.zero,
                placeholder: (_, _) => const SizedBox.expand(),
                errorWidget: (_, _, err) {
                  debugPrint(
                    '[_CreationThumb] image load failed for '
                    '${widget.item.id}: $err — refreshing history',
                  );
                  _onLoadFailed();
                  return const SizedBox.expand();
                },
              ),
              const Positioned.fill(
                child: IgnorePointer(
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      gradient: LinearGradient(
                        begin: Alignment.topCenter,
                        end: Alignment.bottomCenter,
                        stops: [0.55, 1.0],
                        colors: [Color(0x00000000), Color(0x55000000)],
                      ),
                    ),
                  ),
                ),
              ),
              if (widget.item.isFavorite)
                const Positioned(
                  top: 6,
                  right: 6,
                  child: Icon(
                    Icons.bookmark_rounded,
                    size: 16,
                    color: Colors.white,
                    shadows: [Shadow(blurRadius: 4, color: Colors.black54)],
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

/// `Image.network` frameBuilder that fades a freshly-decoded frame in
/// over 220ms instead of letting it pop. Synchronous frames (already
/// in the LRU cache) bypass the animation. Pairs with
/// `gaplessPlayback: true` so re-displays (URL unchanged) keep the
/// previous bitmap on screen during reload.
Widget fadeInImageFrame(
  BuildContext _,
  Widget child,
  int? frame,
  bool wasSync,
) {
  if (wasSync) return child;
  return AnimatedOpacity(
    opacity: frame == null ? 0 : 1,
    duration: const Duration(milliseconds: 220),
    curve: Curves.easeOut,
    child: child,
  );
}

// ── Product picks ─────────────────────────────────────────────────

/// Horizontal strip of Sephora products recommended by the most
/// recently completed generation. Hydrated on boot from a local JSON
/// cache so it persists across cold starts; rewritten each time a
/// new generation completes. Hidden only when the user has never
/// finished a try-on. Tapping a card opens the Sephora product page
/// in an in-app browser (SFSafariViewController on iOS, Custom Tabs
/// on Android — matching FullLookScreen's product cards). Closing
/// the browser returns the user to Lumi, not to the iOS home screen.
class _ProductPicksStrip extends StatelessWidget {
  const _ProductPicksStrip();

  @override
  Widget build(BuildContext context) {
    final recs = GenerationsScope.of(context).latestRecommendations;
    if (recs.isEmpty) return const SizedBox.shrink();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _SectionLabel(
          label: AppLocalizations.of(context)!.homeRecentProductsEyebrow,
        ),
        SizedBox(
          // Sized tight to the card's natural content height so there's
          // no dead space below the card (was 244, which left the card
          // floating with a ~25px gap at the bottom of the strip). Each
          // _ProductCard now stretches to fill this and pins its
          // "Shop →" to the bottom-right, matching FullLookScreen.
          height: 224,
          child: ListView.separated(
            scrollDirection: Axis.horizontal,
            physics: const BouncingScrollPhysics(),
            padding: EdgeInsets.symmetric(
              horizontal: Responsive.gutter(context),
            ),
            itemCount: recs.length,
            separatorBuilder: (_, _) => const SizedBox(width: AppSpace.sm),
            itemBuilder: (context, i) => _ProductCard(item: recs[i]),
          ),
        ),
      ],
    );
  }
}

/// Home strip card. Mirrors FullLookScreen's `_AlternativeCard` chrome
/// (translucent fill + hairline border + white-plate image inset) so
/// the two surfaces read as one product-card family. Color tokens are
/// flipped for the light home backdrop: the FullLook card lives over
/// the dark frosted bottom panel and uses white text on white@0.14
/// fill; here we keep the same fill alpha but swap text + border to
/// ink-toned so it reads against the cream GlowBackdrop.
class _ProductCard extends StatefulWidget {
  final ProductRecommendation item;
  const _ProductCard({required this.item});

  @override
  State<_ProductCard> createState() => _ProductCardState();
}

class _ProductCardState extends State<_ProductCard> {
  /// Re-entry guard. Rapid taps on a product card otherwise queue
  /// concurrent `launchUrl` calls — iOS attempts to present a second
  /// SFSafariViewController while the first is still animating in,
  /// which throws "Application tried to present modal view controller
  /// whose view is not in the window hierarchy" and leaves both
  /// presentations half-rendered. Mirrors the same guard used on
  /// FullLookScreen's `_AlternativeCard`.
  bool _opening = false;

  Future<void> _openInApp() async {
    if (_opening) return;
    _opening = true;
    try {
      final link = widget.item.purchaseLink;
      if (link == null || link.isEmpty) return;
      final uri = Uri.tryParse(link);
      if (uri == null) return;
      // `inAppBrowserView` on iOS routes through SFSafariViewController
      // (cookies sandboxed, native chrome, "Done" dismiss); on Android
      // it uses Custom Tabs. If neither is available the launcher falls
      // back to the system default — never silently no-ops.
      //
      // Pre-2026-05-14 this used LaunchMode.externalApplication, which
      // bounced the user out to the Sephora native app — closing
      // Sephora returned them to the iOS home screen, not back to
      // Lumi. The full-look product cards used inAppBrowserView for
      // exactly this reason; unifying the two paths fixes the
      // navigation asymmetry.
      await launchUrl(uri, mode: LaunchMode.inAppBrowserView);
    } finally {
      _opening = false;
    }
  }

  @override
  Widget build(BuildContext context) {
    final item = widget.item;
    return GestureDetector(
      onTap: _openInApp,
      behavior: HitTestBehavior.opaque,
      child: SizedBox(
        width: 140,
        child: Container(
          padding: const EdgeInsets.all(AppSpace.sm),
          decoration: BoxDecoration(
            color: Colors.white.withValues(alpha: 0.14),
            borderRadius: BorderRadius.circular(AppRadius.sm),
            border: Border.all(
              color: brand.ink.withValues(alpha: 0.08),
              width: 0.5,
            ),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              ClipRRect(
                borderRadius: BorderRadius.circular(8),
                child: AspectRatio(
                  aspectRatio: 1,
                  child: Stack(
                    fit: StackFit.expand,
                    children: [
                      Container(color: Colors.white.withValues(alpha: 0.92)),
                      if (item.imageUrl != null && item.imageUrl!.isNotEmpty)
                        SmartProductImage(
                          item.imageUrl,
                          // Stable cache key = the immutable product id, not
                          // the (possibly token-bearing) URL. Shared retry
                          // lives in SmartProductImage.
                          cacheKey: item.id,
                          fit: BoxFit.contain,
                          errorFallback: Center(
                            child: Icon(
                              Icons.broken_image_outlined,
                              size: 28,
                              color: brand.inkSoft.withValues(alpha: 0.4),
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: AppSpace.sm),
              if (item.brand != null && item.brand!.isNotEmpty)
                Text(
                  item.brand!.toUpperCase(),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: appText(
                    9.5,
                    FontWeight.w600,
                    color: brand.inkSoft,
                    letterSpacing: 1.4,
                  ),
                ),
              const SizedBox(height: 2),
              Text(
                item.name,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: appText(
                  13,
                  FontWeight.w600,
                  color: brand.ink,
                  height: 1.15,
                ),
              ),
              // Absorbs the leftover vertical space so "Shop →" pins to
              // the bottom-right corner regardless of how many lines the
              // product name took — same treatment as FullLookScreen's
              // _AlternativeCard.
              const Spacer(),
              if (item.purchaseLink != null &&
                  item.purchaseLink!.isNotEmpty)
                Align(
                  alignment: Alignment.centerRight,
                  child: Text(
                    AppLocalizations.of(context)!.homeShopArrow,
                    style: appText(
                      11,
                      FontWeight.w700,
                      color: brand.accent,
                      letterSpacing: 0.4,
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
