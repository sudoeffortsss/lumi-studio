import 'dart:math' as math;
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
import '../ui/frosted_card.dart';
import '../ui/glass_chip.dart';
import '../ui/glow_backdrop.dart';
import '../ui/lumi.dart';
import '../ui/tokens.dart';
import 'full_look_screen.dart';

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

  Future<void> _openLook(BuildContext context) async {
    final store = GenerationsScope.of(context);

    // If a job is already in flight or just finished for this archetype,
    // jump straight to FullLookScreen — don't re-upload.
    if (store.current != null &&
        store.current!.archetypeId == result.archetypeId) {
      _pushFullLook(context);
      return;
    }

    // Happy path: reuse the selfie the user uploaded during onboarding.
    // No picker, no re-upload — we already have a storage path that the
    // backend can feed straight into Gemini.
    final profile = ProfileScope.of(context).profile;
    if (profile.hasSelfie) {
      store.startGenerationFromPath(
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
      body: Stack(
        fit: StackFit.expand,
        children: [
          const GlowBackdrop(),
          // Bigger Lumi anchored bottom-left, scaled up to claim more
          // of the page now that the top header is gone. Halo bleeds
          // off both edges; eyes parked upper-right looking at the
          // three centered cards above.
          const Positioned(
            bottom: -40,
            left: -50,
            child: IgnorePointer(
              child: Lumi(
                size: 220,
                mascotSize: 180,
                gazeBias: Alignment(0.8, -0.85),
              ),
            ),
          ),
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
                  _DimensionRings(result: result)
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
                  // CTA: thin label + arrow chip read as one unit on
                  // the right edge. Tapping either advances to the
                  // FullLook screen.
                  Padding(
                    padding: const EdgeInsets.only(bottom: AppSpace.sm),
                    child: GestureDetector(
                      onTap: () => _openLook(context),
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
                            onTap: () => _openLook(context),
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
      ),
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

/// Three rings in one frosted container — one per persona dimension.
/// Structure per ring: arc with the percentage rendered at its center
/// (no icon), dimension label sits directly beneath. FrostedCard already
/// supplies the white hairline border + blur chrome.
class _DimensionRings extends StatelessWidget {
  final PersonaResult result;
  const _DimensionRings({required this.result});

  @override
  Widget build(BuildContext context) {
    return FrostedCard(
      padding: const EdgeInsets.symmetric(
          horizontal: AppSpace.md, vertical: AppSpace.lg),
      child: Row(
        children: [
          Expanded(
              child: _Ring(label: 'Presence', value: result.presence)),
          Expanded(
              child: _Ring(label: 'Softness', value: result.softness)),
          Expanded(
              child: _Ring(label: 'Refinement', value: result.refinement)),
        ],
      ),
    );
  }
}

class _Ring extends StatelessWidget {
  final String label;
  final double value;
  const _Ring({required this.label, required this.value});

  @override
  Widget build(BuildContext context) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        SizedBox(
          width: 88,
          height: 88,
          child: Stack(
            alignment: Alignment.center,
            children: [
              CustomPaint(
                size: const Size.square(88),
                painter: _RingArcPainter(value: value),
              ),
              Text(
                '${(value * 100).round()}%',
                style: AppText.title().copyWith(
                  fontSize: 22,
                  fontWeight: FontWeight.w600,
                  color: brand.ink,
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: AppSpace.sm),
        Text(
          label,
          style: AppText.label().copyWith(
            color: brand.ink.withValues(alpha: 0.7),
            fontWeight: FontWeight.w500,
          ),
        ),
      ],
    );
  }
}

/// Circular progress arc. Starts at 12 o'clock, sweeps clockwise. The
/// colored stroke is pushed a touch brighter than the Continue button by
/// lerping `accentHi` 15% toward white; the track is a soft white wash so
/// the ring shape is visible even at 0%.
class _RingArcPainter extends CustomPainter {
  final double value;
  _RingArcPainter({required this.value});

  static const double _strokeWidth = 7;

  @override
  void paint(Canvas canvas, Size size) {
    final rect = Rect.fromLTWH(
      _strokeWidth / 2,
      _strokeWidth / 2,
      size.width - _strokeWidth,
      size.height - _strokeWidth,
    );

    final track = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = _strokeWidth
      ..color = Colors.white.withValues(alpha: 0.5);
    canvas.drawArc(rect, 0, 2 * math.pi, false, track);

    final sweep = value.clamp(0.0, 1.0) * 2 * math.pi;
    if (sweep <= 0) return;

    final bright = Color.lerp(brand.accentHi, Colors.white, 0.15)!;
    final progress = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = _strokeWidth
      ..strokeCap = StrokeCap.round
      ..color = bright;
    canvas.drawArc(rect, -math.pi / 2, sweep, false, progress);
  }

  @override
  bool shouldRepaint(_RingArcPainter oldDelegate) =>
      oldDelegate.value != value;
}

