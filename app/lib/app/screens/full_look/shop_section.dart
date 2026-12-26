import 'dart:async';

import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../../l10n/app_localizations.dart';
import '../../models/look_bundle.dart';
import '../../ui/smart_product_image.dart';
import '../../ui/tokens.dart';
import 'labels.dart';

/// §3 — Shop the Vibe. Walks the look's palette in Brows → Eyes →
/// Cheeks → Lips order; for every anatomy whose swatch carries
/// shade-precise [ShadeAlternative]s (the top 2 matches, picked offline
/// with tools/shade_match.py) renders the anatomy header plus a 2-column
/// row of product cards.
///
/// Palette dots tap-scroll into these sub-sections via [anatomyAnchors];
/// each anatomy's header carries its anchor's GlobalKey.
///
/// Static data — the alternatives ride along on the LookBundle, so no
/// async fetch / skeleton state is needed. If an anatomy has no
/// alternatives (no shade passed the ΔE threshold) the row is skipped;
/// if every anatomy is empty the whole section collapses.
class ShopSection extends StatelessWidget {
  final LookBundle look;
  final Map<String, GlobalKey>? anatomyAnchors;
  const ShopSection({super.key, required this.look, this.anatomyAnchors});

  @override
  Widget build(BuildContext context) {
    final paletteByAnatomy = <String, PaletteSwatch>{
      for (final s in look.palette) s.name: s,
    };

    final groups = <Widget>[];
    for (final anatomy in kAnatomyOrder) {
      final swatch = paletteByAnatomy[anatomy];
      final alts = swatch?.alternatives ?? const <ShadeAlternative>[];
      if (alts.isEmpty) continue;
      if (groups.isNotEmpty) {
        groups.add(const SizedBox(height: AppSpace.lg));
      }
      groups.add(
        _AnatomyAlternativesGroup(
          anatomy: anatomy,
          anchorKey: anatomyAnchors?[anatomy],
          alternatives: alts.take(2).toList(),
        ),
      );
    }

    if (groups.isEmpty) return const SizedBox.shrink();

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SectionLabel(AppLocalizations.of(context)!.fullLookShopTheVibe),
        const SizedBox(height: AppSpace.md),
        ...groups,
      ],
    );
  }
}

/// One anatomy sub-section: header + up to 2 product cards. Header
/// carries the [anchorKey] so palette-dot taps can
/// `Scrollable.ensureVisible` this group.
class _AnatomyAlternativesGroup extends StatelessWidget {
  final String anatomy;
  final GlobalKey? anchorKey;
  final List<ShadeAlternative> alternatives;

  const _AnatomyAlternativesGroup({
    required this.anatomy,
    this.anchorKey,
    required this.alternatives,
  });

  @override
  Widget build(BuildContext context) {
    final left = alternatives[0];
    final right = alternatives.length > 1 ? alternatives[1] : null;
    return Column(
      key: anchorKey,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          localizedAnatomyLabel(context, anatomy).toUpperCase(),
          style: appText(
            13,
            FontWeight.w700,
            color: Colors.white.withValues(alpha: 0.92),
            letterSpacing: 2.4,
          ),
        ),
        const SizedBox(height: AppSpace.sm),
        // Stretch so both cards in the pair share the taller card's
        // height. Required because each card now pins "Shop →" to its
        // bottom-right corner via Spacer + Align — without equal-height
        // siblings, the Shop CTAs would float at different y positions
        // depending on each card's shade-name line count.
        IntrinsicHeight(
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Expanded(child: _AlternativeCard(item: left)),
              const SizedBox(width: AppSpace.sm),
              Expanded(
                child: right == null
                    ? const SizedBox.shrink()
                    : _AlternativeCard(item: right),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

/// `Image.network` frameBuilder that fades a freshly-decoded frame in
/// over 220ms instead of letting it pop. Synchronous frames (already
/// in the LRU cache) bypass the animation. Pairs with
/// `gaplessPlayback: true` so re-displays keep the previous bitmap on
/// screen during reload.
/// One shade-precise alternative card: product photo on a white tile +
/// brand + shade name. Tapping opens Sephora inside the app via the
/// platform's in-app browser (SFSafariViewController on iOS, Custom
/// Tabs on Android) — the user can dismiss back to Lumi without ever
/// leaving the app.
class _AlternativeCard extends StatefulWidget {
  final ShadeAlternative item;
  const _AlternativeCard({required this.item});

  @override
  State<_AlternativeCard> createState() => _AlternativeCardState();
}

class _AlternativeCardState extends State<_AlternativeCard> {
  /// Re-entry guard. Rapid taps on a product card otherwise queue
  /// concurrent `launchUrl` calls — iOS attempts to present a second
  /// SFSafariViewController while the first is still animating in,
  /// which throws "Application tried to present modal view controller
  /// whose view is not in the window hierarchy" and leaves both
  /// presentations half-rendered. Released when launchUrl returns
  /// (the in-app browser has actually presented).
  bool _opening = false;

  Future<void> _openInApp() async {
    if (_opening) return;
    _opening = true;
    try {
      final link = widget.item.purchaseLink;
      if (link.isEmpty) return;
      final uri = Uri.tryParse(link);
      if (uri == null) return;
      // `inAppBrowserView` on iOS routes through SFSafariViewController
      // (cookies sandboxed, native chrome, "Done" dismiss); on Android it
      // uses Custom Tabs. If neither is available the launcher falls back
      // to the system default — never silently no-ops.
      await launchUrl(uri, mode: LaunchMode.inAppBrowserView);
    } finally {
      _opening = false;
    }
  }

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: _openInApp,
      behavior: HitTestBehavior.opaque,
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
          mainAxisSize: MainAxisSize.min,
          children: [
            ClipRRect(
              borderRadius: BorderRadius.circular(8),
              child: AspectRatio(
                aspectRatio: 1,
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    Container(color: Colors.white.withValues(alpha: 0.92)),
                    if (widget.item.imageUrl != null &&
                        widget.item.imageUrl!.isNotEmpty)
                      SmartProductImage(
                        widget.item.imageUrl,
                        fit: BoxFit.contain,
                        // Decode small, not at the Sephora source size, so 4
                        // picks don't pile full-res bitmaps onto the FullLook
                        // footprint. Half screen-width px is a safe ceiling.
                        memCacheWidth: (MediaQuery.of(context).size.width *
                                MediaQuery.of(context).devicePixelRatio /
                                2)
                            .round(),
                      ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: AppSpace.sm),
            if (widget.item.brand.isNotEmpty)
              Text(
                widget.item.brand.toUpperCase(),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: appText(
                  11,
                  FontWeight.w600,
                  color: Colors.white.withValues(alpha: 0.68),
                  letterSpacing: 1.4,
                ),
              ),
            const SizedBox(height: 2),
            // Full Sephora label — shade_name now carries name + color
            // descriptor merged by the pipeline (e.g. "Drift Rich
            // Espresso Brown"). No maxLines cap; let it wrap freely.
            Text(
              widget.item.shadeName,
              style: appText(
                15,
                FontWeight.w600,
                color: Colors.white,
                height: 1.15,
              ),
            ),
            // Push the Shop CTA to the bottom-right corner of the card
            // regardless of how many lines the shade name took.
            // _AnatomyAlternativesGroup wraps the pair in IntrinsicHeight
            // so both siblings stretch to a common height; this Spacer
            // then absorbs the leftover vertical space inside each card.
            const Spacer(),
            const SizedBox(height: AppSpace.xs),
            Align(
              alignment: Alignment.centerRight,
              child: Text(
                AppLocalizations.of(context)!.homeShopArrow,
                style: appText(
                  13,
                  FontWeight.w700,
                  color: brand.accentHi,
                  letterSpacing: 0.4,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
