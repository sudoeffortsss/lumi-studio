import 'dart:convert';
import 'dart:math';

import 'package:flutter/services.dart' show rootBundle;
import 'package:flutter/widgets.dart';

import '../models/look_bundle.dart';
import 'sources/remote_look_bundle_source.dart';

/// In-memory store for look bundles. Loads `assets/look_bundles.json`
/// once at app boot for boot-resilient render, then `refresh()`
/// overlays the latest set from `/api/templates` so newly DB-added
/// templates reach users without waiting for an app rebuild + Apple
/// review.
///
/// Mirrors `ArchetypeRepository` in shape so call sites can stay
/// agnostic about whether content comes from the local seed or the
/// remote overlay.
///
/// Refresh policy: best-effort. A failed remote fetch leaves the seed
/// authoritative; the repository never empties out from a network
/// blip. New IDs from remote are added; existing IDs get overlaid in
/// place (preserving listener identity). IDs in the seed but missing
/// from remote are NOT removed — this protects against accidental DB
/// truncation from wiping the user's gallery mid-session.
class LookBundleRepository extends ChangeNotifier {
  LookBundleRepository({RemoteLookBundleSource? remote}) : _remote = remote;

  final RemoteLookBundleSource? _remote;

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
      _replaceAll(list);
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

  /// Opportunistically overlay the latest `/api/templates` rows on top
  /// of the seed. Safe to call in the background; failures are
  /// swallowed (seed stays authoritative).
  ///
  /// Behavior:
  ///   - Remote IDs that exist in the seed → overlay (in-place
  ///     mutation of `_byId`, preserved identity for `bundle(id)`
  ///     callers and listeners).
  ///   - Remote IDs that don't exist in the seed → added (these are
  ///     newly DB-published templates that ship without an IPA bump).
  ///   - Seed IDs missing from remote → KEPT, not removed. Defends
  ///     against accidental DB truncation wiping the user's gallery.
  Future<void> refresh() async {
    final remote = _remote;
    if (remote == null) return;
    try {
      final fetched = await remote.fetch();
      if (fetched == null || fetched.isEmpty) return;
      for (final b in fetched) {
        final existing = _byId[b.id];
        if (existing != null) {
          // Seeded V1 looks already ship known-good bundled PNGs in this
          // IPA. Remote template rows may carry empty / stale image_url
          // values; never let that turn a working seeded look into a
          // cream fallback tile. Other curation fields still refresh.
          _byId[b.id] = b.copyWith(imageAsset: existing.imageAsset);
          continue;
        }

        // Remote rows that are not in the bundled seed need a real
        // network image. A derived `assets/looks/<id>.png` fallback only
        // works for the IPA-shipped looks; adding a new DB-only row with
        // that local path produces a cream blank tile because the asset
        // does not exist in this build.
        if (!_isRemoteImage(b.imageAsset)) {
          continue;
        }
        _byId[b.id] = b;
      }
      _all = List.unmodifiable(_byId.values);
      notifyListeners();
    } catch (_) {
      // Seed remains authoritative; remote refresh is best-effort.
    }
  }

  void _replaceAll(List<LookBundle> bundles) {
    _byId
      ..clear()
      ..addEntries(bundles.map((b) => MapEntry(b.id, b)));
    _all = List.unmodifiable(bundles);
  }

  bool _isRemoteImage(String path) =>
      path.startsWith('http://') || path.startsWith('https://');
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
    final scope = context.dependOnInheritedWidgetOfExactType<LookBundleScope>();
    assert(scope != null, 'LookBundleScope missing above this context');
    return scope!.notifier!;
  }
}
