import 'dart:convert';
import 'dart:math';

import 'package:flutter/services.dart' show rootBundle;
import 'package:flutter/widgets.dart';
import 'package:flutter_cache_manager/flutter_cache_manager.dart';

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

  /// Random pick — used by tooling / tests. HomeScreen's Today's Edit
  /// went through this once but rotates daily now via [bundleForToday].
  LookBundle? randomBundle() {
    if (_all.isEmpty) return null;
    return _all[_rng.nextInt(_all.length)];
  }

  /// Deterministic Today's-Edit pick keyed on UTC calendar date +
  /// optional [userId]. Same `(date_utc, userId)` always yields the
  /// same bundle, so:
  ///   - Cold restart on the same day → user sees the same look.
  ///   - UTC midnight → naturally rotates to a new look.
  ///   - Different users on the same day → typically different picks
  ///     (the salt spreads them out across the catalog).
  ///
  /// Pure function: no internal cache, no rng, no side effect — safe
  /// to call from `build()` every frame. The order key is the sorted
  /// id list (not insertion order) so a `refresh()` reshuffle of
  /// `_all` doesn't accidentally swap the pick mid-day. Mid-day adds
  /// of brand-new templates CAN change the index (catalog length
  /// changed) — that's the wanted "newly DB-published template can
  /// surface as Today's Edit without an app update" behaviour.
  LookBundle? bundleForToday({String? userId}) {
    // Sort ids for a stable index ordering across `refresh()` calls.
    final ids = [
      for (final b in _all)
        if (b.viewOnlyNote == null) b.id,
    ]..sort();
    if (ids.isEmpty) return null;
    final now = DateTime.now().toUtc();
    final dateKey =
        '${now.year}-${now.month.toString().padLeft(2, '0')}-${now.day.toString().padLeft(2, '0')}';
    final seed = '$dateKey:${userId ?? ''}';
    // Mask the sign bit so the result is always non-negative — `.abs()`
    // would overflow back to negative on Int.min.
    final index = (seed.hashCode & 0x7fffffff) % ids.length;
    return _byId[ids[index]];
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

  /// The first look that can be tried on, in catalogue order.
  LookBundle? get firstTryOn =>
      _all.where((b) => b.viewOnlyNote == null).firstOrNull;

  /// The look to try on for this archetype: its primary look, or
  /// [firstTryOn] when that one is view-only.
  LookBundle? tryOnBundleFor(String archetypeId) {
    final primary = primaryBundleFor(archetypeId);
    return primary?.viewOnlyNote == null ? primary : firstTryOn;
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
          // Overlay remote curation in-place. Defensive merges per
          // field — if the remote row is missing data the local seed
          // has, keep the seed value (covers half-published drafts +
          // backend deployments that lag behind a client schema bump).
          _byId[b.id] = b.copyWith(
            imageAsset: _isRemoteImage(b.imageAsset)
                ? b.imageAsset
                : existing.imageAsset,
            applicationSteps: b.applicationSteps.isEmpty
                ? existing.applicationSteps
                : b.applicationSteps,
            palette: _mergePalette(existing.palette, b.palette),
          );
          continue;
        }

        // New remote-only rows must carry a real URL — no asset fallback
        // path exists in the IPA anymore.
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

  /// Per-anatomy palette merge: remote wins on hex/name (sampled
  /// values are the canonical truth), but optional Sephora-attribution
  /// fields (brand / shadeName / purchaseLink / alternatives) fall back
  /// to the seed when remote has nulls or empty lists. Lets a backend
  /// that lags behind the client schema (e.g. a Cloud Run revision that
  /// doesn't yet serialize a new field) stop nuking freshly-published
  /// shade data.
  ///
  /// Matching is by `name` (anatomy label) since palette order may
  /// diverge between sources; falls back to index-pairing when names
  /// don't line up.
  List<PaletteSwatch> _mergePalette(
    List<PaletteSwatch> local,
    List<PaletteSwatch> remote,
  ) {
    if (remote.isEmpty) return local;
    final localByName = {for (final s in local) s.name: s};
    final merged = <PaletteSwatch>[];
    for (var i = 0; i < remote.length; i++) {
      final r = remote[i];
      final l = localByName[r.name] ?? (i < local.length ? local[i] : null);
      merged.add(PaletteSwatch(
        color: r.color,
        name: r.name,
        brand: r.brand ?? l?.brand,
        shadeName: r.shadeName ?? l?.shadeName,
        purchaseLink: r.purchaseLink ?? l?.purchaseLink,
        alternatives: r.alternatives.isNotEmpty
            ? r.alternatives
            : (l?.alternatives ?? const []),
      ));
    }
    return merged;
  }

  /// Eagerly warm the disk image cache for every loaded look image.
  ///
  /// Onboarding (Name → Quiz → Persona reveal → Selfie → FullLookScreen)
  /// runs entirely without showing a template image, so the user is busy
  /// elsewhere while this fires. By the time they enter MainShell and
  /// Today's Edit or Gallery surfaces template imagery, the bytes are
  /// already on disk — no shimmer, no spinner.
  ///
  /// Idempotent: [DefaultCacheManager] hits its own cache and returns
  /// immediately for URLs it already holds, so running this on every
  /// cold start is safe (and intentional — it auto-refreshes any image
  /// whose remote bytes changed since the last download).
  ///
  /// Best-effort: individual failures are swallowed so a single bad URL
  /// can't tank the whole warm-up.
  Future<void> prefetchImages() async {
    final urls = _all
        .map((b) => b.imageAsset)
        .where(_isRemoteImage)
        .toSet();
    if (urls.isEmpty) return;
    final manager = DefaultCacheManager();
    await Future.wait(urls.map((url) async {
      try {
        await manager.downloadFile(url);
      } catch (_) {
        // Per-URL failure is non-fatal; render path retries via
        // CachedNetworkImage on first display.
      }
    }));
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
    final scope = context.dependOnInheritedWidgetOfExactType<LookBundleScope>();
    assert(scope != null, 'LookBundleScope missing above this context');
    return scope!.notifier!;
  }
}
