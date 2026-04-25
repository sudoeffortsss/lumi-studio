import 'dart:ui';
import 'package:flutter/material.dart';
import 'tokens.dart';

/// Glass card — BackdropFilter blur + translucent white fill.
/// Colors emerge at render time over the gradient; do not hard-code the
/// resulting gray.
class FrostedCard extends StatelessWidget {
  final Widget child;
  final EdgeInsetsGeometry padding;
  final double radius;
  final double blurSigma;
  final double whiteAlpha;
  const FrostedCard({
    super.key,
    required this.child,
    this.padding = const EdgeInsets.all(20),
    this.radius = AppRadius.lg,
    this.blurSigma = 20,
    this.whiteAlpha = 0.35,
  });

  @override
  Widget build(BuildContext context) {
    return ClipRRect(
      borderRadius: BorderRadius.circular(radius),
      child: BackdropFilter(
        filter: ImageFilter.blur(sigmaX: blurSigma, sigmaY: blurSigma),
        child: CustomPaint(
          // Diagonal-gradient stroke: bright at TL + BR corners, faint
          // through the middle. Reads as light entering top-left and
          // refracting out bottom-right — gives the card a subtle 3D
          // glass edge instead of a flat ringed outline.
          foregroundPainter: _GlassEdgePainter(radius: radius),
          child: Container(
            padding: padding,
            decoration: BoxDecoration(
              color: Colors.white.withValues(alpha: whiteAlpha),
              borderRadius: BorderRadius.circular(radius),
            ),
            child: child,
          ),
        ),
      ),
    );
  }
}

class _GlassEdgePainter extends CustomPainter {
  static const double _stroke = 1.2;
  final double radius;
  const _GlassEdgePainter({required this.radius});

  @override
  void paint(Canvas canvas, Size size) {
    const inset = _stroke / 2;
    final rect = Rect.fromLTWH(
      inset,
      inset,
      size.width - _stroke,
      size.height - _stroke,
    );
    final rrect = RRect.fromRectAndRadius(rect, Radius.circular(radius));
    final paint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = _stroke
      ..shader = LinearGradient(
        begin: Alignment.topLeft,
        end: Alignment.bottomRight,
        stops: const [0.0, 0.5, 1.0],
        colors: [
          Colors.white.withValues(alpha: 0.95),
          Colors.white.withValues(alpha: 0.30),
          Colors.white.withValues(alpha: 0.95),
        ],
      ).createShader(rect);
    canvas.drawRRect(rrect, paint);
  }

  @override
  bool shouldRepaint(_GlassEdgePainter oldDelegate) =>
      oldDelegate.radius != radius;
}

class SolidCard extends StatelessWidget {
  final Widget child;
  final EdgeInsetsGeometry padding;
  final double radius;
  const SolidCard({
    super.key,
    required this.child,
    this.padding = const EdgeInsets.all(20),
    this.radius = AppRadius.lg,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: padding,
      decoration: BoxDecoration(
        color: brand.card,
        borderRadius: BorderRadius.circular(radius),
        boxShadow: const [AppShadow.soft],
      ),
      child: child,
    );
  }
}
