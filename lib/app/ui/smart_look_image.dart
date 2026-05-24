import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';

/// Renders a LookBundle.imageAsset. Post-2026-05-11 every template image
/// is a Supabase Storage public URL; the `assets/looks/` bundled-PNG
/// path is retired and not in the IPA anymore.
///
/// Disk caching via [CachedNetworkImage] is non-negotiable: without it,
/// every cold start would re-download ~24MB of template PNGs from
/// Supabase Storage, eating bandwidth and showing the placeholder
/// on every launch. The package keeps decoded bytes in a SQLite-backed
/// on-disk cache that survives app kill and OS memory pressure.
///
/// The remaining `Image.asset` fallback is dead-defensive for any stray
/// callers passing a non-URL string; will short-circuit to the cream
/// fallback at runtime since `assets/looks/` is no longer registered.
class SmartLookImage extends StatelessWidget {
  const SmartLookImage(
    this.path, {
    super.key,
    this.fit = BoxFit.cover,
    this.alignment = Alignment.center,
    this.fadeInDuration = Duration.zero,
    this.memCacheWidth,
    this.memCacheHeight,
  });

  final String path;
  final BoxFit fit;
  final Alignment alignment;

  /// Default 2026-05-23: zero. Earlier default (180 ms) read as a
  /// visible cream→image fade every time a thumbnail re-decoded after
  /// LRU eviction (returning to Gallery from TryOn, scrolling a tile
  /// back into view). With the bumped imageCache budget + memCache
  /// sizing below, the in-memory hit rate is high enough that zero
  /// fade is correct; on the rare cold decode the image just appears
  /// without a flash band.
  final Duration fadeInDuration;

  /// Decoded-bitmap width / height in PHYSICAL pixels. When the image
  /// is rendered at a small surface (e.g. 2-column grid tile), passing
  /// the actual painted size cuts memory by roughly (sourceW/cacheW)².
  /// A 1024×1536 source painted at a 163-logical-pt tile on a 3x
  /// device only needs ~489 px wide; decoding at full source size
  /// wastes ~10x the RAM and accelerates LRU eviction.
  final int? memCacheWidth;
  final int? memCacheHeight;

  static const Color _fallbackCream = Color(0xFFEFE9E0);

  bool get _isRemote =>
      path.startsWith('http://') || path.startsWith('https://');

  @override
  Widget build(BuildContext context) {
    if (path.isEmpty) {
      return const ColoredBox(color: _fallbackCream);
    }
    if (_isRemote) {
      return CachedNetworkImage(
        imageUrl: path,
        fit: fit,
        alignment: alignment,
        fadeInDuration: fadeInDuration,
        memCacheWidth: memCacheWidth,
        memCacheHeight: memCacheHeight,
        placeholder: (_, _) => const ColoredBox(color: _fallbackCream),
        errorWidget: (_, _, _) => const ColoredBox(color: _fallbackCream),
      );
    }
    return Image.asset(
      path,
      fit: fit,
      alignment: alignment,
      cacheWidth: memCacheWidth,
      cacheHeight: memCacheHeight,
      errorBuilder: (_, _, _) => const ColoredBox(color: _fallbackCream),
    );
  }
}
