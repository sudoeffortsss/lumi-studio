import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_animate/flutter_animate.dart';
import 'package:google_fonts/google_fonts.dart';
import '../data/archetype_repository.dart';
import '../data/look_bundle_repository.dart';
import '../models/persona_result.dart';
import '../services/selfie_picker.dart';
import '../state/generations_store.dart';
import '../state/profile_store.dart';
import '../ui/dimension_rings.dart';
import '../ui/edge_fade_mask.dart';
import '../ui/frosted_card.dart';
import '../ui/glass_chip.dart';
import '../ui/glow_backdrop.dart';
import '../ui/pill_button.dart';
import '../ui/tokens.dart';
import 'full_look_screen.dart';
import 'main_shell.dart';
import 'onboarding_selfie_screen.dart';

class ResultScreen extends StatelessWidget {
  final PersonaResult result;

  /// true = reached from the quiz finish. Shows a "Continue to Home" CTA and
  /// clears the nav stack on tap. false = opened from Home history; shows a
  /// Back button only.
  final bool isFreshResult;

  const ResultScreen({
    super.key,
    required this.result,
    this.isFreshResult = false,
  });

  /// Primary CTA dispatcher — branches on the entry context.
  ///
  /// 2026-05-03 onboarding restructure: a *fresh* result (just
  /// finished the quiz) ALWAYS routes through OnboardingSelfieScreen,
  /// even when an old selfie is on file from a previous run. The
  /// camera moment is part of the post-quiz experience: the user
  /// just learned their persona and the natural next beat is "now
  /// look at me, I'll paint you." Reusing a stale selfie skipped
  /// straight to FullLookScreen and made the CTA feel broken
  /// ("I tapped, where's my camera?"). The earlier `!profile
  /// .hasSelfie` guard was a leftover from when the camera lived
  /// pre-quiz and reuse made sense — it doesn't anymore.
  ///
  /// History view (isFreshResult=false, opened from past results
  /// in Profile) still falls through to `_openLook`, which reuses
  /// the saved selfie and jumps to FullLookScreen — that path is
  /// the "I want to see this old persona again" lookup, not a fresh
  /// reveal, so re-prompting for a selfie there would be friction.
  Future<void> _onPrimaryCta(BuildContext context) async {
    if (isFreshResult) {
      Navigator.of(context).push(
        MaterialPageRoute(
          builder: (_) => OnboardingSelfieScreen(freshResult: result),
        ),
      );
      return;
    }
    await _openLook(context);
  }

  /// "Maybe later" — exit the post-quiz fresh flow into MainShell
  /// without capturing a selfie. The result has already been added to
  /// `ResultsScope.history`, so the persona is preserved and re-
  /// surfaceable from Profile / past-results. Replaces the entire
  /// stack so back from MainShell doesn't pop into the result screen.
  void _skipToHome(BuildContext context) {
    Navigator.of(context).pushAndRemoveUntil(
      MaterialPageRoute(builder: (_) => const MainShell()),
      (_) => false,
    );
  }

  Future<void> _openLook(BuildContext context) async {
    final store = GenerationsScope.of(context);

    // Resolve archetype → primary template via LookBundleScope. The
    // generation API is template-keyed post-2026-04-27 — archetype_id
    // rides along only as analytics metadata. Bail early if no
    // template is bound (defensive — shouldn't happen post-curation).
    final repo = LookBundleScope.of(context);
    final primaryTemplateId =
        repo.primaryBundleFor(result.archetypeId)?.id;
    if (primaryTemplateId == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text("Look library isn't ready — pull-to-refresh or restart."),
          duration: Duration(seconds: 3),
        ),
      );
      return;
    }

    // If a job is already in flight or just finished for this template,
    // jump straight to FullLookScreen — don't re-upload.
    if (store.current != null &&
        store.current!.templateId == primaryTemplateId) {
      _pushFullLook(context);
      return;
    }

    // Happy path: reuse the selfie the user uploaded during onboarding.
    // No picker, no re-upload — we already have a storage path that the
    // backend can feed straight into Gemini.
    final profile = ProfileScope.of(context).profile;
    if (profile.hasSelfie) {
      store.startGenerationFromPath(
        templateId: primaryTemplateId,
        archetypeId: result.archetypeId,
        userImagePath: profile.onboardingSelfiePath!,
      );
      _pushFullLook(context);
      return;
    }

    // Fallback: no onboarding selfie (shouldn't normally happen since
    // splash gates the flow, but handle it defensively).
    final selfie = await SelfiePicker.pick(context);
    if (selfie == null) return;
    if (!context.mounted) return;
    store.startGeneration(
      templateId: primaryTemplateId,
      archetypeId: result.archetypeId,
      selfie: selfie,
    );
    _pushFullLook(context);
  }

  void _pushFullLook(BuildContext context) {
    // γ cardinality: each archetype owns 1 or 2 looks. ResultScreen's
    // "See in full" is deterministic — always the primary. If the
    // repository didn't load (e.g. asset registration regression like
    // the look_bundles.json one we hit on 2026-04-26) or the archetype
    // somehow has no bound look, surface a SnackBar instead of
    // silently no-op'ing — dev / users have a chance to see what's
    // wrong rather than mash the CTA wondering why nothing happens.
    final lookId = LookBundleScope.of(context)
        .primaryBundleFor(result.archetypeId)
        ?.id;
    if (lookId == null) {
      debugPrint(
        '[ResultScreen] No look bundle for archetype '
        '${result.archetypeId} — repo loaded? '
        '${LookBundleScope.of(context).all.length} bundles in memory.',
      );
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text("Look library isn't ready — pull-to-refresh or restart."),
          duration: Duration(seconds: 3),
        ),
      );
      return;
    }
    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => FullLookScreen(
          lookBundleId: lookId,
          fromFreshFlow: isFreshResult,
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      // EdgeFadeMask suppressed at the bottom: the cream-to-transparent
      // band that lives there read as a brighter "glow strip" against
      // this screen's CTA, competing with the persona reveal. Top fade
      // stays — it still needs to soften the status-bar inset.
      // Bottom-left Lumi removed in the same pass: the orbit's apricot
      // halo bled into the lower-left quadrant and read as a mask
      // shape covering the screen corner. The mascot's role on this
      // page is now carried by the GlowBackdrop ambient warmth alone.
      body: EdgeFadeMask(bottom: false, child: Stack(
        fit: StackFit.expand,
        children: [
          const GlowBackdrop(),
          SafeArea(
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: AppSpace.xl),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  // Three-card layout where the middle card (rings) is
                  // pinned to the screen's vertical center; Hero hugs
                  // the gap above with AppSpace.xl spacing, AboutYou
                  // hugs the gap below with the same spacing. Two
                  // equal-flex Expanded sections do the centering math
                  // for us: top-half pulls Hero down to its bottom,
                  // bottom-half pulls AboutYou up to its top, with the
                  // rings sandwiched between two AppSpace.xl spacers.
                  // Top half: Column with stretch + mainAxisAlignment.end
                  // pushes Hero to the bottom of its flex zone while
                  // keeping it full-width (matching the rings + About
                  // card widths). Align would have used loose width
                  // constraints and shrunk the card.
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      mainAxisAlignment: MainAxisAlignment.end,
                      children: [
                        _Hero(result: result)
                            .animate()
                            .fadeIn(duration: 420.ms)
                            .slideY(
                                begin: 0.08,
                                end: 0,
                                duration: 420.ms,
                                curve: Curves.easeOut),
                      ],
                    ),
                  ),
                  const SizedBox(height: AppSpace.md),
                  DimensionRings(result: result)
                      .animate()
                      .fadeIn(delay: 140.ms, duration: 460.ms),
                  const SizedBox(height: AppSpace.md),
                  // Bottom half: same trick with mainAxisAlignment.start
                  // — About You hugs the top of the flex zone, full
                  // width. The empty space below sits naturally between
                  // it and the forward chip.
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      mainAxisAlignment: MainAxisAlignment.start,
                      children: [
                        Builder(
                          builder: (context) {
                            final aboutYou = ArchetypeScope.of(context)
                                    .bundle(result.archetypeId)
                                    ?.aboutYou ??
                                '';
                            return FrostedCard(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text('ABOUT YOU', style: AppText.eyebrow()),
                                  const SizedBox(height: AppSpace.sm),
                                  Text(
                                    aboutYou,
                                    style: GoogleFonts.lora(
                                      color: brand.ink,
                                      fontSize: 14,
                                      fontStyle: FontStyle.italic,
                                      height: 1.55,
                                    ),
                                  ),
                                ],
                              ),
                            );
                          },
                        ).animate().fadeIn(delay: 240.ms, duration: 460.ms),
                      ],
                    ),
                  ),
                  // CTA — diverges by flow:
                  //   • Fresh result (post-quiz, first-launch flow):
                  //     a celebratory "Try this look on me"
                  //     PillButton inviting the user into the selfie
                  //     capture, with a quiet "Maybe later" escape
                  //     into MainShell. The italic copy above frames
                  //     the moment ("we picked a look for you")
                  //     instead of demanding the camera ask cold.
                  //   • Past result (history view from Profile):
                  //     compact "Get your full look" + arrow chip on
                  //     the right edge — the user knows what they're
                  //     here for and the persona reveal already
                  //     happened on a previous run.
                  if (isFreshResult)
                    Padding(
                      padding: const EdgeInsets.only(bottom: AppSpace.sm),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          // Prompt copy: full-strength `ink` carries
                          // the visibility (the 13pt inkSoft variant
                          // earlier read as flavor text and was
                          // skimmed past), but stay at a sub-body
                          // size so the line doesn't shout over the
                          // PillButton or upset the screen's quiet
                          // editorial cadence. 14pt Urbanist medium
                          // in `ink` is the calibrated middle —
                          // visible without being loud.
                          Text(
                            'Ready to see your persona on your face?',
                            textAlign: TextAlign.center,
                            style: GoogleFonts.urbanist(
                              color: brand.ink,
                              fontSize: 14,
                              fontWeight: FontWeight.w500,
                              height: 1.35,
                              letterSpacing: -0.1,
                            ),
                          ),
                          const SizedBox(height: AppSpace.md),
                          PillButton(
                            label: 'Try this look on me',
                            onPressed: () => _onPrimaryCta(context),
                            trailingIcon: Icons.arrow_forward_rounded,
                          ),
                          const SizedBox(height: AppSpace.xs),
                          Center(
                            child: TextButton(
                              onPressed: () => _skipToHome(context),
                              style: TextButton.styleFrom(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: AppSpace.lg,
                                  vertical: AppSpace.xs,
                                ),
                                minimumSize: Size.zero,
                                tapTargetSize:
                                    MaterialTapTargetSize.shrinkWrap,
                              ),
                              child: Text(
                                'Maybe later',
                                style: GoogleFonts.urbanist(
                                  color: brand.inkSoft,
                                  fontSize: 13,
                                  fontWeight: FontWeight.w500,
                                  letterSpacing: 0.2,
                                ),
                              ),
                            ),
                          ),
                        ],
                      ).animate().fadeIn(delay: 360.ms, duration: 420.ms),
                    )
                  else
                    Padding(
                      padding: const EdgeInsets.only(bottom: AppSpace.sm),
                      child: GestureDetector(
                        onTap: () => _onPrimaryCta(context),
                        behavior: HitTestBehavior.opaque,
                        child: Row(
                          mainAxisAlignment: MainAxisAlignment.end,
                          crossAxisAlignment: CrossAxisAlignment.center,
                          children: [
                            Text(
                              'Get your full look',
                              style: GoogleFonts.urbanist(
                                fontSize: 14,
                                fontWeight: FontWeight.w500,
                                color: brand.ink,
                                letterSpacing: 0.2,
                              ),
                            ),
                            const SizedBox(width: AppSpace.sm),
                            GlassChip(
                              size: 60,
                              iconSize: 28,
                              icon: Icons.arrow_forward_rounded,
                              onTap: () => _onPrimaryCta(context),
                            ),
                          ],
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ),
        ],
      )),
    );
  }
}

/// Hero — editorial nameplate. White SolidCard, archetype title set in
/// Playfair Display italic (callback to the splash wordmark), subtitle in
/// Urbanist beneath. The only chromatic accent is a thin orange rule under
/// the eyebrow; ambient orange lives in [GlowBackdrop], not on the card.
class _Hero extends StatelessWidget {
  final PersonaResult result;
  const _Hero({required this.result});

  @override
  Widget build(BuildContext context) {
    final bundle = ArchetypeScope.of(context).bundle(result.archetypeId);
    final title = bundle?.title ?? '';
    final subtitle = bundle?.subtitle ?? '';
    return SolidCard(
      padding: const EdgeInsets.fromLTRB(
          AppSpace.xl, AppSpace.xl, AppSpace.xl, AppSpace.xl),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          Text(
            'YOUR PERSONA',
            style: AppText.eyebrow().copyWith(color: brand.accentHi),
          ),
          const SizedBox(height: AppSpace.xs),
          Container(
            height: 1,
            width: 32,
            color: brand.accentHi,
          ),
          const SizedBox(height: AppSpace.lg),
          // Long titles ("Sun-kissed It Girl") would wrap awkwardly at 44pt;
          // FittedBox.scaleDown keeps short titles big and shrinks long ones
          // to one line. Per design rule: never wrap the persona name.
          FittedBox(
            fit: BoxFit.scaleDown,
            alignment: Alignment.center,
            child: Text(
              title,
              maxLines: 1,
              softWrap: false,
              textAlign: TextAlign.center,
              style: GoogleFonts.playfairDisplay(
                color: brand.ink,
                fontSize: 44,
                fontWeight: FontWeight.w900,
                fontStyle: FontStyle.italic,
                height: 1.05,
                letterSpacing: -0.5,
              ),
            ),
          ),
          const SizedBox(height: AppSpace.md),
          Text(
            subtitle,
            textAlign: TextAlign.center,
            style: AppText.bodySoft().copyWith(
              fontSize: 16,
              fontStyle: FontStyle.italic,
            ),
          ),
        ],
      ),
    );
  }
}

// _DimensionRings + _Ring + _RingArcPainter were extracted to
// `lib/app/ui/dimension_rings.dart` on 2026-04-28 so ProfileScreen
// could re-use the same visual. Import `DimensionRings` from there.

