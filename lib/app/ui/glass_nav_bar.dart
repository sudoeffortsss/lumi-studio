import 'package:flutter/material.dart';
import 'tokens.dart';

/// Floating 4-chip glass nav bar. Tabs: Home / Scan / Journal / Profile.
/// Scan (index 1) is an action, not a content tab — the parent shell
/// should push Quiz on tap and leave [activeIndex] unchanged.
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
          icon: Icons.center_focus_weak,
          activeIcon: Icons.center_focus_strong,
          active: activeIndex == 1,
          onTap: () => onTap(1),
        ),
        const SizedBox(width: AppSpace.xxs),
        _NavChip(
          icon: Icons.sticky_note_2_outlined,
          activeIcon: Icons.sticky_note_2,
          active: activeIndex == 2,
          onTap: () => onTap(2),
        ),
        const SizedBox(width: AppSpace.xxs),
        _NavChip(
          icon: Icons.person_outline,
          activeIcon: Icons.person,
          active: activeIndex == 3,
          onTap: () => onTap(3),
        ),
      ],
    );
  }
}

class _NavChip extends StatelessWidget {
  final IconData icon;
  final IconData activeIcon;
  final bool active;
  final VoidCallback onTap;
  const _NavChip({
    required this.icon,
    required this.activeIcon,
    required this.active,
    required this.onTap,
  });

  static const double _size = 64;

  @override
  Widget build(BuildContext context) {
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
          child: Icon(activeIcon, color: brand.accentHi, size: 32),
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
          child: Center(
            child: Icon(icon, color: Colors.white, size: 30),
          ),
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
