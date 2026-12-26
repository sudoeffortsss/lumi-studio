import 'package:flutter/material.dart';

import 'tokens.dart';

/// CrownIcon — the "Lumi Queen" mark.
///
/// Three-spike royal crown rendered as a CustomPaint vector (no
/// emoji, no asset PNG — scales crisply at any size and tints to
/// the host's text color via [color]). Used beside the "Lumi Queen"
/// wordmark on PaywallScreen and anywhere subscription branding
/// surfaces.
///
/// Geometry (normalized 0..1 inside the box, painted top-down):
///
///     ◆        ◆        ◆     ← three jewel-tipped spikes (left, mid, mid taller, right)
///     ╲       ╱╲       ╱
///      ╲     ╱  ╲     ╱
///       ╲___╱    ╲___╱        ← V-cuts between spikes
///   ╔═══════════════════╗     ← band (rectangle base)
///   ║   ◦  ◦  ◦  ◦      ║     ← optional dots (jewels) on band
///   ╚═══════════════════╝
///
/// The band sits on the bottom ~35% of the box; the three spikes
/// occupy the top ~65%. Center spike is taller (royal accent).
class CrownIcon extends StatelessWidget {
  /// Outer box size (square). The crown fills this width and uses
  /// only ~80% of the height (it's wider than tall).
  final double size;

  /// Stroke / fill color. Defaults to the brand accent (apricot).
  /// Pass `Colors.white` when placing on the orange paywall card.
  final Color? color;

  /// Whether to render the small jewel dots on the crown band.
  /// Defaults to true. Turn off for tiny sizes (<14pt) where dots
  /// muddy the silhouette.
  final bool showJewels;

  const CrownIcon({
    super.key,
    this.size = 20,
    this.color,
    this.showJewels = true,
  });

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: size,
      height: size,
      child: CustomPaint(
        painter: _CrownPainter(
          color: color ?? brand.accent,
          showJewels: showJewels && size >= 14,
        ),
      ),
    );
  }
}

class _CrownPainter extends CustomPainter {
  final Color color;
  final bool showJewels;

  _CrownPainter({required this.color, required this.showJewels});

  @override
  void paint(Canvas canvas, Size size) {
    final w = size.width;
    final h = size.height;

    // Crown geometry — keep silhouette inside the box with a small
    // top inset so the spikes don't crop on tight layouts.
    final topInset = h * 0.10;
    final bottomY = h * 0.92; // band bottom
    final bandTopY = h * 0.62; // where the band starts (under the spikes)
    final spikeBottomY = bandTopY + h * 0.04; // spikes overlap band slightly

    // Spike X positions (left edge / center / right edge).
    final leftX = w * 0.05;
    final rightX = w * 0.95;
    final midLeftX = w * 0.32;
    final midRightX = w * 0.68;
    final centerX = w * 0.50;

    // Spike top points — center spike is taller (royal accent).
    final leftSpikeTop = Offset(leftX + (rightX - leftX) * 0.05, topInset + h * 0.10);
    final centerSpikeTop = Offset(centerX, topInset);
    final rightSpikeTop = Offset(rightX - (rightX - leftX) * 0.05, topInset + h * 0.10);

    // V-cut bottoms (where the crown dips between spikes).
    final leftVBottom = Offset(midLeftX, bandTopY - h * 0.10);
    final rightVBottom = Offset(midRightX, bandTopY - h * 0.10);

    // Build the crown silhouette as one closed path: left edge up to
    // left spike, down into V, up to center spike, down into right V,
    // up to right spike, down to right edge, across the band bottom,
    // back to left edge. One stroke for the whole crown.
    final path = Path()
      ..moveTo(leftX, spikeBottomY)
      ..lineTo(leftSpikeTop.dx, leftSpikeTop.dy)
      ..lineTo(leftVBottom.dx, leftVBottom.dy)
      ..lineTo(centerSpikeTop.dx, centerSpikeTop.dy)
      ..lineTo(rightVBottom.dx, rightVBottom.dy)
      ..lineTo(rightSpikeTop.dx, rightSpikeTop.dy)
      ..lineTo(rightX, spikeBottomY)
      ..lineTo(rightX, bottomY)
      ..lineTo(leftX, bottomY)
      ..close();

    final fill = Paint()
      ..color = color
      ..style = PaintingStyle.fill
      ..isAntiAlias = true;
    canvas.drawPath(path, fill);

    // Jewel dots on the band — three small circles inset from the
    // band corners. Painted in the inverse of `color` (white when
    // crown is dark, dark-on-light when crown is white). At small
    // sizes (<14pt) we skip these so the silhouette stays crisp.
    if (showJewels) {
      final bandMidY = (bandTopY + bottomY) / 2;
      final dotR = w * 0.045;
      // Punched-out look: paint the dots in the opposite color via
      // a contrast tint. We use a low-alpha inverse of `color` —
      // works on both white-on-orange and orange-on-white card bgs.
      final dotPaint = Paint()
        ..color = _contrastTint(color)
        ..style = PaintingStyle.fill
        ..isAntiAlias = true;
      final positions = [w * 0.28, w * 0.50, w * 0.72];
      for (final x in positions) {
        canvas.drawCircle(Offset(x, bandMidY), dotR, dotPaint);
      }
    }
  }

  /// Pick a contrasting tint for jewel dots: dark-ish on light
  /// crowns, light-ish on dark crowns. Uses HSL lightness on the
  /// base color.
  Color _contrastTint(Color base) {
    final hsl = HSLColor.fromColor(base);
    if (hsl.lightness > 0.65) {
      // Light crown (e.g. white on orange card) → darker dots.
      return base.withValues(alpha: 0.4);
    }
    // Dark crown (e.g. accent on white) → bright dots.
    return Colors.white.withValues(alpha: 0.85);
  }

  @override
  bool shouldRepaint(covariant _CrownPainter old) =>
      old.color != color || old.showJewels != showJewels;
}
