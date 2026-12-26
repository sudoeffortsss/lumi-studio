import 'dart:async';
import 'dart:io';

import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;

import '../../l10n/app_localizations.dart';
import 'package:flutter_cache_manager/flutter_cache_manager.dart';
import 'package:share_plus/share_plus.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import '../data/look_bundle_repository.dart';
import '../models/generation_item.dart';
import '../models/generation_job.dart';
import '../models/look_bundle.dart';
import '../services/watermark.dart';
import '../state/entitlement_store.dart';
import '../state/generations_store.dart';
import '../state/profile_store.dart';
import '../ui/lumi_top_banner.dart';
import '../ui/result_feedback_capsule.dart';
import '../ui/credit_pack_floating_window.dart';
import '../ui/shell_route.dart';
import '../ui/glass_chip.dart';
import '../ui/image_pin_pool.dart';
import '../ui/pinned_image.dart';
import '../ui/tokens.dart';
import 'main_shell.dart';
import 'paywall_screen.dart';
import 'try_on_selfie_screen.dart';
import 'full_look/look_panel.dart';
import 'full_look/photos.dart';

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

  /// Re-entry guard for [_share]. Rapid taps on the Share chip used
  /// to fire concurrent `Share.shareXFiles` calls — iOS rejects the
  /// second one with "another view controller is already presented",
  /// the catch block fires, and the user sees a phantom "Share failed
  /// — try again" toast under the actual share sheet from the first
  /// successful call. Guard turns rapid taps into silent no-ops.
  bool _sharing = false;

  /// Re-entry guard for [_toggleFavorite]. Rapid taps on the Save
  /// chip otherwise queue concurrent /favorite POSTs; the second
  /// response races the optimistic UI and corrupts local state.
  bool _togglingFavorite = false;

  /// Cached signed URL for the user's original selfie, fetched once
  /// per session from `user_uploads/<storage_path>`. Null while the
  /// path is unknown or the fetch is in flight; on failure we leave
  /// it null and `BeforePhoto` shows a neutral fallback rather than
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
  /// (historical) photo. Failed loads stick because we feed the package
  /// a stable cacheKey (see [stableImageCacheKey]) so signed-URL token
  /// rotation no longer flashes the photo — but that same stability
  /// means a transient first-load failure would also stick forever
  /// without an explicit retry signal. Each `errorWidget` posts a
  /// retry through the matching `_on*LoadFailed` hook below; the hook
  /// bumps this counter, which folds into the widget's `retryEpoch`,
  /// which folds into the cacheKey — so the package re-fetches.
  /// Capped at 1 retry so a genuinely-broken URL can't ping-pong
  /// forever. Mirrors the pattern in `_IdentityBlockState`
  /// (profile_screen.dart) and the thumb widgets on Home / Wardrobe.
  static const int _maxImageRetries = 1;
  int _beforeRetryCount = 0;
  int _heroRetryCount = 0;
  int _histRetryCount = 0;

  /// Tracks which failed-job we've already routed to the paywall, so
  /// a single 402 from /api/generate doesn't push the paywall on
  /// every InheritedNotifier rebuild. Keyed by job.startedAt because
  /// jobs don't carry a stable id field.
  DateTime? _paywallPushedForJobAt;

  /// The live generation job **iff it belongs to the look on screen** —
  /// the one guarded handle every reader on this screen should use.
  ///
  /// `GenerationsStore.current` is a deliberately-persistent singleton: it
  /// survives navigation and is NOT nulled on dismiss (see
  /// [GenerationsStore.dismiss]). So after the user generates + favorites
  /// look A, `current` keeps pointing at A's job even while they browse
  /// look B. Every read of the live job must therefore be gated by
  /// `templateId == widget.look.id` (the 1:1 stable key post-2026-04-27 —
  /// archetype binding is now γ many-to-one, so multiple looks under one
  /// archetype would have collided on the old archetypeId comparison), or
  /// A's state leaks onto B's chrome (e.g. the 2026-06-06 favorite-heart
  /// contamination, where the one ungated read painted A's "saved" heart
  /// on B). Baking the guard into this single accessor means callers
  /// literally cannot read a foreign job's fields — the only handle they
  /// get back is this-look-or-null. Returns null when the current job is
  /// for a different look, when there's no job, or during the boot frame.
  GenerationJob? get _jobForThisLook {
    final job = GenerationsScope.of(context).current;
    return (job != null && job.templateId == widget.look.id) ? job : null;
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // Historical entry already has the original-selfie signed URL
    // resolved server-side in `/api/generations`; no re-sign needed
    // here. Just keep `_beforeUrl` synced to it so `BeforePhoto`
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

    // Live / fresh path — resolve the BEFORE-photo selfie source.
    // `_jobForThisLook` is null unless there's a live job for THIS look.
    final job = _jobForThisLook;

    // BEFORE-photo selfie path. Two cases, never crossed:
    //   - Live job for THIS look → the job's OWN selfie, full stop.
    //     We must NOT fall back to the onboarding selfie here: during a
    //     fresh-capture upload `storagePath` is null for a few seconds,
    //     and a returning user's `onboardingSelfiePath` is their FIRST
    //     look's selfie — so the fallback surfaced look-one's face under
    //     Compare while look-two was still generating (2026-06-06 bug).
    //     When the job carries an on-device file (fresh-capture path),
    //     `BeforePhoto` renders it directly and we skip the signed-URL
    //     round-trip entirely — so `selfiePath` is left null here.
    //   - No live job (browse mode: Today's Edit / Gallery preview) →
    //     the onboarding selfie is the only sensible BEFORE reference
    //     for a look the user is previewing but hasn't tried.
    final String? selfiePath;
    if (job != null) {
      selfiePath = job.localImagePath != null ? null : job.storagePath;
    } else {
      selfiePath = ProfileScope.of(context).profile.onboardingSelfiePath;
    }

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
    if (job != null &&
        job.isFailed &&
        job.paywallReason != null &&
        _paywallPushedForJobAt != job.startedAt) {
      _paywallPushedForJobAt = job.startedAt;
      final entitlement = EntitlementScope.of(context);
      final reason = EntitlementReason.fromString(job.paywallReason);
      final period = entitlement.subscriptionPeriod;

      if ((reason == EntitlementReason.dailyCapHit ||
              reason == EntitlementReason.periodCapHit) &&
          entitlement.creditBalance == 0) {
        // V1.0.1: PAYG floating window for any cap-hit on subscriber
        // (any tier). The window's show() falls back to the legacy
        // snackbar / upgrade-ladder paywall flow when the credit pack
        // Offering isn't loaded yet (Apple IAP review pending), so
        // this single branch handles both PAYG-on and dormant states.
        //
        // Race-condition guard 2026-05-18: also require
        // `creditBalance == 0`. After a successful PAYG purchase
        // `_creditBalance` is updated locally before the success
        // returns, but the server-derived `reason` field stays
        // capHit until the next /api/entitlement call. Without this
        // guard, a user who just bought credits and quickly taps
        // another template gets the PAYG popup re-spawned. With
        // creditBalance > 0 we trust the credits and let them
        // proceed — /api/generate consumes a credit.
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (!mounted) return;
          CreditPackFloatingWindow.show(context, reason: reason);
        });
      } else if (reason.shouldShowPaywallFor(period)) {
        WidgetsBinding.instance.addPostFrameCallback((_) async {
          if (!mounted) return;
          // Divergence-aware pre-paywall check (added 2026-05-14).
          // The job carries paywallReason from the backend's 402,
          // but the backend's state may be stale if the RENEWAL
          // webhook was dropped — RC SDK could still know the user
          // is pro. confirmShouldShowPaywall forces a backend sync
          // when there's a divergence; if backend then agrees user
          // is pro, retry the generation rather than paywalling a
          // paying customer.
          final stillPaywall = await entitlement.confirmShouldShowPaywall();
          if (!mounted) return;
          if (!stillPaywall) {
            // Sync revealed the user is actually pro. Retry the
            // generation against the same uploaded selfie path.
            _retryGeneration();
            return;
          }
          // PAYG-first trial wall (2026-07-08) — mirrors the TryOn
          // precheck site. Trial-exhausted free users see the
          // credit-pack window (Small preselected, plans link inside)
          // instead of the subscription paywall. On purchase, retry
          // the failed generation against the same uploaded selfie —
          // same continuation the divergence path uses above.
          if (reason == EntitlementReason.trialExhausted) {
            // The feedback survey is NOT offered on this wall (decided
            // 2026-07-19). It is no longer a pay-alternative —
            // it lives permanently on Home + Settings, plus the one-time
            // automatic prompt below. Straight to the PAYG window.
            final unblocked =
                await CreditPackFloatingWindow.showForTrialExhausted(context);
            if (!mounted) return;
            if (unblocked) _retryGeneration();
            return;
          }
          // Only override the headline for upgrade-ladder cases.
          String? headline;
          if (reason == EntitlementReason.periodCapHit) {
            final l10n = AppLocalizations.of(context)!;
            if (period == SubscriptionPeriod.weekly) {
              headline = l10n.capUpgradePromptWeekly;
            } else if (period == SubscriptionPeriod.monthly) {
              headline = l10n.capUpgradePromptMonthly;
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

    // The one-time first-survey prompt is NOT shown here any more — it
    // moved to the full-screen re-engagement wall on Home (see
    // [ReengagementWall] + HomeScreen). Only the B-line result-page quick-
    // feedback capsule (no reward) still lives on this screen, below.

    if (selfiePath == null || selfiePath.isEmpty) return;
    if (selfiePath == _signedForPath) return;
    _signedForPath = selfiePath;
    _fetchBeforeUrl(selfiePath);
  }

  Future<void> _fetchBeforeUrl(String path) async {
    // Bounded transient-retry: a dropped/timed-out sign call would
    // leave the BEFORE photo blank in Compare for the whole session
    // (_signedForPath has already been latched by the caller, so no
    // organic re-sign follows). Retry only network blips — 3 tries
    // total with short backoff; StorageException/4xx fall through
    // immediately since they won't fix themselves.
    for (var attempt = 0; attempt < 3; attempt++) {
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
        return;
      } on TimeoutException catch (e) {
        if (attempt == 2) {
          debugPrint('Before signed-url failed for $path: $e');
          return;
        }
      } on SocketException catch (e) {
        if (attempt == 2) {
          debugPrint('Before signed-url failed for $path: $e');
          return;
        }
      } on http.ClientException catch (e) {
        if (attempt == 2) {
          debugPrint('Before signed-url failed for $path: $e');
          return;
        }
      } catch (e) {
        // Non-transient (StorageException / auth / 4xx): no point
        // retrying — log once and leave _beforeUrl null so
        // BeforePhoto renders a neutral placeholder.
        debugPrint('Before signed-url failed for $path: $e');
        return;
      }
      // Transient failure with retries left → short backoff, then loop.
      await Future<void>.delayed(Duration(milliseconds: 300 * (attempt + 1)));
      if (!mounted || _signedForPath != path) return;
    }
  }

  /// Compute current AFTER + BEFORE URLs and ask the [PinnedImage]
  /// holders to keep them resident in `PaintingBinding.imageCache`,
  /// and additionally register them with [ImagePinPool] so the bitmap
  /// survives this screen popping and a few subsequent navigations.
  /// Cheap to call repeatedly: each pin diffs the URL against its
  /// current pin and only re-attaches a listener when the URL
  /// actually changes; the pool LRU-bumps the entry on re-pin.
  ///
  /// `cacheKey` must match the one fed to the rendering
  /// [CachedNetworkImage] (see [stableImageCacheKey]) — otherwise
  /// the pin lives under a different cache entry than the painted
  /// bitmap and doesn't protect it from LRU eviction. retryEpoch is
  /// fixed at 0 here: the pin tracks the steady-state cache entry, not
  /// transient retry rotations.
  void _refreshPins() {
    final histItem = widget.historicalItem;
    final job = _jobForThisLook;
    final String? afterUrl = histItem != null
        ? histItem.imageUrl
        : ((job != null && job.isComplete) ? job.signedUrl : null);
    final String? beforeUrl = histItem?.originalImageUrl ?? _beforeUrl;
    final String? afterKey = afterUrl == null
        ? null
        : stableImageCacheKey(afterUrl, 0);
    final String? beforeKey = beforeUrl == null
        ? null
        : stableImageCacheKey(beforeUrl, 0);
    // Pin the EXACT resized entry these surfaces paint. The hero / BEFORE
    // CachedNetworkImages decode at `memCacheHeight: fullBleedDecodeCap`,
    // so the pin must too — otherwise it holds the full-size entry while
    // the painted (resized) one stays unpinned and gets evicted under
    // memory pressure (the heavy in-app Sephora browser), flashing on the
    // next Compare toggle / return.
    final int cap = fullBleedDecodeCap(context);
    _afterPin.pin(afterUrl, cacheKey: afterKey, memCacheHeight: cap);
    _beforePin.pin(beforeUrl, cacheKey: beforeKey, memCacheHeight: cap);
    if (afterUrl != null) {
      ImagePinPool.instance.pin(
        afterUrl,
        cacheKey: afterKey,
        memCacheHeight: cap,
      );
    }
    if (beforeUrl != null) {
      ImagePinPool.instance.pin(
        beforeUrl,
        cacheKey: beforeKey,
        memCacheHeight: cap,
      );
    }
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

  /// errorBuilder hook for `BeforePhoto`. Two source paths:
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
    setState(() => _beforeRetryCount++);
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

  /// errorBuilder hook for `HistoricalHeroPhoto` (AFTER photo when
  /// entered from Wardrobe). Bumps `_histRetryCount`, which folds into
  /// the widget's `retryEpoch` and rotates its [stableImageCacheKey]
  /// salt → [CachedNetworkImage] re-fetches. Also kicks a history
  /// refresh so the URL itself gets a fresh JWT (handles the case
  /// where the cached URL really did expire).
  void _onHistLoadFailed() {
    if (_histRetryCount >= _maxImageRetries) return;
    if (!mounted) return;
    setState(() => _histRetryCount++);
    debugPrint(
      '[FullLook] historical AFTER photo load failed — retry '
      '$_histRetryCount',
    );
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      GenerationsScope.of(context).loadHistory();
    });
  }

  /// errorBuilder hook for `HeroPhoto` (AFTER photo on the live
  /// fresh-flow job). The job's `signedUrl` was minted once by
  /// `/api/generate`; if it goes negative-cached we can't re-mint
  /// from `/api/generate` (would re-run Gemini), but the same row
  /// also lives in `/api/generations` history. So we bump
  /// `_heroRetryCount` (rotates the widget's [stableImageCacheKey]
  /// salt so [CachedNetworkImage] re-fetches), then refresh history
  /// + copy the freshly-signed URL from `_history[generationId]`
  /// onto the live job so the underlying URL is also fresh.
  void _onHeroLoadFailed() {
    if (_heroRetryCount >= _maxImageRetries) return;
    if (!mounted) return;
    setState(() => _heroRetryCount++);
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

  /// Tapped from the failed-job error placeholder in [HeroPhoto].
  /// Re-fires `/api/generate` against the same template + the user's
  /// already-uploaded selfie path. No new selfie upload needed —
  /// `startGenerationFromPath` reuses `users_uploads/<path>` directly.
  ///
  /// Pre-conditions enforced upstream (in [HeroPhoto]'s build):
  ///   - failure must NOT carry a paywallReason (those are routed to
  ///     paywall/snackbar by didChangeDependencies, retry would
  ///     guarantee another 402)
  ///   - job must have a non-empty storagePath (upload completed,
  ///     so the path is reusable; if upload itself failed there's
  ///     no path to reuse and the user must retake)
  ///
  /// Defense-in-depth: re-check the live job here too in case the
  /// store's `_current` flipped between the `HeroPhoto` build and
  /// this tap (e.g. another tab pushed a new generation).
  void _retryGeneration() {
    if (!mounted) return;
    final store = GenerationsScope.of(context);
    // Guarded handle: if `current` flipped to a *different* look between
    // the HeroPhoto build and this tap, this is null and we abort rather
    // than retry a foreign look's job.
    final failedJob = _jobForThisLook;
    if (failedJob == null || !failedJob.isFailed) return;
    if (failedJob.paywallReason != null) return;
    final selfiePath = failedJob.storagePath;
    if (selfiePath == null || selfiePath.isEmpty) return;
    debugPrint(
      '[FullLook] retrying generation · templateId=${failedJob.templateId} '
      '· selfiePath=$selfiePath',
    );
    // Reset hero-load retry counter — the new job's signedUrl will be
    // a fresh artifact, any prior URL-decoding failures don't apply.
    _heroRetryCount = 0;
    store.startGenerationFromPath(
      templateId: failedJob.templateId,
      archetypeId: failedJob.archetypeId,
      userImagePath: selfiePath,
    );
  }

  Future<void> _toggleFavorite() async {
    if (_togglingFavorite) return;
    _togglingFavorite = true;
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
      LumiNotifications.show(
        context,
        AppLocalizations.of(context)!.fullLookSaveFailed,
        icon: Icons.error_outline_rounded,
        tone: LumiCapsuleTone.error,
      );
    } finally {
      _togglingFavorite = false;
    }
  }

  /// Resolves the after-makeup image via [DefaultCacheManager] (same
  /// disk cache family as [CachedNetworkImage]) so a tap reuses bytes
  /// already fetched for display instead of a redundant full download.
  Future<void> _share(String url, String lookTitle) async {
    // Debounce rapid taps. Without this, a second tap fires a new
    // Share.shareXFiles while the first sheet is still being
    // presented — iOS throws, the catch surfaces a misleading "Share
    // failed" toast even though the first share sheet is actually
    // up and working. Guard releases in the finally so the chip is
    // usable again after the sheet dismisses.
    if (_sharing) return;
    _sharing = true;
    try {
      final file = await DefaultCacheManager().getSingleFile(url);
      // Stamp the Lumi wordmark before the image leaves the app, so the
      // shared (or saved-to-Photos) copy carries the brand — the
      // distribution hook. The in-app image and the disk cache are
      // left untouched; only this exported temp copy is watermarked.
      final sharePath = await watermarkedShareFile(await file.readAsBytes());
      if (!mounted) return;
      await Share.shareXFiles(
        [XFile(sharePath)],
        text: AppLocalizations.of(context)!.fullLookShareTitle(lookTitle),
        sharePositionOrigin: _sharePositionOrigin(),
      );
    } catch (e) {
      debugPrint('share failed: $e');
      if (!mounted) return;
      LumiNotifications.show(
        context,
        AppLocalizations.of(context)!.fullLookShareFailed,
        icon: Icons.error_outline_rounded,
        tone: LumiCapsuleTone.error,
      );
    } finally {
      _sharing = false;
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
        ShellRoute(builder: (_) => const MainShell(initialTab: 1)),
        (_) => false,
      );
    } else {
      Navigator.of(context).popUntil((r) => r.isFirst);
    }
  }

  /// Gallery / Wardrobe history use a normal [Navigator.pop]. After a
  /// rare race (Next on TryOnSelfie + immediate edge-swipe), the stack
  /// can land in a state where [Navigator.canPop] is false while the
  /// screen is still visible — [maybePop] silently no-ops. Recover by
  /// hard-resetting to [MainShell] (same escape path as `_goHome`
  /// without the Gallery initial tab).
  void _popBackFromLook() {
    final nav = Navigator.of(context);
    if (nav.canPop()) {
      nav.pop();
      return;
    }
    debugPrint(
      '[FullLook] canPop=false — recovering with MainShell '
      '(try edge-swipe during TryOn→FullLook transition)',
    );
    nav.pushAndRemoveUntil(
      ShellRoute(builder: (_) => const MainShell()),
      (_) => false,
    );
  }

  @override
  Widget build(BuildContext context) {
    // Subscribe through ArchetypeScope-style InheritedNotifier so this
    // rebuilds whenever GenerationsStore.notifyListeners fires.
    final store = GenerationsScope.of(context);
    // `_jobForThisLook` is the guarded handle: non-null only when the live
    // GenerationsStore.current job is for the look on screen. Reading it
    // (instead of raw `store.current`) is what keeps a foreign look's job
    // from leaking onto this screen's chrome — see the accessor's doc.
    final job = _jobForThisLook;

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
    final bool canAct = liveHist != null || (job?.isComplete ?? false);
    // `job` is already this-look-or-null (see `_jobForThisLook`), so reading
    // its favorite flag can't paint a foreign look's "saved" heart here —
    // the 2026-06-06 contamination is structurally unrepresentable now.
    final bool isFavorite = liveHist?.isFavorite ?? job?.isFavorite ?? false;

    // Result-page quick-feedback capsule (pure product feedback, NO reward).
    // Auto-shows on each result the user can act on, until they dismiss it
    // once — then the persisted `resultFeedbackCapsuleDismissed` latch stops
    // the auto-show (Home stays the manual path). The one-time first-survey
    // invite no longer lives on this screen (it moved to the Home wall), so
    // there's nothing to stack against here.
    final entitlement = EntitlementScope.of(context);
    // The completed generation's DB row id, when one backs this result.
    final String? generationId = liveHist?.id ?? job?.generationId;
    // Per-result identity (matches the capsule's ValueKey): the generation id,
    // or the look id when browsing without a generation. Used to suppress the
    // capsule on a result the user has already acted on.
    final String resultKey = generationId ?? widget.look.id;
    final bool showQuickFeedback = canAct &&
        !entitlement.resultFeedbackCapsuleDismissed &&
        !entitlement.isResultFeedbackActed(resultKey);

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
                HistoricalHeroPhoto(
                  imageUrl: liveHist.imageUrl,
                  lqip: liveHist.thumbPreview,
                  fallbackAsset: widget.look.imageAsset,
                  onLoadFailed: _onHistLoadFailed,
                  retryEpoch: _histRetryCount,
                )
              else
                HeroPhoto(
                  job: job,
                  fallbackAsset: widget.look.imageAsset,
                  onLoadFailed: _onHeroLoadFailed,
                  onRetry: _retryGeneration,
                  retryEpoch: _heroRetryCount,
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
                child: BeforePhoto(
                  // Prefer the live job's on-device selfie (fresh-capture
                  // flow) so Compare is correct the instant it's tapped —
                  // even mid-upload before storagePath/_beforeUrl resolve.
                  // `job` is already this-look-or-null; only suppress it
                  // when viewing a historical entry (that selfie comes from
                  // the signed originalImageUrl below).
                  localPath: liveHist == null ? job?.localImagePath : null,
                  signedUrl: liveHist?.originalImageUrl ?? _beforeUrl,
                  onLoadFailed: _onBeforeLoadFailed,
                  retryEpoch: _beforeRetryCount,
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
              child: const Center(child: BeforeBadge()),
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

        if (widget.look.viewOnlyNote case final note? when liveHist == null)
          _ViewOnlyButton(note: note, sheetSize: _initSize),

        // Bottom sheet — slides up over the lower portion of the
        // photo. Save / Share / Compare live inside its top handle
        // row.
        BottomPanel(
          look: widget.look,
          controller: _dragController,
          minSize: _minSize,
          initSize: _initSize,
          maxSize: _maxSize,
          onTogglePeek: _togglePeeking,
          canCompare: widget.look.viewOnlyNote == null || liveHist != null,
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
                ((job != null && job.isComplete) ? job.signedUrl : null);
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
                      // 64/30 = GlassChip default + nav-bar scale.
                      // Deliberately bigger than the app-wide 44/20
                      // back-chip standard: this is the SOLE
                      // navigation affordance on the post-onboarding
                      // reveal screen and marks a celebratory moment,
                      // so it earns a page-prominent pebble.
                      size: 64,
                      iconSize: 30,
                    )
                  : GlassChip(
                      icon: Icons.arrow_back_rounded,
                      onTap: _popBackFromLook,
                      // App-wide back-chip standard: 44/20 matches the
                      // fromFreshFlow Home chip above, the try-on /
                      // onboarding-selfie / quiz / legal back chips —
                      // one size for every page-level back affordance.
                      size: 44,
                      iconSize: 20,
                      // Dark-backdrop variant — chip sits over the
                      // user's selfie/after photo, so the default 0.10
                      // cream-bg fill reads as almost-invisible. Matches
                      // the Home chip above (fromFreshFlow branch) so
                      // both top-corner pebbles tone-match against the
                      // same photo behind them.
                      fillAlpha: 0.22,
                    ),
            ),
          ),
        ),

        // Result-page quick-feedback capsule — top-center. The one-time
        // first-survey invite that used to share this slot now lives on the
        // Home re-engagement wall, so this is the only capsule here.
        if (showQuickFeedback)
          Positioned(
            top: MediaQuery.of(context).padding.top + 8,
            left: 12,
            right: 12,
            child: SafeArea(
              bottom: false,
              child: Center(
                child: ResultFeedbackCapsule(
                  // Key by the result identity so a new result mounts a fresh
                  // capsule (re-appears), while rebuilds of the same result
                  // preserve its answered/collapsed phase.
                  key: ValueKey('quick-feedback-$resultKey'),
                  templateId: widget.look.id,
                  generationId: generationId,
                  onDismissPersistent: () =>
                      entitlement.markResultFeedbackCapsuleDismissed(),
                  // Any action (👍/👎/note) persists this result as done, so
                  // re-opening it never re-shows the capsule.
                  onActed: () => entitlement.markResultFeedbackActed(resultKey),
                  // 👍 convenience-favorite only when there's something to save
                  // and it isn't already saved — never un-favorites. Sentiment
                  // itself is recorded via submitQuickFeedback inside the capsule.
                  onLike: (canAct && !isFavorite)
                      ? () {
                          _toggleFavorite();
                        }
                      : null,
                ),
              ),
            ),
          ),
      ],
    );
  }
}

/// Floating "BEFORE" pill shown over the photo while peeking.
/// Cream pill with brand.accent text — quiet, editorial, doesn't
/// compete with the photo.
/// Shown on a look that can be opened but not tried on. Says why, and takes
/// the user to the first look that can be. Sits on the photo, just above the
/// resting position of the bottom sheet.
class _ViewOnlyButton extends StatelessWidget {
  const _ViewOnlyButton({required this.note, required this.sheetSize});

  final String note;

  /// Resting height of the bottom sheet, as a fraction of the screen.
  final double sheetSize;

  @override
  Widget build(BuildContext context) {
    final target = LookBundleScope.of(context).firstTryOn;
    return Positioned(
      left: AppSpace.lg,
      right: AppSpace.lg,
      bottom: MediaQuery.sizeOf(context).height * sheetSize + AppSpace.md,
      child: Center(
        child: Material(
          color: brand.accentHi,
          borderRadius: BorderRadius.circular(AppRadius.pill),
          child: InkWell(
            borderRadius: BorderRadius.circular(AppRadius.pill),
            onTap: target == null
                ? null
                : () => TryOnSelfieScreen.open(context, templateId: target.id),
            child: Padding(
              padding: const EdgeInsets.symmetric(
                horizontal: AppSpace.lg,
                vertical: AppSpace.sm,
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Flexible(
                    child: Text(
                      note,
                      textAlign: TextAlign.center,
                      style: AppText.labelStrong().copyWith(
                        color: Colors.white,
                      ),
                    ),
                  ),
                  const SizedBox(width: AppSpace.sm),
                  const Icon(
                    Icons.arrow_forward_rounded,
                    color: Colors.white,
                    size: 20,
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
