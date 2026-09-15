import 'package:flutter/material.dart';

/// One visual style, described completely. Swap the active spec and the
/// whole surface re-skins. Specs are archival: add a variant, never edit
/// one in place.
class StyleSpec {
  final String code; // A / B / C / D / E
  final String name; // display name, in Chinese
  final String englishName; // English subtitle
  final String tagline; // the feel, in one line
  final String verticalTitle; // large vertical type down the left edge

  final Color bg1;
  final Color bg2;
  final Color card;
  final Color accent;
  final Color accentHi;
  final Color deepAccent;
  final Color ink;
  final Color inkSoft;

  // Warm muted red for inline error affordances (upload failed, etc.).
  // Named optional with a sensible default so adding this field doesn't
  // force every spec constant to update — specs can override per-brand
  // when a more on-palette error tone matters.
  final Color error;

  final String displayFont; // serif, for headings
  final String bodyFont; // body copy
  final Brightness brightness;

  // Three ambient gradient colors. Optional; falls back to bg2/accentHi/accent.
  final Color? ambient1;
  final Color? ambient2;
  final Color? ambient3;

  const StyleSpec({
    required this.code,
    required this.name,
    required this.englishName,
    required this.tagline,
    required this.verticalTitle,
    required this.bg1,
    required this.bg2,
    required this.card,
    required this.accent,
    required this.accentHi,
    required this.deepAccent,
    required this.ink,
    required this.inkSoft,
    required this.displayFont,
    required this.bodyFont,
    required this.brightness,
    this.error = const Color(0xFFC65858),
    this.ambient1,
    this.ambient2,
    this.ambient3,
  });

  bool get isDark => brightness == Brightness.dark;
  Color get a1 => ambient1 ?? bg2;
  Color get a2 => ambient2 ?? accentHi;
  Color get a3 => ambient3 ?? accent;

  LinearGradient get bgGradient => LinearGradient(
        begin: Alignment.topLeft,
        end: Alignment.bottomRight,
        colors: [bg1, bg2],
      );

  LinearGradient get ctaGradient => LinearGradient(
        begin: Alignment.centerLeft,
        end: Alignment.centerRight,
        colors: [accentHi, accent],
      );
}
