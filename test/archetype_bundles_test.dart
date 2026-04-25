import 'dart:convert';
import 'dart:io';

import 'package:beauty_persona/app/models/archetype_bundle.dart';
import 'package:flutter_test/flutter_test.dart';

/// The 8 PSR octant IDs — matches lib/app/models/persona_result.dart and is
/// what history rows and Supabase keys reference. If this test fails because
/// an id is missing from the seed, the app will render empty titles for
/// whichever octant users land in.
const _expectedIds = <String>{
  'psr_hlh', 'psr_llh', 'psr_lhh', 'psr_hhh',
  'psr_lhl', 'psr_lll', 'psr_hll', 'psr_hhl',
};

void main() {
  group('archetype_bundles.json seed', () {
    late Map<String, dynamic> doc;

    setUpAll(() {
      final file = File('assets/archetype_bundles.json');
      expect(file.existsSync(), isTrue,
          reason: 'seed asset must exist at assets/archetype_bundles.json');
      doc = json.decode(file.readAsStringSync()) as Map<String, dynamic>;
    });

    test('schemaVersion matches model', () {
      expect(doc['schemaVersion'], ArchetypeBundle.schemaVersion);
    });

    test('seed contains all 8 PSR octant ids exactly once', () {
      final bundles = (doc['bundles'] as List).cast<Map<String, dynamic>>();
      final ids = bundles.map((b) => b['id'] as String).toSet();
      expect(ids, _expectedIds);
      expect(bundles.length, 8, reason: 'no duplicate ids');
    });

    test('every bundle round-trips through fromJson/toJson', () {
      final bundles = (doc['bundles'] as List).cast<Map<String, dynamic>>();
      for (final raw in bundles) {
        final b = ArchetypeBundle.fromJson(raw);
        expect(b.id, raw['id']);
        expect(b.title, isNotEmpty);
        expect(b.subtitle, isNotEmpty);
        expect(b.aboutYou, isNotEmpty);
        expect(b.focus.length, 4,
            reason: '${b.id}: focus must be Lips/Eyes/Cheeks/Brows');
        expect(b.focus.map((f) => f.label).toList(),
            ['Lips', 'Eyes', 'Cheeks', 'Brows']);
      }
    });
  });
}
