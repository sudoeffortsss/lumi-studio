import 'dart:ui';

import 'package:flutter/material.dart';
import 'package:material_symbols_icons/symbols.dart';
import 'package:share_plus/share_plus.dart';

import '../../../l10n/app_localizations.dart';
import '../../models/look_bundle.dart';
import '../../ui/glass_chip.dart';
import '../../ui/palette_dot.dart';
import '../../ui/tokens.dart';
import 'labels.dart';
import 'shop_section.dart';

/// Light catching the panel's top arc, built as three physically-
/// stacked passes so the highlight melts into the frosted body instead
/// of reading as a hairline painted on top:
///   1. Subsurface scatter — wide, heavily blurred, faint. The ambient
///      bleed a few pixels below the edge.
///   2. Refraction glow — medium-width, softly blurred. Carries the
///      visible brightness, so the layer above doesn't have to shout.
///   3. Specular core — thin and half-pixel blurred, peak ~0.55 alpha.
///      A hint of edge sharpness, never a solid white line.
/// All three trace the same path at y=0 so the upper half clips away
/// with the panel's rounded corners — light reads as spilling *into*
/// the material rather than drawn *onto* it. Peak sits near the top-
/// left corner where the surface normal aligns most directly with an
/// upper-left key light; endpoints fade to 0 so the highlight
/// dissolves into the panel body.
class _PanelTopEdgePainter extends CustomPainter {
  final double radius;
  const _PanelTopEdgePainter({required this.radius});

  @override
  void paint(Canvas canvas, Size size) {
    final path = Path()
      ..moveTo(0, radius)
      ..arcToPoint(
        Offset(radius, 0),
        radius: Radius.circular(radius),
        clockwise: true,
      )
      ..lineTo(size.width - radius, 0)
      ..arcToPoint(
        Offset(size.width, radius),
        radius: Radius.circular(radius),
        clockwise: true,
      );

    final gradientRect = Rect.fromLTWH(0, 0, size.width, radius);

    final scatter = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 9
      ..strokeCap = StrokeCap.butt
      ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 6)
      ..shader = LinearGradient(
        begin: Alignment.topLeft,
        end: Alignment.topRight,
        stops: const [0.0, 0.10, 0.50, 0.90, 1.0],
        colors: [
          Colors.white.withValues(alpha: 0.00),
          Colors.white.withValues(alpha: 0.22),
          Colors.white.withValues(alpha: 0.22),
          Colors.white.withValues(alpha: 0.22),
          Colors.white.withValues(alpha: 0.00),
        ],
      ).createShader(gradientRect);
    canvas.drawPath(path, scatter);

    final glow = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 3
      ..strokeCap = StrokeCap.butt
      ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 1.8)
      ..shader = LinearGradient(
        begin: Alignment.topLeft,
        end: Alignment.topRight,
        stops: const [0.0, 0.08, 0.50, 0.92, 1.0],
        colors: [
          Colors.white.withValues(alpha: 0.00),
          Colors.white.withValues(alpha: 0.55),
          Colors.white.withValues(alpha: 0.55),
          Colors.white.withValues(alpha: 0.55),
          Colors.white.withValues(alpha: 0.00),
        ],
      ).createShader(gradientRect);
    canvas.drawPath(path, glow);

    final specular = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1
      ..strokeCap = StrokeCap.butt
      ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 0.4)
      ..shader = LinearGradient(
        begin: Alignment.topLeft,
        end: Alignment.topRight,
        stops: const [0.0, 0.06, 0.50, 0.94, 1.0],
        colors: [
          Colors.white.withValues(alpha: 0.00),
          Colors.white.withValues(alpha: 0.98),
          Colors.white.withValues(alpha: 0.98),
          Colors.white.withValues(alpha: 0.98),
          Colors.white.withValues(alpha: 0.00),
        ],
      ).createShader(gradientRect);
    canvas.drawPath(path, specular);
  }

  @override
  bool shouldRepaint(_PanelTopEdgePainter oldDelegate) =>
      oldDelegate.radius != radius;
}

/// Frosted bottom sheet. Free drag (no snap), clamped to a tight range
/// so the photo above is never fully covered and the palette row is
/// always at least partially visible. Save / Share / Compare live in
/// the top handle row — pinning them to panel-bottom ate vertical
/// real estate and read as "stuck" UI; sliding up with the panel
/// keeps them accessible without dominating the layout.
class BottomPanel extends StatefulWidget {
  final LookBundle look;
  final DraggableScrollableController controller;
  final double minSize;
  final double initSize;
  final double maxSize;
  final VoidCallback onTogglePeek;

  /// False on a view-only look: there is no result to compare with.
  final bool canCompare;

  /// True when there's *something* personalised to save or share —
  /// either a completed in-flight job for this look or a durable past
  /// generation handed in via [FullLookScreen.historicalItem]. False →
  /// Save and Share chips render visually disabled.
  final bool canAct;

  /// Whether the bookmark/Save chip should render filled. Read from
  /// the live source (job.isFavorite for in-flight, or the
  /// just-resolved store.history row for historical).
  final bool isFavorite;
  final VoidCallback onToggleFavorite;
  final VoidCallback onShare;
  const BottomPanel({super.key, 
    required this.look,
    required this.controller,
    required this.minSize,
    required this.initSize,
    required this.maxSize,
    required this.onTogglePeek,
    required this.canCompare,
    required this.canAct,
    required this.isFavorite,
    required this.onToggleFavorite,
    required this.onShare,
  });

  @override
  State<BottomPanel> createState() => _BottomPanelState();
}

class _BottomPanelState extends State<BottomPanel> {
  /// One anchor key per anatomy in the Shop the Vibe section. Palette
  /// dot taps look up by anatomy ("Brows" / "Eyes" / "Cheeks" / "Lips")
  /// and pass the matching GlobalKey's context to
  /// [Scrollable.ensureVisible].
  late final Map<String, GlobalKey> _anatomyAnchors = {
    'Brows': GlobalKey(),
    'Eyes': GlobalKey(),
    'Cheeks': GlobalKey(),
    'Lips': GlobalKey(),
  };

  /// Palette → Shop bridge. Scrolls the matching Shop sub-section
  /// header to the top of the panel viewport.
  ///
  /// The earlier "auto-expand the panel first" branch was removed
  /// 2026-05-23 per spec: the panel's only expand affordance is
  /// press-and-swipe-up. If the user taps a palette anatomy with
  /// the panel collapsed, the scroll still happens within whatever
  /// height the panel currently occupies — they can swipe up
  /// afterward to see more.
  void _scrollToAnatomy(String anatomy) {
    final key = _anatomyAnchors[anatomy];
    if (key == null) return;
    final ctx = key.currentContext;
    if (ctx == null) return;
    Scrollable.ensureVisible(
      ctx,
      alignment: 0.0,
      duration: const Duration(milliseconds: 400),
      curve: Curves.easeOut,
    );
  }

  @override
  Widget build(BuildContext context) {
    return DraggableScrollableSheet(
      controller: widget.controller,
      initialChildSize: widget.initSize,
      // Hard clamp at the visual range — no slack. Earlier we kept a
      // 5% overshoot zone for a rubber-band feel, but the spring-back
      // animateTo dispatched a ScrollEndNotification that the
      // listener caught synchronously and re-fired animateTo from,
      // an infinite recursion that crashed the app with a stack
      // overflow after a few drags. Stability > bounce.
      minChildSize: widget.minSize,
      maxChildSize: widget.maxSize,
      // Two-snap behaviour: release always lands on minSize or
      // maxSize. With no intermediate snapSizes the user can't park
      // the panel mid-air. snapAnimationDuration controls the
      // glide; matches the 280ms feel of the rest of the app.
      snap: true,
      snapAnimationDuration: const Duration(milliseconds: 280),
      builder: (context, scrollController) {
        final safeBottom = MediaQuery.of(context).padding.bottom;
        return ClipRRect(
          borderRadius: const BorderRadius.vertical(top: Radius.circular(28)),
          child: BackdropFilter(
            filter: ImageFilter.blur(sigmaX: 10, sigmaY: 10),
            child: CustomPaint(
              foregroundPainter: const _PanelTopEdgePainter(radius: 28),
              child: DecoratedBox(
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.topCenter,
                    end: Alignment.bottomCenter,
                    colors: [
                      Colors.black.withValues(alpha: 0.18),
                      Colors.black.withValues(alpha: 0.32),
                    ],
                  ),
                ),
                child: Column(
                  children: [
                    _PanelHeader(
                      controller: widget.controller,
                      minSize: widget.minSize,
                      maxSize: widget.maxSize,
                      onTogglePeek: widget.onTogglePeek,
                      canCompare: widget.canCompare,
                      canAct: widget.canAct,
                      isFavorite: widget.isFavorite,
                      onToggleFavorite: widget.onToggleFavorite,
                      onShare: widget.onShare,
                    ),
                    Expanded(
                      // Tap-to-expand on the body was removed 2026-05-23 —
                      // it surprised users by snapping the panel to its
                      // upper position during normal taps inside the
                      // content area. Dragging is what expands it.
                      //
                      // ClampingScrollPhysics: no bounce on the inner
                      // list. Panel itself snaps between two ends —
                      // never parks in between, never overshoots.
                      child: ListView(
                        controller: scrollController,
                        physics: const ClampingScrollPhysics(),
                        padding: EdgeInsets.fromLTRB(
                          AppSpace.lg,
                          AppSpace.xs,
                          AppSpace.lg,
                          safeBottom + AppSpace.xl,
                        ),
                        children: [
                          _PaletteSection(
                            palette: widget.look.palette,
                            onAnatomyTap: _scrollToAnatomy,
                          ),
                          const SizedBox(height: AppSpace.xl),
                          _FocusSection(
                            applicationSteps: widget.look.applicationSteps,
                          ),
                          const SizedBox(height: AppSpace.xl),
                          ShopSection(
                            look: widget.look,
                            anatomyAnchors: _anatomyAnchors,
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}

/// Top row of the panel. Layout:
///
///   [phantom-balanced spacer] [drag pill grip] [Compare] [Save] [Share]
///
/// The phantom matches the action-chips group width so the grip stays
/// truly screen-centered instead of drifting left. Vertical drag on
/// the whole row resizes the panel.
class _PanelHeader extends StatelessWidget {
  final DraggableScrollableController controller;
  final double minSize;
  final double maxSize;
  final VoidCallback onTogglePeek;
  final bool canCompare;

  /// Save / Share enabled when something personalised exists. Compare
  /// is independent — it works against whatever Before photo is
  /// available, unless the look is view-only.
  final bool canAct;
  final bool isFavorite;
  final VoidCallback onToggleFavorite;
  final VoidCallback onShare;
  const _PanelHeader({
    required this.controller,
    required this.minSize,
    required this.maxSize,
    required this.onTogglePeek,
    required this.canCompare,
    required this.canAct,
    required this.isFavorite,
    required this.onToggleFavorite,
    required this.onShare,
  });

  // Right group: 3 chips × 36 + 2 gaps × xs(8) = 124pt. The phantom
  // on the left matches so the grip lands at true center.
  static const double _chipSize = 36;
  static const double _rightGroupWidth = _chipSize * 3 + AppSpace.xs * 2;

  void _onDragUpdate(BuildContext context, double dy) {
    if (!controller.isAttached) return;
    final screenH = MediaQuery.of(context).size.height;
    if (screenH <= 0) return;
    final next = (controller.size - dy / screenH).clamp(minSize, maxSize);
    controller.jumpTo(next);
  }

  /// Drag-end snap: pick the closer of [minSize] or [maxSize] and
  /// animate there. Velocity wins over midpoint when the user
  /// flings — flick up always opens, flick down always closes,
  /// regardless of where the panel currently sits.
  void _onDragEnd(double velocityY) {
    if (!controller.isAttached) return;
    const flingThreshold = 320.0;
    final current = controller.size;
    final mid = (minSize + maxSize) / 2;
    final double target;
    if (velocityY < -flingThreshold) {
      target = maxSize;
    } else if (velocityY > flingThreshold) {
      target = minSize;
    } else {
      target = current >= mid ? maxSize : minSize;
    }
    if ((current - target).abs() < 0.001) return;
    controller.animateTo(
      target,
      duration: const Duration(milliseconds: 280),
      curve: Curves.easeOutCubic,
    );
  }

  @override
  Widget build(BuildContext context) {
    // Tap-to-toggle on the header row was removed 2026-05-23 — the
    // opaque hit-test region covered phantom-spacer / grip / chip-row
    // background, so the user would accidentally fire snap-to-max
    // when their tap landed anywhere along the header that wasn't a
    // chip. Per spec, the panel's ONLY expand affordance is
    // press-and-swipe-up (handled below via onVerticalDrag*). The
    // chips (Compare / Save / Share) keep their own onTap; nothing in
    // the header animates the panel anymore.
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onVerticalDragUpdate: (details) =>
          _onDragUpdate(context, details.delta.dy),
      onVerticalDragEnd: (details) =>
          _onDragEnd(details.velocity.pixelsPerSecond.dy),
      onVerticalDragCancel: () => _onDragEnd(0),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(
          AppSpace.md,
          AppSpace.sm,
          AppSpace.md,
          0,
        ),
        child: SizedBox(
          height: 44,
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.center,
            children: [
              // Phantom — keeps the grip centered against the right
              // chip group's intrinsic width.
              const SizedBox(width: _rightGroupWidth),
              Expanded(
                child: Center(
                  child: Container(
                    width: 44,
                    height: 4,
                    decoration: BoxDecoration(
                      color: Colors.white.withValues(alpha: 0.55),
                      borderRadius: BorderRadius.circular(99),
                    ),
                  ),
                ),
              ),
              // Right action group.
              SizedBox(
                width: _rightGroupWidth,
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.end,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    GlassChip(
                      icon: Icons.compare_rounded,
                      size: _chipSize,
                      iconSize: 18,
                      // Dark FullLook panel — bump pebble fill to
                      // stay legible against the gradient.
                      fillAlpha: 0.22,
                      enabled: canCompare,
                      onTap: onTogglePeek,
                    ),
                    const SizedBox(width: AppSpace.xs),
                    GlassChip(
                      icon: isFavorite
                          ? Icons.favorite_rounded
                          : Icons.favorite_border_rounded,
                      size: _chipSize,
                      iconSize: 18,
                      fillAlpha: 0.22,
                      enabled: canAct,
                      onTap: onToggleFavorite,
                    ),
                    const SizedBox(width: AppSpace.xs),
                    GlassChip(
                      icon: Icons.ios_share_rounded,
                      size: _chipSize,
                      iconSize: 18,
                      fillAlpha: 0.22,
                      enabled: canAct,
                      onTap: onShare,
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// §1 — Signature Palette: a row of color circles distilled from the
/// generated look. The "configuration formula" that carries value even
/// without buying any product. Sourced from `LookBundle.palette` —
/// any number of swatches; layout uses `spaceBetween` so 3 / 4 / 5
/// swatches all distribute cleanly.
class _PaletteSection extends StatelessWidget {
  final List<PaletteSwatch> palette;

  /// Tapping a swatch should NOT exit the app. The parent panel hands
  /// in this callback to scroll the matching Shop-the-Vibe anatomy
  /// sub-section into view (auto-expanding the panel first if it's
  /// collapsed). Sephora exit lives at the product card, downstream.
  final ValueChanged<String>? onAnatomyTap;

  const _PaletteSection({required this.palette, this.onAnatomyTap});

  @override
  Widget build(BuildContext context) {
    if (palette.isEmpty) return const SizedBox.shrink();
    // Canonical Brows → Eyes → Cheeks → Lips order shared with Home's
    // Today's Edit row (`paletteOrderedByAnatomy` in palette_dot.dart),
    // so both surfaces show identical left-to-right swatch positions
    // regardless of how the remote palette was serialised.
    final ordered = paletteOrderedByAnatomy(palette);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SectionLabel(AppLocalizations.of(context)!.fullLookSignaturePalette),
        const SizedBox(height: AppSpace.md),
        // Palette row (2026-05-21). Was a hard `size: 64` — on a
        // wider screen the dots stayed 64 px while the `spaceBetween`
        // gaps ballooned, so the row read as "small dots, marooned".
        // Now the dot diameter goes through `Responsive.size`, so it
        // is exactly 64 on the iPhone-13 baseline (design unchanged)
        // and scales up proportionally toward Pro Max. `spaceBetween`
        // is kept: with the dot scaling, the gaps scale by the same
        // ratio instead of absorbing all the slack.
        Row(
          // Top-align the swatch columns so every color circle lands
          // on the same Y baseline regardless of how many lines its
          // label wraps to.
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            for (final s in ordered)
              PaletteDot(
                color: s.color,
                size: Responsive.size(context, 64),
                name: localizedAnatomyLabel(context, s.name),
                onDarkBackdrop: true,
                onTap: onAnatomyTap == null
                    ? null
                    : () => onAnatomyTap!(s.name),
              ),
          ],
        ),
      ],
    );
  }
}

/// §2 — How to Wear It: the practical application guide for this look.
class _FocusSection extends StatelessWidget {
  final List<ApplicationStep> applicationSteps;
  const _FocusSection({required this.applicationSteps});

  @override
  Widget build(BuildContext context) {
    if (applicationSteps.isEmpty) {
      return const SizedBox.shrink();
    }
    // Top-down anatomy: brows frame the face, then eyes, cheeks, lips.
    // Uses the shared `anatomyRank` so this section, the palette row
    // above, and Home's Today's Edit swatch row all agree on order.
    // Any label outside the vocabulary returns 99 → keeps its original
    // index so curated outliers (e.g. "Finish") still render in
    // document order at the tail.
    final indices = List.generate(applicationSteps.length, (i) => i)
      ..sort((a, b) {
        final ra = anatomyRank(applicationSteps[a].label);
        final rb = anatomyRank(applicationSteps[b].label);
        if (ra != rb) return ra.compareTo(rb);
        return a.compareTo(b);
      });
    final rows = <Widget>[];
    for (var i = 0; i < indices.length; i++) {
      if (i > 0) rows.add(const SizedBox(height: AppSpace.sm));
      final row = applicationSteps[indices[i]];
      rows.add(
        _FocusRow(
          icon: row.icon,
          label: localizedAnatomyLabel(context, row.label),
          internalLabelKey: row.label,
          detail: row.instruction,
        ),
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SectionLabel(AppLocalizations.of(context)!.fullLookHowToWearIt),
        const SizedBox(height: AppSpace.md),
        ...rows,
      ],
    );
  }
}

class _FocusRow extends StatelessWidget {
  final IconData icon;

  /// The display label shown in the row eyebrow — locale-aware
  /// (e.g. "Brows" in en, "Cejas" in es). Resolved by the parent via
  /// `localizedAnatomyLabel(context, key)` so that this widget never
  /// needs to know about l10n.
  final String label;

  /// The internal anatomy key in canonical English form ('Brows' /
  /// 'Eyes' / 'Cheeks' / 'Lips'). Used by `_anatomyIcon()` for the
  /// Material Symbols lookup — that lookup must remain keyed on the
  /// English form even when `label` displays a translated string.
  /// Falls back to `label` if the parent didn't supply this (legacy
  /// call sites where label was always English).
  final String? internalLabelKey;
  final String detail;
  const _FocusRow({
    required this.icon,
    required this.label,
    this.internalLabelKey,
    required this.detail,
  });

  IconData _anatomyIcon(String label, IconData fallback) {
    // Wardrobe / Gallery / onboarding all share this screen; keep the
    // anatomy icons literal to the face area rather than abstract slugs.
    // Label values come from curated JSON (typically Lips/Eyes/Cheeks/Brows).
    switch (label.trim().toLowerCase()) {
      case 'lips':
        return Symbols.lips;
      case 'eyes':
        return Icons.remove_red_eye_rounded;
      case 'cheeks':
        // Material Symbols doesn't expose a dedicated "chin" glyph; the
        // closest lower-face cue in the set is a face variant icon.
        return Icons.face_6_rounded;
      case 'brows':
        // No dedicated brow icon in Material; brush reads as "groom/shape".
        return Icons.brush_rounded;
      default:
        return fallback;
    }
  }

  @override
  Widget build(BuildContext context) {
    // Icon lookup keys on the canonical English form. If parent passed
    // a separate internalLabelKey use that; otherwise fall back to
    // label (covers legacy call sites where label was always English).
    final resolvedIcon = _anatomyIcon(internalLabelKey ?? label, icon);
    // Icon circle scales with screen width so it stays in proportion
    // with the (textScaler-scaled) instruction text beside it. Without
    // this the circle stayed 36 px while the copy grew on Pro Max,
    // leaving the glyph looking undersized next to its own label.
    final iconCircle = Responsive.size(context, 36);
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Container(
          width: iconCircle,
          height: iconCircle,
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            color: Colors.white.withValues(alpha: 0.16),
            border: Border.all(
              color: Colors.white.withValues(alpha: 0.32),
              width: 0.6,
            ),
          ),
          alignment: Alignment.center,
          child: Icon(
            resolvedIcon,
            color: Colors.white,
            size: Responsive.size(context, 18),
            // Drawn small, so use the small optical size. Flutter defaults to 48.
            opticalSize: 24,
          ),
        ),
        const SizedBox(width: AppSpace.md),
        Expanded(
          child: RichText(
            text: TextSpan(
              style: appText(
                17,
                FontWeight.w400,
                color: Colors.white,
                height: 1.3,
              ),
              children: [
                TextSpan(
                  text: '$label  ',
                  style: appText(
                    15,
                    FontWeight.w500,
                    color: Colors.white.withValues(alpha: 0.62),
                    letterSpacing: 1.4,
                  ),
                ),
                TextSpan(
                  text: detail,
                  style: appText(
                    16.5,
                    FontWeight.w500,
                    color: Colors.white,
                    height: 1.35,
                  ),
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }
}
