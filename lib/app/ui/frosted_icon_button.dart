import 'dart:ui';

import 'package:flutter/material.dart';

/// Frosted-glass circular icon button — the generic affordance behind
/// back arrows, close buttons, and any other top-level glyph action
/// that should read as part of the app's glass material family.
///
/// Uses the same BackdropFilter + white@0.22 body + TL/BR bright-white
/// edge gradient as [FrostedCard] and [GlassNavBar] so every glass
/// surface in the product shares one light-refraction language.
class FrostedIconButton extends StatelessWidget {
  final IconData icon;
  final VoidCallback onTap;
  final double size;
  final double iconSize;
  final Color iconColor;

  const FrostedIconButton({
    super.key,
    required this.icon,
    required this.onTap,
    this.size = 44,
    this.iconSize = 20,
    this.iconColor = Colors.white,
  });

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      behavior: HitTestBehavior.opaque,
      child: ClipOval(
        child: BackdropFilter(
          filter: ImageFilter.blur(sigmaX: 18, sigmaY: 18),
          child: CustomPaint(
            foregroundPainter: const _CircleEdgePainter(),
            child: Container(
              width: size,
              height: size,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: Colors.white.withValues(alpha: 0.22),
              ),
              alignment: Alignment.center,
              child: Icon(icon, color: iconColor, size: iconSize),
            ),
          ),
        ),
      ),
    );
  }
}

/// TL→BR diagonal stroke gradient: bright corners, faint middle. Gives
/// the circle a pseudo-3D glass edge consistent with FrostedCard.
class _CircleEdgePainter extends CustomPainter {
  static const double _stroke = 1.2;
  const _CircleEdgePainter();

  @override
  void paint(Canvas canvas, Size size) {
    const inset = _stroke / 2;
    final rect = Rect.fromLTWH(
      inset,
      inset,
      size.width - _stroke,
      size.height - _stroke,
    );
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
    canvas.drawOval(rect, paint);
  }

  @override
  bool shouldRepaint(_CircleEdgePainter oldDelegate) => false;
}
