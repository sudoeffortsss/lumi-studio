/// A single past generation, hydrated from `GET /api/generations`.
/// Mirrors the backend's `GenerationItem` schema 1:1. Differs from
/// [GenerationJob] (the in-flight live job) — this is the durable
/// historical row, with both signed URLs already resolved server-side.
class GenerationItem {
  /// Server-side `generations.id` (uuid). Stable across sessions —
  /// favorite-toggle / delete endpoints are keyed on this.
  final String id;

  /// 24-hour signed URL for the after-makeup image (in `generations`
  /// bucket). Re-fetch via `loadHistory()` after the URL expires.
  final String imageUrl;

  /// 24-hour signed URL for the original selfie (in `user_uploads`).
  /// Null if the row was created before original_image_path was
  /// being recorded.
  final String? originalImageUrl;

  final bool isFavorite;
  final DateTime createdAt;

  /// Render-key metadata — the `templates.id` this generation was made
  /// from. Post-2026-04-27 this is the canonical 1:1 binding (γ
  /// disambiguates the two-template archetypes), so Wardrobe taps can
  /// reverse-look this up to the matching `LookBundle` and route into
  /// FullLookScreen with the right palette / focus / picks. Null on
  /// legacy rows generated before the column propagated through to
  /// `/api/generations`.
  final String? templateId;

  /// Optional metadata — present when the generation was tagged with
  /// an archetype on creation. Kept as the analytics tag and as a
  /// fallback resolution path when [templateId] is null (we route to
  /// the archetype's primary look).
  final String? archetypeId;

  /// Tiny base64-encoded WebP (~100 bytes) painted as an instant LQIP
  /// placeholder behind the thumbnail. Lets a re-decode after an iOS
  /// image-cache clear (e.g. on return from the in-app Sephora browser)
  /// show a blurred stand-in instead of the cream placeholder. Null on
  /// legacy rows not yet backfilled.
  final String? thumbPreview;

  const GenerationItem({
    required this.id,
    required this.imageUrl,
    required this.createdAt,
    this.originalImageUrl,
    this.isFavorite = false,
    this.templateId,
    this.archetypeId,
    this.thumbPreview,
  });

  factory GenerationItem.fromJson(Map<String, dynamic> json) => GenerationItem(
    id: json['id'] as String,
    imageUrl: json['image_url'] as String,
    originalImageUrl: json['original_image_url'] as String?,
    isFavorite: json['is_favorite'] as bool? ?? false,
    createdAt: DateTime.parse(json['created_at'] as String),
    templateId: json['template_id'] as String?,
    archetypeId: json['archetype_id'] as String?,
    thumbPreview: json['thumb_preview'] as String?,
  );

  Map<String, dynamic> toJson() => {
    'id': id,
    'image_url': imageUrl,
    'original_image_url': originalImageUrl,
    'is_favorite': isFavorite,
    'created_at': createdAt.toUtc().toIso8601String(),
    'template_id': templateId,
    'archetype_id': archetypeId,
    'thumb_preview': thumbPreview,
  };
}
