/// All UI-visible content for one archetype. Hot-swappable: ships with a
/// seed JSON asset for offline bootstrap, later overlaid by remote
/// Supabase content via ArchetypeRepository.
///
/// The archetype `id` (PSR octant key like `psr_hhh`) is the stable
/// primary key — never changes. Everything else on this class is
/// content and may be updated freely through the repository layer.
///
/// 2026-05-12: trimmed from {id, title, subtitle, aboutYou, focus,
/// picks, imagePrompt} down to {id, title, subtitle, aboutYou}. The
/// removed fields were dead code — no widget read archetype.focus /
/// .picks (LookBundle's equivalents at the template level are the
/// live ones), and imagePrompt was a fallback path that became
/// unreachable once every archetype got a primary_template_id.
/// See supabase/migrations/20260512000003_drop_archetype_bundle_legacy.sql.
library;

class ArchetypeBundle {
  final String id;
  final String title;
  final String subtitle;
  final String aboutYou;

  const ArchetypeBundle({
    required this.id,
    required this.title,
    required this.subtitle,
    required this.aboutYou,
  });

  factory ArchetypeBundle.fromJson(Map<String, dynamic> json) {
    return ArchetypeBundle(
      id: json['id'] as String,
      title: json['title'] as String,
      subtitle: json['subtitle'] as String,
      aboutYou: json['aboutYou'] as String,
    );
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'title': title,
        'subtitle': subtitle,
        'aboutYou': aboutYou,
      };
}
