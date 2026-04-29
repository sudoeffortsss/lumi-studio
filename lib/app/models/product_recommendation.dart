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

  const ProductRecommendation({
    required this.id,
    required this.name,
    this.brand,
    this.imageUrl,
    this.purchaseLink,
  });

  factory ProductRecommendation.fromJson(Map<String, dynamic> json) =>
      ProductRecommendation(
        id: json['id'] as String,
        name: json['name'] as String,
        brand: json['brand'] as String?,
        imageUrl: json['image_url'] as String?,
        purchaseLink: json['purchase_link'] as String?,
      );

  Map<String, dynamic> toJson() => {
        'id': id,
        'name': name,
        if (brand != null) 'brand': brand,
        if (imageUrl != null) 'image_url': imageUrl,
        if (purchaseLink != null) 'purchase_link': purchaseLink,
      };
}
