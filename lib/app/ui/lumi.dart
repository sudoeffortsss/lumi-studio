import 'dart:math';

import 'package:flutter/material.dart';

import 'frosted_mascot.dart';
import 'tokens.dart';

/// Lumi — the product's mascot. A [FrostedMascot] face wrapped in a
/// twinkling apricot stardust orbit (the "halo"). The orbit is part of
/// Lumi's identity — never render the face without it.
///
/// **Canonical proportion: outer 160 / face 130 (= 0.8125).**
/// This ratio comes from the selfie-screen rendering, where the face
/// gradient and the stardust orbit visually balance. New mascot sites
/// should use the defaults — overrides should preserve the same ratio
/// (e.g. for a hero placement scale both to 200/162, not 220/130).
/// Breaking the ratio either pushes the orbit too far off the face or
/// lets the gradient's pale rim dominate.
///
/// Tunable knobs:
///   • [size] — outer box; stardust orbit fills this rectangle.
///   • [mascotSize] — inner face. Keep at ~0.81 of [size].
///   • [tilt] — small clockwise (negative) rotation on the face for
///     character. Stardust does not tilt with the face.
///   • [gazeBias] — points the eyes at an offscreen target.
///   • [ring] — passes through to [FrostedMascot]'s white outline ring.
///   • [gradientRadius] — face radial-gradient extent. Default 0.72.
///     Almost never needs an override; mostly an escape hatch for
///     placements over unusually dark backgrounds.
class Lumi extends StatefulWidget {
  final double size;
  final double mascotSize;
  final double tilt;
  final Alignment? gazeBias;
  final bool ring;
  /// Passthrough for [FrostedMascot.reactiveShake] — eyes mirror a
  /// slider's "no" gesture while the stardust orbit keeps twinkling.
  final int reactiveShake;
  /// Passthrough for [FrostedMascot.reactiveNod] — eyes mirror "yes."
  final int reactiveNod;
  /// Stardust thinning. 1 = full orbit (~15 dots, the canonical look).
  /// 2 = every other dot, 3 = every third, etc. Use ≥3 on screens
  /// where the orbit should read as a quiet accent rather than the
  /// hero — e.g. the quiz, where Lumi is a small companion above the
  /// question and a full halo would compete with the slider.
  final int dotStride;
  /// Passthrough for [FrostedMascot.gradientRadius] — push >= 1.0 to
  /// keep the face saturated when Lumi sits over a darker background
  /// region that washes out the default pale apricot rim.
  final double gradientRadius;
  /// Passthrough for [FrostedMascot.lockGaze] — pin the eyes dead-
  /// center facing camera, no Lissajous drift. Use on splash / hero.
  final bool lockGaze;
  /// Passthrough for [FrostedMascot.wink] — only the right eye blinks
  /// (left stays open). Reads as a wink, not a blink.
  final bool wink;
  /// Passthrough for [FrostedMascot.blinkSpeed] — multiplier on blink
  /// frequency. Splash uses ~3-4 to guarantee at least one wink during
  /// its 1.5s lifespan.
  final double blinkSpeed;

  /// When false, suppresses the stardust orbit entirely — only the
  /// FrostedMascot face renders. Defaults to true (the canonical
  /// halo'd Lumi). Use sparingly: the orbit is part of Lumi's
  /// identity. Reserved for dense layouts where the orbit would
  /// crowd nearby controls.
  final bool showHalo;

  const Lumi({
    super.key,
    this.size = 160,
    this.mascotSize = 130,
    this.tilt = -0.09,
    this.gazeBias,
    this.ring = false,
    this.reactiveShake = 0,
    this.reactiveNod = 0,
    this.dotStride = 1,
    this.gradientRadius = 0.72,
    this.lockGaze = false,
    this.wink = false,
    this.blinkSpeed = 1.0,
    this.showHalo = true,
  });

  @override
  State<Lumi> createState() => _LumiState();
}

class _LumiState extends State<Lumi>
    with SingleTickerProviderStateMixin {
  late final AnimationController _twinkle;

  @override
  void initState() {
    super.initState();
    // Long cycle so each dot breathes slowly; per-dot phase offsets
    // inside the painter keep the cluster from pulsing in unison.
    _twinkle = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 4200),
    )..repeat();
  }

  @override
  void dispose() {
    _twinkle.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final face = Center(
      child: Transform.rotate(
        angle: widget.tilt,
        child: FrostedMascot(
          size: widget.mascotSize,
          ring: widget.ring,
          gazeBias: widget.gazeBias,
          reactiveShake: widget.reactiveShake,
          reactiveNod: widget.reactiveNod,
          gradientRadius: widget.gradientRadius,
          lockGaze: widget.lockGaze,
          wink: widget.wink,
          blinkSpeed: widget.blinkSpeed,
        ),
      ),
    );

    // Halo-less variant for dense layouts. Skips both the stardust
    // painter and the AnimatedBuilder rebuild loop.
    if (!widget.showHalo) {
      return SizedBox(
        width: widget.size,
        height: widget.size,
        child: face,
      );
    }

    return SizedBox(
      width: widget.size,
      height: widget.size,
      child: AnimatedBuilder(
        animation: _twinkle,
        builder: (context, child) => CustomPaint(
          painter: _StardustPainter(
            color: brand.accentHi,
            phase: _twinkle.value,
            stride: widget.dotStride,
          ),
          child: child,
        ),
        child: face,
      ),
    );
  }
}

/// Paints an orbit of small apricot dots around Lumi. Positions
/// normalized 0..1 so the pattern scales with the widget box. A few
/// dots carry blur > 0 to read as soft halos instead of hard pips —
/// gives the orbit depth without adding a literal glyph.
class _StardustPainter extends CustomPainter {
  final Color color;

  /// 0..1 global cycle time. Each dot picks up a phase offset derived
  /// from its position so the cluster twinkles out of sync instead of
  /// breathing in unison.
  final double phase;

  /// 1 = paint every dot. N = paint every Nth dot, thinning the orbit.
  final int stride;

  _StardustPainter({
    required this.color,
    required this.phase,
    this.stride = 1,
  });

  // (nx, ny, radius_px, alpha, blur_px)
  static const List<(double, double, double, double, double)> _dots = [
    (0.32, 0.04, 1.8, 0.55, 0.0),
    (0.48, 0.08, 2.6, 0.90, 0.0),
    (0.64, 0.03, 1.5, 0.45, 0.0),
    (0.80, 0.14, 2.2, 0.70, 0.0),
    (0.93, 0.26, 3.2, 0.80, 1.0), // soft halo
    (0.98, 0.46, 1.8, 0.55, 0.0),
    (0.94, 0.68, 2.4, 0.72, 0.0),
    (0.84, 0.86, 3.6, 0.92, 1.2), // soft halo
    (0.62, 0.95, 1.8, 0.55, 0.0),
    (0.42, 0.97, 2.2, 0.70, 0.0),
    (0.20, 0.90, 2.6, 0.82, 0.0),
    (0.05, 0.72, 1.8, 0.50, 0.0),
    (0.02, 0.52, 3.0, 0.88, 0.9), // soft halo
    (0.08, 0.30, 2.0, 0.62, 0.0),
    (0.18, 0.14, 1.6, 0.45, 0.0),
  ];

  @override
  void paint(Canvas canvas, Size size) {
    final s = stride < 1 ? 1 : stride;
    for (var i = 0; i < _dots.length; i++) {
      if (i % s != 0) continue;
      final (nx, ny, r, a, blur) = _dots[i];
      // Per-dot phase: mix nx and ny with incommensurable weights so
      // neighbors don't twinkle in lockstep.
      final dotPhase = (nx * 0.37 + ny * 0.73) % 1.0;
      final angle = (phase + dotPhase) * 2 * pi;
      // Alpha modulation: dot fades between ~30% and 100% of its
      // base alpha over the cycle. Sinusoidal so the breath reads
      // smooth at either extreme.
      final modulation = 0.5 + 0.5 * sin(angle);
      final effectiveAlpha =
          (a * (0.30 + 0.70 * modulation)).clamp(0.0, 1.0);

      final paint = Paint()
        ..color = color.withValues(alpha: effectiveAlpha);
      if (blur > 0) {
        paint.maskFilter = MaskFilter.blur(BlurStyle.normal, blur);
      }
      canvas.drawCircle(
        Offset(nx * size.width, ny * size.height),
        r,
        paint,
      );
    }
  }

  @override
  bool shouldRepaint(covariant _StardustPainter oldDelegate) =>
      oldDelegate.color != color ||
      oldDelegate.phase != phase ||
      oldDelegate.stride != stride;
}
