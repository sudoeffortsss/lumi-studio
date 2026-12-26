import 'dart:convert';
import 'dart:typed_data';

import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';

import '../../l10n/app_localizations.dart';
import '../data/look_bundle_repository.dart';
import '../models/generation_item.dart';
import '../models/generation_job.dart';
import '../state/generations_store.dart';
import '../ui/frosted_card.dart';
import '../ui/glow_backdrop.dart';
import '../ui/lumi_top_banner.dart';
import '../ui/pinned_image.dart';
import '../ui/tokens.dart';
import 'full_look_screen.dart';

/// Wardrobe — the user's personal portfolio of every generation
/// they've run. Lives between Gallery (browse all templates) and
/// Profile (identity portrait) in the bottom nav.
///
/// Layout: 2-column grid of `GenerationItem` thumbnails, newest
/// first. Tap a tile → push [FullLookScreen] with the historical
/// item bound, so the user lands on the same canonical look-detail
/// surface they saw post-quiz / post-tryon (palette, focus, picks,
/// Compare, Save, Share). Heart / delete affordances live directly on
/// each thumbnail so library management stays local to this portfolio.
///
/// Empty state: a frosted hint card pointing the user back to
/// Gallery so they can try their first look. The Wardrobe tab
/// won't render generations until the user has actually run one.
class WardrobeScreen extends StatefulWidget {
  const WardrobeScreen({super.key});

  @override
  State<WardrobeScreen> createState() => _WardrobeScreenState();
}

class _WardrobeScreenState extends State<WardrobeScreen>
    with AutomaticKeepAliveClientMixin {
  /// Keep this tab mounted so swiping back doesn't re-decode every
  /// thumbnail's network image and play the staggered fade again.
  @override
  bool get wantKeepAlive => true;

  @override
  Widget build(BuildContext context) {
    super.build(context);
    final store = GenerationsScope.of(context);
    final items = store.history;
    // Surface an in-flight job as a leading placeholder tile. See
    // `GenerationsStore.pendingJob` for the exact lifecycle window.
    final pending = store.pendingJob;

    return Scaffold(
      body: Stack(
        fit: StackFit.expand,
        children: [
          const GlowBackdrop(),
          // Edge-to-edge: scroll grid extends behind the iOS status
          // bar; the eyebrow/title get a top padding equal to the
          // status-bar inset + AppSpace.md so they sit in the same
          // visual spot as before.
          SafeArea(
            top: false,
            child: Padding(
              padding: EdgeInsets.fromLTRB(
                AppSpace.xl,
                MediaQuery.of(context).padding.top + AppSpace.md,
                AppSpace.xl,
                0,
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    AppLocalizations.of(context)!.wardrobeEyebrow,
                    style: AppText.eyebrow(),
                  ),
                  const SizedBox(height: 4),
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.baseline,
                    textBaseline: TextBaseline.alphabetic,
                    children: [
                      Text(
                        AppLocalizations.of(context)!.wardrobeTitle,
                        style: AppText.title(),
                      ),
                      const SizedBox(width: AppSpace.sm),
                      if (items.isNotEmpty)
                        Text(
                          '${items.length}',
                          style: AppText.label().copyWith(
                            color: brand.inkSoft.withValues(alpha: 0.6),
                            letterSpacing: 0.4,
                          ),
                        ),
                    ],
                  ),
                  const SizedBox(height: AppSpace.lg),
                  Expanded(
                    // Empty state suppressed while a generation is in
                    // flight — the placeholder tile is itself the
                    // "something is happening" signal, and showing the
                    // empty hint card alongside a baking thumbnail is
                    // visually contradictory.
                    child: items.isNotEmpty || pending != null
                        ? _CreationGrid(items: items, pending: pending)
                        : store.historyLoaded
                            ? const _EmptyWardrobe()
                            : const SizedBox.shrink(),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// 2-column scrollable grid. Bottom padding = 112pt clears the
/// persistent GlassNavBar so the last row scrolls past the nav
/// chrome without being clipped.
///
/// When [pending] is non-null, a `_PendingCell` is rendered at index
/// 0 (newest-first ordering means an in-flight generation belongs at
/// the top), and the regular history items shift down by one slot.
class _CreationGrid extends StatelessWidget {
  final List<GenerationItem> items;
  final GenerationJob? pending;
  const _CreationGrid({required this.items, this.pending});

  @override
  Widget build(BuildContext context) {
    final hasPending = pending != null;
    final offset = hasPending ? 1 : 0;
    return GridView.builder(
      padding: const EdgeInsets.only(bottom: 112),
      physics: const BouncingScrollPhysics(),
      gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
        crossAxisCount: 2,
        crossAxisSpacing: AppSpace.md,
        mainAxisSpacing: AppSpace.md,
        // 0.78 ≈ 4:5 portrait — same ratio Gallery uses, so the two
        // tabs read as visually unified card languages.
        childAspectRatio: 0.78,
      ),
      itemCount: items.length + offset,
      // Cascade entrance animation killed entirely 2026-05-14. See
      // the comment at the bottom of _CreationCell.build for why.
      // Cells render instantly without fade or slide; avoids the
      // off-screen-recycle-replays-animation jank that's visible
      // on a long history (user has many generations).
      itemBuilder: (context, i) {
        if (hasPending && i == 0) return const _PendingCell();
        final item = items[i - offset];
        return _CreationCell(key: ValueKey(item.id), item: item);
      },
    );
  }
}

class _CreationCell extends StatefulWidget {
  final GenerationItem item;
  const _CreationCell({super.key, required this.item});

  @override
  State<_CreationCell> createState() => _CreationCellState();
}

class _CreationCellState extends State<_CreationCell> {
  final PinnedImage _imagePin = PinnedImage();

  /// Decoded bytes of the LQIP preview (`item.thumbPreview`, a ~32px
  /// WebP). Painted as an always-present layer beneath the full
  /// thumbnail so a re-decode after an iOS image-cache clear (e.g. on
  /// return from the in-app Sephora browser) shows a blurred stand-in
  /// instead of the cream box. Null when the row has no preview yet
  /// (legacy rows, pre-backfill) — the cream box shows through.
  Uint8List? _previewBytes;

  /// Bounded retry counter — same negative-cache fix as
  /// `_CreationThumb` on Home and `_IdentityBlockState` on Profile.
  /// [CachedNetworkImage] never auto-retries; a failed load sticks the
  /// failure forever. On failure, `loadHistory()` re-fetches the row
  /// with a freshly-signed `imageUrl` so the next attempt has a valid
  /// source. (The cacheKey, [item.id], is stable — once the bytes
  /// download successfully they stay cached.) Capped at 1 retry per
  /// URL to avoid API spamming when the object is genuinely broken.
  int _retryCount = 0;
  static const int _maxRetries = 1;

  /// Re-entry guards for the heart + trash tap targets. Rapid taps
  /// otherwise queue concurrent /favorite or /delete POSTs against
  /// the same row — the second response races the optimistic UI
  /// revert and corrupts local history state.
  bool _toggling = false;
  bool _deleting = false;

  @override
  void initState() {
    super.initState();
    _previewBytes = _decodePreview();
    // The pin lives in didChangeDependencies, not here: it must use the
    // tile's memCacheWidth so it pins the exact resized entry the grid
    // paints, and that needs MediaQuery (unavailable in initState).
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _imagePin.pin(
      widget.item.imageUrl,
      cacheKey: widget.item.id,
      memCacheWidth: _tileMemCacheWidth(context),
    );
    _precacheThumb();
  }

  @override
  void didUpdateWidget(covariant _CreationCell oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.item.imageUrl == widget.item.imageUrl) return;
    _retryCount = 0;
    _imagePin.pin(
      widget.item.imageUrl,
      cacheKey: widget.item.id,
      memCacheWidth: _tileMemCacheWidth(context),
    );
    _previewBytes = _decodePreview();
    _precacheThumb();
  }

  @override
  void dispose() {
    _imagePin.unpin();
    super.dispose();
  }

  /// Base64-decode `item.thumbPreview` into raw WebP bytes for
  /// [Image.memory]. Synchronous + cheap (~100 bytes). Returns null on
  /// missing/invalid data so the cream box shows through instead.
  Uint8List? _decodePreview() {
    final b64 = widget.item.thumbPreview;
    if (b64 == null || b64.isEmpty) return null;
    try {
      return base64Decode(b64);
    } catch (e) {
      debugPrint(
        '[_CreationCell] thumbPreview decode failed for ${widget.item.id}: $e',
      );
      return null;
    }
  }

  /// Decode width for this tile — MUST equal the value fed to the
  /// rendering [CachedNetworkImage] below, so the pin + precache warm the
  /// exact *resized* cache entry painted (cached_network_image renders via
  /// octo_image, which wraps the provider in `ResizeImage.resizeIfNeeded`),
  /// not the full-size one. Mismatch = the on-screen bitmap is unprotected
  /// → evicted under memory pressure (e.g. the heavy in-app Sephora
  /// browser) → re-decodes and flashes on return.
  int _tileMemCacheWidth(BuildContext context) {
    final media = MediaQuery.of(context);
    final tileW = (media.size.width - AppSpace.md * 2 - AppSpace.md) / 2;
    return (tileW * media.devicePixelRatio).round();
  }

  void _precacheThumb() {
    if (widget.item.imageUrl.isEmpty) return;
    // Precache the EXACT entry the grid paints — same cacheKey AND same
    // memCacheWidth (wrapped through ResizeImage the way octo_image does) —
    // so returning from FullLook / the Sephora browser finds every visible
    // tile already decoded, with no load flash. A bare provider warmed a
    // different (full-size) entry than the one actually rendered.
    precacheImage(
      ResizeImage.resizeIfNeeded(
        _tileMemCacheWidth(context),
        null,
        CachedNetworkImageProvider(
          widget.item.imageUrl,
          cacheKey: widget.item.id,
        ),
      ),
      context,
      onError: (_, _) {},
    );
  }

  void _onLoadFailed() {
    if (_retryCount >= _maxRetries) return;
    if (!mounted) return;
    _retryCount++;
    final store = GenerationsScope.of(context);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      store.loadHistory();
    });
  }

  /// Resolve the LookBundle id for this generation. Priority:
  ///   1. item.templateId (post-2026-04-27 canonical render key)
  ///   2. primaryBundleFor(archetypeId) (γ-aware: lands on the
  ///      archetype's canonical look — disambiguates correctly even
  ///      for two-template archetypes)
  ///   3. first available bundle (degraded fallback if both metadata
  ///      paths are missing — rare, but better than a black screen)
  /// Returns null only when the LookBundleRepository hasn't loaded
  /// yet, in which case we no-op the tap.
  String? _resolveLookBundleId(LookBundleRepository repo) {
    final tid = widget.item.templateId;
    if (tid != null && repo.bundle(tid) != null) return tid;
    final aid = widget.item.archetypeId;
    if (aid != null) {
      final byArchetype = repo.primaryBundleFor(aid)?.id;
      if (byArchetype != null) return byArchetype;
    }
    return repo.all.isNotEmpty ? repo.all.first.id : null;
  }

  void _open(BuildContext context) {
    final repo = LookBundleScope.of(context);
    final bundleId = _resolveLookBundleId(repo);
    if (bundleId == null) {
      debugPrint(
        '[Wardrobe] tap ignored: look bundles not ready '
        '(templateId=${widget.item.templateId}, archetypeId=${widget.item.archetypeId})',
      );
      LumiNotifications.show(
        context,
        AppLocalizations.of(context)!.wardrobeOpenError,
        icon: Icons.error_outline_rounded,
        tone: LumiCapsuleTone.error,
      );
      return;
    }
    debugPrint(
      '[Wardrobe] opening FullLookScreen(bundleId=$bundleId, generationId=${widget.item.id})',
    );
    Navigator.of(context)
        .push(FullLookScreen.route(bundleId, historicalItem: widget.item));
  }

  Future<void> _toggleFavorite(BuildContext context) async {
    if (_toggling) return;
    _toggling = true;
    final store = GenerationsScope.of(context);
    try {
      await store.toggleHistoryFavorite(widget.item.id);
    } catch (_) {
      if (!context.mounted) return;
      LumiNotifications.show(
        context,
        AppLocalizations.of(context)!.wardrobeFavoriteSaveFailed,
        icon: Icons.error_outline_rounded,
        tone: LumiCapsuleTone.error,
      );
    } finally {
      _toggling = false;
    }
  }

  Future<void> _confirmDelete(BuildContext context) async {
    if (_deleting) return;
    _deleting = true;
    final store = GenerationsScope.of(context);
    try {
      final ok = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          // Pin to the settings-card white. Without this, Material 3
          // paints a warm surfaceTint wash from the theme primary
          // (the orange brand.accent) — see the delete-account dialog.
          backgroundColor: brand.card,
          surfaceTintColor: Colors.transparent,
          title: Text(AppLocalizations.of(context)!.wardrobeDeleteDialogTitle),
          content: Text(AppLocalizations.of(context)!.wardrobeDeleteDialogBody),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(ctx).pop(false),
              child: Text(
                AppLocalizations.of(context)!.wardrobeDeleteDialogKeep,
              ),
            ),
            TextButton(
              onPressed: () => Navigator.of(ctx).pop(true),
              style: TextButton.styleFrom(foregroundColor: brand.error),
              child: Text(
                AppLocalizations.of(context)!.wardrobeDeleteDialogConfirm,
              ),
            ),
          ],
        ),
      );
      if (ok != true) return;
      if (!context.mounted) return;
      try {
        await store.deleteGeneration(widget.item.id);
      } catch (_) {
        if (!context.mounted) return;
        LumiNotifications.show(
          context,
          AppLocalizations.of(context)!.wardrobeDeleteFailed,
          icon: Icons.error_outline_rounded,
          tone: LumiCapsuleTone.error,
        );
      }
    } finally {
      _deleting = false;
    }
  }

  @override
  Widget build(BuildContext context) {
    return Material(
      type: MaterialType.transparency,
      child: InkWell(
        onTap: () => _open(context),
        borderRadius: BorderRadius.circular(AppRadius.md),
        child: ClipRRect(
          borderRadius: BorderRadius.circular(AppRadius.md),
          child: Stack(
            fit: StackFit.expand,
            children: [
              // Cream placeholder — same colour as Before fallback so
              // a slow / failed network fetch doesn't read as broken.
              const ColoredBox(color: Color(0xFFEFE9E0)),
              // LQIP: the ~32px WebP preview, painted beneath the full
              // thumbnail and ALWAYS present (not just while loading).
              // When iOS clears the decoded-image cache on a background
              // trip and the full image must re-decode, this stand-in
              // shows through CachedNetworkImage's transparent
              // placeholder instead of the cream box — no "white flash".
              // It stays decoded/live while mounted, so the cache clear
              // can't evict it. Null preview falls through to cream.
              if (_previewBytes != null)
                Positioned.fill(
                  child: Image.memory(
                    _previewBytes!,
                    fit: BoxFit.cover,
                    alignment: const Alignment(0, -0.4),
                    gaplessPlayback: true,
                  ),
                ),
              Builder(
                builder: (context) {
                  // Decode at tile size — shared with the pin + precache
                  // via _tileMemCacheWidth so all three key the SAME
                  // resized cache entry (a 1024×1536 source would
                  // otherwise sit in memory as ~6 MB per tile, dwarfing
                  // the imageCache budget after a few scrolls).
                  final memCacheWidth = _tileMemCacheWidth(context);
                  return CachedNetworkImage(
                    imageUrl: widget.item.imageUrl,
                    // Cache by the immutable generation id, NOT the
                    // signed URL. Every /api/generations GET re-mints
                    // a fresh ?token=..., so the URL string changes on
                    // every loadHistory() — keying on the id means a
                    // re-signed URL reuses the cached bitmap instead
                    // of re-downloading and flashing the placeholder.
                    cacheKey: widget.item.id,
                    // Keep the current frame on screen while a changed
                    // URL re-resolves, so the grid never blinks when
                    // loadHistory() swaps URLs after a generation.
                    useOldImageOnUrlChange: true,
                    memCacheWidth: memCacheWidth,
                    fit: BoxFit.cover,
                    alignment: const Alignment(0, -0.4),
                    fadeInDuration: Duration.zero,
                    placeholder: (_, _) => const SizedBox.expand(),
                    errorWidget: (_, url, err) {
                      debugPrint(
                        '[_CreationCell] image load failed for '
                        '${widget.item.id}: $err — refreshing history',
                      );
                      _onLoadFailed();
                      return const SizedBox.expand();
                    },
                  );
                },
              ),
              // Bottom vignette for the bookmark icon legibility +
              // future caption affordance.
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
                Positioned(
                  left: 2,
                  bottom: 2,
                  child: _CreationIconButton(
                    icon: Icons.favorite_rounded,
                    iconSize: 18,
                    onTap: () => _toggleFavorite(context),
                  ),
                ),
              Positioned(
                top: 8,
                right: 8,
                child: _CreationIconButton(
                  icon: Icons.close_rounded,
                  iconSize: 20,
                  onTap: () => _confirmDelete(context),
                ),
              ),
            ],
          ),
        ),
      ),
    );
    // The .animate().fadeIn(320ms).slideY() chain was removed 2026-
    // 05-14 (round 2 of the cascade-jank fix). animationDelay was
    // zeroed in round 1 but the 320ms uniform fadeIn still played
    // on every re-mount of an off-screen cell — visible as a "white
    // flash" when the user scrolled back and CachedNetworkImage
    // was already cached. Cell now renders instantly with no
    // entrance animation. CachedNetworkImage handles the image
    // decode delay via its in-memory + disk cache; no re-mount
    // jank possible because there's no animation to replay.
  }
}

class _CreationIconButton extends StatelessWidget {
  final IconData icon;
  final double iconSize;
  final VoidCallback onTap;

  const _CreationIconButton({
    required this.icon,
    required this.iconSize,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: onTap,
      child: SizedBox(
        width: 40,
        height: 40,
        child: Center(
          child: Icon(
            icon,
            size: iconSize,
            color: Colors.white,
            shadows: const [
              Shadow(
                blurRadius: 8,
                color: Colors.black54,
                offset: Offset(0, 1),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Placeholder tile rendered at the head of the grid while a
/// generation is in flight. Visually matches `_CreationCell` chrome
/// (same AppRadius.md corner, same cream `0xFFEFE9E0` backdrop the
/// real cell uses while its network image loads) so the moment the
/// generation completes and the real thumbnail slots in, the
/// transition reads as the same tile resolving — not as the
/// placeholder vanishing and a new cell appearing somewhere else.
///
/// Non-interactive by design: the success/failure capsule at the
/// top of the app is already the canonical "tap to view" affordance
/// for an in-flight job; another tap target here would compete.
class _PendingCell extends StatelessWidget {
  const _PendingCell();

  @override
  Widget build(BuildContext context) {
    return ClipRRect(
      borderRadius: BorderRadius.circular(AppRadius.md),
      child: Stack(
        fit: StackFit.expand,
        children: [
          const ColoredBox(color: Color(0xFFEFE9E0)),
          Center(
            child: SizedBox(
              width: 28,
              height: 28,
              child: CircularProgressIndicator(
                strokeWidth: 2.4,
                valueColor: AlwaysStoppedAnimation<Color>(brand.accent),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// Empty state — first-time user has no creations yet. Quiet hint
/// pointing them back to Gallery (the source of new generations).
class _EmptyWardrobe extends StatelessWidget {
  const _EmptyWardrobe();

  @override
  Widget build(BuildContext context) {
    return Center(
      child: FrostedCard(
        padding: const EdgeInsets.all(AppSpace.xxl),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.collections_outlined, size: 56, color: brand.accent),
            const SizedBox(height: AppSpace.md),
            Text(
              AppLocalizations.of(context)!.wardrobeEmptyTitle,
              style: AppText.subtitle(),
            ),
            const SizedBox(height: AppSpace.xs),
            Text(
              AppLocalizations.of(context)!.wardrobeEmptyBody,
              textAlign: TextAlign.center,
              style: AppText.bodySoft(),
            ),
          ],
        ),
      ),
    );
  }
}
