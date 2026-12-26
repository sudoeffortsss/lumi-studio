import 'package:flutter/material.dart';
import 'tokens.dart';

/// Floating 4-chip glass nav bar.
///   • 0 Today    — daily ritual home (Lumi greeting, Today's Edit)
///   • 1 Gallery  — browse all 10 templates (icon: face_3, the
///                  feminine long-hair Material face — semantically
///                  reads as "beauty looks" rather than the generic
///                  "collections" stack icon)
///   • 2 Wardrobe — your creations (icon: collections_rounded —
///                  the previous Gallery icon, which now tracks
///                  the "personal stack" semantic better than it
///                  ever did for templates)
///   • 3 Profile  — persona rings, settings, retake quiz
class GlassNavBar extends StatelessWidget {
  final int activeIndex;
  final ValueChanged<int> onTap;
  const GlassNavBar({
    super.key,
    required this.activeIndex,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        _NavChip(
          icon: Icons.home_outlined,
          activeIcon: Icons.home_rounded,
          active: activeIndex == 0,
          onTap: () => onTap(0),
        ),
        const SizedBox(width: AppSpace.xxs),
        _NavChip(
          // face_3: feminine face with longer hair — best Material
          // proxy for "the beauty templates wall." If a future
          // Material rev introduces a more on-brand icon (lipstick /
          // makeup brush as a filled silhouette), swap here.
          icon: Icons.face_3_outlined,
          activeIcon: Icons.face_3,
          active: activeIndex == 1,
          onTap: () => onTap(1),
        ),
        const SizedBox(width: AppSpace.xxs),
        _NavChip(
          icon: Icons.collections_outlined,
          activeIcon: Icons.collections_rounded,
          active: activeIndex == 2,
          onTap: () => onTap(2),
        ),
        const SizedBox(width: AppSpace.xxs),
        _NavChip(
          icon: Icons.person_outline,
          activeIcon: Icons.person_rounded,
          active: activeIndex == 3,
          onTap: () => onTap(3),
        ),
      ],
    );
  }
}

class _NavChip extends StatelessWidget {
  /// Standard chip uses the icon pair (outline / filled). Home chip
  /// passes [customChild] instead, where the inner content is a
  /// pre-built widget (e.g. FrostedMascot) — its colour is governed
  /// by the widget itself, not by the chip's active/inactive state.
  final IconData? icon;
  final IconData? activeIcon;
  final Widget? customChild;
  final bool active;
  final VoidCallback onTap;
  const _NavChip({
    this.icon,
    this.activeIcon,
    this.customChild,
    required this.active,
    required this.onTap,
  }) : assert(
          customChild != null || (icon != null && activeIcon != null),
          'Provide either customChild or both icon + activeIcon',
        );

  static const double _size = 64;

  @override
  Widget build(BuildContext context) {
    final Widget content = customChild ??
        Icon(
          active ? activeIcon : icon,
          color: active ? brand.accentHi : Colors.white,
          size: active ? 32 : 30,
        );

    if (active) {
      return GestureDetector(
        onTap: onTap,
        behavior: HitTestBehavior.opaque,
        child: Container(
          width: _size,
          height: _size,
          decoration: const BoxDecoration(
            color: Colors.white,
            shape: BoxShape.circle,
            boxShadow: [AppShadow.soft],
          ),
          alignment: Alignment.center,
          child: content,
        ),
      );
    }
    // Inactive chip: fill is fully transparent (matches app bg exactly);
    // depth comes from a single white rim that's bright at TL + BR and
    // fades at TR + BL — reads as a glass pebble sitting on the surface.
    return GestureDetector(
      onTap: onTap,
      behavior: HitTestBehavior.opaque,
      child: SizedBox(
        width: _size,
        height: _size,
        child: CustomPaint(
          painter: const _GlassChipPainter(),
          child: Center(child: content),
        ),
      ),
    );
  }
}

class _GlassChipPainter extends CustomPainter {
  const _GlassChipPainter();

  @override
  void paint(Canvas canvas, Size size) {
    final center = Offset(size.width / 2, size.height / 2);
    final radius = size.width / 2;
    final rect = Rect.fromCircle(center: center, radius: radius);

    // Uniform darken — chip reads as a slightly-deeper grey than the bg.
    final fillPaint = Paint()
      ..color = Colors.black.withValues(alpha: 0.10);
    canvas.drawCircle(center, radius, fillPaint);

    // Short-range corner smudges — darker only in the outer ~20% at TL
    // and BR, fading fully to clear before the middle. Adds a soft bevel
    // on top of the uniform darken without shifting the overall tone.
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
    // Matches the FrostedCard edge treatment so the pebble reads as the
    // same glass family.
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
  bool shouldRepaint(covariant _GlassChipPainter oldDelegate) => false;
}
