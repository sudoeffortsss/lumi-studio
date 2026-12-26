import 'package:flutter/material.dart';
import 'tokens.dart';

/// Plain porcelain hero card. The visual anchor for "feature"
/// content on cream backgrounds — Today's Edit on the home page is
/// the canonical use. Pure white tray hovering above the
/// GlowBackdrop, dimensionality entirely from shadow + border:
///
///   • Fill: solid `Colors.white`. No gradient — the GlowBackdrop
///     already owns this scene's lighting, the card just needs a
///     clean stage.
///   • Border: thin white α 0.85 — a porcelain edge.
///   • Shadow: two layers — soft cool drop shadow + tight
///     near-surface anchor. Both neutral; no apricot tint since the
///     bloom layer below already supplies the warmth.
///
/// Use this for the *one* card per screen that should command first
/// attention. Secondary cards stay on `SolidCard` (clean white +
/// soft cool shadow) to preserve hierarchy: cream bg → HeroCard
/// (warm hero) → SolidCard (neutral support).
///
///     HeroCard(
///       padding: const EdgeInsets.all(AppSpace.xl),
///       child: Column(...),
///     )
///
/// Tune the gradient stops / shadow / border here; everywhere that
/// wants this aesthetic should compose this widget rather than
/// re-mix the recipe.
class HeroCard extends StatelessWidget {
  final Widget child;
  final EdgeInsetsGeometry padding;
  final double radius;

  const HeroCard({
    super.key,
    required this.child,
    this.padding = const EdgeInsets.all(AppSpace.lg),
    this.radius = AppRadius.lg,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(radius),
        border: Border.all(
          color: Colors.white.withValues(alpha: 0.85),
          width: 1,
        ),
        boxShadow: [
          // Soft drop shadow — neutral / cool, deliberately *not*
          // tinted with brand.accent. The GlowBackdrop's apricot
          // bloom already owns the warm light in this scene; a warm
          // shadow on top of that reads as redundant tint stacking.
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.08),
            blurRadius: 28,
            offset: const Offset(0, 12),
          ),
          // Near-surface dark anchor — keeps the card from looking
          // like it's floating in pure colour.
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.04),
            blurRadius: 6,
            offset: const Offset(0, 2),
          ),
        ],
      ),
      child: Padding(padding: padding, child: child),
    );
  }
}
