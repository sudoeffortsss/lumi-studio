import 'package:flutter/material.dart';
import 'tokens.dart';

/// Edge-to-edge scroll fade — wraps [child] with two short
/// `brand.bg1`-to-transparent gradient bands along the top and
/// bottom edges, painted above the child in [IgnorePointer] mode.
///
/// Why: when the page content is allowed to scroll under the iOS
/// status bar / above the floating GlassNavBar, the raw scroll edges
/// look hard. A short cream-fade band there makes content soften
/// into the page bg as it crosses the edge — same trick Spotify /
/// Apple Music / Instagram use to dissolve their scroll headers.
///
/// Defaults are tuned for the cream + glow layout: the top band is
/// `status-bar height + 8pt` (covers the status-bar inset and a
/// pinch beyond it), the bottom band is a fixed 32pt (enough to
/// soften the last grid row before the nav bar without eating real
/// content).
///
/// Pass `top: false` / `bottom: false` to disable a side — useful
/// on the FullLook hero where the photo IS the edge and the
/// floating frosted back-button handles status-bar legibility on
/// its own.
class EdgeFadeMask extends StatelessWidget {
  final Widget child;
  final bool top;
  final bool bottom;
  final double bottomHeight;

  /// Override the band colour (defaults to `brand.bg1`). The
  /// FullLook hero, if it ever wants this, would pass black.
  final Color? color;

  const EdgeFadeMask({
    super.key,
    required this.child,
    this.top = true,
    this.bottom = true,
    this.bottomHeight = 32,
    this.color,
  });

  @override
  Widget build(BuildContext context) {
    final c = color ?? brand.bg1;
    final topInset = MediaQuery.of(context).padding.top;
    final topHeight = topInset + 8;
    return Stack(
      children: [
        Positioned.fill(child: child),
        if (top)
          Positioned(
            top: 0,
            left: 0,
            right: 0,
            height: topHeight,
            child: IgnorePointer(child: _Fade(color: c, fromTop: true)),
          ),
        if (bottom)
          Positioned(
            bottom: 0,
            left: 0,
            right: 0,
            height: bottomHeight,
            child: IgnorePointer(child: _Fade(color: c, fromTop: false)),
          ),
      ],
    );
  }
}

class _Fade extends StatelessWidget {
  final Color color;
  final bool fromTop;
  const _Fade({required this.color, required this.fromTop});

  @override
  Widget build(BuildContext context) {
    return DecoratedBox(
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: fromTop ? Alignment.topCenter : Alignment.bottomCenter,
          end: fromTop ? Alignment.bottomCenter : Alignment.topCenter,
          colors: [color, color.withValues(alpha: 0)],
        ),
      ),
    );
  }
}
