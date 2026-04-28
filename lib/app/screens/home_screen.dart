import 'package:flutter/material.dart';
import 'package:flutter_animate/flutter_animate.dart';
import 'package:google_fonts/google_fonts.dart';
import '../data/archetype_repository.dart';
import '../data/look_bundle_repository.dart';
import '../models/look_bundle.dart';
import '../models/persona_result.dart';
import '../state/profile_store.dart';
import '../state/results_store.dart';
import '../ui/dev_only.dart';
import '../ui/frosted_card.dart';
import '../ui/glass_chip.dart';
import '../ui/glow_backdrop.dart';
import '../ui/hero_card.dart';
import '../ui/lumi.dart';
import '../ui/pill_button.dart';
import '../ui/tokens.dart';
import 'full_look_screen.dart';
import 'onboarding_name_screen.dart';
import 'quiz_screen.dart';
import 'result_screen.dart';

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

class _HomeScreenState extends State<HomeScreen> {
  /// Picked once per app cold-start; held for the lifetime of the
  /// HomeScreen state so rebuilds don't reshuffle the card. Lazy
  /// init in [build] because randomBundle() needs the inherited
  /// LookBundleScope, which isn't available in initState.
  LookBundle? _today;

  @override
  Widget build(BuildContext context) {
    final results = ResultsScope.of(context);
    final latest = results.latest;
    final past = results.history.length > 1
        ? results.history.sublist(1)
        : const <PersonaResult>[];
    final profile = ProfileScope.of(context).profile;
    _today ??= LookBundleScope.of(context).randomBundle();
    final today = _today;

    return Scaffold(
      body: Stack(
        fit: StackFit.expand,
        children: [
          const GlowBackdrop(),
          SafeArea(
            child: CustomScrollView(
              slivers: [
                SliverToBoxAdapter(
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(
                        AppSpace.xl, AppSpace.md, AppSpace.xl, 0),
                    child: _Header(displayName: profile.displayName),
                  ),
                ),
                const SliverToBoxAdapter(
                  child: Padding(
                    padding: EdgeInsets.fromLTRB(
                        AppSpace.xl, AppSpace.lg, AppSpace.xl, 0),
                    child: _BigHeadline(),
                  ),
                ),
                if (latest == null) ...[
                  SliverToBoxAdapter(
                    child: Padding(
                      padding: const EdgeInsets.fromLTRB(AppSpace.xl,
                          AppSpace.lg, AppSpace.xl, AppSpace.md),
                      child: _EmptyHero(onStart: () => _openQuiz(context)),
                    ),
                  ),
                ] else if (today != null) ...[
                  SliverToBoxAdapter(
                    child: Padding(
                      padding: const EdgeInsets.fromLTRB(AppSpace.xl,
                          AppSpace.lg, AppSpace.xl, AppSpace.md),
                      child: _TodaysLookCard(
                        look: today,
                        // Tap-through routes to the *Today's Edit*
                        // bundle the card is showing — not the
                        // user's quiz archetype primary. Burgundy in
                        // the card → Burgundy on full look. Keeps
                        // the cause/effect explicit.
                        onSeeInFull: () => _openFullLookForBundle(
                            context, today.id),
                      ).animate().fadeIn(duration: 320.ms).slideY(
                          begin: 0.04,
                          end: 0,
                          duration: 320.ms,
                          curve: Curves.easeOut),
                    ),
                  ),
                ],
                SliverToBoxAdapter(
                  child: _SectionLabel(label: 'WARDROBE', count: 0),
                ),
                const SliverToBoxAdapter(child: _WardrobeEmpty()),
                SliverToBoxAdapter(
                  child: _SectionLabel(
                    label: 'PAST RESULTS',
                    count: past.length,
                  ),
                ),
                if (past.isEmpty)
                  SliverToBoxAdapter(
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                          horizontal: AppSpace.xl, vertical: AppSpace.md),
                      child: FrostedCard(
                        padding: const EdgeInsets.all(AppSpace.lg),
                        child: Text(
                          "No past results yet. Retake the quiz when your mood shifts — we'll keep every one here.",
                          style: AppText.bodySoft(),
                        ),
                      ),
                    ),
                  )
                else
                  SliverList.separated(
                    itemCount: past.length,
                    separatorBuilder: (_, _) =>
                        const SizedBox(height: AppSpace.sm),
                    itemBuilder: (_, i) => Padding(
                      padding: const EdgeInsets.symmetric(
                          horizontal: AppSpace.xl),
                      child: _PastRow(
                        result: past[i],
                        onTap: () =>
                            _openResult(context, past[i], false),
                      ).animate().fadeIn(
                          delay: (60 * i).ms, duration: 320.ms),
                    ),
                  ),
                const SliverToBoxAdapter(child: SizedBox(height: 112)),
              ],
            ),
          ),
        ],
      ),
    );
  }

  void _openQuiz(BuildContext context) {
    Navigator.of(context).push(
      MaterialPageRoute(builder: (_) => const QuizScreen()),
    );
  }

  void _openResult(
      BuildContext context, PersonaResult r, bool isFresh) {
    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => ResultScreen(result: r, isFreshResult: isFresh),
      ),
    );
  }

  /// Open FullLook for an explicit `LookBundle.id` — used by
  /// Today's-Edit "See in full" so the card the user sees matches
  /// the look they land on.
  void _openFullLookForBundle(BuildContext context, String lookBundleId) {
    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => FullLookScreen(lookBundleId: lookBundleId),
      ),
    );
  }
}

class _Header extends StatelessWidget {
  final String? displayName;
  const _Header({this.displayName});

  @override
  Widget build(BuildContext context) {
    final name = (displayName != null && displayName!.isNotEmpty)
        ? displayName!
        : 'there';
    return Row(
      crossAxisAlignment: CrossAxisAlignment.center,
      children: [
        const Lumi(
          size: 80,
          mascotSize: 65,
          dotStride: 2,
          tilt: -0.06,
        ),
        const SizedBox(width: AppSpace.md),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                'Hello',
                style: AppText.body().copyWith(
                  fontSize: 16,
                  color: brand.inkSoft,
                  height: 1.2,
                ),
              ),
              const SizedBox(height: 2),
              Text(
                name,
                style: AppText.title().copyWith(
                  fontSize: 22,
                  height: 1.2,
                ),
              ),
            ],
          ),
        ),
        const DevOnly(child: _DevResetButton()),
      ],
    );
  }
}

class _BigHeadline extends StatelessWidget {
  const _BigHeadline();

  @override
  Widget build(BuildContext context) {
    final base = AppText.display().copyWith(
      fontSize: 36,
      fontWeight: FontWeight.w700,
      height: 1.1,
    );
    return Text.rich(
      TextSpan(
        style: base.copyWith(color: brand.ink),
        children: [
          TextSpan(
            text: "Let's explore your ",
            style: base.copyWith(color: brand.inkSoft),
          ),
          const TextSpan(text: 'beauty secrets'),
        ],
      ),
    );
  }
}

class _DevResetButton extends StatelessWidget {
  const _DevResetButton();

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: () {
        ProfileScope.of(context).resetLocal();
        Navigator.of(context).pushAndRemoveUntil(
          MaterialPageRoute(builder: (_) => const OnboardingNameScreen()),
          (_) => false,
        );
      },
      behavior: HitTestBehavior.opaque,
      child: Container(
        height: 32,
        padding: const EdgeInsets.symmetric(horizontal: AppSpace.sm),
        decoration: BoxDecoration(
          color: brand.ink.withValues(alpha: 0.08),
          borderRadius: BorderRadius.circular(AppRadius.pill),
          border: Border.all(
            color: brand.ink.withValues(alpha: 0.18),
            width: 0.6,
          ),
        ),
        alignment: Alignment.center,
        child: Text(
          'DEV · reset',
          style: AppText.eyebrow().copyWith(
            color: brand.inkSoft,
            fontSize: 10,
            letterSpacing: 1.6,
          ),
        ),
      ),
    );
  }
}

/// Hero card of the home screen. Renders a `LookBundle` picked
/// randomly from `assets/look_bundles.json` at app cold-start.
/// Skeleton-tolerant — if `palette` / `tagline` are empty (curator
/// hasn't filled them yet), the card collapses those rows
/// gracefully instead of breaking layout.
class _TodaysLookCard extends StatelessWidget {
  final LookBundle look;
  final VoidCallback onSeeInFull;
  const _TodaysLookCard({
    required this.look,
    required this.onSeeInFull,
  });

  @override
  Widget build(BuildContext context) {
    return HeroCard(
      padding: const EdgeInsets.fromLTRB(
          AppSpace.xl, AppSpace.xl, AppSpace.xl, AppSpace.lg),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Text(
                "TODAY'S EDIT",
                style: AppText.eyebrow().copyWith(color: brand.accent),
              ),
              const SizedBox(width: AppSpace.sm),
              Container(
                width: 24,
                height: 1,
                color: brand.accent,
              ),
            ],
          ),
          const SizedBox(height: AppSpace.md),
          Text(
            look.title,
            style: GoogleFonts.playfairDisplay(
              color: brand.ink,
              fontSize: 28,
              fontWeight: FontWeight.w900,
              fontStyle: FontStyle.italic,
              height: 1.05,
              letterSpacing: -0.3,
            ),
          ),
          if (look.tagline.isNotEmpty) ...[
            const SizedBox(height: AppSpace.xs),
            Text(
              look.tagline,
              style: AppText.bodySoft().copyWith(
                fontSize: 14,
                fontStyle: FontStyle.italic,
              ),
            ),
          ],
          if (look.palette.isNotEmpty) ...[
            const SizedBox(height: AppSpace.lg),
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                for (final s in look.palette) _Swatch(color: s.color),
              ],
            ),
          ],
          const SizedBox(height: AppSpace.lg),
          Align(
            alignment: Alignment.centerRight,
            child: GestureDetector(
                onTap: onSeeInFull,
                behavior: HitTestBehavior.opaque,
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      'See in full',
                      style: GoogleFonts.urbanist(
                        fontSize: 14,
                        fontWeight: FontWeight.w500,
                        color: brand.ink,
                        letterSpacing: 0.2,
                      ),
                    ),
                    const SizedBox(width: AppSpace.xs),
                    GlassChip(
                      size: 44,
                      iconSize: 20,
                      icon: Icons.arrow_forward_rounded,
                      onTap: onSeeInFull,
                    ),
                  ],
                ),
              ),
          ),
        ],
      ),
    );
  }
}

class _Swatch extends StatelessWidget {
  final Color color;
  const _Swatch({required this.color});

  @override
  Widget build(BuildContext context) {
    return Container(
      width: 44,
      height: 44,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        color: color,
        border: Border.all(
          color: Colors.white.withValues(alpha: 0.85),
          width: 1,
        ),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.10),
            blurRadius: 6,
            offset: const Offset(0, 2),
          ),
        ],
      ),
    );
  }
}

class _SectionLabel extends StatelessWidget {
  final String label;
  final int count;
  const _SectionLabel({required this.label, required this.count});

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(
          AppSpace.xl, AppSpace.lg, AppSpace.xl, AppSpace.sm),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Text(label, style: AppText.eyebrow()),
          Text(
            count == 0 ? '—' : '$count',
            style: AppText.label(),
          ),
        ],
      ),
    );
  }
}

/// Wardrobe section's empty state. Persistence lands when the backend
/// wires the saved-looks table; for now this card just frames the
/// concept so the user knows the slot exists.
class _WardrobeEmpty extends StatelessWidget {
  const _WardrobeEmpty();

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(
          horizontal: AppSpace.xl, vertical: AppSpace.xs),
      child: FrostedCard(
        padding: const EdgeInsets.all(AppSpace.lg),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'Save daily looks here',
              style: AppText.labelStrong().copyWith(fontSize: 15),
            ),
            const SizedBox(height: AppSpace.xs),
            Text(
              "When today's edit feels right, save it. The collection grows into your wardrobe over time.",
              style: AppText.bodySoft(),
            ),
          ],
        ),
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
          Text('NO PERSONA YET', style: AppText.eyebrow()),
          const SizedBox(height: AppSpace.sm),
          Text('Take the quiz', style: AppText.title()),
          const SizedBox(height: AppSpace.xs),
          Text(
            'Six quick questions to surface your current beauty persona.',
            style: AppText.bodySoft(),
          ),
          const SizedBox(height: AppSpace.lg),
          PillButton(
            label: 'Start the quiz',
            trailingIcon: Icons.arrow_forward_rounded,
            onPressed: onStart,
          ),
        ],
      ),
    );
  }
}

class _PastRow extends StatelessWidget {
  final PersonaResult result;
  final VoidCallback onTap;
  const _PastRow({required this.result, required this.onTap});

  @override
  Widget build(BuildContext context) {
    final bundle = ArchetypeScope.of(context).bundle(result.archetypeId);
    final title = bundle?.title ?? '';
    final subtitle = bundle?.subtitle ?? '';
    final initial = title.isNotEmpty
        ? title.substring(0, 1).toUpperCase()
        : '?';
    return GestureDetector(
      onTap: onTap,
      behavior: HitTestBehavior.opaque,
      child: SolidCard(
        padding: const EdgeInsets.symmetric(
            horizontal: AppSpace.lg, vertical: AppSpace.md),
        child: Row(
          children: [
            Container(
              width: 44,
              height: 44,
              alignment: Alignment.center,
              decoration: BoxDecoration(
                color: brand.bg1,
                borderRadius: BorderRadius.circular(AppRadius.md),
              ),
              child: Text(initial,
                  style: AppText.labelStrong().copyWith(
                    color: brand.accent,
                    fontSize: 16,
                    fontWeight: FontWeight.w600,
                  )),
            ),
            const SizedBox(width: AppSpace.md),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(title,
                      style: AppText.labelStrong()
                          .copyWith(fontSize: 16)),
                  const SizedBox(height: 2),
                  Text(
                    '$subtitle · ${_relative(result.takenAt)}',
                    style: AppText.label(),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ],
              ),
            ),
            Icon(Icons.chevron_right_rounded,
                color: brand.inkSoft, size: 22),
          ],
        ),
      ),
    );
  }

  String _relative(DateTime t) {
    final diff = DateTime.now().difference(t);
    if (diff.inDays >= 30) {
      final m = (diff.inDays / 30).round();
      return '$m ${m == 1 ? "month" : "months"} ago';
    }
    if (diff.inDays >= 1) {
      return '${diff.inDays} ${diff.inDays == 1 ? "day" : "days"} ago';
    }
    if (diff.inHours >= 1) {
      return '${diff.inHours} ${diff.inHours == 1 ? "hour" : "hours"} ago';
    }
    return 'Just now';
  }
}
