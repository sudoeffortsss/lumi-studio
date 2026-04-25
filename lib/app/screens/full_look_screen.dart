import 'dart:ui';
import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';
import '../models/generation_job.dart';
import '../state/generations_store.dart';
import '../ui/bracket_frame.dart';
import '../ui/frosted_icon_button.dart';
import '../ui/glass_chip.dart';
import '../ui/glow_backdrop.dart';
import '../ui/tokens.dart';

/// Payoff screen after Result — large after-makeup selfie + amber
/// frosted bottom panel with the look's identity and shoppable
/// products. Hero image binds to the active [GenerationJob]:
///   uploading / generating → shimmering placeholder + progress copy
///   complete                → signed_url from /api/generate
///   failed                  → retry affordance
/// Nothing in this screen owns the job — it's observed from the
/// app-level [GenerationsScope], so the user can pop back to Home
/// while Gemini is still baking and return later to the same state.
class FullLookScreen extends StatelessWidget {
  final String archetypeId;
  const FullLookScreen({super.key, required this.archetypeId});

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: _FullLookLayout(archetypeId: archetypeId),
    );
  }
}

class _FullLookLayout extends StatefulWidget {
  final String archetypeId;
  const _FullLookLayout({required this.archetypeId});

  @override
  State<_FullLookLayout> createState() => _FullLookLayoutState();
}

class _FullLookLayoutState extends State<_FullLookLayout> {
  // Photo is parked at the same on-screen rectangle as the selfie
  // viewfinder (3:4 inside ConstrainedBox(maxWidth: 280)). Reads as
  // "your selfie returns, transformed" — same brackets, same place.
  // The panel slides up over the bottom; range is clamped so it
  // never swallows the photo or collapses past "palette visible."
  static const double _minSize = 0.30;
  static const double _initSize = 0.34;
  static const double _maxSize = 0.62;

  // Empty space above the bracket frame, calibrated so the frame's
  // top edge lands at the same screen y as on the selfie page
  // (96pt top gap + ~67pt 2-line title + xl spacer ≈ 187pt).
  static const double _frameTopReserve = 187;

  final DraggableScrollableController _dragController =
      DraggableScrollableController();

  @override
  void dispose() {
    _dragController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    // Subscribe through ArchetypeScope-style InheritedNotifier so this
    // rebuilds whenever GenerationsStore.notifyListeners fires.
    final store = GenerationsScope.of(context);
    final job = store.current;
    final isThisArchetype =
        job != null && job.archetypeId == widget.archetypeId;

    return Stack(
      fit: StackFit.expand,
      children: [
        // Cream backdrop, no apricot bloom — the photo isn't full-bleed
        // anymore so we don't need a glow halo behind it; matches the
        // selfie page's `glow: false` for visual continuity.
        const GlowBackdrop(glow: false),

        // Photo in the same bracket frame at the same screen position
        // as the selfie viewfinder. ClipRRect on the photo so its
        // rounded corners match the selfie preview; brackets sit on
        // top via BracketFrame's painter layer.
        SafeArea(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(
                AppSpace.xl, AppSpace.lg, AppSpace.xl, AppSpace.lg),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.center,
              children: [
                const SizedBox(height: _frameTopReserve),
                ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 280),
                  child: BracketFrame(
                    color: brand.accent,
                    child: ClipRRect(
                      borderRadius: BorderRadius.circular(AppRadius.md),
                      child: _HeroPhoto(job: isThisArchetype ? job : null),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),

        // Draggable bottom sheet — slides up over the lower portion
        // of the photo. Save/Share live inside its top handle row.
        _BottomPanel(
          controller: _dragController,
          minSize: _minSize,
          initSize: _initSize,
          maxSize: _maxSize,
        ),

        // Floating back button — top-left, always above the sheet.
        SafeArea(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(
                AppSpace.lg, AppSpace.sm, AppSpace.lg, 0),
            child: Align(
              alignment: Alignment.topLeft,
              child: FrostedIconButton(
                icon: Icons.arrow_back_rounded,
                iconColor: brand.ink,
                onTap: () => Navigator.of(context).maybePop(),
              ),
            ),
          ),
        ),
      ],
    );
  }
}

class _HeroPhoto extends StatelessWidget {
  final GenerationJob? job;
  const _HeroPhoto({this.job});

  @override
  Widget build(BuildContext context) {
    if (job == null) {
      // No job → fall back to the static placeholder so the screen
      // looks right when opened from history (viewing a past result).
      return Image.asset(
        'assets/images/hero_selfie.jpg',
        fit: BoxFit.cover,
        alignment: const Alignment(0, -0.75),
      );
    }

    if (job!.isComplete && job!.signedUrl != null) {
      return Image.network(
        job!.signedUrl!,
        fit: BoxFit.cover,
        alignment: const Alignment(0, -0.75),
        loadingBuilder: (context, child, progress) =>
            progress == null ? child : const _ShimmerPlaceholder(
                  message: 'Almost there…',
                ),
      );
    }

    if (job!.isFailed) {
      return const _ShimmerPlaceholder(
        message: 'Something went wrong — try again',
        tone: _PlaceholderTone.error,
      );
    }

    // uploading / generating
    final msg = job!.status == GenerationStatus.uploading
        ? 'Uploading your selfie…'
        : 'Creating your look…';
    return _ShimmerPlaceholder(message: msg);
  }
}

/// Soft amber shimmer while Gemini is baking. Matches the Apricot Glow
/// brand; avoids the hard edges a plain CircularProgressIndicator would
/// introduce on this otherwise photographic screen.
class _ShimmerPlaceholder extends StatelessWidget {
  final String message;
  final _PlaceholderTone tone;
  const _ShimmerPlaceholder({
    required this.message,
    this.tone = _PlaceholderTone.neutral,
  });

  @override
  Widget build(BuildContext context) {
    final isError = tone == _PlaceholderTone.error;
    return DecoratedBox(
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [
            brand.bg1,
            brand.bg2,
          ],
        ),
      ),
      child: Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (!isError)
              SizedBox(
                width: 44,
                height: 44,
                child: CircularProgressIndicator(
                  strokeWidth: 2.5,
                  valueColor: AlwaysStoppedAnimation<Color>(brand.accent),
                ),
              )
            else
              Icon(Icons.error_outline_rounded,
                  color: brand.accent, size: 44),
            const SizedBox(height: AppSpace.md),
            Text(
              message,
              style: AppText.bodySoft().copyWith(
                color: brand.ink,
                fontSize: 15,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

enum _PlaceholderTone { neutral, error }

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
/// always at least partially visible. Save/Share live inside the top
/// handle row — pinning them to panel-bottom ate vertical real estate
/// and read as "stuck" UI; sliding up with the panel keeps them
/// accessible without dominating the layout.
class _BottomPanel extends StatelessWidget {
  final DraggableScrollableController controller;
  final double minSize;
  final double initSize;
  final double maxSize;
  const _BottomPanel({
    required this.controller,
    required this.minSize,
    required this.initSize,
    required this.maxSize,
  });

  @override
  Widget build(BuildContext context) {
    return DraggableScrollableSheet(
      controller: controller,
      initialChildSize: initSize,
      minChildSize: minSize,
      maxChildSize: maxSize,
      snap: false,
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
                      controller: controller,
                      minSize: minSize,
                      maxSize: maxSize,
                    ),
                    Expanded(
                      child: ListView(
                        controller: scrollController,
                        physics: const BouncingScrollPhysics(),
                        padding: EdgeInsets.fromLTRB(
                          AppSpace.lg,
                          AppSpace.xs,
                          AppSpace.lg,
                          safeBottom + AppSpace.xl,
                        ),
                        children: const [
                          _PaletteSection(),
                          SizedBox(height: AppSpace.xl),
                          _FocusSection(),
                          SizedBox(height: AppSpace.xl),
                          _ShopSection(),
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

/// Top row of the panel: centered drag handle + Save / Share icon
/// chips on the right. Drag gesture lives on the whole row so the
/// panel resizes from anywhere along the top edge, not just the
/// 44×4 grip itself.
class _PanelHeader extends StatelessWidget {
  final DraggableScrollableController controller;
  final double minSize;
  final double maxSize;
  const _PanelHeader({
    required this.controller,
    required this.minSize,
    required this.maxSize,
  });

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onVerticalDragUpdate: (details) {
        final screenH = MediaQuery.of(context).size.height;
        if (screenH <= 0 || !controller.isAttached) return;
        final next = (controller.size - details.delta.dy / screenH)
            .clamp(minSize, maxSize);
        controller.jumpTo(next);
      },
      child: SizedBox(
        height: 48,
        child: Stack(
          alignment: Alignment.center,
          children: [
            // Pill grip, vertically centered.
            Container(
              width: 44,
              height: 4,
              decoration: BoxDecoration(
                color: Colors.white.withValues(alpha: 0.55),
                borderRadius: BorderRadius.circular(99),
              ),
            ),
            // Save / Share chips pinned to the right of the row.
            Positioned(
              right: AppSpace.md,
              top: 0,
              bottom: 0,
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  GlassChip(
                    icon: Icons.bookmark_border_rounded,
                    size: 36,
                    iconSize: 18,
                    onTap: () {},
                  ),
                  const SizedBox(width: AppSpace.xs),
                  GlassChip(
                    icon: Icons.ios_share_rounded,
                    size: 36,
                    iconSize: 18,
                    onTap: () {},
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}


class _SectionLabel extends StatelessWidget {
  final String text;
  const _SectionLabel(this.text);

  @override
  Widget build(BuildContext context) {
    return Text(
      text.toUpperCase(),
      style: GoogleFonts.urbanist(
        fontSize: 11,
        fontWeight: FontWeight.w600,
        letterSpacing: 2.0,
        color: Colors.white.withValues(alpha: 0.68),
      ),
    );
  }
}

/// §1 — Signature Palette: a row of color circles distilled from the
/// generated look. The "configuration formula" that carries value even
/// without buying any product.
class _PaletteSection extends StatelessWidget {
  const _PaletteSection();

  static const _swatches = <(Color, String)>[
    (Color(0xFF9E1B2B), 'Classic\nCrimson'),
    (Color(0xFFB5774C), 'Toasted\nCaramel'),
    (Color(0xFF3D2418), 'Deep\nEspresso'),
    (Color(0xFFD6B39A), 'Soft\nNude'),
  ];

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const _SectionLabel('Signature Palette'),
        const SizedBox(height: AppSpace.md),
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            for (final s in _swatches) _Swatch(color: s.$1, name: s.$2),
          ],
        ),
      ],
    );
  }
}

class _Swatch extends StatelessWidget {
  final Color color;
  final String name;
  const _Swatch({required this.color, required this.name});

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: 64,
      child: Column(
        children: [
          Container(
            width: 52,
            height: 52,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              color: color,
              border: Border.all(
                color: Colors.white.withValues(alpha: 0.55),
                width: 1,
              ),
              boxShadow: [
                BoxShadow(
                  color: Colors.black.withValues(alpha: 0.22),
                  blurRadius: 10,
                  offset: const Offset(0, 4),
                ),
              ],
            ),
          ),
          const SizedBox(height: AppSpace.xs),
          Text(
            name,
            textAlign: TextAlign.center,
            style: GoogleFonts.urbanist(
              fontSize: 10.5,
              fontWeight: FontWeight.w500,
              height: 1.2,
              color: Colors.white.withValues(alpha: 0.88),
            ),
          ),
        ],
      ),
    );
  }
}

/// §2 — Makeup Focus: the three decisions that define this look.
/// Icon + keyword pair, no sentences.
class _FocusSection extends StatelessWidget {
  const _FocusSection();

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: const [
        _SectionLabel('Makeup Focus'),
        SizedBox(height: AppSpace.md),
        _FocusRow(
          icon: Icons.architecture_rounded,
          label: 'Brows',
          detail: 'Sculpted & Arched',
        ),
        SizedBox(height: AppSpace.sm),
        _FocusRow(
          icon: Icons.brush_rounded,
          label: 'Lips',
          detail: 'Matte Velvet Finish',
        ),
        SizedBox(height: AppSpace.sm),
        _FocusRow(
          icon: Icons.remove_rounded,
          label: 'Liner',
          detail: 'Subtle Winged',
        ),
      ],
    );
  }
}

class _FocusRow extends StatelessWidget {
  final IconData icon;
  final String label;
  final String detail;
  const _FocusRow({
    required this.icon,
    required this.label,
    required this.detail,
  });

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        Container(
          width: 36,
          height: 36,
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            color: Colors.white.withValues(alpha: 0.16),
            border: Border.all(
              color: Colors.white.withValues(alpha: 0.32),
              width: 0.6,
            ),
          ),
          alignment: Alignment.center,
          child: Icon(icon, color: Colors.white, size: 18),
        ),
        const SizedBox(width: AppSpace.md),
        Expanded(
          child: RichText(
            text: TextSpan(
              style: GoogleFonts.urbanist(
                fontSize: 15,
                color: Colors.white,
                height: 1.3,
              ),
              children: [
                TextSpan(
                  text: '$label  ',
                  style: GoogleFonts.urbanist(
                    fontSize: 13,
                    fontWeight: FontWeight.w500,
                    letterSpacing: 1.4,
                    color: Colors.white.withValues(alpha: 0.62),
                  ),
                ),
                TextSpan(
                  text: detail,
                  style: GoogleFonts.urbanist(
                    fontSize: 15,
                    fontWeight: FontWeight.w600,
                    color: Colors.white,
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

/// §3 — Shop the Vibe: recreate-the-look placeholder product cards.
/// Real data lands when the backend wires in per-archetype product
/// recommendations — until then, showcase curated staples that pair
/// with the palette.
class _ShopSection extends StatelessWidget {
  const _ShopSection();

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const _SectionLabel('Shop the Vibe'),
        const SizedBox(height: AppSpace.md),
        Row(
          children: const [
            Expanded(
              child: _ProductCard(
                brand: 'CHANEL',
                name: 'Rouge Allure',
                accent: Color(0xFF9E1B2B),
              ),
            ),
            SizedBox(width: AppSpace.sm),
            Expanded(
              child: _ProductCard(
                brand: 'TOM FORD',
                name: 'Eye Quad 04',
                accent: Color(0xFFB5774C),
              ),
            ),
            SizedBox(width: AppSpace.sm),
            Expanded(
              child: _ProductCard(
                brand: 'DIOR',
                name: 'Diorshow Liner',
                accent: Color(0xFF3D2418),
              ),
            ),
          ],
        ),
      ],
    );
  }
}

class _ProductCard extends StatelessWidget {
  final String brand;
  final String name;
  final Color accent;
  const _ProductCard({
    required this.brand,
    required this.name,
    required this.accent,
  });

  @override
  Widget build(BuildContext context) {
    return AspectRatio(
      aspectRatio: 1,
      child: Container(
        padding: const EdgeInsets.all(AppSpace.sm),
        decoration: BoxDecoration(
          color: Colors.white.withValues(alpha: 0.14),
          borderRadius: BorderRadius.circular(AppRadius.sm),
          border: Border.all(
            color: Colors.white.withValues(alpha: 0.22),
            width: 0.5,
          ),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Align(
              alignment: Alignment.topRight,
              child: Container(
                width: 30,
                height: 30,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: accent,
                  border: Border.all(
                    color: Colors.white.withValues(alpha: 0.50),
                    width: 0.8,
                  ),
                ),
              ),
            ),
            Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  brand,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: GoogleFonts.urbanist(
                    fontSize: 9.5,
                    fontWeight: FontWeight.w600,
                    letterSpacing: 1.4,
                    color: Colors.white.withValues(alpha: 0.68),
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  name,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: GoogleFonts.urbanist(
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
                    height: 1.15,
                    color: Colors.white,
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

