import 'dart:ui';

import 'package:flutter/material.dart';
import 'tokens.dart';

/// Subtly inset glass surface — the chip sits *almost* flush with the
/// cream bg, only suggesting a recess via the lightest possible tint
/// at the inner edges. Centre 50%×50% stays untinted (= pure backdrop
/// blur), so the chip reads as a piece of glass dropped into a slot
/// rather than a tile lifted on top.
///
/// Eight layers, painted bottom → top:
///   1. ClipRRect — confines blur + gradients + rim to the rounded
///      shape so nothing bleeds past the corners.
///   2. BackdropFilter blur 24 — frosts the bg behind the chip.
///   3. Left wall shadow — LinearGradient L→R, stops [0, 0.25],
///      colors [black α 0.05, transparent]. Only the leftmost 25%
///      of the chip darkens; rest is fully clear.
///   4. Top wall shadow — LinearGradient T→B, stops [0, 0.25],
///      colors [black α 0.05, transparent]. Mirror on top edge.
///      Layers 3 + 4 overlap in the TL corner → deepest shadow there.
///   5. Right wall light — LinearGradient L→R, stops [0.75, 1.0],
///      colors [transparent, white α 0.08]. Only the rightmost 25%
///      brightens.
///   6. Bottom wall light — LinearGradient T→B, stops [0.75, 1.0],
///      colors [transparent, white α 0.08]. 5 + 6 overlap at BR
///      corner → brightest spot. TR + BL get one of each, cancelling
///      to roughly neutral.
///   7. Content (Padding > child) — sets intrinsic size.
///   8. White rim (CustomPaint, two open path segments wrapping CW)
///      — line on every edge + TL + BR corners, deliberately
///      *skipping* TR + BL corner arcs. Each segment splits 6/88/6
///      with both ends tapered: width AND alpha shrink in lockstep
///      from full (1.6pt × α 1.0) to filament (0.5pt × α 0.45) at
///      the gap, mimicking how light catches a real card edge thinner
///      where it falls off.
///
/// No drop shadow, no heavy inner shadow — the chip is barely pressed
/// in, not deeply recessed. To use:
///
///     GlassPanel(
///       padding: const EdgeInsets.all(AppSpace.xl),
///       child: Column(...),
///     )
///
/// Tune any layer here and every glass panel in the app picks it up.
/// `GlassChip` (the circular sibling) lives next door in
/// `glass_chip.dart` — same material family, do not invent a new
/// glass aesthetic.
class GlassPanel extends StatelessWidget {
  final Widget child;
  final EdgeInsetsGeometry padding;
  final double radius;

  /// Backdrop blur strength. 24 default; lower for less frosted feel.
  final double blurSigma;

  /// Fraction of each rim segment's length spent fading in/out near the
  /// TR + BL gaps. Smaller = white line extends closer to the gap (gap
  /// looks tighter); larger = longer taper, more visible gap.
  /// Default 0.06 (canonical). Try ~0.025 on small/circular surfaces
  /// where the default gap reads too open.
  final double rimFadeFrac;

  const GlassPanel({
    super.key,
    required this.child,
    this.padding = const EdgeInsets.all(AppSpace.lg),
    this.radius = AppRadius.lg,
    this.blurSigma = 24,
    this.rimFadeFrac = 0.06,
  });

  @override
  Widget build(BuildContext context) {
    final r = BorderRadius.circular(radius);
    return ClipRRect(
      borderRadius: r,
      child: BackdropFilter(
        filter: ImageFilter.blur(sigmaX: blurSigma, sigmaY: blurSigma),
        child: Stack(
          children: [
            // ── Left inner-wall shadow ──────────────────────────
            // Edge-aligned linear: alpha 0.08 at left → 0 at right.
            // The left inner wall of the recess sits in cast shadow
            // along its full length (back-facing relative to the
            // upper-left light source). Linear inward fade reads as
            // a wall in shadow, not a corner darkening.
            Positioned.fill(
              child: IgnorePointer(
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    gradient: LinearGradient(
                      begin: Alignment.centerLeft,
                      end: Alignment.centerRight,
                      stops: const [0.0, 0.25],
                      colors: [
                        Colors.black.withValues(alpha: 0.05),
                        Colors.black.withValues(alpha: 0.0),
                      ],
                    ),
                  ),
                ),
              ),
            ),
            // ── Top inner-wall shadow ───────────────────────────
            // Mirror on the top wall: B→T fade, darker near the top
            // edge. TL corner = both shadow layers overlap, the
            // deepest point. Symmetric to how the BR corner gets
            // both light layers.
            Positioned.fill(
              child: IgnorePointer(
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    gradient: LinearGradient(
                      begin: Alignment.topCenter,
                      end: Alignment.bottomCenter,
                      stops: const [0.0, 0.25],
                      colors: [
                        Colors.black.withValues(alpha: 0.05),
                        Colors.black.withValues(alpha: 0.0),
                      ],
                    ),
                  ),
                ),
              ),
            ),
            // ── Right inner-wall light ──────────────────────────
            // Edge-aligned linear: alpha 0 at left → 0.08 at right.
            // The right inner wall of the recess catches reflected
            // light along its full length, not concentrated in a
            // corner — so a linear fade inward reads more like a
            // wall than the previous radial-from-corner.
            Positioned.fill(
              child: IgnorePointer(
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    gradient: LinearGradient(
                      begin: Alignment.centerLeft,
                      end: Alignment.centerRight,
                      stops: const [0.75, 1.0],
                      colors: [
                        Colors.white.withValues(alpha: 0.0),
                        Colors.white.withValues(alpha: 0.08),
                      ],
                    ),
                  ),
                ),
              ),
            ),
            // ── Bottom inner-wall light ─────────────────────────
            // Same idea on the bottom wall: T→B fade, brighter near
            // the bottom edge. Where this overlaps the right-wall
            // gradient (bottom-right area) the alphas add → that
            // corner naturally becomes the brightest spot, which
            // matches the physics of two front-facing inner walls
            // meeting.
            Positioned.fill(
              child: IgnorePointer(
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    gradient: LinearGradient(
                      begin: Alignment.topCenter,
                      end: Alignment.bottomCenter,
                      stops: const [0.75, 1.0],
                      colors: [
                        Colors.white.withValues(alpha: 0.0),
                        Colors.white.withValues(alpha: 0.08),
                      ],
                    ),
                  ),
                ),
              ),
            ),
            // ── Content ─────────────────────────────────────────
            Padding(padding: padding, child: child),
            // ── White rim with TR + BL gaps ─────────────────────
            Positioned.fill(
              child: IgnorePointer(
                child: CustomPaint(
                  painter: _GlassRimPainter(
                    radius: radius,
                    fadeFrac: rimFadeFrac,
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Two open arcs wrapping CW around the panel, deliberately skipping
/// the TR + BL corners. Each arc has a 10% fade-in at its start and
/// a 10% fade-out at its end so the line dissolves into the bg
/// approaching the gap, no hard cut-off. Solid white α 0.85 in the
/// middle 80%.
class _GlassRimPainter extends CustomPainter {
  final double radius;
  final double fadeFrac;
  const _GlassRimPainter({required this.radius, this.fadeFrac = 0.06});

  static const double _rimAlpha = 1.0;
  /// Alpha the fade tapers down to (instead of fully transparent).
  /// Keeps the rim visibly *present* at the TR + BL gaps — it just
  /// dims, not disappears.
  static const double _fadeEndAlpha = 0.45;
  static const double _stroke = 1.6;
  /// How many pieces each fade region is split into for stroke-width
  /// tapering. More pieces = smoother taper, more draw calls.
  static const int _taperPieces = 5;
  /// Stroke width multiplier at the thinnest (tip) end of a fade.
  /// 0.30 means the line gets ~30% as thick at the gap as it is in
  /// the solid middle, mimicking how light catches a real card edge
  /// thinner where it falls off.
  static const double _tipWidthRatio = 0.30;

  @override
  void paint(Canvas canvas, Size size) {
    const inset = _stroke / 2;
    final r = radius;
    final left = inset;
    final top = inset;
    final right = size.width - inset;
    final bottom = size.height - inset;
    final cr = r - inset;

    // fadeFrac == 0 → fully closed rim. The two-segment path only
    // covers the TL + BR corner arcs; with no taper to lean on, the
    // TR + BL arcs would still be missing. Draw a single closed RRect
    // stroke instead.
    if (fadeFrac <= 0) {
      canvas.drawRRect(
        RRect.fromRectAndRadius(
          Rect.fromLTRB(left, top, right, bottom),
          Radius.circular(cr),
        ),
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = _stroke
          ..color = Colors.white.withValues(alpha: _rimAlpha),
      );
      return;
    }

    // α — left edge → TL → top edge, stops before TR.
    final pathA = Path()
      ..moveTo(left, bottom - r)
      ..lineTo(left, top + r)
      ..arcToPoint(
        Offset(left + r, top),
        radius: Radius.circular(cr),
        clockwise: true,
      )
      ..lineTo(right - r, top);

    // β — right edge → BR → bottom edge, stops before BL.
    final pathB = Path()
      ..moveTo(right, top + r)
      ..lineTo(right, bottom - r)
      ..arcToPoint(
        Offset(right - r, bottom),
        radius: Radius.circular(cr),
        clockwise: true,
      )
      ..lineTo(left + r, bottom);

    _drawSegment(
      canvas,
      pathA,
      fadeInBegin: Alignment.bottomCenter,
      fadeInEnd: Alignment.topCenter,
      fadeOutBegin: Alignment.centerLeft,
      fadeOutEnd: Alignment.centerRight,
    );

    _drawSegment(
      canvas,
      pathB,
      fadeInBegin: Alignment.topCenter,
      fadeInEnd: Alignment.bottomCenter,
      fadeOutBegin: Alignment.centerRight,
      fadeOutEnd: Alignment.centerLeft,
    );
  }

  void _drawSegment(
    Canvas canvas,
    Path path, {
    required Alignment fadeInBegin,
    required Alignment fadeInEnd,
    required Alignment fadeOutBegin,
    required Alignment fadeOutEnd,
  }) {
    for (final metric in path.computeMetrics()) {
      final L = metric.length;
      final inEnd = L * fadeFrac;
      final outStart = L * (1 - fadeFrac);

      // Solid 88% middle, full width.
      canvas.drawPath(
        metric.extractPath(inEnd, outStart),
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = _stroke
          ..color = Colors.white.withValues(alpha: _rimAlpha),
      );

      // Fade-in (start of segment, near a gap): walks the path from
      // d=0 (tip) → d=inEnd (solid). Alpha climbs and stroke width
      // thickens together, so the line emerges thin and dim from
      // the gap and reaches full thickness by the time it joins the
      // solid middle.
      _drawTaperedFade(
        canvas,
        metric,
        startDist: 0,
        endDist: inEnd,
        begin: fadeInBegin,
        end: fadeInEnd,
        startAlpha: _fadeEndAlpha,
        endAlpha: _rimAlpha,
      );

      // Fade-out (end of segment, approaching the next gap): mirror.
      _drawTaperedFade(
        canvas,
        metric,
        startDist: outStart,
        endDist: L,
        begin: fadeOutBegin,
        end: fadeOutEnd,
        startAlpha: _rimAlpha,
        endAlpha: _fadeEndAlpha,
      );
    }
  }

  /// Draws a fade region as N short sub-strokes whose width *and*
  /// alpha both interpolate. Width follows alpha — full where alpha
  /// is full, [_tipWidthRatio]×stroke where alpha is at
  /// [_fadeEndAlpha] — so the rim tapers to a thin filament at the
  /// gaps the way light pinches off the corner of a real card.
  void _drawTaperedFade(
    Canvas canvas,
    PathMetric metric, {
    required double startDist,
    required double endDist,
    required Alignment begin,
    required Alignment end,
    required double startAlpha,
    required double endAlpha,
  }) {
    final span = endDist - startDist;
    final alphaSpan = _rimAlpha - _fadeEndAlpha;
    for (var i = 0; i < _taperPieces; i++) {
      final t0 = i / _taperPieces;
      final t1 = (i + 1) / _taperPieces;
      final d0 = startDist + span * t0;
      final d1 = startDist + span * t1;
      final sub = metric.extractPath(d0, d1);

      final a0 = startAlpha + (endAlpha - startAlpha) * t0;
      final a1 = startAlpha + (endAlpha - startAlpha) * t1;
      final aMid = (a0 + a1) / 2;

      // Width factor in [0,1]: 1 at α=_rimAlpha, 0 at α=_fadeEndAlpha.
      final wFactor = ((aMid - _fadeEndAlpha) / alphaSpan).clamp(0.0, 1.0);
      final width = _stroke *
          (_tipWidthRatio + (1.0 - _tipWidthRatio) * wFactor);

      final bounds = sub.getBounds().inflate(2);
      canvas.drawPath(
        sub,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = width
          ..strokeCap = StrokeCap.round
          ..shader = LinearGradient(
            begin: begin,
            end: end,
            colors: [
              Colors.white.withValues(alpha: a0),
              Colors.white.withValues(alpha: a1),
            ],
          ).createShader(bounds),
      );
    }
  }

  @override
  bool shouldRepaint(covariant _GlassRimPainter old) =>
      old.radius != radius || old.fadeFrac != fadeFrac;
}
