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
/// Bounded retry-epoch (2026-06-18): CachedNetworkImage's errorWidget does
/// NOT re-attempt on its own, so a transient fetch failure (flaky network —
/// e.g. a fresh `--profile` build re-downloading all 10 template images at
/// once over a jittery connection) used to leave a PERMANENTLY blank cream
/// tile. That surfaced as "gilda/petal/rouge disappeared from the gallery"
/// — whichever images lost the fetch race, not anything special about them.
/// We now recreate the widget (new ValueKey) after a short backoff to force
/// a fresh fetch, up to [_maxRetries]. The disk cache stays keyed by URL,
/// so successful fetches still persist across sessions.
///
/// The remaining `Image.asset` fallback is dead-defensive for any stray
/// callers passing a non-URL string; will short-circuit to the cream
/// fallback at runtime since `assets/looks/` is no longer registered.
class SmartLookImage extends StatefulWidget {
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

  @override
  State<SmartLookImage> createState() => _SmartLookImageState();
}

class _SmartLookImageState extends State<SmartLookImage> {
  static const Color _fallbackCream = Color(0xFFEFE9E0);
  static const int _maxRetries = 2; // 3 fetch attempts total

  int _epoch = 0;
  int _retries = 0;
  bool _retryScheduled = false;

  bool get _isRemote =>
      widget.path.startsWith('http://') || widget.path.startsWith('https://');

  @override
  void didUpdateWidget(SmartLookImage oldWidget) {
    super.didUpdateWidget(oldWidget);
    // Tile recycled for a different image (GridView.builder reuse) — reset
    // the retry state so the new URL starts fresh.
    if (oldWidget.path != widget.path) {
      _epoch = 0;
      _retries = 0;
      _retryScheduled = false;
    }
  }

  void _scheduleRetry() {
    if (_retries >= _maxRetries || _retryScheduled) return;
    _retryScheduled = true;
    final attempt = _retries + 1;
    Future<void>.delayed(Duration(milliseconds: 400 * attempt), () {
      if (!mounted) return;
      setState(() {
        _retries = attempt;
        _epoch++; // bumps the ValueKey → CachedNetworkImage re-fetches
        _retryScheduled = false;
      });
    });
  }

  @override
  Widget build(BuildContext context) {
    if (widget.path.isEmpty) {
      return const ColoredBox(color: _fallbackCream);
    }
    if (_isRemote) {
      return CachedNetworkImage(
        // New key per epoch forces a fresh fetch attempt on retry. The
        // disk cacheKey defaults to imageUrl, so successes persist.
        key: ValueKey('${widget.path}@$_epoch'),
        imageUrl: widget.path,
        fit: widget.fit,
        alignment: widget.alignment,
        fadeInDuration: widget.fadeInDuration,
        memCacheWidth: widget.memCacheWidth,
        memCacheHeight: widget.memCacheHeight,
        placeholder: (_, _) => const ColoredBox(color: _fallbackCream),
        errorWidget: (_, _, _) {
          _scheduleRetry();
          return const ColoredBox(color: _fallbackCream);
        },
      );
    }
    return Image.asset(
      widget.path,
      fit: widget.fit,
      alignment: widget.alignment,
      cacheWidth: widget.memCacheWidth,
      cacheHeight: widget.memCacheHeight,
      errorBuilder: (_, _, _) => const ColoredBox(color: _fallbackCream),
    );
  }
}
