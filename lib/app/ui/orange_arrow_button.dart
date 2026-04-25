import 'package:flutter/material.dart';
import 'tokens.dart';

/// Circular orange arrow-forward button. Shared across onboarding
/// screens so the CTA affordance stays identical — any tuning to the
/// gradient, shadow, or disabled state should happen here, once.
class OrangeArrowButton extends StatelessWidget {
  final bool enabled;
  final VoidCallback onTap;
  final double size;
  final IconData icon;
  const OrangeArrowButton({
    super.key,
    required this.enabled,
    required this.onTap,
    this.size = 60,
    this.icon = Icons.arrow_forward_rounded,
  });

  @override
  Widget build(BuildContext context) {
    final bg = enabled
        ? [brand.accentHi, brand.accent]
        : [
            brand.inkSoft.withValues(alpha: 0.28),
            brand.inkSoft.withValues(alpha: 0.18),
          ];
    return GestureDetector(
      onTap: enabled ? onTap : null,
      behavior: HitTestBehavior.opaque,
      child: Container(
        width: size,
        height: size,
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          gradient: LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: bg,
          ),
          boxShadow: enabled
              ? [
                  BoxShadow(
                    color: brand.accent.withValues(alpha: 0.26),
                    blurRadius: 18,
                    offset: const Offset(0, 8),
                  ),
                ]
              : const [],
        ),
        alignment: Alignment.center,
        child: Icon(
          icon,
          color: Colors.white,
          size: size * 0.43,
        ),
      ),
    );
  }
}
