import 'dart:ui';

import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import 'package:flutter_cache_manager/flutter_cache_manager.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:material_symbols_icons/symbols.dart';
import 'package:share_plus/share_plus.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:url_launcher/url_launcher.dart';
import '../data/look_bundle_repository.dart';
import '../models/generation_item.dart';
import '../models/generation_job.dart';
import '../models/look_bundle.dart';
import '../models/product_recommendation.dart';
import '../state/entitlement_store.dart';
import '../state/generations_store.dart';
import '../state/profile_store.dart';
import '../ui/frosted_icon_button.dart';
import '../ui/glass_chip.dart';
import '../ui/palette_dot.dart';
import '../ui/pinned_image.dart';
import '../ui/smart_look_image.dart';
import '../ui/tokens.dart';
import 'main_shell.dart';
import 'paywall_screen.dart';

/// Payoff screen after Result — large after-makeup selfie + amber
/// frosted bottom panel with the look's identity and shoppable
/// products. The hero image binds to one of three sources, in priority:
///
///   1. [historicalItem]        → durable past generation (Wardrobe
///                                 tap). Image url + original-selfie
///                                 url already resolved server-side.
///   2. live [GenerationJob]    → in-flight generation matched to this
///                                 look by template id (post-quiz,
///                                 Gallery → TryOn → here).
///        uploading / generating → shimmering placeholder + progress copy
///        complete                → signed_url from /api/generate
///        failed                  → V1 template fallback
///   3. bundled V1 asset        → no live job, no historical item;
///                                 viewer is browsing a look they
///                                 haven't tried yet.
///
/// All three entry points (onboarding fresh flow, Gallery → new try-on,
/// Wardrobe → past creation) land on this exact same screen so the
/// chrome — palette / steps / picks / Compare / Save / Share / Go-home
/// — is the canonical look-detail surface. Wardrobe-specific
/// destructive actions (delete) live on the grid cell long-press, not
/// in this screen, so the visual language never forks between fresh
/// and historical viewings.
///
/// Wires to [LookBundleRepository] via [lookBundleId] — the screen is
/// look-keyed, not archetype-keyed, so γ doubles (one archetype that
/// owns 2 looks) render distinct bottom-panel content depending on
/// which look the user clicked through to. Live job pairing still
/// goes by template id (one job per template at a time).
class FullLookScreen extends StatelessWidget {
  /// Which `LookBundle.id` to render. Caller looks this up from the
  /// LookBundleRepository — Home passes the Today's-Edit bundle id;
  /// Result passes `primaryBundleFor(archetypeId).id`; the
  /// generation banner does the same primary lookup; Wardrobe maps
  /// `historicalItem.templateId` → bundle id (or falls back to the
  /// archetype's primary when template id is null on legacy rows).
  final String lookBundleId;

  /// True when this screen is the last beat of the fresh onboarding
  /// flow (splash → name → selfie → quiz → result → full_look). The
  /// "Go to home" CTA then routes to MainShell with the Gallery tab
  /// preselected — the post-quiz "now browse all looks" moment, à la
  /// Intelligentsia. False when reached from history; "Go to home"
  /// just pops back to the existing MainShell.
  final bool fromFreshFlow;

  /// Non-null when entering from Wardrobe — a past generation the user
  /// has already produced. Hero, Compare, Save, and Share all retarget
  /// to this item instead of the live job:
  ///   - Hero    = `historicalItem.imageUrl`
  ///   - Compare = `historicalItem.originalImageUrl`
  ///   - Save    = `GenerationsStore.toggleHistoryFavorite(item.id)`
  ///   - Share   = `historicalItem.imageUrl`
  /// Null when entering fresh (Result CTA, Gallery try-on); the screen
  /// behaves exactly as before, observing the in-flight live job.
  final GenerationItem? historicalItem;

  const FullLookScreen({
    super.key,
    required this.lookBundleId,
    this.fromFreshFlow = false,
    this.historicalItem,
  });

  @override
  Widget build(BuildContext context) {
    final look = LookBundleScope.of(context).bundle(lookBundleId);
    if (look == null) {
      // Repository hasn't finished `loadSeed()` yet (very brief boot
      // race) or the id is unknown — return a neutral scaffold rather
      // than crashing. In practice main.dart holds on a boot splash
      // until the seed resolves, so this branch is essentially the
      // "unknown id" case (e.g. a stale deep link).
      return const Scaffold(body: SizedBox.expand());
    }
    return Scaffold(
      body: _FullLookLayout(
        look: look,
        fromFreshFlow: fromFreshFlow,
        showGoHome: fromFreshFlow,
        historicalItem: historicalItem,
      ),
    );
  }
}

class _FullLookLayout extends StatefulWidget {
  final LookBundle look;
  final bool fromFreshFlow;

  /// True when the onboarding flow should end with a single narrative
  /// CTA ("Go to home"). Hidden for Wardrobe/history viewing so the
  /// bottom panel stays purely about the look content.
  final bool showGoHome;

  /// See [FullLookScreen.historicalItem]. Threaded through unchanged
  /// so the layout state can branch hero / Compare / Save / Share onto
  /// the durable past generation when it's set.
  final GenerationItem? historicalItem;
  const _FullLookLayout({
    required this.look,
    required this.fromFreshFlow,
    required this.showGoHome,
    required this.historicalItem,
  });

  @override
  State<_FullLookLayout> createState() => _FullLookLayoutState();
}

class _FullLookLayoutState extends State<_FullLookLayout> {
  // Two-snap panel:
  //   - Lower (rest) = palette names visible.
  //   - Upper (expanded) = panel top sits high enough to surface the
  //     full curation (palettes + steps + picks).
  // No intermediate stops — release always snaps to one end so the
  // panel never parks mid-air. min == init so the lower snap *is*
  // the resting position.
  static const double _minSize = 0.26;
  static const double _initSize = 0.26;
  static const double _maxSize = 0.77;

  /// True while the user is comparing — swaps the AI-generated photo
  /// for the original selfie so the user can see the difference.
  bool _peeking = false;

  /// Cached signed URL for the user's original selfie, fetched once
  /// per session from `user_uploads/<storage_path>`. Null while the
  /// path is unknown or the fetch is in flight; on failure we leave
  /// it null and `_BeforePhoto` shows a neutral fallback rather than
  /// the wrong photo.
  String? _beforeUrl;

  /// The storage path we last kicked off a sign for, so didChange-
  /// Dependencies can dedupe — without this every InheritedNotifier
  /// rebuild would re-sign even when nothing changed.
  String? _signedForPath;

  final DraggableScrollableController _dragController =
      DraggableScrollableController();

  /// Pin BEFORE and AFTER images in PaintingBinding's ImageCache for
  /// the lifetime of this screen. Without this the LRU cache can
  /// silently evict the obscured-side bitmap while the user is
  /// peeking at the other side; toggling Compare back then triggers a
  /// re-decode, surfacing the loadingBuilder fallback for a frame.
  /// Each [PinnedImage] holds an ImageStream + listener — as long as
  /// a listener is attached, the cache keeps the entry pinned and
  /// will never evict it. We refresh pins from didChangeDependencies
  /// whenever the relevant URLs change, and detach in dispose so we
  /// don't leak listeners across screens.
  final PinnedImage _afterPin = PinnedImage();
  final PinnedImage _beforePin = PinnedImage();

  /// Bounded retry counters for the three [CachedNetworkImage] surfaces
  /// on this screen — BEFORE photo, AFTER (live job) photo, AFTER
  /// (historical) photo. Failed loads stick until the URL changes, so a
  /// transient first-load failure (cold-launch network blip, expired
  /// signed URL) would otherwise stick the failure forever. Each
  /// `errorWidget` posts a retry through the matching `_on*LoadFailed`
  /// hook below;
  /// the hook re-mints the signed URL (changing the cache key →
  /// fresh download). Capped at 1 retry so a genuinely-broken URL
  /// can't ping-pong forever. Mirrors the pattern in
  /// `_IdentityBlockState` (profile_screen.dart) and the thumb
  /// widgets on Home / Wardrobe.
  static const int _maxImageRetries = 1;
  int _beforeRetryCount = 0;
  int _heroRetryCount = 0;
  int _histRetryCount = 0;

  /// Tracks which failed-job we've already routed to the paywall, so
  /// a single 402 from /api/generate doesn't push the paywall on
  /// every InheritedNotifier rebuild. Keyed by job.startedAt because
  /// jobs don't carry a stable id field.
  DateTime? _paywallPushedForJobAt;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // Historical entry already has the original-selfie signed URL
    // resolved server-side in `/api/generations`; no re-sign needed
    // here. Just keep `_beforeUrl` synced to it so `_BeforePhoto`
    // renders without an extra round-trip.
    final histItem = widget.historicalItem;
    if (histItem != null) {
      final histBefore = histItem.originalImageUrl;
      if (histBefore != _beforeUrl) {
        _beforeUrl = histBefore;
      }
      _refreshPins();
      return;
    }

    // Live / fresh path — resolve the user's selfie path: prefer the
    // in-flight job's storagePath (most recent upload), fall back to
    // the persistent onboarding selfie path on the profile (history /
    // no live job).
    final job = GenerationsScope.of(context).current;
    // Match the live job to this screen by template id — that's the
    // 1:1 stable key post-2026-04-27 (archetype binding is now γ
    // many-to-one, so multiple looks under one archetype would have
    // collided on the old archetypeId comparison).
    final isThisLook = job != null && job.templateId == widget.look.id;
    final selfiePath =
        (isThisLook ? job.storagePath : null) ??
        ProfileScope.of(context).profile.onboardingSelfiePath;

    // Re-pin AFTER (live job's signedUrl, when complete) regardless
    // of whether the selfie path is new — the job can complete after
    // didChangeDependencies first ran with status=generating.
    _refreshPins();

    // Entitlement-block detection: if the live job failed with a 402
    // from /api/generate (typically: trial just exhausted on another
    // device, or webhook hadn't propagated subscription expiration
    // yet), GenerationsStore stamped paywallReason on the job. Route
    // to paywall OR friendly snackbar depending on reason + current
    // subscription period (upgrade ladder). Guard with
    // `_paywallPushedForJobAt` so every InheritedNotifier rebuild
    // doesn't re-stack paywalls.
    if (isThisLook &&
        job!.isFailed &&
        job.paywallReason != null &&
        _paywallPushedForJobAt != job.startedAt) {
      _paywallPushedForJobAt = job.startedAt;
      final entitlement = EntitlementScope.of(context);
      final reason = EntitlementReason.fromString(job.paywallReason);
      final period = entitlement.subscriptionPeriod;

      if (reason == EntitlementReason.dailyCapHit) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (!mounted) return;
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(
              content: Text(
                "You've made the most of Lumi today! Resets tomorrow ☕",
              ),
              duration: Duration(seconds: 3),
            ),
          );
        });
      } else if (reason == EntitlementReason.periodCapHit &&
          period == SubscriptionPeriod.yearly) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (!mounted) return;
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(
              content: Text(
                "You've enjoyed all your Pro looks this month. Resets soon!",
              ),
              duration: Duration(seconds: 4),
            ),
          );
        });
      } else if (reason.shouldShowPaywallFor(period)) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (!mounted) return;
          String? headline;
          if (reason == EntitlementReason.trialExhausted) {
            headline = "You've used your free trial. Continue with Lumi Queen";
          } else if (reason == EntitlementReason.periodCapHit) {
            if (period == SubscriptionPeriod.weekly) {
              headline = "Loving Lumi? Get more with Monthly or Yearly";
            } else if (period == SubscriptionPeriod.monthly) {
              headline = "You're a Lumi power user! Save \$60/year with Annual";
            }
          }
          PaywallScreen.show(
            context,
            contextHeadline: headline,
            restrictToTiers: entitlement.upgradeLadderTargets,
          );
        });
      }
    }

    if (selfiePath == null || selfiePath.isEmpty) return;
    if (selfiePath == _signedForPath) return;
    _signedForPath = selfiePath;
    _fetchBeforeUrl(selfiePath);
  }

  Future<void> _fetchBeforeUrl(String path) async {
    try {
      // 24h TTL — short TTLs (3600s) silently break the BEFORE photo
      // for users who keep the app open across the hour boundary;
      // _signedForPath dedupes any re-sign once the URL goes stale.
      // Cold launches always re-sign, so 24h is well inside the safe
      // window without making the URL feel "permanent".
      final url = await Supabase.instance.client.storage
          .from('user_uploads')
          .createSignedUrl(path, 60 * 60 * 24);
      if (!mounted || _signedForPath != path) return;
      setState(() {
        _beforeUrl = url;
      });
      // BEFORE url just landed → pin its bitmap so a Compare round
      // trip can't evict it under cache pressure.
      _refreshPins();
    } catch (e) {
      debugPrint('Before signed-url failed for $path: $e');
      // Leave _beforeUrl null; _BeforePhoto renders a neutral placeholder.
    }
  }

  /// Compute current AFTER + BEFORE URLs and ask the [PinnedImage]
  /// holders to keep them resident in `PaintingBinding.imageCache`.
  /// Cheap to call repeatedly: each pin diffs the URL against its
  /// current pin and only re-attaches a listener when the URL
  /// actually changes.
  void _refreshPins() {
    final histItem = widget.historicalItem;
    final job = GenerationsScope.of(context).current;
    final isThisLook = job != null && job.templateId == widget.look.id;
    final String? afterUrl = histItem != null
        ? histItem.imageUrl
        : ((isThisLook && job!.isComplete) ? job.signedUrl : null);
    final String? beforeUrl = histItem?.originalImageUrl ?? _beforeUrl;
    _afterPin.pin(afterUrl);
    _beforePin.pin(beforeUrl);
  }

  @override
  void dispose() {
    _afterPin.unpin();
    _beforePin.unpin();
    _dragController.dispose();
    super.dispose();
  }

  void _togglePeeking() {
    setState(() => _peeking = !_peeking);
  }

  /// errorBuilder hook for `_BeforePhoto`. Two source paths:
  ///   - historical viewing → `liveHist?.originalImageUrl` came from
  ///     `/api/generations`; refresh via `loadHistory()`, the strip
  ///     rebuilds with a freshly-signed URL on next paint.
  ///   - live / fresh flow → `_beforeUrl` came from a direct
  ///     `Supabase.storage.createSignedUrl()` in [_fetchBeforeUrl];
  ///     re-call it (the in-flight `_signing` flag dedupes).
  /// Capped via [_beforeRetryCount] so a genuinely-missing object
  /// (e.g. dev sentinel selfie) can't ping-pong forever.
  void _onBeforeLoadFailed() {
    if (_beforeRetryCount >= _maxImageRetries) return;
    if (!mounted) return;
    _beforeRetryCount++;
    final isHistorical = widget.historicalItem != null;
    final path = _signedForPath;
    debugPrint(
      '[FullLook] BEFORE photo load failed — retry $_beforeRetryCount '
      '(historical=$isHistorical)',
    );
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      if (isHistorical) {
        GenerationsScope.of(context).loadHistory();
      } else if (path != null && path.isNotEmpty) {
        _fetchBeforeUrl(path);
      }
    });
  }

  /// errorBuilder hook for `_HistoricalHeroPhoto` (AFTER photo when
  /// entered from Wardrobe). The signed URL came from
  /// `/api/generations` — refreshing history re-mints it, the
  /// `liveHist` re-resolves in build, and the new URL hits a fresh
  /// cache key so [CachedNetworkImage] actually retries.
  void _onHistLoadFailed() {
    if (_histRetryCount >= _maxImageRetries) return;
    if (!mounted) return;
    _histRetryCount++;
    debugPrint(
      '[FullLook] historical AFTER photo load failed — retry '
      '$_histRetryCount',
    );
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      GenerationsScope.of(context).loadHistory();
    });
  }

  /// errorBuilder hook for `_HeroPhoto` (AFTER photo on the live
  /// fresh-flow job). The job's `signedUrl` was minted once by
  /// `/api/generate`; if it goes negative-cached we can't re-mint
  /// from `/api/generate` (would re-run Gemini), but the same row
  /// also lives in `/api/generations` history. So we refresh
  /// history, then ask the store to copy the freshly-signed URL
  /// from `_history[generationId]` onto the live job — which makes
  /// the [CachedNetworkImage] rebuild see a different key and try again.
  void _onHeroLoadFailed() {
    if (_heroRetryCount >= _maxImageRetries) return;
    if (!mounted) return;
    _heroRetryCount++;
    debugPrint(
      '[FullLook] live AFTER photo load failed — retry $_heroRetryCount',
    );
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      if (!mounted) return;
      final store = GenerationsScope.of(context);
      await store.loadHistory();
      if (!mounted) return;
      store.refreshCurrentSignedUrlFromHistory();
    });
  }

  Future<void> _toggleFavorite() async {
    final store = GenerationsScope.of(context);
    final histItem = widget.historicalItem;
    try {
      if (histItem != null) {
        // Historical row — toggle on the durable history entry rather
        // than the in-flight job. Matches the favorite affordance
        // Wardrobe used to expose in its modal viewer.
        await store.toggleHistoryFavorite(histItem.id);
      } else {
        await store.toggleFavorite();
      }
    } catch (_) {
      if (!mounted) return;
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('Save failed — try again.')));
    }
  }

  /// Resolves the after-makeup image via [DefaultCacheManager] (same
  /// disk cache family as [CachedNetworkImage]) so a tap reuses bytes
  /// already fetched for display instead of a redundant full download.
  Future<void> _share(String url, String lookTitle) async {
    final messenger = ScaffoldMessenger.of(context);
    try {
      final file = await DefaultCacheManager().getSingleFile(url);
      await Share.shareXFiles(
        [XFile(file.path)],
        text: 'My Lumi Studio look · $lookTitle',
        sharePositionOrigin: _sharePositionOrigin(),
      );
    } catch (e) {
      debugPrint('share failed: $e');
      if (!mounted) return;
      messenger.showSnackBar(
        const SnackBar(content: Text('Share failed — try again.')),
      );
    }
  }

  Rect _sharePositionOrigin() {
    final renderObject = context.findRenderObject();
    if (renderObject is RenderBox && renderObject.hasSize) {
      return renderObject.localToGlobal(Offset.zero) & renderObject.size;
    }
    final size = MediaQuery.sizeOf(context);
    return Rect.fromLTWH(0, 0, size.width, size.height);
  }

  /// "Go to home" routing diverges by flow:
  ///   - Fresh onboarding (quiz just finished) → MainShell isn't yet
  ///     in the nav stack. pushAndRemoveUntil into MainShell with
  ///     Gallery preselected — first impression after the wow moment.
  ///   - History flow → MainShell is already at the bottom of the
  ///     stack. popUntil-first lands cleanly back on Today.
  void _goHome() {
    if (widget.fromFreshFlow) {
      Navigator.of(context).pushAndRemoveUntil(
        MaterialPageRoute(builder: (_) => const MainShell(initialTab: 1)),
        (_) => false,
      );
    } else {
      Navigator.of(context).popUntil((r) => r.isFirst);
    }
  }

  @override
  Widget build(BuildContext context) {
    // Subscribe through ArchetypeScope-style InheritedNotifier so this
    // rebuilds whenever GenerationsStore.notifyListeners fires.
    final store = GenerationsScope.of(context);
    final job = store.current;
    // Match the live job to this screen by template id — the
    // 1:1 stable key post-2026-04-27. Two looks under the same
    // archetype (γ doubles) used to collide on the old archetypeId
    // comparison; templateId disambiguates them cleanly.
    final isThisLook = job != null && job.templateId == widget.look.id;

    // Historical entry — re-resolve from the live `store.history` so
    // a favorite toggle elsewhere (or the toggleHistoryFavorite call
    // from this screen) updates the bookmark state without remounting.
    // Falls back to the snapshot we were pushed with if the row isn't
    // in history yet (very brief race after a fresh /api/generate).
    final histSnapshot = widget.historicalItem;
    GenerationItem? liveHist;
    if (histSnapshot != null) {
      liveHist =
          store.history.cast<GenerationItem?>().firstWhere(
            (g) => g?.id == histSnapshot.id,
            orElse: () => null,
          ) ??
          histSnapshot;
    }

    // Save / Share affordance — enabled when *something* personalised
    // exists to act on:
    //   - historical    → always (a saved row necessarily exists)
    //   - live job      → only when the job has completed and has a
    //                     signed URL (uploading/generating/failed all
    //                     read as "nothing to save yet")
    final bool canAct = liveHist != null || (isThisLook && job!.isComplete);
    final bool isFavorite = liveHist?.isFavorite ?? job?.isFavorite ?? false;

    return Stack(
      fit: StackFit.expand,
      children: [
        // Full-bleed photo stack. Both AFTER and BEFORE stay mounted
        // simultaneously — the BEFORE layer just sits invisible until
        // the user taps Compare, then flips visible via Visibility.
        // We do NOT swap the Positioned child between two different
        // widgets the way the v1 implementation did: that rebuilt the
        // swapping the photo widget on every Compare toggle re-fired
        // loading and flashed the V1 model PNG fallback for a frame
        // before the cached signed URL re-decoded. Keeping both images
        // mounted means the stream listeners never drop
        // → no reload, no flash, instant click-comparison.
        Positioned.fill(
          child: Stack(
            fit: StackFit.expand,
            children: [
              // AFTER photo — always mounted, painted underneath.
              if (liveHist != null)
                _HistoricalHeroPhoto(
                  imageUrl: liveHist.imageUrl,
                  fallbackAsset: widget.look.imageAsset,
                  onLoadFailed: _onHistLoadFailed,
                )
              else
                _HeroPhoto(
                  job: isThisLook ? job : null,
                  fallbackAsset: widget.look.imageAsset,
                  onLoadFailed: _onHeroLoadFailed,
                ),
              // BEFORE photo — always mounted, only visible while
              // peeking. maintainState + maintainAnimation +
              // maintainSize keeps the Image widget's State alive so
              // its decoded bitmap survives the visibility flip.
              Visibility(
                visible: _peeking,
                maintainState: true,
                maintainAnimation: true,
                maintainSize: true,
                child: _BeforePhoto(
                  signedUrl: liveHist?.originalImageUrl ?? _beforeUrl,
                  onLoadFailed: _onBeforeLoadFailed,
                ),
              ),
            ],
          ),
        ),

        // BEFORE label badge — always present in the Stack tree
        // (Opacity flips with the peek toggle). Keeping it always
        // present keeps the Stack's children list at constant
        // length so peek toggles don't churn element identities.
        Positioned(
          top: 80,
          left: 0,
          right: 0,
          child: IgnorePointer(
            child: Opacity(
              opacity: _peeking ? 1.0 : 0.0,
              child: const Center(child: _BeforeBadge()),
            ),
          ),
        ),

        // Warm-to-dark vignette so the panel's rounded corners blend
        // into the photo without a hard seam.
        const Positioned.fill(
          child: IgnorePointer(
            child: DecoratedBox(
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  stops: [0.0, 0.55, 1.0],
                  colors: [
                    Color(0x00000000),
                    Color(0x14000000),
                    Color(0x33000000),
                  ],
                ),
              ),
            ),
          ),
        ),

        // Bottom sheet — slides up over the lower portion of the
        // photo. Save / Share / Compare live inside its top handle
        // row.
        _BottomPanel(
          look: widget.look,
          controller: _dragController,
          minSize: _minSize,
          initSize: _initSize,
          maxSize: _maxSize,
          onTogglePeek: _togglePeeking,
          // Save / Share are enabled when we have *something*
          // personalised to act on — either a complete in-flight job
          // for this look, or a durable historical entry. For browsing
          // the bundled V1 fallback (no job, no historical) the chips
          // render disabled.
          canAct: canAct,
          isFavorite: isFavorite,
          onToggleFavorite: _toggleFavorite,
          onShare: () {
            // Prefer the historical signed url (always present when
            // liveHist != null); otherwise fall back to the live job.
            final url =
                liveHist?.imageUrl ??
                ((isThisLook && job!.isComplete) ? job.signedUrl : null);
            if (url == null) return;
            _share(url, widget.look.title);
          },
        ),

        // Top-bar — exactly one chip per flow:
        //   - history viewing → back-arrow chip at top-LEFT
        //   - onboarding fresh flow → home chip at top-RIGHT
        // Both states use the same canonical chip family — fresh flow
        // adopts `GlassChip` (the same painter the BottomPanel's
        // Compare/Save/Share chips use), which keeps the chrome
        // visually unified across the screen. The earlier 140-pt
        // labeled pill was overlapping the centred BEFORE badge while
        // peeking; a 56-pt round chip clears 60+pt away from the
        // badge, so the two top-zone elements never collide.
        //
        // `Align(topRight/topLeft)` (not Row+spaceBetween) is the
        // explicit fix for vertical centring — the SafeArea+Padding
        // inherits StackFit.expand's tight full-screen constraints,
        // and a Row with default crossAxisAlignment.center vertically
        // centred the chip on the entire screen. Align with topRight/
        // topLeft pins to the intended corner unambiguously.
        SafeArea(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(
              AppSpace.lg,
              AppSpace.sm,
              AppSpace.lg,
              0,
            ),
            child: Align(
              alignment: widget.fromFreshFlow
                  ? Alignment.topRight
                  : Alignment.topLeft,
              child: widget.fromFreshFlow
                  ? GlassChip(
                      icon: Icons.home_rounded,
                      onTap: _goHome,
                      // Dark-backdrop variant — chip sits over the
                      // photo, so the cream-bg default 0.10 fill is
                      // invisible. 0.22 matches the panel-header trio
                      // so all four chips on this screen tone-match.
                      fillAlpha: 0.22,
                      // 56pt: a hair smaller than the 64pt nav default
                      // and noticeably larger than the 36pt panel-
                      // header chips, so it reads as page-level chrome
                      // rather than a panel action.
                      size: 56,
                      iconSize: 26,
                    )
                  : FrostedIconButton(
                      icon: Icons.arrow_back_rounded,
                      onTap: () => Navigator.of(context).maybePop(),
                    ),
            ),
          ),
        ),
      ],
    );
  }
}

/// "Before" photo — the user's actual selfie. The signed URL is
/// resolved by [_FullLookLayoutState.didChangeDependencies] and passed
/// in. If the URL hasn't resolved yet (fetch in flight, or no path on
/// the profile), we render a neutral cream backdrop rather than the
/// old hero_selfie.jpg mock — better an empty placeholder than the
/// wrong face when the user taps Compare.
class _BeforePhoto extends StatelessWidget {
  final String? signedUrl;

  /// Called via post-frame from `errorBuilder` so the parent state
  /// can re-mint the signed URL. See [_FullLookLayoutState._onBeforeLoadFailed].
  final VoidCallback? onLoadFailed;
  const _BeforePhoto({this.signedUrl, this.onLoadFailed});

  @override
  Widget build(BuildContext context) {
    final url = signedUrl;
    if (url == null) {
      return const SizedBox.expand(child: ColoredBox(color: Color(0xFFEFE9E0)));
    }
    return SizedBox.expand(
      child: CachedNetworkImage(
        imageUrl: url,
        fit: BoxFit.cover,
        alignment: const Alignment(0, -0.4),
        fadeInDuration: Duration.zero,
        placeholder: (_, _) => const ColoredBox(color: Color(0xFFEFE9E0)),
        errorWidget: (_, _, _) {
          // Defer past the build phase — see profile_screen `_Avatar`
          // for the canonical writeup of why this can't be synchronous.
          final cb = onLoadFailed;
          if (cb != null) {
            WidgetsBinding.instance.addPostFrameCallback((_) => cb());
          }
          return const ColoredBox(color: Color(0xFFEFE9E0));
        },
      ),
    );
  }
}

/// Floating "BEFORE" pill shown over the photo while peeking.
/// Cream pill with brand.accent text — quiet, editorial, doesn't
/// compete with the photo.
class _BeforeBadge extends StatelessWidget {
  const _BeforeBadge();

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(
        horizontal: AppSpace.md,
        vertical: AppSpace.xs,
      ),
      decoration: BoxDecoration(
        color: Colors.white.withValues(alpha: 0.92),
        borderRadius: BorderRadius.circular(AppRadius.pill),
        boxShadow: const [AppShadow.soft],
      ),
      child: Text(
        'BEFORE',
        style: AppText.eyebrow().copyWith(letterSpacing: 3.0),
      ),
    );
  }
}

/// Hero photo for the Wardrobe → FullLook entry. The user's saved
/// generation lives in the `generations` storage bucket and is handed
/// in as a 1-hour signed URL via [GenerationItem.imageUrl]. Top-
/// biased crop matches [_HeroPhoto]'s alignment so historical and
/// fresh viewings read visually identical.
///
/// **Loading / error fallback intentionally is NOT the V1 template
/// asset.** When the user is in historical mode they have a real
/// generation of *their own face*; flashing a model PNG between
/// frames (even for a single decode tick) reads as the app
/// rolling back to a stranger's photo. The neutral cream
/// (`#EFE9E0`) holds the surface tone of the surrounding glow
/// backdrop and is the same fallback [_BeforePhoto] uses, so the
/// AFTER ↔ BEFORE pair behaves consistently — both go to cream
/// before either resolves to a real signed URL, never to a model.
class _HistoricalHeroPhoto extends StatelessWidget {
  final String imageUrl;

  /// Kept on the API for symmetry with [_HeroPhoto] and so the call
  /// site doesn't have to branch the prop list, even though we no
  /// longer paint it. Useful if a future variant wants to opt back
  /// into the V1 model fallback for some reason — keep it threaded.
  // ignore: unused_element_parameter
  final String fallbackAsset;

  /// Called via post-frame from `errorBuilder` so the parent state
  /// can re-mint history-derived URLs. See
  /// [_FullLookLayoutState._onHistLoadFailed].
  final VoidCallback? onLoadFailed;
  const _HistoricalHeroPhoto({
    required this.imageUrl,
    required this.fallbackAsset,
    this.onLoadFailed,
  });

  static const Widget _creamFallback = ColoredBox(color: Color(0xFFEFE9E0));

  @override
  Widget build(BuildContext context) {
    return SizedBox.expand(
      child: CachedNetworkImage(
        imageUrl: imageUrl,
        fit: BoxFit.cover,
        alignment: const Alignment(0, -0.75),
        fadeInDuration: Duration.zero,
        // While the signed URL streams in for the very first time
        // (before the pin lands), hold the surface in cream — never
        // the V1 model PNG. Avoids the "rollback to someone else's
        // face" flash on first paint.
        placeholder: (_, _) => _creamFallback,
        errorWidget: (_, _, _) {
          final cb = onLoadFailed;
          if (cb != null) {
            WidgetsBinding.instance.addPostFrameCallback((_) => cb());
          }
          return _creamFallback;
        },
      ),
    );
  }
}

class _HeroPhoto extends StatelessWidget {
  final GenerationJob? job;

  /// URL of the pre-rendered template image (Supabase Storage public
  /// URL post-2026-05-11; the IPA-bundled PNG path is retired). Used:
  ///   - When there's no live job (browse mode — Today's-Edit
  ///     tap-through with no generation in flight). Showing a
  ///     reference render of the look is correct here.
  ///   - When the live job has failed — better to show the canonical
  ///     model render than an error scrim.
  ///
  /// **Critically NOT used as the loading/error fallback inside the
  /// completed-job branch.** Once a generation has succeeded, the
  /// user has seen their own face with the look applied; if Flutter's
  /// PaintingBinding image cache evicts the bitmap (which happens
  /// when AFTER is obscured by a freshly-toggled BEFORE Visibility
  /// for long enough — common during back-and-forth Compare), the
  /// re-decode fires `loadingBuilder` again. Returning the model PNG
  /// there reads as "the app rolled my face back to a stranger."
  /// Cream (`#EFE9E0`) holds the surface tone for the half-frame the
  /// reload takes, then the user's signed-URL re-resolves on top.
  final String fallbackAsset;

  /// Called via post-frame from `errorBuilder` so the parent state
  /// can re-mint the live-job signed URL via the history fallback.
  /// See [_FullLookLayoutState._onHeroLoadFailed].
  final VoidCallback? onLoadFailed;
  const _HeroPhoto({this.job, required this.fallbackAsset, this.onLoadFailed});

  static const Widget _creamFallback = ColoredBox(color: Color(0xFFEFE9E0));

  // SmartLookImage handles both bundled IPA assets (V1 looks) and
  // remote URLs (post-2026-05-03 templates published live via the
  // pipeline) — the daily-content overlay can ship templates whose
  // image lives in Supabase storage, not the IPA.
  Widget _assetImage() => SmartLookImage(
    fallbackAsset,
    fit: BoxFit.cover,
    alignment: const Alignment(0, -0.75),
  );

  @override
  Widget build(BuildContext context) {
    // SizedBox.expand wraps every variant — AnimatedSwitcher's
    // internal loose-fit Stack would otherwise let the Image / shimmer
    // shrink to intrinsic size and letterbox the screen.
    final Widget content;
    if (job == null) {
      // No job → V1 pre-rendered template image. Same render the
      // user saw on Home / Today's Edit, so they don't lose context
      // jumping into FullLook from history or non-personalised flows.
      content = _assetImage();
    } else if (job!.isComplete && job!.signedUrl != null) {
      content = CachedNetworkImage(
        imageUrl: job!.signedUrl!,
        fit: BoxFit.cover,
        alignment: const Alignment(0, -0.75),
        fadeInDuration: Duration.zero,
        // Cream during the very first decode + on error. Once pinned,
        // this branch is rarely seen; when it is, it reads as
        // "loading my photo" not "showing someone else's face."
        placeholder: (_, _) => _creamFallback,
        errorWidget: (_, _, _) {
          final cb = onLoadFailed;
          if (cb != null) {
            WidgetsBinding.instance.addPostFrameCallback((_) => cb());
          }
          return _creamFallback;
        },
      );
    } else if (job!.isFailed) {
      // Generation failed (Gemini error, network drop). MVP behaviour
      // per docs/TODO.md item 4a: show the V1 template image instead
      // of a hard error scrim — user still gets a visible look. P1
      // will layer a quiet retry affordance on top.
      content = _assetImage();
    } else {
      // uploading / generating — actively in progress, the only state
      // where the shimmer earns its keep (signals work-in-flight).
      final msg = job!.status == GenerationStatus.uploading
          ? 'Uploading your selfie…'
          : 'Looking like this on you takes a sec…';
      content = _ShimmerPlaceholder(message: msg);
    }
    return SizedBox.expand(child: content);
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
          colors: [brand.bg1, brand.bg2],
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
              Icon(Icons.error_outline_rounded, color: brand.accent, size: 44),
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
/// always at least partially visible. Save / Share / Compare live in
/// the top handle row — pinning them to panel-bottom ate vertical
/// real estate and read as "stuck" UI; sliding up with the panel
/// keeps them accessible without dominating the layout.
class _BottomPanel extends StatefulWidget {
  final LookBundle look;
  final DraggableScrollableController controller;
  final double minSize;
  final double initSize;
  final double maxSize;
  final VoidCallback onTogglePeek;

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
  const _BottomPanel({
    required this.look,
    required this.controller,
    required this.minSize,
    required this.initSize,
    required this.maxSize,
    required this.onTogglePeek,
    required this.canAct,
    required this.isFavorite,
    required this.onToggleFavorite,
    required this.onShare,
  });

  @override
  State<_BottomPanel> createState() => _BottomPanelState();
}

class _BottomPanelState extends State<_BottomPanel> {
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

  void _expandPanel() {
    if (!widget.controller.isAttached) return;
    if ((widget.controller.size - widget.maxSize).abs() < 0.001) return;
    widget.controller.animateTo(
      widget.maxSize,
      duration: const Duration(milliseconds: 280),
      curve: Curves.easeOutCubic,
    );
  }

  /// Palette → Shop bridge. Auto-expands the panel if it's collapsed
  /// (so the user can actually see where they land), then scrolls the
  /// matching Shop sub-section header to the top of the panel viewport.
  ///
  /// Awaits the expand animation before starting the scroll so the
  /// target widget has finished laying out at its expanded position —
  /// firing `ensureVisible` mid-resize gives wrong offsets.
  Future<void> _scrollToAnatomy(String anatomy) async {
    final key = _anatomyAnchors[anatomy];
    if (key == null) return;
    if (widget.controller.isAttached &&
        (widget.controller.size - widget.maxSize).abs() > 0.001) {
      await widget.controller.animateTo(
        widget.maxSize,
        duration: const Duration(milliseconds: 280),
        curve: Curves.easeOutCubic,
      );
      if (!mounted) return;
    }
    // Defer the scroll to the next frame so the panel expand has
    // fully laid out before we resolve the target context. Avoids
    // both the `use_build_context_synchronously` lint and the rare
    // off-by-one offset when ensureVisible fires mid-resize.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final ctx = key.currentContext;
      if (ctx == null) return;
      Scrollable.ensureVisible(
        ctx,
        alignment: 0.0,
        duration: const Duration(milliseconds: 400),
        curve: Curves.easeOut,
      );
    });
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
                      canAct: widget.canAct,
                      isFavorite: widget.isFavorite,
                      onToggleFavorite: widget.onToggleFavorite,
                      onShare: widget.onShare,
                    ),
                    Expanded(
                      child: GestureDetector(
                        behavior: HitTestBehavior.translucent,
                        onTap: _expandPanel,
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
                            _ShopSection(
                              look: widget.look,
                              anatomyAnchors: _anatomyAnchors,
                            ),
                          ],
                        ),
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

  /// Save / Share enabled when something personalised exists. Compare
  /// is independent — it always works against whatever Before photo
  /// is available.
  final bool canAct;
  final bool isFavorite;
  final VoidCallback onToggleFavorite;
  final VoidCallback onShare;
  const _PanelHeader({
    required this.controller,
    required this.minSize,
    required this.maxSize,
    required this.onTogglePeek,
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

  /// Tap on the handle row toggles between the two snap positions.
  void _onTap() {
    if (!controller.isAttached) return;
    final current = controller.size;
    final mid = (minSize + maxSize) / 2;
    final target = current < mid ? maxSize : minSize;
    controller.animateTo(
      target,
      duration: const Duration(milliseconds: 280),
      curve: Curves.easeOutCubic,
    );
  }

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: _onTap,
      onVerticalDragUpdate: (details) =>
          _onDragUpdate(context, details.delta.dy),
      onVerticalDragEnd: (details) =>
          _onDragEnd(details.velocity.pixelsPerSecond.dy),
      onVerticalDragCancel: () => _onDragEnd(0),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: AppSpace.md),
        child: SizedBox(
          height: 56,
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

  // Match _FocusSection's anatomy ordering so palette row (left→right)
  // and How to Wear It (top→bottom) read in the same Brows → Eyes →
  // Cheeks → Lips order. Swatches with labels outside the vocabulary
  // keep their document position.
  static int _anatomyRank(String label) {
    switch (label.trim().toLowerCase()) {
      case 'brows':
        return 0;
      case 'eyes':
        return 1;
      case 'cheeks':
        return 2;
      case 'lips':
        return 3;
      default:
        return 99;
    }
  }

  @override
  Widget build(BuildContext context) {
    if (palette.isEmpty) return const SizedBox.shrink();
    final ordered = [...palette]
      ..sort((a, b) => _anatomyRank(a.name).compareTo(_anatomyRank(b.name)));
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const _SectionLabel('Signature Palette'),
        const SizedBox(height: AppSpace.md),
        Row(
          // Top-align the swatch columns so every color circle lands
          // on the same Y baseline regardless of how many lines its
          // label wraps to. With `start`, circles stay locked at the
          // top edge and any longer captions extend further down into
          // the gap.
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            for (final s in ordered)
              PaletteDot(
                color: s.color,
                size: 64,
                name: s.name,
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

  // Top-down anatomy: brows frame the face, then eyes, cheeks, lips.
  // Any label outside this vocabulary keeps its original index so curated
  // outliers (e.g. "Finish") still render in document order.
  static int _anatomyRank(String label) {
    switch (label.trim().toLowerCase()) {
      case 'brows':
        return 0;
      case 'eyes':
        return 1;
      case 'cheeks':
        return 2;
      case 'lips':
        return 3;
      default:
        return 99;
    }
  }

  @override
  Widget build(BuildContext context) {
    if (applicationSteps.isEmpty) {
      return const SizedBox.shrink();
    }
    final indices = List.generate(applicationSteps.length, (i) => i)
      ..sort((a, b) {
        final ra = _anatomyRank(applicationSteps[a].label);
        final rb = _anatomyRank(applicationSteps[b].label);
        if (ra != rb) return ra.compareTo(rb);
        return a.compareTo(b);
      });
    final rows = <Widget>[];
    for (var i = 0; i < indices.length; i++) {
      if (i > 0) rows.add(const SizedBox(height: AppSpace.sm));
      final row = applicationSteps[indices[i]];
      rows.add(
        _FocusRow(icon: row.icon, label: row.label, detail: row.instruction),
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const _SectionLabel('How to Wear It'),
        const SizedBox(height: AppSpace.md),
        ...rows,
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

  IconData _anatomyIcon(String label, IconData fallback) {
    // Wardrobe / Gallery / onboarding all share this screen; keep the
    // anatomy icons literal to the face area rather than abstract slugs.
    // Label values come from curated JSON (typically Lips/Eyes/Cheeks/Brows).
    switch (label.trim().toLowerCase()) {
      case 'lips':
        return Symbols.lips_rounded;
      case 'eyes':
        return Icons.remove_red_eye_rounded;
      case 'cheeks':
        // Material Symbols doesn't expose a dedicated "chin" glyph; the
        // closest lower-face cue in the set is a face variant icon.
        return Symbols.face_6_rounded;
      case 'brows':
        // No dedicated brow icon in Material; brush reads as "groom/shape".
        return Icons.brush_rounded;
      default:
        return fallback;
    }
  }

  @override
  Widget build(BuildContext context) {
    final resolvedIcon = _anatomyIcon(label, icon);
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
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
          child: Icon(resolvedIcon, color: Colors.white, size: 18),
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
                    fontSize: 14.5,
                    fontWeight: FontWeight.w500,
                    height: 1.35,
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

/// Maps Sephora's raw `category_tag` (sync_sephora.py SHOPPING_LIST
/// keys) to the four anatomy buckets the panel renders. Source of
/// truth is `ANATOMY_TO_CATEGORIES` in
/// `tools/archetypes/palette_sample.py`; this Dart copy is the
/// inverted lookup. Keep them in sync when adding new tags.
const Map<String, String> _kCategoryToAnatomy = {
  // Lips
  'red_lipstick': 'Lips',
  'nude_lipstick': 'Lips',
  'dark_lipstick': 'Lips',
  'blurred_lip': 'Lips',
  'lip_tint': 'Lips',
  'lip_oil': 'Lips',
  'nude_gloss': 'Lips',
  'pink_gloss': 'Lips',
  'tinted_balm': 'Lips',
  'lip_liner': 'Lips',
  'nude_lip_liner': 'Lips',
  // Eyes
  'brown_eyeshadow': 'Eyes',
  'dark_shadow': 'Eyes',
  'smokey_eye_shadow': 'Eyes',
  'glitter_shadow': 'Eyes',
  'black_liner': 'Eyes',
  'liquid_liner': 'Eyes',
  'eyeliner_black': 'Eyes',
  'mascara': 'Eyes',
  'mascara_volume': 'Eyes',
  'false_lashes': 'Eyes',
  // Cheeks
  'berry_blush': 'Cheeks',
  'pastel_pink_blush': 'Cheeks',
  'cream_blush': 'Cheeks',
  'highlighter': 'Cheeks',
  'face_gloss': 'Cheeks',
  'bronzer': 'Cheeks',
  'contour_stick': 'Cheeks',
  'cool_contour': 'Cheeks',
  // Brows
  'brow_gel': 'Brows',
  'brow_pencil': 'Brows',
  'brow_pomade': 'Brows',
  'brow_powder': 'Brows',
  'tinted_brow_gel': 'Brows',
};

/// Top-down anatomy order — drives both the Palette row and the four
/// Shop sub-sections so all visual ordering reads "forehead → mouth".
const List<String> _kAnatomyOrder = ['Brows', 'Eyes', 'Cheeks', 'Lips'];

/// §3 — Shop the Vibe. Real Sephora products, grouped by anatomy so
/// the section reads as four ordered sub-sections (Brows → Eyes →
/// Cheeks → Lips) instead of a shuffled pile. Each sub-section starts
/// with a "Best match" spotlight card built from the ΔE-matched
/// product on `look.palette[i]`, followed by 2-col rows of product_finder
/// recommendations filtered to the same anatomy.
///
/// Palette dots tap-scroll into these sub-sections via [anatomyAnchors];
/// each anatomy's header carries its anchor's GlobalKey.
///
/// Product rendering is deliberately decoupled from Gemini image
/// completion. While the after-photo is still generating, this section
/// asks `/api/products?template_id=…` for real Sephora products and
/// never shows the local mock-pick cards in that waiting state.
class _ShopSection extends StatefulWidget {
  final LookBundle look;
  final Map<String, GlobalKey>? anatomyAnchors;
  const _ShopSection({required this.look, this.anatomyAnchors});

  @override
  State<_ShopSection> createState() => _ShopSectionState();
}

class _ShopSectionState extends State<_ShopSection> {
  List<ProductRecommendation>? _remote;
  bool _loading = true;
  bool _fetchStarted = false;

  @override
  void didUpdateWidget(covariant _ShopSection oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.look.id == widget.look.id) return;
    _remote = null;
    _loading = true;
    _fetchStarted = false;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _resolveProducts();
    });
  }

  @override
  void initState() {
    super.initState();
    // Kick off the fetch after the first frame so we can read the
    // GenerationsScope (InheritedNotifier needs a built context).
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _resolveProducts();
    });
  }

  Future<void> _resolveProducts() async {
    if (_fetchStarted) return;
    _fetchStarted = true;
    final store = GenerationsScope.of(context);
    if (_adoptLiveRecommendations(store)) {
      return;
    }
    // Tier 2: ask the backend for this template's products.
    setState(() => _loading = true);
    final fetched = await store.fetchProductsForTemplate(widget.look.id);
    if (!mounted) return;
    setState(() {
      _loading = false;
      _remote = fetched.isEmpty ? null : fetched;
    });
  }

  bool _adoptLiveRecommendations(GenerationsStore store) {
    final job = store.current;
    // Live job for THIS look completed → reuse its picks. This can
    // arrive after the first build while Gemini is still generating,
    // so build() also calls this path when the store notifies.
    if (job == null ||
        !job.isComplete ||
        job.templateId != widget.look.id ||
        job.recommendations.isEmpty) {
      return false;
    }
    final current = _remote;
    if (current == job.recommendations) return true;
    setState(() => _remote = job.recommendations);
    return true;
  }

  @override
  Widget build(BuildContext context) {
    final store = GenerationsScope.of(context);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _adoptLiveRecommendations(store);
    });
    final remote = _remote;
    final hasRemote = remote != null && remote.isNotEmpty;
    final waitingOnThisGeneration = _isWaitingOnThisGeneration(store);
    final picks = widget.look.picks;
    if (!hasRemote && picks.isEmpty && !_loading && !waitingOnThisGeneration) {
      return const SizedBox.shrink();
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const _SectionLabel('Shop the Vibe'),
        const SizedBox(height: AppSpace.md),
        if (hasRemote)
          _GroupedShop(
            look: widget.look,
            items: remote,
            anatomyAnchors: widget.anatomyAnchors,
          )
        else if (_loading || waitingOnThisGeneration)
          const _ShopSkeleton()
        else
          _MockPicksRow(picks: picks),
      ],
    );
  }

  bool _isWaitingOnThisGeneration(GenerationsStore store) {
    final job = store.current;
    return job != null &&
        job.templateId == widget.look.id &&
        !job.isComplete &&
        !job.isFailed;
  }
}

/// Anatomy-grouped Shop the Vibe layout. Iterates Brows → Eyes →
/// Cheeks → Lips; each non-empty anatomy renders:
///   1. Sub-header with the anchor key from [anatomyAnchors] attached
///      (palette dot taps scroll the header to the top of the panel).
///   2. "Best match" spotlight card if the look's palette swatch for
///      this anatomy carries Sephora attribution (brand + shade_name
///      + purchase_link from the ΔE pipeline).
///   3. Up to 3 regular product cards in a 2-col grid, filtered to
///      recommendations whose category_tag maps to this anatomy.
/// De-dupes by product id so the Best match isn't shown twice when
/// product_finder happens to return the same product.
class _GroupedShop extends StatelessWidget {
  final LookBundle look;
  final List<ProductRecommendation> items;
  final Map<String, GlobalKey>? anatomyAnchors;
  const _GroupedShop({
    required this.look,
    required this.items,
    this.anatomyAnchors,
  });

  static const int _kMaxPerAnatomy = 3;

  @override
  Widget build(BuildContext context) {
    // Index palette by anatomy name once.
    final paletteByAnatomy = <String, PaletteSwatch>{
      for (final s in look.palette) s.name: s,
    };

    final groups = <Widget>[];
    for (final anatomy in _kAnatomyOrder) {
      final swatch = paletteByAnatomy[anatomy];
      final hasBestMatch =
          swatch != null &&
          swatch.brand != null && swatch.brand!.isNotEmpty &&
          swatch.shadeName != null && swatch.shadeName!.isNotEmpty;

      // Filter recommendations to this anatomy and dedupe against
      // the Best match's product (Sephora product id encoded in the
      // skuId path of the purchase_link, but we have no client-side
      // SKU index — dedupe on shade name match as a heuristic, since
      // the Best match's shade name is also Sephora's variationValue).
      final filtered = items
          .where((r) => _kCategoryToAnatomy[r.categoryTag ?? ''] == anatomy)
          .where((r) => !(hasBestMatch && _looksLikeBestMatch(r, swatch)))
          .take(_kMaxPerAnatomy)
          .toList();

      if (!hasBestMatch && filtered.isEmpty) continue;

      if (groups.isNotEmpty) {
        groups.add(const SizedBox(height: AppSpace.lg));
      }
      groups.add(_AnatomyGroup(
        anatomy: anatomy,
        anchorKey: anatomyAnchors?[anatomy],
        bestMatch: hasBestMatch ? swatch : null,
        items: filtered,
      ));
    }

    if (groups.isEmpty) {
      // Remote returned products but none mapped to any anatomy (all
      // had null / unknown category_tag). Fall back to the flat grid
      // so the user still sees something.
      return _FlatProductGrid(items: items);
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: groups,
    );
  }

  /// True when a recommendation looks like the same product as the
  /// Best-match swatch. We don't have the SKU on the swatch, so this
  /// is a soft match — compares the shade name appearing as a
  /// substring of the recommendation's name (Sephora's product names
  /// almost always include the shade name when it's a single-shade
  /// row, and our shade_name is the canonical Sephora variationValue).
  static bool _looksLikeBestMatch(ProductRecommendation r, PaletteSwatch s) {
    final shade = s.shadeName;
    if (shade == null || shade.isEmpty) return false;
    return r.name.toLowerCase().contains(shade.toLowerCase());
  }
}

/// One anatomy sub-section. The [anchorKey] (when supplied) is
/// attached to the header so palette dot taps can
/// `Scrollable.ensureVisible` it.
class _AnatomyGroup extends StatelessWidget {
  final String anatomy;
  final GlobalKey? anchorKey;
  final PaletteSwatch? bestMatch;
  final List<ProductRecommendation> items;

  const _AnatomyGroup({
    required this.anatomy,
    this.anchorKey,
    this.bestMatch,
    required this.items,
  });

  @override
  Widget build(BuildContext context) {
    return Column(
      key: anchorKey,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          anatomy.toUpperCase(),
          style: GoogleFonts.urbanist(
            fontSize: 11,
            fontWeight: FontWeight.w700,
            letterSpacing: 2.4,
            color: Colors.white.withValues(alpha: 0.92),
          ),
        ),
        const SizedBox(height: AppSpace.sm),
        if (bestMatch != null) ...[
          _BestMatchCard(swatch: bestMatch!),
          if (items.isNotEmpty) const SizedBox(height: AppSpace.sm),
        ],
        if (items.isNotEmpty) _FlatProductGrid(items: items),
      ],
    );
  }
}

/// Plain 2-column grid (no anatomy grouping). Used inside each
/// _AnatomyGroup and as the catch-all fallback when no remote
/// recommendation carries a category_tag.
class _FlatProductGrid extends StatelessWidget {
  final List<ProductRecommendation> items;
  const _FlatProductGrid({required this.items});

  @override
  Widget build(BuildContext context) {
    final rows = <Widget>[];
    for (var i = 0; i < items.length; i += 2) {
      if (i > 0) rows.add(const SizedBox(height: AppSpace.sm));
      final left = items[i];
      final right = (i + 1 < items.length) ? items[i + 1] : null;
      rows.add(
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(child: _RemoteProductCard(item: left)),
            const SizedBox(width: AppSpace.sm),
            Expanded(
              child: right == null
                  ? const SizedBox.shrink()
                  : _RemoteProductCard(item: right),
            ),
          ],
        ),
      );
    }
    return Column(children: rows);
  }
}

/// Horizontal spotlight card for the ΔE-matched product. Renders the
/// color swatch on the left + brand / shade name / "Best match" badge
/// on the right. Visually distinct from [_RemoteProductCard] so it
/// reads as the "spotlight pick" of its anatomy. Tap launches Sephora.
class _BestMatchCard extends StatelessWidget {
  final PaletteSwatch swatch;
  const _BestMatchCard({required this.swatch});

  // Same gold rim as PaletteDot — the visual through-line tying the
  // color story (palette) to the buyable product (Shop).
  static const Color _gold = Color(0xFFD4AF37);

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: () {
        final link = swatch.purchaseLink;
        if (link == null || link.isEmpty) return;
        launchUrl(Uri.parse(link), mode: LaunchMode.externalApplication);
      },
      child: Container(
        padding: const EdgeInsets.all(AppSpace.sm),
        decoration: BoxDecoration(
          color: Colors.white.withValues(alpha: 0.14),
          borderRadius: BorderRadius.circular(AppRadius.sm),
          border: Border.all(color: _gold.withValues(alpha: 0.7), width: 1.0),
        ),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.center,
          children: [
            Container(
              width: 48,
              height: 48,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: swatch.color,
                border: Border.all(color: _gold, width: 1),
              ),
            ),
            const SizedBox(width: AppSpace.md),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Row(
                    children: [
                      Text(
                        'BEST MATCH',
                        style: GoogleFonts.urbanist(
                          fontSize: 9,
                          fontWeight: FontWeight.w700,
                          letterSpacing: 1.4,
                          color: _gold,
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 2),
                  if (swatch.brand != null && swatch.brand!.isNotEmpty)
                    Text(
                      swatch.brand!.toUpperCase(),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: GoogleFonts.urbanist(
                        fontSize: 10,
                        fontWeight: FontWeight.w600,
                        letterSpacing: 1.4,
                        color: Colors.white.withValues(alpha: 0.72),
                      ),
                    ),
                  const SizedBox(height: 1),
                  if (swatch.shadeName != null && swatch.shadeName!.isNotEmpty)
                    Text(
                      swatch.shadeName!,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: GoogleFonts.urbanist(
                        fontSize: 14,
                        fontWeight: FontWeight.w600,
                        height: 1.15,
                        color: Colors.white,
                      ),
                    ),
                ],
              ),
            ),
            const SizedBox(width: AppSpace.sm),
            Icon(
              Icons.chevron_right_rounded,
              color: Colors.white.withValues(alpha: 0.72),
              size: 22,
            ),
          ],
        ),
      ),
    );
  }
}

/// Real-product card on the frosted dark panel: product photo on
/// white tile (so the photo doesn't fight the dark backdrop) + brand
/// + name. Whole card opens the Sephora purchase link.
/// `Image.network` frameBuilder that fades a freshly-decoded frame in
/// over 220ms instead of letting it pop. Synchronous frames (already
/// in the LRU cache) bypass the animation. Pairs with
/// `gaplessPlayback: true` so re-displays (URL unchanged) keep the
/// previous bitmap on screen during reload — fixes the white-flash
/// when the product strip scrolls back into view inside the bottom
/// panel after the LRU cache evicts the bitmap.
Widget _fadeInProductFrame(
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

class _RemoteProductCard extends StatelessWidget {
  final ProductRecommendation item;
  const _RemoteProductCard({required this.item});

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: () {
        final link = item.purchaseLink;
        if (link == null || link.isEmpty) return;
        launchUrl(Uri.parse(link), mode: LaunchMode.externalApplication);
      },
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
                    if (item.imageUrl != null && item.imageUrl!.isNotEmpty)
                      Image.network(
                        item.imageUrl!,
                        fit: BoxFit.contain,
                        gaplessPlayback: true,
                        frameBuilder: _fadeInProductFrame,
                        errorBuilder: (_, _, _) => const SizedBox.expand(),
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
                style: GoogleFonts.urbanist(
                  fontSize: 9.5,
                  fontWeight: FontWeight.w600,
                  letterSpacing: 1.4,
                  color: Colors.white.withValues(alpha: 0.68),
                ),
              ),
            const SizedBox(height: 2),
            Text(
              item.name,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: GoogleFonts.urbanist(
                fontSize: 13,
                fontWeight: FontWeight.w600,
                height: 1.15,
                color: Colors.white,
              ),
            ),
            if (item.purchaseLink != null && item.purchaseLink!.isNotEmpty) ...[
              const SizedBox(height: AppSpace.xs),
              Text(
                'Shop →',
                style: GoogleFonts.urbanist(
                  fontSize: 11,
                  fontWeight: FontWeight.w700,
                  color: brand.accentHi,
                  letterSpacing: 0.4,
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

/// Tier-3 fallback: render the old accent-circle mock picks at 4-up.
/// Kept for offline / pre-product-sync states; reads as "preview"
/// (no photos, no Shop link, just colour swatches + names).
class _MockPicksRow extends StatelessWidget {
  final List<ProductPick> picks;
  const _MockPicksRow({required this.picks});

  @override
  Widget build(BuildContext context) {
    if (picks.isEmpty) return const SizedBox.shrink();
    final cards = <Widget>[];
    for (var i = 0; i < picks.length; i++) {
      final p = picks[i];
      if (i > 0) cards.add(const SizedBox(width: AppSpace.sm));
      cards.add(
        Expanded(
          child: _MockPickCard(brand: p.brand, name: p.name, accent: p.accent),
        ),
      );
    }
    return Row(children: cards);
  }
}

class _MockPickCard extends StatelessWidget {
  final String brand;
  final String name;
  final Color accent;
  const _MockPickCard({
    required this.brand,
    required this.name,
    required this.accent,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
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
          const SizedBox(height: AppSpace.sm),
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
    );
  }
}

/// Skeleton placeholder while the API fetch is in flight. Two empty
/// translucent tiles so the section reserves space and doesn't pop in.
class _ShopSkeleton extends StatelessWidget {
  const _ShopSkeleton();

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        Expanded(child: _skeletonTile()),
        const SizedBox(width: AppSpace.sm),
        Expanded(child: _skeletonTile()),
      ],
    );
  }

  Widget _skeletonTile() {
    return AspectRatio(
      aspectRatio: 0.78,
      child: Container(
        decoration: BoxDecoration(
          color: Colors.white.withValues(alpha: 0.08),
          borderRadius: BorderRadius.circular(AppRadius.sm),
        ),
      ),
    );
  }
}
