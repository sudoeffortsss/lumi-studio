import 'package:flutter/foundation.dart' show kReleaseMode;
import 'package:flutter/material.dart';
import 'package:flutter_animate/flutter_animate.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import '../../l10n/app_localizations.dart';
import '../data/look_bundle_repository.dart';
import '../state/profile_store.dart';
import '../state/results_store.dart';
import '../ui/frosted_card.dart';
import '../ui/glow_backdrop.dart';
import '../ui/lumi.dart';
import '../ui/pill_button.dart';
import '../ui/tokens.dart';
import 'onboarding_name_screen.dart';
import 'quiz_screen.dart';
import 'try_on_selfie_screen.dart';
import 'home/invite_cards.dart';
import 'home/looks_and_products.dart';

/// Home — Option A "Daily Look as Hero" layout.
///
///   1. [_Header]           — Lumi mascot + "Hello / name" greeting.
///   2. [_BigHeadline]      — brand line above the daily content.
///   3. [TodaysLookCard]   — hero. Auto-rotating daily edit; the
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

  @override
  Widget build(BuildContext context) {
    super.build(context); // required by AutomaticKeepAliveClientMixin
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
                          TodaysLookCard(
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
                //
                // Directly above it: the earn-your-looks reward card, which
                // renders only while the one-time +10 survey reward is still
                // claimable (and collapses to zero height otherwise), so a
                // user who dismissed the auto-prompt wall with "Maybe later"
                // still has a standing entry to claim it. Same card family.
                const SliverToBoxAdapter(child: EarnLooksCard()),
                const SliverToBoxAdapter(child: SuggestionBoxCard()),
                // "For creators" nudge — a soft, dismissible card that
                // invites content creators to register their handle. It
                // hides itself entirely (zero-height) once dismissed or
                // once a handle is saved, so it costs nothing when gone.
                const SliverToBoxAdapter(child: ForCreatorsCard()),
                // Recent creations peek — backward-looking 3-photo
                // strip. Mirror of forward-looking Today's Edit; the
                // two together turn Home into a daily time-axis. Hides
                // entirely when the user hasn't generated anything
                // yet (no dangling header). "View all" jumps to the
                // Wardrobe tab rather than pushing a separate route.
                const SliverToBoxAdapter(child: RecentCreationsStrip()),
                // Product picks — surfaces the 3-4 Sephora products
                // recommended by the most recent generation. Hidden
                // until the user has completed at least one try-on.
                const SliverToBoxAdapter(child: ProductPicksStrip()),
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
