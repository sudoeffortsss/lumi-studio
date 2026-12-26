import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/painting.dart';

/// Holds an [ImageStreamListener] on a single network URL so its
/// decoded bitmap stays pinned in `PaintingBinding.imageCache` for as
/// long as we keep the listener attached. Use this whenever a network
/// image's transient disappearance — re-decode flash, "loading"
/// fallback, blink to placeholder — would read as a bug to the user.
///
/// Two motivating cases in this app:
///   - FullLookScreen Compare toggle: the obscured-side bitmap can be
///     evicted under cache pressure, so toggling back triggers a
///     re-decode and a placeholder flash.
///   - ProfileScreen avatar: the Wardrobe tab's grid pushes many
///     thumbnails into the LRU; swiping back to Profile finds the
///     avatar evicted and shows the Lumi fallback for a beat.
///
/// Lifecycle:
///   - [pin] is idempotent; calling with the same URL is a no-op.
///   - Calling [pin] with a different URL detaches the previous
///     listener before attaching a new one, releasing the old entry
///     for normal LRU eviction.
///   - [unpin] (call from `State.dispose`) detaches without re-pinning.
///
/// The listener itself is a no-op — we don't need image data, only
/// the reference count that holding a listener provides. Errors are
/// swallowed silently; the consuming [CachedNetworkImage] surfaces
/// its own error via `errorWidget` where it actually paints.
///
/// Uses [CachedNetworkImageProvider] so the pin matches the provider
/// [CachedNetworkImage] resolves — same as [DefaultCacheManager] disk
/// keys for share / prefetch flows.
class PinnedImage {
  String? _url;
  String? _cacheKey;
  int? _memCacheWidth;
  int? _memCacheHeight;
  ImageStream? _stream;
  ImageStreamListener? _listener;

  /// Pin the bitmap for [url] in PaintingBinding's image cache.
  ///
  /// [cacheKey] MUST match whatever cacheKey the rendering
  /// [CachedNetworkImage] uses, or the pin and the widget will be
  /// keyed under two separate cache entries and the pin will be
  /// useless. It is required so that nobody leaves it out by accident:
  /// the Profile avatar did. Null is for a widget that passes no
  /// cacheKey either, and means the URL itself.
  ///
  /// Concretely: FullLookScreen feeds its [CachedNetworkImage] a
  /// stable cacheKey (URL minus `?token=...`) so signed-URL JWT
  /// rotation doesn't bust the cache and flash the placeholder. The
  /// pin on the same image must use the *same* stable cacheKey so the
  /// pinned bitmap and the painted bitmap are the same entry —
  /// otherwise the painted entry can still get LRU-evicted between
  /// screen visits and re-opens flash through cream.
  ///
  /// [memCacheWidth]/[memCacheHeight] MUST also match what the rendering
  /// [CachedNetworkImage] passes. cached_network_image renders through
  /// octo_image, which wraps the provider in
  /// `ResizeImage.resizeIfNeeded(memCacheWidth, memCacheHeight, …)` — so a
  /// bare provider pins a DIFFERENT (full-size) cache entry than the
  /// resized bitmap actually painted, leaving the painted entry unpinned
  /// and evictable. Passing the same dimensions keys the pin to the exact
  /// entry on screen so it survives memory pressure (e.g. the warning iOS
  /// fires while the heavy in-app browser is open) without re-decoding.
  void pin(
    String? url, {
    required String? cacheKey,
    int? memCacheWidth,
    int? memCacheHeight,
  }) {
    if (url == _url &&
        cacheKey == _cacheKey &&
        memCacheWidth == _memCacheWidth &&
        memCacheHeight == _memCacheHeight) {
      return;
    }
    _detach();
    if (url == null || url.isEmpty) return;
    final ImageProvider provider = ResizeImage.resizeIfNeeded(
      memCacheWidth,
      memCacheHeight,
      CachedNetworkImageProvider(url, cacheKey: cacheKey),
    );
    final stream = provider.resolve(ImageConfiguration.empty);
    final listener = ImageStreamListener((_, _) {}, onError: (_, _) {});
    stream.addListener(listener);
    _url = url;
    _cacheKey = cacheKey;
    _memCacheWidth = memCacheWidth;
    _memCacheHeight = memCacheHeight;
    _stream = stream;
    _listener = listener;
  }

  void unpin() => _detach();

  void _detach() {
    final stream = _stream;
    final listener = _listener;
    if (stream != null && listener != null) {
      stream.removeListener(listener);
    }
    _stream = null;
    _listener = null;
    _url = null;
    _cacheKey = null;
    _memCacheWidth = null;
    _memCacheHeight = null;
  }
}
