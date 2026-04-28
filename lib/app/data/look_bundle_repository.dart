import 'dart:convert';
import 'dart:math';

import 'package:flutter/services.dart' show rootBundle;
import 'package:flutter/widgets.dart';

import '../models/look_bundle.dart';

/// In-memory store for the 10 look bundles. Loads
/// `assets/look_bundles.json` once at app boot, then serves
/// synchronous lookups so screens don't have to deal with futures.
///
/// Mirrors `ArchetypeRepository` in shape, including the
/// `loadSeed()` / `notifyListeners()` flow so future remote-overlay
/// fetch (P2) can drop in without touching call sites.
class LookBundleRepository extends ChangeNotifier {
  final Map<String, LookBundle> _byId = {};
  List<LookBundle> _all = const [];
  bool _loaded = false;
  final Random _rng = Random();

  bool get isLoaded => _loaded;
  List<LookBundle> get all => List.unmodifiable(_all);

  LookBundle? bundle(String id) => _byId[id];

  /// Random pick — used by HomeScreen's Today's Edit. Stable for the
  /// duration of a session if the caller caches the result.
  LookBundle? randomBundle() {
    if (_all.isEmpty) return null;
    return _all[_rng.nextInt(_all.length)];
  }

  /// All bundles owned by the given archetype (γ cardinality: 1 or 2
  /// per archetype). Empty list if the archetype has none yet.
  List<LookBundle> bundlesForArchetype(String archetypeId) =>
      _all.where((b) => b.archetypeId == archetypeId).toList(growable: false);

  /// The "canonical" bundle for the archetype — the one ResultScreen's
  /// "See in full" jumps to deterministically. Prefers a bundle
  /// flagged `isPrimary: true`; falls back to the first match if no
  /// sibling is marked (e.g. single-look archetypes that don't bother
  /// setting the flag).
  LookBundle? primaryBundleFor(String archetypeId) {
    LookBundle? firstMatch;
    for (final b in _all) {
      if (b.archetypeId != archetypeId) continue;
      if (b.isPrimary) return b;
      firstMatch ??= b;
    }
    return firstMatch;
  }

  Future<void> loadSeed() async {
    if (_loaded) return;
    try {
      final raw = await rootBundle.loadString('assets/look_bundles.json');
      final list = (jsonDecode(raw) as List)
          .map((e) => LookBundle.fromJson(e as Map<String, dynamic>))
          .toList(growable: false);
      _all = list;
      _byId
        ..clear()
        ..addEntries(list.map((b) => MapEntry(b.id, b)));
      _loaded = true;
      notifyListeners();
    } catch (e, st) {
      // Surface the real cause in the console — the most common
      // failure mode is forgetting to register `assets/look_bundles.json`
      // in pubspec.yaml, which throws a FlutterError from rootBundle.
      // We re-throw so `_boot()` can decide whether to fail fast or
      // limp along; the log is what makes the diagnosis trivial.
      debugPrint('LookBundleRepository.loadSeed FAILED: $e\n$st');
      rethrow;
    }
  }
}

/// InheritedNotifier wrapper so any widget under [MainShell] can
/// `LookBundleScope.of(context)` for the repository.
class LookBundleScope extends InheritedNotifier<LookBundleRepository> {
  const LookBundleScope({
    super.key,
    required LookBundleRepository repository,
    required super.child,
  }) : super(notifier: repository);

  static LookBundleRepository of(BuildContext context) {
    final scope =
        context.dependOnInheritedWidgetOfExactType<LookBundleScope>();
    assert(scope != null, 'LookBundleScope missing above this context');
    return scope!.notifier!;
  }
}
