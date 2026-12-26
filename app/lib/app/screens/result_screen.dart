import 'package:flutter/material.dart';
import 'package:flutter_animate/flutter_animate.dart';
import '../../l10n/app_localizations.dart';
import '../data/archetype_repository.dart';
import '../models/persona_result.dart';
import '../ui/dimension_rings.dart';
import '../ui/edge_fade_mask.dart';
import '../ui/frosted_card.dart';
import '../ui/shell_route.dart';
import '../ui/glow_backdrop.dart';
import '../ui/pill_button.dart';
import '../ui/tokens.dart';
import 'main_shell.dart';
import 'onboarding_selfie_screen.dart';

class ResultScreen extends StatefulWidget {
  final PersonaResult result;

  const ResultScreen({super.key, required this.result});

  @override
  State<ResultScreen> createState() => _ResultScreenState();
}

class _ResultScreenState extends State<ResultScreen> {
  /// Re-entry guard for the primary CTA. Rapid taps on "Try this look
  /// on me" / "Get your full look" otherwise call `Navigator.push`
  /// multiple times — stacking N copies of OnboardingSelfieScreen
  /// (fresh flow) or FullLookScreen (history flow) on top of this
  /// route. Forward navigation later wipes the stack via
  /// pushAndRemoveUntil so the bug is invisible in the happy path,
  /// but if the user backs out of the next screen they walk through
  /// the duplicates instead of returning here. Released on this
  /// State's next build cycle via a post-frame callback — by then
  /// the pushed route has completed its enter animation.
  bool _navigating = false;

  PersonaResult get result => widget.result;

  void _releaseNavigationGuard() {
    if (!mounted) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _navigating = false;
    });
  }

  /// "Try this look on me". Always goes through the camera, also when an old
  /// selfie is on file: the user has just learned their persona, and the next
  /// beat is "now look at me, I'll paint you". Straight to the look with a
  /// stale selfie, the button felt broken.
  void _onPrimaryCta(BuildContext context) {
    if (_navigating) return;
    _navigating = true;
    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => OnboardingSelfieScreen(freshResult: result),
      ),
    );
    _releaseNavigationGuard();
  }

  /// "Maybe later" — exit the post-quiz fresh flow into MainShell
  /// without capturing a selfie. The result has already been added to
  /// `ResultsScope.history`, so the persona is preserved and re-
  /// surfaceable from Profile / past-results. Replaces the entire
  /// stack so back from MainShell doesn't pop into the result screen.
  void _skipToHome(BuildContext context) {
    Navigator.of(context).pushAndRemoveUntil(
      ShellRoute(builder: (_) => const MainShell()),
      (_) => false,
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
      body: EdgeFadeMask(
        bottom: false,
        child: Stack(
          fit: StackFit.expand,
          children: [
            const GlowBackdrop(),
            SafeArea(
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: AppSpace.xl),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    // Content cards (Hero / Rings / About You) stack
                    // tight with fixed AppSpace.md gaps. Two Spacers —
                    // one above Hero, one below About You — center the
                    // 3-card group vertically in the space above the
                    // CTA pair, while CTA stays pinned to the bottom
                    // of the SafeArea. Try-this-look + Maybe later sit
                    // as a tight pair (one decision, two options).
                    const Spacer(),
                    _Hero(result: result)
                        .animate()
                        .fadeIn(duration: 420.ms)
                        .slideY(
                          begin: 0.08,
                          end: 0,
                          duration: 420.ms,
                          curve: Curves.easeOut,
                        ),
                    const SizedBox(height: AppSpace.md),
                    DimensionRings(
                      result: result,
                    ).animate().fadeIn(delay: 140.ms, duration: 460.ms),
                    const SizedBox(height: AppSpace.md),
                    Builder(
                      builder: (context) {
                        final aboutYou =
                            ArchetypeScope.of(
                              context,
                            ).bundle(result.archetypeId)?.aboutYou ??
                            '';
                        return FrostedCard(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Text(
                                AppLocalizations.of(
                                  context,
                                )!.resultAboutYouEyebrow,
                                style: AppText.eyebrow(),
                              ),
                              const SizedBox(height: AppSpace.xs),
                              Text(
                                aboutYou,
                                maxLines: 6,
                                overflow: TextOverflow.fade,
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
                      },
                    ).animate().fadeIn(delay: 240.ms, duration: 460.ms),
                    const Spacer(),
                    PillButton(
                      label: AppLocalizations.of(
                        context,
                      )!.resultCtaTryLookOnMe,
                      onPressed: () => _onPrimaryCta(context),
                      trailingIcon: Icons.arrow_forward_rounded,
                    ).animate().fadeIn(delay: 360.ms, duration: 420.ms),
                    const SizedBox(height: AppSpace.sm),
                    Center(
                      child: TextButton(
                        onPressed: () => _skipToHome(context),
                        style: TextButton.styleFrom(
                          padding: const EdgeInsets.symmetric(
                            horizontal: AppSpace.lg,
                            vertical: AppSpace.xs,
                          ),
                          minimumSize: Size.zero,
                          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                        ),
                        child: Text(
                          AppLocalizations.of(context)!.resultCtaMaybeLater,
                          style: appText(
                            13,
                            FontWeight.w500,
                            color: brand.inkSoft,
                            letterSpacing: 0.2,
                          ),
                        ),
                      ),
                    ).animate().fadeIn(delay: 440.ms, duration: 420.ms),
                  ],
                ),
              ),
            ),
          ],
        ),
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
        AppSpace.xl,
        AppSpace.xl,
        AppSpace.xl,
        AppSpace.xl,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          Text(
            AppLocalizations.of(context)!.resultYourPersonaEyebrow,
            style: AppText.eyebrow().copyWith(color: brand.accentHi),
          ),
          const SizedBox(height: AppSpace.xs),
          Container(height: 1, width: 32, color: brand.accentHi),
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
              style: appText(
                44,
                FontWeight.w900,
                fontFamily: fontPlayfair,
                color: brand.ink,
                height: 1.05,
                letterSpacing: -0.5,
                fontStyle: FontStyle.italic,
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
