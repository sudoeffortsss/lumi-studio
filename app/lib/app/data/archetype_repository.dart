import 'package:flutter/widgets.dart';

import '../models/archetype_bundle.dart';
import 'sources/local_archetype_source.dart';
import 'sources/remote_archetype_source.dart';

/// Single point of truth for archetype content across the app.
///
/// Screens call `ArchetypeScope.of(context).bundle(id)` and always get a
/// synchronous [ArchetypeBundle] back. Under the hood the repo holds an
/// in-memory map populated at boot from the local seed asset. A background
/// `refresh()` can overlay remote content (Supabase) when the backend phase
/// starts — it mutates the map in place and notifies listeners, so any
/// widget subscribed through [ArchetypeScope] rebuilds automatically.
class ArchetypeRepository extends ChangeNotifier {
  ArchetypeRepository({
    required RemoteArchetypeSource remote,
    LocalArchetypeSource? local,
  })  : _local = local ?? const LocalArchetypeSource(),
        _remote = remote;

  final LocalArchetypeSource _local;
  final RemoteArchetypeSource _remote;

  final Map<String, ArchetypeBundle> _byId = {};
  bool _loaded = false;

  bool get isLoaded => _loaded;

  /// Resolve a bundle by its stable PSR-octant ID.
  /// Returns null if the repo hasn't finished `loadSeed()` yet or the ID
  /// isn't in the current overlay.
  ArchetypeBundle? bundle(String id) => _byId[id];

  Iterable<ArchetypeBundle> get all => _byId.values;

  /// Read the shipped seed asset into memory. Call once at app boot.
  Future<void> loadSeed() async {
    final bundles = await _local.load();
    _byId
      ..clear()
      ..addEntries(bundles.map((b) => MapEntry(b.id, b)));
    _loaded = true;
    notifyListeners();
  }

  /// Opportunistically overlay remote content on top of the seed.
  /// Safe to call in the background; failures are swallowed (seed stays).
  Future<void> refresh() async {
    try {
      final remote = await _remote.fetch();
      if (remote == null || remote.isEmpty) return;
      for (final b in remote) {
        _byId[b.id] = b;
      }
      notifyListeners();
    } catch (_) {
      // Seed remains authoritative; remote refresh is best-effort.
    }
  }
}

class ArchetypeScope extends InheritedNotifier<ArchetypeRepository> {
  const ArchetypeScope({
    super.key,
    required ArchetypeRepository repository,
    required super.child,
  }) : super(notifier: repository);

  static ArchetypeRepository of(BuildContext context) {
    final scope =
        context.dependOnInheritedWidgetOfExactType<ArchetypeScope>();
    assert(scope != null, 'ArchetypeScope missing above this context');
    return scope!.notifier!;
  }
}
