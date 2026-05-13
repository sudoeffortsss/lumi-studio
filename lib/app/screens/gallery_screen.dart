import 'package:flutter/material.dart';
import 'package:flutter_animate/flutter_animate.dart';
import 'package:google_fonts/google_fonts.dart';

import '../../l10n/app_localizations.dart';
import '../data/look_bundle_repository.dart';
import '../models/look_bundle.dart';
import '../ui/frosted_card.dart';
import '../ui/glow_backdrop.dart';
import '../ui/smart_look_image.dart';
import '../ui/tokens.dart';
import 'try_on_selfie_screen.dart';

/// Gallery — the full Lumi wardrobe of looks. Lands here first after
/// onboarding's instant-gratification reveal so the user sees "this
/// is a coffee shop, not just a fortune teller." Renders the 10
/// curated looks from `LookBundleScope` as a 2-column scrollable
/// grid; each cell is a portrait-aspect tile of the V1 template
/// render with title + tagline laid over a bottom-anchored vignette
/// for legibility.
///
/// Tapping a tile pushes [FullLookScreen] for that exact look —
/// confirms "this is the look I just selected" because the
/// FullLook hero photo falls back to the same `look.imageAsset`
/// when no live Gemini job is bound to that archetype.
class GalleryScreen extends StatefulWidget {
  const GalleryScreen({super.key});

  @override
  State<GalleryScreen> createState() => _GalleryScreenState();
}

class _GalleryScreenState extends State<GalleryScreen>
    with AutomaticKeepAliveClientMixin {
  /// Keep this tab mounted across PageView swipes so the grid's
  /// staggered fade-in animation only plays once per session, and
  /// asset image decode caches don't churn.
  @override
  bool get wantKeepAlive => true;

  @override
  Widget build(BuildContext context) {
    super.build(context);
    final repo = LookBundleScope.of(context);
    final looks = repo.all;

    return Scaffold(
      body: Stack(
        fit: StackFit.expand,
        children: [
          const GlowBackdrop(),
          // Edge-to-edge: scroll grid extends behind the status bar;
          // the eyebrow + title get a top inset equal to the status-
          // bar height + AppSpace.md so they land in the same visual
          // spot as before.
          SafeArea(
            top: false,
            child: Padding(
              padding: EdgeInsets.fromLTRB(
                  AppSpace.xl,
                  MediaQuery.of(context).padding.top + AppSpace.md,
                  AppSpace.xl,
                  0),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    AppLocalizations.of(context)!.galleryEyebrow,
                    style: AppText.eyebrow(),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    AppLocalizations.of(context)!.galleryTitle,
                    style: AppText.title(),
                  ),
                  const SizedBox(height: AppSpace.lg),
                  Expanded(
                    child: looks.isEmpty
                        ? const _EmptyGallery()
                        : _LookGrid(looks: looks),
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

/// 2-column scrollable grid. Bottom padding clears the GlassNavBar
/// (~112pt: nav bar height + safe-area inset + breathing room) so
/// the last row scrolls past the chrome cleanly.
class _LookGrid extends StatelessWidget {
  final List<LookBundle> looks;
  const _LookGrid({required this.looks});

  @override
  Widget build(BuildContext context) {
    return GridView.builder(
      padding: const EdgeInsets.only(bottom: 112),
      physics: const BouncingScrollPhysics(),
      gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
        crossAxisCount: 2,
        crossAxisSpacing: AppSpace.md,
        mainAxisSpacing: AppSpace.md,
        // 0.78 ≈ 4:5.1 portrait — matches typical face-portrait V1
        // renders without cropping the chin or forehead. Slight tall-
        // bias gives room for the title + tagline overlay.
        childAspectRatio: 0.78,
      ),
      itemCount: looks.length,
      itemBuilder: (context, i) {
        final look = looks[i];
        return _LookCell(
          look: look,
          // Stagger entrance so the grid feels assembled rather than
          // popped into place. 50ms per index plays the whole 10-card
          // grid in under half a second.
          animationDelay: Duration(milliseconds: 50 * i),
        );
      },
    );
  }
}

class _LookCell extends StatelessWidget {
  final LookBundle look;
  final Duration animationDelay;
  const _LookCell({
    required this.look,
    required this.animationDelay,
  });

  void _open(BuildContext context) {
    // Gallery → TryOnSelfieScreen (camera/library/saved-selfie chooser)
    // → /api/generate keyed on this look's template id → FullLookScreen
    // observes the in-flight job. Direct push to FullLook would skip
    // the per-look try-on capture the user expects on a Gallery tap.
    //
    // Goes through TryOnSelfieScreen.open so trial-exhausted users get
    // the paywall on tap (no flicker of the camera screen first).
    TryOnSelfieScreen.open(context, templateId: look.id);
  }

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: () => _open(context),
      behavior: HitTestBehavior.opaque,
      child: ClipRRect(
        borderRadius: BorderRadius.circular(AppRadius.md),
        child: Stack(
          fit: StackFit.expand,
          children: [
            // Look photo. Top-biased alignment matches the FullLook
            // hero crop so a tile and its destination read as the
            // same image. SmartLookImage handles both bundled assets
            // (V1 IPA-shipped looks) and remote URLs (post-2026-05-03
            // pipeline-published templates) with the same visual fit.
            SmartLookImage(
              look.imageAsset,
              fit: BoxFit.cover,
              alignment: const Alignment(0, -0.55),
            ),
            // Bottom vignette — black-fade so the title + tagline
            // read against any underlying photo (Gilda's gold-lit
            // skin and Pure's cool oxygen complexion both need it).
            const Positioned.fill(
              child: IgnorePointer(
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    gradient: LinearGradient(
                      begin: Alignment.topCenter,
                      end: Alignment.bottomCenter,
                      stops: [0.45, 1.0],
                      colors: [
                        Color(0x00000000),
                        Color(0x99000000),
                      ],
                    ),
                  ),
                ),
              ),
            ),
            // Title anchored bottom-left, slightly tucked toward the
            // edge. Tagline removed (2-col cells are short on
            // vertical real-estate). Title alone carries enough
            // identity at this scale.
            Positioned(
              left: AppSpace.md,
              right: AppSpace.md,
              bottom: AppSpace.sm,
              child: Text(
                look.title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: GoogleFonts.playfairDisplay(
                  // Slightly veiled white — recedes into the photo
                  // instead of asserting itself like a caption block.
                  color: Colors.white.withValues(alpha: 0.82),
                  fontSize: 18,
                  fontWeight: FontWeight.w900,
                  fontStyle: FontStyle.italic,
                  height: 1.05,
                  letterSpacing: -0.2,
                ),
              ),
            ),
          ],
        ),
      ),
    )
        .animate(delay: animationDelay)
        .fadeIn(duration: 320.ms)
        .slideY(
          begin: 0.06,
          end: 0,
          duration: 320.ms,
          curve: Curves.easeOut,
        );
  }
}

/// Shown if the LookBundle repository hasn't loaded yet (rare —
/// `_boot()` awaits `loadSeed()` before splash dismisses) or has
/// loaded zero looks (asset registration regression like the
/// 2026-04-26 pubspec bug). Mirrors the prior placeholder styling
/// so the screen never reads as broken.
class _EmptyGallery extends StatelessWidget {
  const _EmptyGallery();

  @override
  Widget build(BuildContext context) {
    return Center(
      child: FrostedCard(
        padding: const EdgeInsets.all(AppSpace.xxl),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.collections_outlined,
                size: 56, color: brand.accent),
            const SizedBox(height: AppSpace.md),
            Text(
              AppLocalizations.of(context)!.galleryTitle,
              style: AppText.subtitle(),
            ),
            const SizedBox(height: AppSpace.xs),
            Text(
              AppLocalizations.of(context)!.galleryEmptyError,
              textAlign: TextAlign.center,
              style: AppText.bodySoft(),
            ),
          ],
        ),
      ),
    );
  }
}
