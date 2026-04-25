import 'dart:convert';

import 'package:flutter/services.dart';

import '../../models/archetype_bundle.dart';

/// Seed source: reads the bundle JSON shipped with the app.
/// Always available, always sync-ish (one asset load at boot).
class LocalArchetypeSource {
  const LocalArchetypeSource({
    this.assetPath = 'assets/archetype_bundles.json',
  });

  final String assetPath;

  Future<List<ArchetypeBundle>> load() async {
    final raw = await rootBundle.loadString(assetPath);
    final doc = json.decode(raw) as Map<String, dynamic>;
    final list = (doc['bundles'] as List).cast<Map<String, dynamic>>();
    return list.map(ArchetypeBundle.fromJson).toList(growable: false);
  }
}
