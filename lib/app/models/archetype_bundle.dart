/// All UI-visible content for one archetype. Hot-swappable: ships with a
/// seed JSON asset for offline bootstrap, later overlaid by remote
/// Supabase content via ArchetypeRepository.
///
/// The archetype `id` (PSR octant key like `psr_hhh`) is the stable
/// primary key — never changes. Everything else on this class is
/// content and may be updated freely through the repository layer.
library;

class ArchetypeBundle {
  /// Schema version — bump on breaking changes.
  static const int schemaVersion = 1;

  final String id;
  final String title;
  final String subtitle;
  final String aboutYou;
  final List<FocusRow> focus;
  final List<Pick> picks;

  /// Gemini prompt used to render the after-makeup image. May eventually
  /// live only on the backend (secrets + continuous tuning), but stored
  /// here for now so the content round-trip stays single-file.
  final String imagePrompt;

  const ArchetypeBundle({
    required this.id,
    required this.title,
    required this.subtitle,
    required this.aboutYou,
    required this.focus,
    required this.picks,
    required this.imagePrompt,
  });

  /// The palette shown on Result = one swatch per pick.
  List<({String hex, String shade})> get palette =>
      picks.map((p) => (hex: p.hex, shade: p.shade)).toList();

  factory ArchetypeBundle.fromJson(Map<String, dynamic> json) {
    return ArchetypeBundle(
      id: json['id'] as String,
      title: json['title'] as String,
      subtitle: json['subtitle'] as String,
      aboutYou: json['aboutYou'] as String,
      focus: (json['focus'] as List)
          .map((r) => FocusRow.fromJson(r as Map<String, dynamic>))
          .toList(growable: false),
      picks: (json['picks'] as List)
          .map((p) => Pick.fromJson(p as Map<String, dynamic>))
          .toList(growable: false),
      imagePrompt: json['imagePrompt'] as String? ?? '',
    );
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'title': title,
        'subtitle': subtitle,
        'aboutYou': aboutYou,
        'focus': focus.map((r) => r.toJson()).toList(),
        'picks': picks.map((p) => p.toJson()).toList(),
        'imagePrompt': imagePrompt,
      };
}

/// One of the 4 makeup-focus rows (Lips / Eyes / Cheeks / Brows).
/// `icon` is a semantic key resolved to a glyph by the UI.
class FocusRow {
  final String icon;
  final String label;
  final String detail;

  const FocusRow({
    required this.icon,
    required this.label,
    required this.detail,
  });

  factory FocusRow.fromJson(Map<String, dynamic> json) => FocusRow(
        icon: json['icon'] as String,
        label: json['label'] as String,
        detail: json['detail'] as String,
      );

  Map<String, dynamic> toJson() => {
        'icon': icon,
        'label': label,
        'detail': detail,
      };
}

/// One of the 4 product picks (one per focus slot).
class Pick {
  final String slot;
  final String productId;
  final String name;
  final String brand;
  final String imageUrl;
  final String purchaseLink;
  final String shade;
  final String hex;

  const Pick({
    required this.slot,
    required this.productId,
    required this.name,
    required this.brand,
    required this.imageUrl,
    required this.purchaseLink,
    required this.shade,
    required this.hex,
  });

  factory Pick.fromJson(Map<String, dynamic> json) => Pick(
        slot: json['slot'] as String,
        productId: json['productId'] as String,
        name: json['name'] as String? ?? '',
        brand: json['brand'] as String? ?? '',
        imageUrl: json['imageUrl'] as String? ?? '',
        purchaseLink: json['purchaseLink'] as String? ?? '',
        shade: json['shade'] as String,
        hex: json['hex'] as String,
      );

  Map<String, dynamic> toJson() => {
        'slot': slot,
        'productId': productId,
        'name': name,
        'brand': brand,
        'imageUrl': imageUrl,
        'purchaseLink': purchaseLink,
        'shade': shade,
        'hex': hex,
      };
}
