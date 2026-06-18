import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';

/// Single source of truth for network PRODUCT thumbnails (Sephora picks).
///
/// Every product-image surface must use this so none can re-implement — or
/// forget — the bounded retry that a flaky network needs (the gallery
/// SmartLookImage gap on 2026-06-18 was exactly a per-surface widget that
/// forgot to retry). On a transient fetch failure it recreates the
/// CachedNetworkImage (new ValueKey) after a short backoff to force a fresh
/// fetch, up to [_maxRetries]; the disk cache stays keyed by [cacheKey]
/// (defaults to the URL) so successes persist across sessions.
///
/// Mirrors SmartLookImage's retry, but tuned for product tiles: a
/// transparent placeholder/error by default (the tile sits on its own card
/// background), with an optional [errorFallback] for surfaces that want a
/// visible broken-image affordance.
class SmartProductImage extends StatefulWidget {
  const SmartProductImage(
    this.imageUrl, {
    super.key,
    this.fit = BoxFit.cover,
    this.memCacheWidth,
    this.cacheKey,
    this.errorFallback,
  });

  final String? imageUrl;
  final BoxFit fit;

  /// Decode width in PHYSICAL px — pass the painted size to avoid decoding
  /// the full Sephora source bitmap into a small tile.
  final int? memCacheWidth;

  /// Stable disk-cache key (default: the URL). Pass an immutable product id
  /// when the URL may carry volatile/token query params.
  final String? cacheKey;

  /// Shown while retrying AND after retries are exhausted. Default: a
  /// transparent box.
  final Widget? errorFallback;

  @override
  State<SmartProductImage> createState() => _SmartProductImageState();
}

class _SmartProductImageState extends State<SmartProductImage> {
  static const int _maxRetries = 2; // 3 fetch attempts total

  int _epoch = 0;
  int _retries = 0;
  bool _retryScheduled = false;

  @override
  void didUpdateWidget(SmartProductImage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.imageUrl != widget.imageUrl) {
      _epoch = 0;
      _retries = 0;
      _retryScheduled = false;
    }
  }

  void _scheduleRetry() {
    if (_retries >= _maxRetries || _retryScheduled) return;
    _retryScheduled = true;
    final attempt = _retries + 1;
    Future<void>.delayed(Duration(milliseconds: 300 * attempt), () {
      if (!mounted) return;
      setState(() {
        _retries = attempt;
        _epoch++; // re-keys the CachedNetworkImage → fresh fetch
        _retryScheduled = false;
      });
    });
  }

  @override
  Widget build(BuildContext context) {
    final url = widget.imageUrl;
    if (url == null || url.isEmpty) {
      return widget.errorFallback ?? const SizedBox.expand();
    }
    return CachedNetworkImage(
      key: ValueKey('${widget.cacheKey ?? url}@$_epoch'),
      imageUrl: url,
      cacheKey: widget.cacheKey,
      fit: widget.fit,
      memCacheWidth: widget.memCacheWidth,
      fadeInDuration: const Duration(milliseconds: 220),
      placeholder: (_, _) => const SizedBox.expand(),
      errorWidget: (_, _, _) {
        _scheduleRetry();
        return widget.errorFallback ?? const SizedBox.expand();
      },
    );
  }
}
