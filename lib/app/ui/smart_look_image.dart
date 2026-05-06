import 'package:flutter/material.dart';

/// Renders a LookBundle.imageAsset that may be either a bundled
/// Flutter asset (pre-2026-05-03 V1 looks shipped in the IPA) OR a
/// remote URL (post-2026-05-03 templates published live to DB via
/// the daily content pipeline).
///
/// Detection: paths starting with `http://` or `https://` are treated
/// as network images; everything else as a bundled asset.
///
/// Why this widget exists: until 2026-05-03 every look was an
/// `Image.asset`. Once `/api/templates` started overlaying remote
/// content, new templates carried Supabase storage URLs in their
/// `image_url` column, which `Image.asset` can't render. Switching the
/// 4 existing call sites (Gallery cell, Profile recent strip,
/// FullLook hero × 2) to this widget makes both content sources
/// render uniformly with the same fit / alignment.
///
/// Error fallback is a flat cream surface (#EFE9E0) — same neutral the
/// FullLook hero already uses while reload happens — to avoid a
/// jarring red box in production.
class SmartLookImage extends StatelessWidget {
  const SmartLookImage(
    this.path, {
    super.key,
    this.fit = BoxFit.cover,
    this.alignment = Alignment.center,
    this.fadeInDuration = const Duration(milliseconds: 180),
  });

  final String path;
  final BoxFit fit;
  final AlignmentGeometry alignment;
  final Duration fadeInDuration;

  static const Color _fallbackCream = Color(0xFFEFE9E0);

  bool get _isRemote =>
      path.startsWith('http://') || path.startsWith('https://');

  @override
  Widget build(BuildContext context) {
    if (path.isEmpty) {
      return const ColoredBox(color: _fallbackCream);
    }
    if (_isRemote) {
      return Image.network(
        path,
        fit: fit,
        alignment: alignment,
        loadingBuilder: (context, child, progress) {
          if (progress == null) return child;
          return const ColoredBox(color: _fallbackCream);
        },
        errorBuilder: (_, __, ___) =>
            const ColoredBox(color: _fallbackCream),
      );
    }
    return Image.asset(
      path,
      fit: fit,
      alignment: alignment,
      errorBuilder: (_, __, ___) =>
          const ColoredBox(color: _fallbackCream),
    );
  }
}
