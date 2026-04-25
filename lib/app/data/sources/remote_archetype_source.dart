import '../../models/archetype_bundle.dart';
import '../api_client.dart';

/// Pulls archetype bundles from the backend. Returns null on any failure
/// (network, 4xx, 5xx, parse error) — callers fall back to the local
/// seed. The seed is always authoritative unless remote succeeds.
class RemoteArchetypeSource {
  const RemoteArchetypeSource({required this.api});

  final ApiClient api;

  Future<List<ArchetypeBundle>?> fetch() async {
    try {
      final body = await api.getJson('/api/archetype-bundles');
      final list = (body['bundles'] as List?)?.cast<Map<String, dynamic>>();
      if (list == null || list.isEmpty) return null;
      return list.map(ArchetypeBundle.fromJson).toList(growable: false);
    } catch (_) {
      return null;
    }
  }
}
