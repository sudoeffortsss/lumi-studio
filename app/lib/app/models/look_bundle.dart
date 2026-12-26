import 'package:flutter/material.dart';

/// A complete look — the unit of curated makeup content. One row per
/// look in `assets/look_bundles.json`. 10 looks total in MVP, each
/// optionally tied to one of the 8 archetypes (γ cardinality: some
/// archetypes have 1 look, some have 2).
///
/// The look bundles the *user-facing* metadata (title, tagline,
/// image, palette, application steps, product picks) and the *engine
/// input* (`aiPrompt` for Gemini, `imageAsset` as the pre-rendered
/// template fallback when generation hasn't finished or fails).
/// Decoupled from `ArchetypeBundle` (which lives in
/// `archetype_bundles.json` and represents the 8 quiz-result identities).
class LookBundle {
  final String id;

  /// Which of the 8 archetypes this look belongs to. Null until the
  /// curator binds it; ResultScreen / FullLookScreen pick a look
  /// for an archetype via [LookBundleRepository.bundlesForArchetype].
  final String? archetypeId;

  /// γ cardinality: an archetype can own 1 or 2 looks. When it owns
  /// 2, exactly one is marked `isPrimary: true` — that's the look
  /// ResultScreen's "See in full" deterministically jumps to. For
  /// single-look archetypes the field is irrelevant (the lone look
  /// is implicitly primary). Defaults to false in JSON, treated as
  /// primary by [LookBundleRepository.primaryBundleFor] only when
  /// no sibling has `isPrimary: true`.
  final bool isPrimary;

  final String title;
  final String tagline;

  /// Pre-rendered template image bundled in the IPA. Used as the
  /// FullLookScreen photo when no live Gemini result is available
  /// (history view, generation failure, offline).
  final String imageAsset;

  /// Same image, also mirrored in the new beauty-persona Supabase
  /// `templates` bucket as `<id>.png`. Public; runtime fetch path
  /// for P2 once we want to update content without app releases.
  final List<PaletteSwatch> palette;
  final List<ApplicationStep> applicationSteps;
  final List<ProductPick> picks;

  /// The Gemini prompt that drives the AI on-face render. Pulled
  /// from V1's `templates.ai_prompt` row; do not mutate at runtime.
  final String aiPrompt;

  /// Set when this look can be opened but not tried on. The text says why and
  /// is shown on the look page. Only the browser demo sets it, for looks that
  /// have no saved result.
  final String? viewOnlyNote;

  const LookBundle({
    required this.id,
    required this.archetypeId,
    this.isPrimary = false,
    required this.title,
    required this.tagline,
    required this.imageAsset,
    required this.palette,
    this.applicationSteps = const [],
    required this.picks,
    required this.aiPrompt,
    this.viewOnlyNote,
  });

  LookBundle copyWith({
    String? archetypeId,
    bool? isPrimary,
    String? title,
    String? tagline,
    String? imageAsset,
    List<PaletteSwatch>? palette,
    List<ApplicationStep>? applicationSteps,
    List<ProductPick>? picks,
    String? aiPrompt,
    String? viewOnlyNote,
  }) => LookBundle(
    id: id,
    archetypeId: archetypeId ?? this.archetypeId,
    isPrimary: isPrimary ?? this.isPrimary,
    title: title ?? this.title,
    tagline: tagline ?? this.tagline,
    imageAsset: imageAsset ?? this.imageAsset,
    palette: palette ?? this.palette,
    applicationSteps: applicationSteps ?? this.applicationSteps,
    picks: picks ?? this.picks,
    aiPrompt: aiPrompt ?? this.aiPrompt,
    viewOnlyNote: viewOnlyNote ?? this.viewOnlyNote,
  );

  factory LookBundle.fromJson(Map<String, dynamic> json) => LookBundle(
    id: json['id'] as String,
    archetypeId: json['archetype_id'] as String?,
    isPrimary: json['is_primary'] as bool? ?? false,
    title: json['title'] as String? ?? '',
    tagline: json['tagline'] as String? ?? '',
    imageAsset: json['image_asset'] as String? ?? '',
    palette: (json['palette'] as List? ?? const [])
        .map((e) => PaletteSwatch.fromJson(e as Map<String, dynamic>))
        .toList(),
    applicationSteps: (json['application_steps'] as List? ?? const [])
        .map((e) => ApplicationStep.fromJson(e as Map<String, dynamic>))
        .toList(),
    picks: (json['picks'] as List? ?? const [])
        .map((e) => ProductPick.fromJson(e as Map<String, dynamic>))
        .toList(),
    aiPrompt: json['ai_prompt'] as String? ?? '',
    viewOnlyNote: json['view_only_note'] as String?,
  );
}

class PaletteSwatch {
  final Color color;

  /// The anatomy label — "Brows" / "Eyes" / "Cheeks" / "Lips". Drives
  /// the sort order in `_PaletteSection` (top-down anatomy).
  final String name;

  /// Sephora brand of the top-1 ΔE match. Mirrors `alternatives[0].brand`
  /// when alternatives is non-empty; null otherwise.
  final String? brand;

  /// Top-1 shade label, e.g. "Pillow Talk Original – 005". Mirrors
  /// `alternatives[0].shadeName`.
  final String? shadeName;

  /// Top-1 Sephora deep link. Mirrors `alternatives[0].purchaseLink`.
  final String? purchaseLink;

  /// Up to 2 shade-precise Sephora SKUs for this anatomy, sorted by
  /// CIEDE2000 distance (best first). Empty when no candidate passes
  /// the ΔE threshold from the offline matching pipeline.
  final List<ShadeAlternative> alternatives;

  const PaletteSwatch({
    required this.color,
    required this.name,
    this.brand,
    this.shadeName,
    this.purchaseLink,
    this.alternatives = const [],
  });

  factory PaletteSwatch.fromJson(Map<String, dynamic> json) {
    final hex = (json['hex'] as String).replaceFirst('#', '');
    final value = int.parse(hex, radix: 16);
    final argb = hex.length == 6 ? 0xFF000000 | value : value;
    final altsJson = json['alternatives'] as List<dynamic>?;
    return PaletteSwatch(
      color: Color(argb),
      name: json['name'] as String? ?? '',
      brand: json['brand'] as String?,
      shadeName: json['shade_name'] as String?,
      purchaseLink: json['purchase_link'] as String?,
      alternatives: altsJson == null
          ? const []
          : altsJson
              .map((e) => ShadeAlternative.fromJson(e as Map<String, dynamic>))
              .toList(),
    );
  }
}

/// One shade-precise Sephora SKU surfaced under an anatomy in Shop the
/// Vibe. Written by an offline step (see tools/shade_match.py) that
/// runs CIEDE2000 between the look's sampled per-anatomy hex
/// and every Sephora shade in that anatomy's candidate pool, then keeps
/// the top-2 below the perceptual threshold.
class ShadeAlternative {
  final String brand;
  final String shadeName;
  final String purchaseLink;
  final String? imageUrl;
  final String? swatchHex;
  final double deltaE;

  const ShadeAlternative({
    required this.brand,
    required this.shadeName,
    required this.purchaseLink,
    this.imageUrl,
    this.swatchHex,
    required this.deltaE,
  });

  factory ShadeAlternative.fromJson(Map<String, dynamic> json) =>
      ShadeAlternative(
        brand: json['brand'] as String? ?? '',
        shadeName: json['shade_name'] as String? ?? '',
        purchaseLink: json['purchase_link'] as String? ?? '',
        imageUrl: json['image_url'] as String?,
        swatchHex: json['swatch_hex'] as String?,
        deltaE: (json['delta_e'] as num?)?.toDouble() ?? 0.0,
      );
}

class ApplicationStep {
  final String iconSlug;
  final String label;
  final String instruction;

  const ApplicationStep({
    this.iconSlug = '',
    required this.label,
    required this.instruction,
  });

  factory ApplicationStep.fromJson(Map<String, dynamic> json) =>
      ApplicationStep(
        iconSlug: json['icon'] as String? ?? '',
        label: json['label'] as String? ?? '',
        instruction: json['instruction'] as String? ?? '',
      );

  IconData get icon => _focusIconForSlug(iconSlug);
}

/// Shared slug→IconData mapping for focus rows. Keep aligned with the
/// slugs used in `assets/archetype_bundles.json` and
/// `assets/look_bundles.json` — adding a new slug means adding it
/// here too. Using `_rounded` variants throughout for visual
/// consistency with the rest of the brand.
IconData _focusIconForSlug(String slug) {
  switch (slug) {
    case 'brush':
      return Icons.brush_rounded;
    case 'palette':
      return Icons.palette_rounded;
    case 'heart':
      return Icons.favorite_rounded;
    case 'architecture':
      return Icons.architecture_rounded;
    case 'feather':
      return Icons.air_rounded;
    case 'drop':
      return Icons.water_drop_rounded;
    case 'sparkle':
      return Icons.auto_awesome_rounded;
    case 'blur':
      return Icons.blur_on_rounded;
    case 'line':
      return Icons.show_chart_rounded;
    case 'sun':
      return Icons.wb_sunny_rounded;
    case 'sculpt':
      return Icons.architecture_rounded;
    default:
      return Icons.brush_rounded;
  }
}

class ProductPick {
  /// Which anatomy slot this pick fills — Lips / Eyes / Cheeks / Brows.
  /// Picks are 1:1 with the look's application steps, in the same order.
  /// Empty string allowed for back-compat / draft picks.
  final String slot;
  final String brand;
  final String name;

  /// Accent colour for the product card swatch dot. Hex with or
  /// without leading '#'.
  final Color accent;

  /// Optional Sephora SKU — for future deep-linking. Kept on the
  /// model so cards can hyperlink without a separate fetch. Null on
  /// drafted picks pending real Sephora curation.
  final String? sephoraSku;

  const ProductPick({
    this.slot = '',
    required this.brand,
    required this.name,
    required this.accent,
    this.sephoraSku,
  });

  factory ProductPick.fromJson(Map<String, dynamic> json) {
    final hex = (json['accent'] as String).replaceFirst('#', '');
    final value = int.parse(hex, radix: 16);
    final argb = hex.length == 6 ? 0xFF000000 | value : value;
    return ProductPick(
      slot: json['slot'] as String? ?? '',
      brand: json['brand'] as String? ?? '',
      name: json['name'] as String? ?? '',
      accent: Color(argb),
      sephoraSku: json['sephora_sku'] as String?,
    );
  }
}
