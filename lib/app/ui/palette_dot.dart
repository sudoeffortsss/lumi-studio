import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';

import 'tokens.dart';

/// Single shared palette swatch — colored circle with a thin gold rim
/// and a soft drop shadow. Optional label sits below in a 72pt-wide
/// column so multi-line names stay vertically stable across siblings.
///
/// The gold rim ([_kPaletteRim]) is the unifying token: every palette
/// dot in the product (Home Today's-Edit / FullLook bottom panel /
/// Wardrobe historical view) reads as the same affordance regardless
/// of backdrop. Use [onDarkBackdrop] to flip the label color and
/// shadow strength so the dot sits well on either a cream surface
/// (Home) or the FullLook dark panel.
///
/// **Why not `brand.accentHi`?** F7's accentHi is bright apricot
/// (#FC822C) — that's the brand orange, not gold. The palette rim is
/// deliberately gold (#D4AF37) so it reads as a separate "metal trim"
/// affordance and doesn't visually merge into the apricot ambient
/// glow on either backdrop.
const Color _kPaletteRim = Color(0xFFD4AF37);
class PaletteDot extends StatelessWidget {
  final Color color;
  final double size;
  final String? name;
  final bool onDarkBackdrop;

  const PaletteDot({
    super.key,
    required this.color,
    this.size = 56,
    this.name,
    this.onDarkBackdrop = false,
  });

  @override
  Widget build(BuildContext context) {
    final dot = Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        color: color,
        border: Border.all(color: _kPaletteRim, width: 1),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(
              alpha: onDarkBackdrop ? 0.22 : 0.10,
            ),
            blurRadius: onDarkBackdrop ? 10 : 6,
            offset: Offset(0, onDarkBackdrop ? 4 : 2),
          ),
        ],
      ),
    );

    if (name == null) return dot;

    return SizedBox(
      width: 72,
      child: Column(
        children: [
          dot,
          const SizedBox(height: AppSpace.xs),
          Text(
            name!,
            textAlign: TextAlign.center,
            style: GoogleFonts.urbanist(
              fontSize: 10.5,
              fontWeight: FontWeight.w500,
              height: 1.2,
              color: onDarkBackdrop
                  ? Colors.white.withValues(alpha: 0.88)
                  : brand.ink.withValues(alpha: 0.78),
            ),
          ),
        ],
      ),
    );
  }
}
