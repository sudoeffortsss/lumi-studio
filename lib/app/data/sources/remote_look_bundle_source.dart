import '../../models/look_bundle.dart';
import '../api_client.dart';

/// Pulls look bundles (renderable templates) from the backend's
/// /api/templates endpoint. Mirrors RemoteArchetypeSource in shape and
/// semantics: returns null on any failure (network, 4xx, 5xx, parse
/// error), so callers can keep the local seed authoritative.
///
/// The backend reshapes raw `templates` rows into the same JSON
/// contract LookBundle.fromJson expects (snake_case keys, palette /
/// focus / picks pre-normalized). `is_primary` is derived backend-side
/// from archetype_bundles.primary_template_id (γ cardinality).
class RemoteLookBundleSource {
  const RemoteLookBundleSource({required this.api});

  final ApiClient api;

  Future<List<LookBundle>?> fetch() async {
    try {
      final body = await api.getJson('/api/templates');
      final list = (body['looks'] as List?)?.cast<Map<String, dynamic>>();
      if (list == null || list.isEmpty) return null;
      return list.map(LookBundle.fromJson).toList(growable: false);
    } catch (_) {
      return null;
    }
  }
}
