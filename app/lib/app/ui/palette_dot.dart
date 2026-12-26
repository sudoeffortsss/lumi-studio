import 'package:flutter/material.dart';

import '../models/look_bundle.dart' show PaletteSwatch;
import 'tokens.dart';

/// Canonical anatomy ordering shared by every surface that renders a
/// palette row or anatomy-keyed list (Home Today's Edit, FullLook
/// palette row + How-to-Wear-It steps, future Wardrobe historical
/// view). Swatches / steps whose label is outside the standard
/// vocabulary return [99] so curated outliers keep their document
/// position at the end of the list rather than being reshuffled.
///
/// Centralised here so the two surfaces can never drift: prior to
/// 2026-05-26 the rank was duplicated as `_anatomyRank` inside both
/// `_PaletteSection` and `_FocusSection` in `full_look/look_panel.dart`,
/// and Home didn't sort at all — so a remote palette returned in a
/// non-canonical order rendered with mismatched left-to-right colors
/// between Home and FullLook.
int anatomyRank(String label) {
  switch (label.trim().toLowerCase()) {
    case 'brows':
      return 0;
    case 'eyes':
      return 1;
    case 'cheeks':
      return 2;
    case 'lips':
      return 3;
    default:
      return 99;
  }
}

/// Returns a new list of [swatches] in canonical Brows → Eyes →
/// Cheeks → Lips order. Stable: any swatch whose `name` is outside
/// the vocabulary keeps its relative position (Dart's sort is stable
/// when the comparator returns equal).
List<PaletteSwatch> paletteOrderedByAnatomy(List<PaletteSwatch> swatches) {
  return [...swatches]
    ..sort((a, b) => anatomyRank(a.name).compareTo(anatomyRank(b.name)));
}

/// Single shared palette swatch — colored circle with a thin gold rim
/// and a soft drop shadow. Optional [name] label sits below in a
/// 72pt-wide column so multi-line names stay vertically stable across
/// siblings.
///
/// Post-2026-05-11: this dot renders only color + anatomy label
/// ("Brows" / "Eyes" / "Cheeks" / "Lips"). Brand / shade / Sephora
/// link were intentionally moved to the Shop the Vibe section's
/// per-anatomy product cards so the palette reads as a pure "vibe
/// map" and tapping a dot stays in-app (the [onTap] callback scrolls
/// the user to that anatomy's Shop sub-section).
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

  /// Tapping this dot fires [onTap]. FullLookScreen wires it to a
  /// scroll-to-anatomy handler in the parent panel; Home / Wardrobe
  /// previews leave it null (decorative).
  final VoidCallback? onTap;

  const PaletteDot({
    super.key,
    required this.color,
    this.size = 56,
    this.name,
    this.onDarkBackdrop = false,
    this.onTap,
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

    if (name == null) {
      // No label → dot-only mode (Home preview). Still respect onTap.
      if (onTap == null) return dot;
      return GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        child: dot,
      );
    }

    // Label column width tracks the dot diameter (was a hard-coded
    // 72). `_PaletteSection` now passes a `Responsive.size`-scaled
    // dot, so the column must scale with it. `size + 8` reproduces
    // the original 72 px column at the 64 px baseline dot, and grows
    // proportionally on larger iPhones. The anatomy labels
    // ("Brows" / "Cejas" / …) are always narrower than the dot, so
    // +8 is purely a hairline breathing margin.
    final column = SizedBox(
      width: size + 8,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          dot,
          const SizedBox(height: AppSpace.xs),
          Text(
            name!,
            textAlign: TextAlign.center,
            style: appText(
              12,
              FontWeight.w500,
              color: onDarkBackdrop
                  ? Colors.white.withValues(alpha: 0.88)
                  : brand.ink.withValues(alpha: 0.78),
              height: 1.2,
            ),
          ),
        ],
      ),
    );

    if (onTap == null) return column;
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: onTap,
      child: column,
    );
  }
}
