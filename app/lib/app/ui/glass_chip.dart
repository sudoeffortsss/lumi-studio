import 'package:flutter/material.dart';

/// Circular frosted-glass chip — the canonical "inactive NavChip /
/// camera-chip" pebble. Translucent black fill + short-range TL/BR
/// black corner smudges + bright TL/BR white rim + white icon.
///
/// One visual language for all glass-pebble action buttons in the
/// product. Tune the painter here; anywhere else that wants this
/// aesthetic should compose this widget, not re-implement the paint.
///
/// **fillAlpha contract**:
///   • Default `0.10` matches the GlassNavBar inactive nav chip
///     pixel-for-pixel. Every cream-backdrop usage (onboarding /
///     quiz / home / result / profile) inherits this depth.
///   • Pass `0.22` only when the chip sits over a dark backdrop
///     (FullLook bottom panel) — the lighter default is hard to see
///     against a dark gradient.
class GlassChip extends StatelessWidget {
  final IconData icon;
  final VoidCallback onTap;
  final double size;
  final double iconSize;
  final Color iconColor;
  final bool enabled;
  final double fillAlpha;

  const GlassChip({
    super.key,
    required this.icon,
    required this.onTap,
    this.size = 64,
    this.iconSize = 30,
    this.iconColor = Colors.white,
    this.enabled = true,
    this.fillAlpha = 0.10,
  });

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: enabled ? onTap : null,
      behavior: HitTestBehavior.opaque,
      child: Opacity(
        opacity: enabled ? 1.0 : 0.55,
        child: SizedBox(
          width: size,
          height: size,
          child: CustomPaint(
            painter: _GlassChipPainter(fillAlpha: fillAlpha),
            child: Center(
              child: Icon(icon, color: iconColor, size: iconSize),
            ),
          ),
        ),
      ),
    );
  }
}

class _GlassChipPainter extends CustomPainter {
  final double fillAlpha;
  const _GlassChipPainter({required this.fillAlpha});

  @override
  void paint(Canvas canvas, Size size) {
    final center = Offset(size.width / 2, size.height / 2);
    final radius = size.width / 2;
    final rect = Rect.fromCircle(center: center, radius: radius);

    // Uniform darken — chip reads as a slightly-deeper grey than
    // the bg. 0.10 = nav-bar parity (cream backdrops); 0.22 = dark
    // backdrop variant. See class doc for which to pass when.
    final fillPaint = Paint()
      ..color = Colors.black.withValues(alpha: fillAlpha);
    canvas.drawCircle(center, radius, fillPaint);

    // Short-range TL/BR corner smudges — adds a soft bevel on top
    // of the uniform darken without shifting overall tone.
    final cornerPaint = Paint()
      ..shader = LinearGradient(
        begin: Alignment.topLeft,
        end: Alignment.bottomRight,
        stops: const [0.0, 0.22, 0.78, 1.0],
        colors: [
          Colors.black.withValues(alpha: 0.14),
          Colors.black.withValues(alpha: 0.0),
          Colors.black.withValues(alpha: 0.0),
          Colors.black.withValues(alpha: 0.14),
        ],
      ).createShader(rect);
    canvas.drawCircle(center, radius, cornerPaint);

    // Glass rim — bright white at TL and BR, faint at TR and BL.
    const stroke = 1.3;
    final strokePaint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = stroke
      ..shader = LinearGradient(
        begin: Alignment.topLeft,
        end: Alignment.bottomRight,
        stops: const [0.0, 0.5, 1.0],
        colors: [
          Colors.white.withValues(alpha: 0.95),
          Colors.white.withValues(alpha: 0.15),
          Colors.white.withValues(alpha: 0.95),
        ],
      ).createShader(rect);
    canvas.drawCircle(center, radius - stroke / 2, strokePaint);
  }

  @override
  bool shouldRepaint(covariant _GlassChipPainter oldDelegate) =>
      oldDelegate.fillAlpha != fillAlpha;
}
