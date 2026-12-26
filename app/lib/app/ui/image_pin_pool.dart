import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/painting.dart';

/// App-wide LRU pool that holds bitmap references across screen pops.
///
/// **Why this exists** (the bug it solves):
///
/// `PaintingBinding.imageCache` is a global LRU on decoded bitmaps with
/// no ref-counting — once a bitmap has zero `ImageStream` listeners and
/// the LRU spills, it's evicted regardless of how "recently used" it
/// feels to the user. The per-screen `PinnedImage` holds a listener
/// only while its `State` is mounted, so the moment the user pops out
/// of FullLookScreen the pin is released and any subsequent grid scroll
/// can evict the bitmap. Reopen → cream-placeholder flash → re-decode.
///
/// This pool keeps the last [capacity] opened image bitmaps alive
/// across navigation by attaching a long-lived `ImageStreamListener`
/// inside a singleton. When the pool exceeds [capacity], the
/// least-recently-pinned entry is detached and falls back to normal
/// LRU eviction.
///
/// **Sizing rationale**: 15 entries covers a typical session's worth
/// of "recently opened" full-screen generations (~6 MB each → ~90 MB
/// pinned), comfortably under the 256 MB `imageCache` budget set in
/// `main.dart` and leaving room for the active rendering set.
///
/// **Cache-key contract**: the [cacheKey] passed here MUST match the
/// `cacheKey` the rendering `CachedNetworkImage` uses (see
/// `stableImageCacheKey` in `full_look/photos.dart`). Otherwise the
/// pool pins one cache entry and the widget paints another and the
/// pin is useless. When `cacheKey` is null, the URL is used as the
/// key (matches `CachedNetworkImageProvider`'s default).
class ImagePinPool {
  // ignore: unused_element_parameter
  ImagePinPool._({this.capacity = 15});

  static final ImagePinPool instance = ImagePinPool._();

  final int capacity;

  /// Insertion-ordered map ⇒ first key = least-recently-pinned entry.
  /// Re-pinning an existing entry moves it to the end (LRU bump).
  final Map<String, _PoolEntry> _entries = <String, _PoolEntry>{};

  /// Pin the bitmap for [url] in `PaintingBinding.imageCache` and
  /// register it with this pool. Idempotent — pinning an already-
  /// pooled key bumps it to most-recently-used without re-fetching.
  ///
  /// [memCacheWidth]/[memCacheHeight] MUST match what the rendering
  /// `CachedNetworkImage` passes — it renders through octo_image, which
  /// wraps the provider in `ResizeImage.resizeIfNeeded(...)`, so a bare
  /// provider pools a different (full-size) entry than the resized bitmap
  /// painted and the pool does nothing for the on-screen bitmap.
  void pin(
    String url, {
    required String? cacheKey,
    int? memCacheWidth,
    int? memCacheHeight,
  }) {
    if (url.isEmpty) return;
    final key = cacheKey ?? url;

    final existing = _entries.remove(key);
    if (existing != null) {
      _entries[key] = existing; // LRU bump (insertion-ordered map)
      return;
    }

    final ImageProvider provider = ResizeImage.resizeIfNeeded(
      memCacheWidth,
      memCacheHeight,
      CachedNetworkImageProvider(url, cacheKey: cacheKey),
    );
    final stream = provider.resolve(ImageConfiguration.empty);
    final listener = ImageStreamListener((_, _) {}, onError: (_, _) {});
    stream.addListener(listener);
    _entries[key] = _PoolEntry(stream: stream, listener: listener);

    while (_entries.length > capacity) {
      final oldestKey = _entries.keys.first;
      _entries.remove(oldestKey)?.detach();
    }
  }

  /// Test-only: drop everything. Production code never needs this —
  /// LRU eviction handles capacity automatically.
  // ignore: unused_element
  void clearForTest() {
    for (final e in _entries.values) {
      e.detach();
    }
    _entries.clear();
  }
}

class _PoolEntry {
  _PoolEntry({required this.stream, required this.listener});
  final ImageStream stream;
  final ImageStreamListener listener;

  void detach() => stream.removeListener(listener);
}
