import 'package:flutter/material.dart';

/// A complete look — the unit of curated makeup content. One row per
/// look in `assets/look_bundles.json`. 10 looks total in MVP, each
/// optionally tied to one of the 8 archetypes (γ cardinality: some
/// archetypes have 1 look, some have 2).
///
/// The look bundles the *user-facing* metadata (title, tagline,
/// image, palette, focus, product picks) and the *engine input*
/// (`aiPrompt` for Gemini, `imageAsset` as the pre-rendered template
/// fallback when generation hasn't finished or fails). Decoupled
/// from `ArchetypeBundle` (which lives in `archetype_bundles.json`
/// and represents the 8 quiz-result identities).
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
  final List<FocusRow> focus;
  final List<ProductPick> picks;

  /// The Gemini prompt that drives the AI on-face render. Pulled
  /// from V1's `templates.ai_prompt` row; do not mutate at runtime.
  final String aiPrompt;

  const LookBundle({
    required this.id,
    required this.archetypeId,
    this.isPrimary = false,
    required this.title,
    required this.tagline,
    required this.imageAsset,
    required this.palette,
    required this.focus,
    required this.picks,
    required this.aiPrompt,
  });

  LookBundle copyWith({
    String? archetypeId,
    bool? isPrimary,
    String? title,
    String? tagline,
    String? imageAsset,
    List<PaletteSwatch>? palette,
    List<FocusRow>? focus,
    List<ProductPick>? picks,
    String? aiPrompt,
  }) => LookBundle(
    id: id,
    archetypeId: archetypeId ?? this.archetypeId,
    isPrimary: isPrimary ?? this.isPrimary,
    title: title ?? this.title,
    tagline: tagline ?? this.tagline,
    imageAsset: imageAsset ?? this.imageAsset,
    palette: palette ?? this.palette,
    focus: focus ?? this.focus,
    picks: picks ?? this.picks,
    aiPrompt: aiPrompt ?? this.aiPrompt,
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
    focus: (json['focus'] as List? ?? const [])
        .map((e) => FocusRow.fromJson(e as Map<String, dynamic>))
        .toList(),
    picks: (json['picks'] as List? ?? const [])
        .map((e) => ProductPick.fromJson(e as Map<String, dynamic>))
        .toList(),
    aiPrompt: json['ai_prompt'] as String? ?? '',
  );
}

class PaletteSwatch {
  final Color color;
  final String name;

  const PaletteSwatch({required this.color, required this.name});

  factory PaletteSwatch.fromJson(Map<String, dynamic> json) {
    final hex = (json['hex'] as String).replaceFirst('#', '');
    final value = int.parse(hex, radix: 16);
    final argb = hex.length == 6 ? 0xFF000000 | value : value;
    return PaletteSwatch(
      color: Color(argb),
      name: json['name'] as String? ?? '',
    );
  }
}

class FocusRow {
  /// Semantic icon slug — same vocabulary as ArchetypeBundle.FocusRow
  /// (e.g. 'brush', 'palette', 'heart', 'sparkle'). Resolved to a
  /// Material IconData by [icon] via [_focusIconForSlug]. Empty
  /// string → fallback icon (no layout shift while curators fill
  /// rows in).
  final String iconSlug;
  final String label;
  final String detail;

  const FocusRow({
    this.iconSlug = '',
    required this.label,
    required this.detail,
  });

  factory FocusRow.fromJson(Map<String, dynamic> json) => FocusRow(
    iconSlug: json['icon'] as String? ?? '',
    label: json['label'] as String? ?? '',
    detail: json['detail'] as String? ?? '',
  );

  /// Resolves the slug to a Material IconData. Falls back to
  /// `Icons.brush_rounded` for unknown / empty slugs so layout is
  /// stable while content evolves.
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
  /// Which focus slot this pick fills — Lips / Eyes / Cheeks / Brows.
  /// Picks are 1:1 with the look's focus rows, in the same order.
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
