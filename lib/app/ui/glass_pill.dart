import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';

import 'glass_panel.dart';
import 'tokens.dart';

/// Pill-shaped GlassPanel — a horizontal capsule wrapping a single
/// label + trailing icon, using the full GlassPanel material:
/// BackdropFilter blur, four-wall TL-shadow / BR-light gradients,
/// and the tapered white rim with TR/BL gaps. Same recessed visual
/// language as the host card; reads as a smaller glass slot embedded
/// inside the bigger one.
///
/// Note: this *does* place a frosted GlassPanel inside another
/// frosted GlassPanel — the canonical "no frosted on frosted" rule
/// is intentionally bent here for the Today's Edit "Try this on"
/// affordance, where visual material consistency was prioritised
/// over the rule. Don't propagate this pattern to other surfaces
/// without explicit sign-off.
///
/// Text + icon use `brand.ink` for legibility against the bright
/// glass — white-on-glass washes out at the low blur+tint we use.
class GlassPill extends StatelessWidget {
  final String label;
  final IconData icon;
  final VoidCallback onTap;
  final double height;
  final double iconSize;
  final bool enabled;

  const GlassPill({
    super.key,
    required this.label,
    required this.icon,
    required this.onTap,
    this.height = 50,
    this.iconSize = 20,
    this.enabled = true,
  });

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: enabled ? onTap : null,
      behavior: HitTestBehavior.opaque,
      child: Opacity(
        opacity: enabled ? 1.0 : 0.55,
        child: SizedBox(
          height: height,
          child: GlassPanel(
            // Full pill: radius = half the height makes both ends
            // perfectly rounded.
            radius: height / 2,
            // Tight horizontal padding so the pill hugs its label —
            // total width = sm-padding + text + tiny-gap + icon +
            // sm-padding ≈ label width + ~30pt of chrome.
            padding: const EdgeInsets.symmetric(
              horizontal: AppSpace.sm,
            ),
            // Center wrapper — without it the Row inherits the
            // padded box's top-left layout default and sticks to the
            // top of the 50pt pill, leaving an empty band below. The
            // Center forces vertical mid-line alignment so the label
            // + arrow read as anchored in the pill.
            child: Center(
              child: Row(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.center,
                children: [
                  Text(
                    label,
                    style: GoogleFonts.urbanist(
                      fontSize: 14,
                      // w800 (heavy) for the bold-white look — w900
                      // is too thick at 14pt and the glyphs blob
                      // together; w800 reads as "bold" cleanly.
                      fontWeight: FontWeight.w800,
                      color: Colors.white,
                      letterSpacing: 0.2,
                    ),
                  ),
                  const SizedBox(width: AppSpace.xxs),
                  Icon(icon, color: Colors.white, size: iconSize),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
