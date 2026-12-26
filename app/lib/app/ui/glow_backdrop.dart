import 'package:flutter/material.dart';
import 'tokens.dart';

/// Frosted-glass background with a warm light source behind it.
///
/// Three conceptual layers rendered as two widgets:
///   1. Vertical gradient — bottom 2/3 is [brand.bg2] (flat grey glass body),
///      top 1/3 transitions up to [brand.bg1] (creamy white, where light leaks
///      through the frosted surface).
///   2. Radial glow — [brand.accent] at low alpha, centered upper-middle,
///      simulating an orange light source diffused through the glass.
///
/// Tune knobs live here (stops, alphas, glow center/radius) rather than in
/// the spec, since they describe render composition, not palette.
class GlowBackdrop extends StatelessWidget {
  /// When false, skip the warm radial bloom and render only the
  /// vertical cream→grey body. Used on screens where foreground
  /// content (e.g. the selfie viewfinder) sits exactly where the
  /// bloom lands and the halo competes with it.
  final bool glow;

  /// Where the radial bloom is centered, in alignment space (-1..1).
  /// Default targets the upper-right quadrant — the bloom diffuses
  /// across that corner softly rather than pinpointing one spot. Pass
  /// a different alignment per-screen if you want the bloom to anchor
  /// somewhere else; only used when [glow] is true.
  final Alignment glowAlignment;

  const GlowBackdrop({
    super.key,
    this.glow = true,
    this.glowAlignment = const Alignment(0.7, -0.55),
  });

  @override
  Widget build(BuildContext context) {
    return Stack(
      fit: StackFit.expand,
      children: [
        // Layer 1 — glass body: solid cream through the top third, then a
        // long gentle transition down to grey at the bottom edge. Midpoint
        // reads as "partly cream", not yet committed to grey.
        DecoratedBox(
          decoration: BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.topCenter,
              end: Alignment.bottomCenter,
              colors: [brand.bg1, brand.bg1, brand.bg2],
              stops: const [0.0, 0.33, 1.0],
            ),
          ),
        ),
        // Layer 2 — soft warm wash. Single-color radial that diffuses
        // gently across the upper-right corner; no hot inner core, the
        // whole bloom is one breath of accentHi fading to transparent.
        // Wide radius so the light reads as ambient atmosphere, not a
        // pinpoint stage spot.
        if (glow)
          DecoratedBox(
            decoration: BoxDecoration(
              gradient: RadialGradient(
                center: glowAlignment,
                radius: 0.75,
                colors: [
                  brand.accentHi.withValues(alpha: 0.22),
                  brand.accentHi.withValues(alpha: 0.07),
                  brand.accentHi.withValues(alpha: 0.0),
                ],
                stops: const [0.0, 0.55, 1.0],
              ),
            ),
          ),
      ],
    );
  }
}
