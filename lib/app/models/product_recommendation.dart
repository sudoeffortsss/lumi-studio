/// A product recommendation returned by `/api/generate` and surfaced
/// on the Home screen below Recent Creations. Data comes from the
/// Supabase `products` table (Sephora-synced); image_url and
/// purchase_link are real Sephora URLs populated by the admin sync job.
class ProductRecommendation {
  final String id;
  final String name;
  final String? brand;
  final String? imageUrl;
  final String? purchaseLink;

  /// Raw Sephora `category_tag` ("red_lipstick", "brow_pencil", etc.).
  /// FullLookScreen's Shop the Vibe section uses this to bucket
  /// recommendations into Brows / Eyes / Cheeks / Lips sub-sections so
  /// the palette → product mapping reads cleanly. Null on legacy /
  /// mock rows where the backend didn't populate it.
  final String? categoryTag;

  const ProductRecommendation({
    required this.id,
    required this.name,
    this.brand,
    this.imageUrl,
    this.purchaseLink,
    this.categoryTag,
  });

  factory ProductRecommendation.fromJson(Map<String, dynamic> json) =>
      ProductRecommendation(
        id: json['id'] as String,
        name: json['name'] as String,
        brand: json['brand'] as String?,
        imageUrl: json['image_url'] as String?,
        purchaseLink: json['purchase_link'] as String?,
        categoryTag: json['category_tag'] as String?,
      );

  Map<String, dynamic> toJson() => {
        'id': id,
        'name': name,
        if (brand != null) 'brand': brand,
        if (imageUrl != null) 'image_url': imageUrl,
        if (purchaseLink != null) 'purchase_link': purchaseLink,
        if (categoryTag != null) 'category_tag': categoryTag,
      };
}
