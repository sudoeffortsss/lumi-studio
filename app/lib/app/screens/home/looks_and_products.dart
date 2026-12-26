import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../../l10n/app_localizations.dart';
import '../../models/generation_item.dart';
import '../../models/look_bundle.dart';
import '../../models/product_recommendation.dart';
import '../../state/generations_store.dart';
import '../../ui/glass_chip.dart';
import '../../ui/palette_dot.dart';
import '../../ui/smart_product_image.dart';
import '../../ui/tokens.dart';
import '../main_shell.dart';
import '../try_on_selfie_screen.dart';

/// Hero card of the home screen. Renders a `LookBundle` picked
/// randomly from `assets/look_bundles.json` once per app cold-start
/// (HomeScreen state caches the pick; rebuilds don't reshuffle).
///
/// Surface: FrostedCard — same translucent treatment as the
/// Wardrobe / About / past-results cards beneath. Visual unity
/// across Home; nothing reads as "another section in a different
/// material". Skeleton-tolerant: empty palette / tagline rows
/// collapse cleanly.
///
/// CTA tap routes to [TryOnSelfieScreen] (per-template viewfinder
/// → snap → Gemini), not FullLookScreen — the user's intent on
/// "Today's Edit" is to TRY this look, not browse it. Whole card
/// is also tappable so the user can hit anywhere within the
/// frosted body.
class TodaysLookCard extends StatelessWidget {
  final LookBundle look;
  final VoidCallback onTryOn;
  const TodaysLookCard({super.key, required this.look, required this.onTryOn});

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTryOn,
      behavior: HitTestBehavior.opaque,
      // Flat translucent white plate — no blur, no rim, no four-wall
      // gradient. 2026-04-28: the card should read as a
      // single uniform tone over the cream bg, not a recessed glass
      // slab. The faint white-α-0.45 wash gives the title + swatches
      // enough contrast against the GlowBackdrop without forking the
      // visual material into "another lens" the eye has to parse.
      child: Container(
        padding: const EdgeInsets.fromLTRB(
          AppSpace.xl,
          AppSpace.xl,
          AppSpace.xl,
          AppSpace.lg,
        ),
        decoration: BoxDecoration(
          color: Colors.white.withValues(alpha: 0.45),
          borderRadius: BorderRadius.circular(AppRadius.lg),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.center,
          children: [
            // Centered eyebrow — no decorative rule line; the three
            // text lines (eyebrow → title → tagline) read as a
            // single centered stack.
            Text(
              AppLocalizations.of(context)!.homeTodaysEditEyebrow,
              textAlign: TextAlign.center,
              style: AppText.eyebrow().copyWith(color: brand.accent),
            ),
            const SizedBox(height: AppSpace.md),
            // Hero title — Playfair italic in brand.ink (black, not
            // accentHi). Black reads more editorial than orange and
            // sits more naturally as the visual anchor when centered.
            Text(
              look.title,
              textAlign: TextAlign.center,
              style: appText(
                40,
                FontWeight.w900,
                fontFamily: fontPlayfair,
                color: brand.ink,
                height: 1.05,
                letterSpacing: -0.4,
                fontStyle: FontStyle.italic,
              ),
            ),
            if (look.tagline.isNotEmpty) ...[
              const SizedBox(height: AppSpace.xs),
              Text(
                look.tagline,
                textAlign: TextAlign.center,
                style: AppText.bodySoft().copyWith(
                  fontSize: 14,
                  fontStyle: FontStyle.italic,
                ),
              ),
            ],
            if (look.palette.isNotEmpty) ...[
              const SizedBox(height: AppSpace.xl),
              // Swatches bumped from 44 to 56 — the palette is one
              // of the card's two visual anchors (along with the
              // title); 44 was reading as decoration not content.
              // Size goes through `Responsive.size` (2026-05-21)
              // so it is exactly 56 on the iPhone-13 baseline and
              // scales up on larger iPhones — keeping `spaceBetween`
              // means the gaps scale by the same ratio rather than
              // ballooning while the dots stay small.
              //
              // Order: `paletteOrderedByAnatomy` (Brows → Eyes →
              // Cheeks → Lips) so this row's left-to-right colors
              // match the corresponding FullLook palette row position
              // for position, regardless of how the remote palette
              // happened to be serialised.
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  for (final s in paletteOrderedByAnatomy(look.palette))
                    PaletteDot(
                      color: s.color,
                      size: Responsive.size(context, 56),
                    ),
                ],
              ),
            ],
            const SizedBox(height: AppSpace.lg),
            // CTA row — "TRY THIS ON" label hugged tight to the left
            // edge of a small GlassChip arrow, both right-aligned as
            // a single unit. The chip uses the canonical glass-pebble
            // painter — same one the GlassNavBar inactive chips use,
            // fillAlpha 0.10 — so the affordance reads as part of the
            // same chip family the user navigates with at the foot of
            // the screen. 2026-04-28 v3: the spaceBetween
            // layout had the label drifting too far from the chip;
            // pulling them together as a label-action pair reads as
            // a single deliberate target rather than two unrelated
            // pieces of chrome at opposite corners.
            Row(
              mainAxisAlignment: MainAxisAlignment.end,
              crossAxisAlignment: CrossAxisAlignment.center,
              children: [
                Text(
                  AppLocalizations.of(context)!.homeTodaysEditCta,
                  style: appText(
                    12,
                    FontWeight.w700,
                    color: brand.ink.withValues(alpha: 0.78),
                    letterSpacing: 0.6,
                  ),
                ),
                const SizedBox(width: 6),
                // 44pt — a hair smaller than the 64pt nav default.
                // Same painter / proportions, just trimmed for inline
                // CTA scale. iconSize 26 keeps the icon-to-pebble
                // ratio (~0.46) identical to the nav inactive chip
                // (30 / 64 ≈ 0.47), so the chip family reads as one
                // thing at two sizes.
                GlassChip(
                  icon: Icons.arrow_forward_rounded,
                  size: 44,
                  iconSize: 20,
                  onTap: onTryOn,
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

/// Section eyebrow row — eyebrow text + optional count + optional
/// trailing affordance ("View all →" link). Used by the two
/// secondary Home sections (Recent creations / Personas).
class _SectionLabel extends StatelessWidget {
  final String label;
  final int? count;
  final Widget? trailing;
  const _SectionLabel({required this.label, this.count, this.trailing});

  @override
  Widget build(BuildContext context) {
    final gutter = Responsive.gutter(context);
    return Padding(
      padding: EdgeInsets.fromLTRB(
        gutter,
        AppSpace.lg,
        gutter,
        AppSpace.sm,
      ),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.baseline,
            textBaseline: TextBaseline.alphabetic,
            children: [
              Text(label, style: AppText.eyebrow()),
              if (count != null) ...[
                const SizedBox(width: AppSpace.sm),
                Text(
                  '$count',
                  style: AppText.label().copyWith(
                    color: brand.inkSoft.withValues(alpha: 0.6),
                    letterSpacing: 0.4,
                  ),
                ),
              ],
            ],
          ),
          if (trailing != null) trailing!,
        ],
      ),
    );
  }
}

// ── Recent creations strip ────────────────────────────────────────

/// Horizontal strip of the user's 3 most-recent generations, with a
/// "View all" affordance that switches the bottom-nav to the
/// Wardrobe tab. Hidden entirely when the user has no creations
/// (no dangling section header on first run).
class RecentCreationsStrip extends StatelessWidget {
  const RecentCreationsStrip({super.key});

  @override
  Widget build(BuildContext context) {
    final store = GenerationsScope.of(context);
    final items = store.history;
    if (items.isEmpty) return const SizedBox.shrink();

    final preview = items.take(3).toList();
    final shell = MainShellController.maybeOf(context);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _SectionLabel(
          label: AppLocalizations.of(context)!.homeRecentCreationsEyebrow,
          count: items.length,
          trailing: shell == null
              ? null
              : GestureDetector(
                  onTap: () => shell.switchToTab(2),
                  behavior: HitTestBehavior.opaque,
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        AppLocalizations.of(context)!.homeViewAll,
                        style: AppText.labelStrong().copyWith(
                          color: brand.accent,
                          fontSize: 12,
                          letterSpacing: 0.4,
                        ),
                      ),
                      const SizedBox(width: 2),
                      Icon(
                        Icons.arrow_forward_rounded,
                        color: brand.accent,
                        size: 14,
                      ),
                    ],
                  ),
                ),
        ),
        SizedBox(
          height: 140,
          child: ListView.separated(
            scrollDirection: Axis.horizontal,
            physics: const BouncingScrollPhysics(),
            padding: EdgeInsets.symmetric(
              horizontal: Responsive.gutter(context),
            ),
            itemCount: preview.length,
            separatorBuilder: (_, _) => const SizedBox(width: AppSpace.sm),
            itemBuilder: (context, i) => _CreationThumb(item: preview[i]),
          ),
        ),
      ],
    );
  }
}

class _CreationThumb extends StatefulWidget {
  final GenerationItem item;
  const _CreationThumb({required this.item});

  @override
  State<_CreationThumb> createState() => _CreationThumbState();
}

class _CreationThumbState extends State<_CreationThumb> {
  /// Bounded retry counter for [CachedNetworkImage] failures — guards
  /// against a re-sign loop when the storage object is genuinely
  /// missing or the user is offline. Mirrors the [_IdentityBlockState]
  /// pattern in profile_screen.dart: a failed load sticks the failure
  /// and never retries on its own. On failure, `loadHistory()` re-
  /// fetches the row with a freshly-signed `imageUrl` so the next
  /// attempt has a valid source (the cacheKey, [item.id], is stable).
  /// Capped at 1 retry per URL to avoid spamming the API when the
  /// object is genuinely broken.
  int _retryCount = 0;
  static const int _maxRetries = 1;

  void _onLoadFailed() {
    if (_retryCount >= _maxRetries) return;
    if (!mounted) return;
    _retryCount++;
    // Defer past the build phase — `errorBuilder` fires inside the
    // image's paint pipeline; calling `loadHistory()` synchronously
    // would touch the inherited GenerationsStore during build. Post-
    // frame schedules the refresh after this paint settles.
    final store = GenerationsScope.of(context);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      store.loadHistory();
    });
  }

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: () {
        // Tap a thumbnail → jump to the Wardrobe tab where the user
        // can see the full grid + open the viewer. Cheaper than
        // duplicating the bottom-sheet viewer here.
        MainShellController.maybeOf(context)?.switchToTab(2);
      },
      behavior: HitTestBehavior.opaque,
      child: ClipRRect(
        borderRadius: BorderRadius.circular(AppRadius.md),
        child: SizedBox(
          width: 110,
          height: 140,
          child: Stack(
            fit: StackFit.expand,
            children: [
              const ColoredBox(color: Color(0xFFEFE9E0)),
              CachedNetworkImage(
                imageUrl: widget.item.imageUrl,
                // Stable cache key = the immutable generation id, not
                // the token-bearing signed URL — same fix as the
                // Wardrobe grid. Survives signed-URL re-minting (no
                // re-download / flash when loadHistory swaps URLs) and
                // gives this strip a real on-disk cache, which the old
                // Image.network had none of.
                cacheKey: widget.item.id,
                useOldImageOnUrlChange: true,
                fit: BoxFit.cover,
                alignment: const Alignment(0, -0.4),
                fadeInDuration: Duration.zero,
                placeholder: (_, _) => const SizedBox.expand(),
                errorWidget: (_, _, err) {
                  debugPrint(
                    '[_CreationThumb] image load failed for '
                    '${widget.item.id}: $err — refreshing history',
                  );
                  _onLoadFailed();
                  return const SizedBox.expand();
                },
              ),
              const Positioned.fill(
                child: IgnorePointer(
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      gradient: LinearGradient(
                        begin: Alignment.topCenter,
                        end: Alignment.bottomCenter,
                        stops: [0.55, 1.0],
                        colors: [Color(0x00000000), Color(0x55000000)],
                      ),
                    ),
                  ),
                ),
              ),
              if (widget.item.isFavorite)
                const Positioned(
                  top: 6,
                  right: 6,
                  child: Icon(
                    Icons.bookmark_rounded,
                    size: 16,
                    color: Colors.white,
                    shadows: [Shadow(blurRadius: 4, color: Colors.black54)],
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

/// `Image.network` frameBuilder that fades a freshly-decoded frame in
/// over 220ms instead of letting it pop. Synchronous frames (already
/// in the LRU cache) bypass the animation. Pairs with
/// `gaplessPlayback: true` so re-displays (URL unchanged) keep the
/// previous bitmap on screen during reload.
Widget fadeInImageFrame(
  BuildContext _,
  Widget child,
  int? frame,
  bool wasSync,
) {
  if (wasSync) return child;
  return AnimatedOpacity(
    opacity: frame == null ? 0 : 1,
    duration: const Duration(milliseconds: 220),
    curve: Curves.easeOut,
    child: child,
  );
}

// ── Product picks ─────────────────────────────────────────────────

/// Horizontal strip of Sephora products recommended by the most
/// recently completed generation. Hydrated on boot from a local JSON
/// cache so it persists across cold starts; rewritten each time a
/// new generation completes. Hidden only when the user has never
/// finished a try-on. Tapping a card opens the Sephora product page
/// in an in-app browser (SFSafariViewController on iOS, Custom Tabs
/// on Android — matching FullLookScreen's product cards). Closing
/// the browser returns the user to Lumi, not to the iOS home screen.
class ProductPicksStrip extends StatelessWidget {
  const ProductPicksStrip({super.key});

  @override
  Widget build(BuildContext context) {
    final recs = GenerationsScope.of(context).latestRecommendations;
    if (recs.isEmpty) return const SizedBox.shrink();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _SectionLabel(
          label: AppLocalizations.of(context)!.homeRecentProductsEyebrow,
        ),
        SizedBox(
          // Sized tight to the card's natural content height so there's
          // no dead space below the card (was 244, which left the card
          // floating with a ~25px gap at the bottom of the strip). Each
          // _ProductCard now stretches to fill this and pins its
          // "Shop →" to the bottom-right, matching FullLookScreen.
          height: 224,
          child: ListView.separated(
            scrollDirection: Axis.horizontal,
            physics: const BouncingScrollPhysics(),
            padding: EdgeInsets.symmetric(
              horizontal: Responsive.gutter(context),
            ),
            itemCount: recs.length,
            separatorBuilder: (_, _) => const SizedBox(width: AppSpace.sm),
            itemBuilder: (context, i) => _ProductCard(item: recs[i]),
          ),
        ),
      ],
    );
  }
}

/// Home strip card. Mirrors FullLookScreen's `_AlternativeCard` chrome
/// (translucent fill + hairline border + white-plate image inset) so
/// the two surfaces read as one product-card family. Color tokens are
/// flipped for the light home backdrop: the FullLook card lives over
/// the dark frosted bottom panel and uses white text on white@0.14
/// fill; here we keep the same fill alpha but swap text + border to
/// ink-toned so it reads against the cream GlowBackdrop.
class _ProductCard extends StatefulWidget {
  final ProductRecommendation item;
  const _ProductCard({required this.item});

  @override
  State<_ProductCard> createState() => _ProductCardState();
}

class _ProductCardState extends State<_ProductCard> {
  /// Re-entry guard. Rapid taps on a product card otherwise queue
  /// concurrent `launchUrl` calls — iOS attempts to present a second
  /// SFSafariViewController while the first is still animating in,
  /// which throws "Application tried to present modal view controller
  /// whose view is not in the window hierarchy" and leaves both
  /// presentations half-rendered. Mirrors the same guard used on
  /// FullLookScreen's `_AlternativeCard`.
  bool _opening = false;

  Future<void> _openInApp() async {
    if (_opening) return;
    _opening = true;
    try {
      final link = widget.item.purchaseLink;
      if (link == null || link.isEmpty) return;
      final uri = Uri.tryParse(link);
      if (uri == null) return;
      // `inAppBrowserView` on iOS routes through SFSafariViewController
      // (cookies sandboxed, native chrome, "Done" dismiss); on Android
      // it uses Custom Tabs. If neither is available the launcher falls
      // back to the system default — never silently no-ops.
      //
      // Pre-2026-05-14 this used LaunchMode.externalApplication, which
      // bounced the user out to the Sephora native app — closing
      // Sephora returned them to the iOS home screen, not back to
      // Lumi. The full-look product cards used inAppBrowserView for
      // exactly this reason; unifying the two paths fixes the
      // navigation asymmetry.
      await launchUrl(uri, mode: LaunchMode.inAppBrowserView);
    } finally {
      _opening = false;
    }
  }

  @override
  Widget build(BuildContext context) {
    final item = widget.item;
    return GestureDetector(
      onTap: _openInApp,
      behavior: HitTestBehavior.opaque,
      child: SizedBox(
        width: 140,
        child: Container(
          padding: const EdgeInsets.all(AppSpace.sm),
          decoration: BoxDecoration(
            color: Colors.white.withValues(alpha: 0.14),
            borderRadius: BorderRadius.circular(AppRadius.sm),
            border: Border.all(
              color: brand.ink.withValues(alpha: 0.08),
              width: 0.5,
            ),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              ClipRRect(
                borderRadius: BorderRadius.circular(8),
                child: AspectRatio(
                  aspectRatio: 1,
                  child: Stack(
                    fit: StackFit.expand,
                    children: [
                      Container(color: Colors.white.withValues(alpha: 0.92)),
                      if (item.imageUrl != null && item.imageUrl!.isNotEmpty)
                        SmartProductImage(
                          item.imageUrl,
                          // Stable cache key = the immutable product id, not
                          // the (possibly token-bearing) URL. Shared retry
                          // lives in SmartProductImage.
                          cacheKey: item.id,
                          fit: BoxFit.contain,
                          errorFallback: Center(
                            child: Icon(
                              Icons.broken_image_outlined,
                              size: 28,
                              color: brand.inkSoft.withValues(alpha: 0.4),
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: AppSpace.sm),
              if (item.brand != null && item.brand!.isNotEmpty)
                Text(
                  item.brand!.toUpperCase(),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: appText(
                    9.5,
                    FontWeight.w600,
                    color: brand.inkSoft,
                    letterSpacing: 1.4,
                  ),
                ),
              const SizedBox(height: 2),
              Text(
                item.name,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: appText(
                  13,
                  FontWeight.w600,
                  color: brand.ink,
                  height: 1.15,
                ),
              ),
              // Absorbs the leftover vertical space so "Shop →" pins to
              // the bottom-right corner regardless of how many lines the
              // product name took — same treatment as FullLookScreen's
              // _AlternativeCard.
              const Spacer(),
              if (item.purchaseLink != null &&
                  item.purchaseLink!.isNotEmpty)
                Align(
                  alignment: Alignment.centerRight,
                  child: Text(
                    AppLocalizations.of(context)!.homeShopArrow,
                    style: appText(
                      11,
                      FontWeight.w700,
                      color: brand.accent,
                      letterSpacing: 0.4,
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}
