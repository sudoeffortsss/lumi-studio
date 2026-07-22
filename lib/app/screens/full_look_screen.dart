import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'dart:ui';

import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;

import '../../l10n/app_localizations.dart';
import 'package:flutter_cache_manager/flutter_cache_manager.dart';
import 'package:material_symbols_icons/symbols.dart';
import 'package:share_plus/share_plus.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:url_launcher/url_launcher.dart';
import '../data/look_bundle_repository.dart';
import '../models/generation_item.dart';
import '../models/generation_job.dart';
import 'feedback_survey_screen.dart';
import '../models/look_bundle.dart';
import '../services/watermark.dart';
import '../state/entitlement_store.dart';
import '../state/generations_store.dart';
import '../state/profile_store.dart';
import '../ui/lumi_top_banner.dart';
import '../ui/result_feedback_capsule.dart';
import '../ui/smart_product_image.dart';
import '../ui/credit_pack_floating_window.dart';
import '../ui/shell_route.dart';
import '../ui/glass_chip.dart';
import '../ui/image_pin_pool.dart';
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
  /// (historical) photo. Failed loads stick because we feed the package
  /// a stable cacheKey (see [_stableImageCacheKey]) so signed-URL token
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

  /// In-session re-entrancy guard ONLY. The durable once-per-user guard
  /// is [EntitlementStore.firstFeedbackPromptShown] (persisted) — this
  /// bool exists purely so InheritedNotifier rebuilds inside ONE screen
  /// can't double-stack the dialog during the async gap between deciding
  /// to show and the persisted flag landing.
  ///
  /// It must never be the only guard: it is per-State, so it resets on
  /// every fresh FullLookScreen and on relaunch. That leak used to be
  /// masked by the one-shot `feedbackSubmitted` latch; now that the
  /// survey is repeatable the mask is gone, so the persisted flag is
  /// what actually prevents re-prompting.
  bool _feedbackPromptInFlight = false;

  /// A-line visibility: the one-time top capsule that invites the user into the
  /// FULL feedback survey (+10 free looks). Flipped true once, a beat after the
  /// generation completes, and only when the server says the user qualifies and
  /// the persisted latch hasn't fired. Tapping it opens the survey; ✕ or tap
  /// hides it. The durable once-per-user guard is
  /// [EntitlementStore.firstFeedbackPromptShown] (persisted) — this bool only
  /// drives whether the capsule is painted in THIS screen.
  bool _feedbackCapsuleVisible = false;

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
    //     `_BeforePhoto` renders it directly and we skip the signed-URL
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

    // One-time automatic survey prompt — the A-line top capsule (was a modal
    // pre-2026-07-21; owner re-scope made it a non-blocking top capsule that
    // taps through to the FULL survey).
    //
    // Trigger is the SERVER signal `shouldPromptFeedback` (true once the
    // user has consumed 2 generations AND has never submitted). It is
    // deliberately NOT derived from `trialGensRemaining`: earning a
    // feedback bonus pushes that number back UP, so any client-side
    // arithmetic on it would re-arm the trigger after a reward.
    //
    // Two guards, doing different jobs:
    //   - `firstFeedbackPromptShown` (persisted, EntitlementStore) is the
    //     durable once-per-user latch. Awaited BEFORE showing so a crash,
    //     relaunch, or a second FullLookScreen can't re-prompt.
    //   - `_feedbackPromptInFlight` (per-State) only stops rebuilds within
    //     THIS screen from stacking a second capsule while the above is
    //     being written.
    // Delayed a beat so the user enjoys their result first.
    if (job != null && job.isComplete && !_feedbackPromptInFlight) {
      final entitlement = EntitlementScope.of(context);
      if (entitlement.shouldPromptFeedback &&
          !entitlement.firstFeedbackPromptShown) {
        _feedbackPromptInFlight = true;
        WidgetsBinding.instance.addPostFrameCallback((_) async {
          await Future<void>.delayed(const Duration(seconds: 3));
          if (!mounted) return;
          final store = EntitlementScope.of(context);
          // Re-check after the delay — another surface (Home entry,
          // Settings) may have shown or submitted it in the meantime.
          if (store.firstFeedbackPromptShown) return;
          // Latch BEFORE showing: if the user backgrounds/kills the app
          // with the capsule up, the prompt must still not come back.
          await store.markFirstFeedbackPromptShown();
          if (!mounted) return;
          setState(() => _feedbackCapsuleVisible = true);
        });
      }
    }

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
        // _BeforePhoto renders a neutral placeholder.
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
  /// [CachedNetworkImage] (see [_stableImageCacheKey]) — otherwise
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
        : _stableImageCacheKey(afterUrl, 0);
    final String? beforeKey = beforeUrl == null
        ? null
        : _stableImageCacheKey(beforeUrl, 0);
    // Pin the EXACT resized entry these surfaces paint. The hero / BEFORE
    // CachedNetworkImages decode at `memCacheHeight: _fullBleedDecodeCap`,
    // so the pin must too — otherwise it holds the full-size entry while
    // the painted (resized) one stays unpinned and gets evicted under
    // memory pressure (the heavy in-app Sephora browser), flashing on the
    // next Compare toggle / return.
    final int cap = _fullBleedDecodeCap(context);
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

  /// errorBuilder hook for `_HistoricalHeroPhoto` (AFTER photo when
  /// entered from Wardrobe). Bumps `_histRetryCount`, which folds into
  /// the widget's `retryEpoch` and rotates its [_stableImageCacheKey]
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

  /// errorBuilder hook for `_HeroPhoto` (AFTER photo on the live
  /// fresh-flow job). The job's `signedUrl` was minted once by
  /// `/api/generate`; if it goes negative-cached we can't re-mint
  /// from `/api/generate` (would re-run Gemini), but the same row
  /// also lives in `/api/generations` history. So we bump
  /// `_heroRetryCount` (rotates the widget's [_stableImageCacheKey]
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

  /// Tapped from the failed-job error placeholder in [_HeroPhoto].
  /// Re-fires `/api/generate` against the same template + the user's
  /// already-uploaded selfie path. No new selfie upload needed —
  /// `startGenerationFromPath` reuses `users_uploads/<path>` directly.
  ///
  /// Pre-conditions enforced upstream (in [_HeroPhoto]'s build):
  ///   - failure must NOT carry a paywallReason (those are routed to
  ///     paywall/snackbar by didChangeDependencies, retry would
  ///     guarantee another 402)
  ///   - job must have a non-empty storagePath (upload completed,
  ///     so the path is reusable; if upload itself failed there's
  ///     no path to reuse and the user must retake)
  ///
  /// Defense-in-depth: re-check the live job here too in case the
  /// store's `_current` flipped between the `_HeroPhoto` build and
  /// this tap (e.g. another tab pushed a new generation).
  void _retryGeneration() {
    if (!mounted) return;
    final store = GenerationsScope.of(context);
    // Guarded handle: if `current` flipped to a *different* look between
    // the _HeroPhoto build and this tap, this is null and we abort rather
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

    // B-line quick-feedback capsule (pure product feedback, NO reward).
    // Auto-shows on each result the user can act on, until they dismiss it
    // once — then the persisted `resultFeedbackCapsuleDismissed` latch stops
    // the auto-show (Home stays the manual path). Suppressed while the A-line
    // one-time survey capsule is up so the two never stack at the top.
    final entitlement = EntitlementScope.of(context);
    final bool showQuickFeedback = canAct &&
        !entitlement.resultFeedbackCapsuleDismissed &&
        !_feedbackCapsuleVisible;
    // The completed generation's DB row id, when one backs this result.
    final String? generationId = liveHist?.id ?? job?.generationId;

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
                  lqip: liveHist.thumbPreview,
                  fallbackAsset: widget.look.imageAsset,
                  onLoadFailed: _onHistLoadFailed,
                  retryEpoch: _histRetryCount,
                )
              else
                _HeroPhoto(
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
                child: _BeforePhoto(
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

        // Feedback capsules — top-center, using the LumiCapsule material.
        // Only ever one at a time: the A-line one-time survey invite takes the
        // slot when visible; otherwise the B-line quick-feedback capsule shows.
        if (_feedbackCapsuleVisible)
          Positioned(
            top: MediaQuery.of(context).padding.top + 8,
            left: 12,
            right: 12,
            child: SafeArea(
              bottom: false,
              child: Center(
                child: LumiCapsule(
                  icon: Icons.auto_awesome_rounded,
                  message: AppLocalizations.of(context)!.feedbackCapsuleTitle,
                  onTap: () {
                    setState(() => _feedbackCapsuleVisible = false);
                    FeedbackSurveyScreen.show(context);
                  },
                  onDismiss: () =>
                      setState(() => _feedbackCapsuleVisible = false),
                ),
              ),
            ),
          )
        else if (showQuickFeedback)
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
                  key: ValueKey('quick-feedback-${generationId ?? widget.look.id}'),
                  templateId: widget.look.id,
                  generationId: generationId,
                  onDismissPersistent: () =>
                      entitlement.markResultFeedbackCapsuleDismissed(),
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

/// "Before" photo — the user's actual selfie. The signed URL is
/// resolved by [_FullLookLayoutState.didChangeDependencies] and passed
/// in. If the URL hasn't resolved yet (fetch in flight, or no path on
/// the profile), we render a neutral cream backdrop rather than the
/// old hero_selfie.jpg mock — better an empty placeholder than the
/// wrong face when the user taps Compare.
/// Stable cache key for [CachedNetworkImage]. Strips the `?token=...`
/// query suffix from Supabase signed URLs so a re-signed URL (same
/// underlying object, fresh JWT) reuses the cached bitmap instead of
/// being treated as a new image — which would flash the placeholder
/// for a frame while re-decoding.
///
/// Why this matters: every `/api/generations` GET mints fresh signed
/// URLs for every history row. Each successful generation triggers a
/// `loadHistory()` that fans out as a global `notifyListeners()`. The
/// FullLookScreen subscribes to that store, so generating B while
/// viewing A would rebuild A's CachedNetworkImage with a *new* URL
/// string (same path, new `?token=`), invalidate its cacheKey, flash
/// cream, then re-render. Stabilising the key on the path-only prefix
/// makes those rebuilds no-ops at the image-cache layer.
///
/// `retryEpoch` is folded in so an `errorWidget`-triggered retry can
/// bump the salt and force a fresh fetch — preserving the existing
/// `_on*LoadFailed` recovery contract without re-introducing the
/// signed-URL-rotation flash.
String _stableImageCacheKey(String url, int retryEpoch) {
  final q = url.indexOf('?');
  final path = q < 0 ? url : url.substring(0, q);
  return retryEpoch == 0 ? path : '$path#retry$retryEpoch';
}

/// Physical-pixel decode cap for the full-bleed photos on this screen
/// (hero AFTER, Compare BEFORE). Decodes to roughly the displayed size —
/// the device's longer screen edge — so an oversized source doesn't sit
/// in memory as a multi-tens-of-MB bitmap. The Compare BEFORE selfie is
/// the worst offender: a raw camera capture can be ~48 MP (~48 MB once
/// decoded) and it stays resident the whole time (Visibility
/// maintainState). Decoding at display size instead keeps the resident
/// footprint small, which is what lets FullLook survive the memory spike
/// from the heavy in-app Sephora browser without the OS purging GPU
/// textures — the all-frames jank on the FullLook↔Wardrobe swipe after
/// returning from it. ResizeImage never upscales, so smaller sources
/// (the ~1.5k-tall Gemini render) are left untouched. WWDC18 "Image and
/// Graphics Best Practices": decode at display size, not source size.
int _fullBleedDecodeCap(BuildContext context) {
  final mq = MediaQuery.of(context);
  return (mq.size.longestSide * mq.devicePixelRatio).round();
}

class _BeforePhoto extends StatelessWidget {
  /// On-device selfie file for a live fresh-capture job. When present
  /// it's painted directly via [Image.file] — instant, never stale, no
  /// signed-URL round-trip — and [signedUrl] is ignored. This is what
  /// makes Compare show the *current* generation's selfie the moment
  /// it's tapped, even before the upload finishes. Null for historical
  /// viewing and reuse-path jobs, which fall through to [signedUrl].
  final String? localPath;

  final String? signedUrl;

  /// Called via post-frame from `errorBuilder` so the parent state
  /// can re-mint the signed URL. See [_FullLookLayoutState._onBeforeLoadFailed].
  final VoidCallback? onLoadFailed;

  /// Stable-key salt: bumped by [_FullLookLayoutState] on load failure
  /// so the CachedNetworkImage cacheKey rotates and the package retries
  /// the network fetch. Decouples retry-triggering from signed-URL
  /// token rotation — see [_stableImageCacheKey] for the no-flash
  /// rationale.
  final int retryEpoch;
  const _BeforePhoto({
    this.localPath,
    this.signedUrl,
    this.onLoadFailed,
    this.retryEpoch = 0,
  });

  @override
  Widget build(BuildContext context) {
    final local = localPath;
    if (local != null && local.isNotEmpty) {
      return SizedBox.expand(
        child: Image.file(
          File(local),
          fit: BoxFit.cover,
          alignment: const Alignment(0, -0.4),
          // Downsample the raw camera/gallery selfie to display size —
          // a full-res capture is huge and stays resident. See
          // [_fullBleedDecodeCap].
          cacheHeight: _fullBleedDecodeCap(context),
          // File missing/unreadable (rare temp-dir cleanup mid-session)
          // → fall back to the neutral cream backdrop, same as a null
          // signed URL. Never the wrong face.
          errorBuilder: (_, _, _) => const ColoredBox(color: Color(0xFFEFE9E0)),
        ),
      );
    }
    final url = signedUrl;
    if (url == null) {
      return const SizedBox.expand(child: ColoredBox(color: Color(0xFFEFE9E0)));
    }
    return SizedBox.expand(
      child: CachedNetworkImage(
        imageUrl: url,
        cacheKey: _stableImageCacheKey(url, retryEpoch),
        fit: BoxFit.cover,
        alignment: const Alignment(0, -0.4),
        // Downsample the stored full-res selfie to display size — see
        // [_fullBleedDecodeCap].
        memCacheHeight: _fullBleedDecodeCap(context),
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
        AppLocalizations.of(context)!.fullLookBeforeBadge,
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

  /// Base64 LQIP (`GenerationItem.thumbPreview`, ~32px WebP) — the SAME
  /// stand-in the Wardrobe tile paints. Shown as an always-present base
  /// layer so tapping a creation never flashes white while the full image
  /// decodes from disk (it was already downloaded for the tile); the blur
  /// just sharpens in place. Null → cream backdrop, as before.
  final String? lqip;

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

  /// Stable-key salt: bumped by [_FullLookLayoutState] on load failure
  /// so the CachedNetworkImage cacheKey rotates and the package retries
  /// the network fetch. Decouples retry-triggering from signed-URL
  /// token rotation — see [_stableImageCacheKey] for the no-flash
  /// rationale.
  final int retryEpoch;
  const _HistoricalHeroPhoto({
    required this.imageUrl,
    this.lqip,
    required this.fallbackAsset,
    this.onLoadFailed,
    this.retryEpoch = 0,
  });

  static const Widget _creamFallback = ColoredBox(color: Color(0xFFEFE9E0));

  Uint8List? _decodeLqip() {
    final b64 = lqip;
    if (b64 == null || b64.isEmpty) return null;
    try {
      return base64Decode(b64);
    } catch (_) {
      return null;
    }
  }

  @override
  Widget build(BuildContext context) {
    final Uint8List? preview = _decodeLqip();
    return SizedBox.expand(
      child: Stack(
        fit: StackFit.expand,
        children: [
          // Base layers: cream, then the LQIP blur on top of it. Always
          // present beneath the full image, so the surface is never white
          // — on first tap (full still decoding from disk) or after a
          // memory-pressure re-decode, the blurred preview shows through
          // the transparent placeholder below instead of a flash.
          _creamFallback,
          if (preview != null)
            Image.memory(
              preview,
              fit: BoxFit.cover,
              alignment: const Alignment(0, -0.75),
              gaplessPlayback: true,
            ),
          CachedNetworkImage(
            imageUrl: imageUrl,
            cacheKey: _stableImageCacheKey(imageUrl, retryEpoch),
            fit: BoxFit.cover,
            alignment: const Alignment(0, -0.75),
            // Decode at display size, not source size — see [_fullBleedDecodeCap].
            memCacheHeight: _fullBleedDecodeCap(context),
            fadeInDuration: Duration.zero,
            // Transparent while decoding so the LQIP/cream beneath shows —
            // never the V1 model PNG ("someone else's face") and never white.
            placeholder: (_, _) => const SizedBox.expand(),
            errorWidget: (_, _, _) {
              final cb = onLoadFailed;
              if (cb != null) {
                WidgetsBinding.instance.addPostFrameCallback((_) => cb());
              }
              return const SizedBox.expand();
            },
          ),
        ],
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

  /// Tapped from the failed-job error placeholder. Re-fires
  /// `/api/generate` against the same `templateId` + uploaded selfie
  /// path. Null when retry isn't meaningful here (e.g. the failure
  /// was an entitlement 402 — paywall/snackbar already routed by
  /// `_FullLookLayoutState.didChangeDependencies`, and a retry CTA
  /// would mislead the user into hammering a guaranteed-fail call).
  final VoidCallback? onRetry;

  /// Stable-key salt: bumped by [_FullLookLayoutState] on load failure
  /// so the CachedNetworkImage cacheKey rotates and the package retries
  /// the network fetch. Decouples retry-triggering from signed-URL
  /// token rotation — see [_stableImageCacheKey] for the no-flash
  /// rationale.
  final int retryEpoch;
  const _HeroPhoto({
    this.job,
    required this.fallbackAsset,
    this.onLoadFailed,
    this.onRetry,
    this.retryEpoch = 0,
  });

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
        cacheKey: _stableImageCacheKey(job!.signedUrl!, retryEpoch),
        fit: BoxFit.cover,
        alignment: const Alignment(0, -0.75),
        // Decode at display size, not source size — see [_fullBleedDecodeCap].
        memCacheHeight: _fullBleedDecodeCap(context),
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
      // Generation failed (Gemini error, network drop, 5xx, or 402
      // entitlement gate). Prior to 2026-05-14 this branch rendered
      // the V1 template's pre-baked model image. That MVP behaviour
      // shipped under a "user still gets a visible look" rationale,
      // but in practice it read as "the AI generated a stranger's
      // face" — the worst user-trust outcome possible after a paid
      // generation request. A sandbox test caught it cleanly:
      // user paid for a new weekly sub, hit daily_cap_hit due to the
      // counter-reset bug, and saw the template model image
      // back as if that were their generated selfie.
      //
      // New behaviour: explicit error placeholder. When the failure
      // is NOT an entitlement 402 (i.e. paywallReason is null), the
      // placeholder is tappable and re-fires the generation against
      // the same uploaded selfie path. When paywallReason IS set,
      // the screen's didChangeDependencies has already routed to
      // paywall/snackbar — surface only the message, no retry CTA.
      final l10n = AppLocalizations.of(context)!;
      final hasUpload = (job!.storagePath ?? '').isNotEmpty;
      final canRetry =
          job!.paywallReason == null && hasUpload && onRetry != null;
      content = _ShimmerPlaceholder(
        tone: _PlaceholderTone.error,
        message: l10n.fullLookGenerationFailed,
        secondaryMessage: canRetry ? l10n.fullLookGenerationFailedRetry : null,
        onTap: canRetry ? onRetry : null,
      );
    } else {
      // uploading / generating — actively in progress, the only state
      // where the shimmer earns its keep (signals work-in-flight).
      final l10n = AppLocalizations.of(context)!;
      final msg = job!.status == GenerationStatus.uploading
          ? l10n.fullLookUploadingSelfie
          : l10n.fullLookGenerating;
      content = _ShimmerPlaceholder(message: msg);
    }
    return SizedBox.expand(child: content);
  }
}

/// Soft amber shimmer while Gemini is baking. Matches the Apricot Glow
/// brand; avoids the hard edges a plain CircularProgressIndicator would
/// introduce on this otherwise photographic screen.
///
/// Three render modes:
///   - neutral (default) — spinner + single message. Used during upload
///     and Gemini generation.
///   - error — error icon + headline + optional secondary "tap to retry"
///     subhead. Replaces the prior V1 template-model fallback in
///     [_HeroPhoto] when a generation fails (the model fallback was
///     shipping a stranger's face to users who'd just paid).
///
/// When [onTap] is provided, the whole placeholder becomes tappable
/// (used for the retry CTA in error mode). HitTestBehavior.opaque so
/// the tap registers even on the gradient background, not just the
/// text.
class _ShimmerPlaceholder extends StatelessWidget {
  final String message;
  final String? secondaryMessage;
  final VoidCallback? onTap;
  final _PlaceholderTone tone;
  const _ShimmerPlaceholder({
    required this.message,
    this.secondaryMessage,
    this.onTap,
    this.tone = _PlaceholderTone.neutral,
  });

  @override
  Widget build(BuildContext context) {
    final isError = tone == _PlaceholderTone.error;
    final body = DecoratedBox(
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [brand.bg1, brand.bg2],
        ),
      ),
      child: Center(
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: AppSpace.lg),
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
                Icon(
                  Icons.error_outline_rounded,
                  color: brand.accent,
                  size: 44,
                ),
              const SizedBox(height: AppSpace.md),
              Text(
                message,
                textAlign: TextAlign.center,
                style: AppText.bodySoft().copyWith(
                  color: brand.ink,
                  fontSize: 15,
                ),
              ),
              if (secondaryMessage != null) ...[
                const SizedBox(height: AppSpace.xs),
                Text(
                  secondaryMessage!,
                  textAlign: TextAlign.center,
                  style: AppText.bodySoft()
                      .copyWith(
                        color: brand.accent,
                        fontSize: 13,
                        fontWeight: FontWeight.w600,
                      )
                      .vf,
                ),
              ],
            ],
          ),
        ),
      ),
    );
    if (onTap == null) return body;
    return GestureDetector(
      onTap: onTap,
      behavior: HitTestBehavior.opaque,
      child: body,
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
                      canAct: widget.canAct,
                      isFavorite: widget.isFavorite,
                      onToggleFavorite: widget.onToggleFavorite,
                      onShare: widget.onShare,
                    ),
                    Expanded(
                      // Tap-to-expand on the body was removed 2026-05-23 —
                      // it surprised users by snapping the panel to its
                      // upper position during normal taps inside the
                      // content area. Drag + the handle-tap (in
                      // [_DragHandle._onTap]) remain as the two
                      // expand affordances.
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
                          _ShopSection(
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
      style: appText(
        13,
        FontWeight.w600,
        color: Colors.white.withValues(alpha: 0.68),
        letterSpacing: 2.0,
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
        _SectionLabel(AppLocalizations.of(context)!.fullLookSignaturePalette),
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
                name: _localizedAnatomyLabel(context, s.name),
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
          label: _localizedAnatomyLabel(context, row.label),
          internalLabelKey: row.label,
          detail: row.instruction,
        ),
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _SectionLabel(AppLocalizations.of(context)!.fullLookHowToWearIt),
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
  /// `_localizedAnatomyLabel(context, key)` so that this widget never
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

/// Top-down anatomy order — drives both the Palette row and the four
/// Shop sub-sections so all visual ordering reads "forehead → mouth".
const List<String> _kAnatomyOrder = ['Brows', 'Eyes', 'Cheeks', 'Lips'];

/// Render-time mapping from internal English anatomy key ('Brows' /
/// 'Eyes' / 'Cheeks' / 'Lips') to the active locale's display label.
///
/// **Why this exists:** the English strings double as code-side anchor
/// keys (`_anatomyAnchors`, `anatomyRank` in palette_dot.dart,
/// `_anatomyIcon` lookups all match against the lowercased English
/// form). Renaming them in DB or the const list would orphan those
/// lookups. The right fix is to keep the keys English everywhere
/// internal and translate only at render.
///
/// Used by `_PaletteSection`, `_FocusRow`, and `_AnatomyAlternativesGroup`.
/// Anything outside the 4-anatomy vocabulary passes through unchanged
/// (defensive — should never happen given curated JSON).
String _localizedAnatomyLabel(BuildContext context, String key) {
  final l = AppLocalizations.of(context)!;
  switch (key.trim().toLowerCase()) {
    case 'brows':
      return l.anatomyBrows;
    case 'eyes':
      return l.anatomyEyes;
    case 'cheeks':
      return l.anatomyCheeks;
    case 'lips':
      return l.anatomyLips;
    default:
      return key;
  }
}

/// §3 — Shop the Vibe. Walks the look's palette in Brows → Eyes →
/// Cheeks → Lips order; for every anatomy whose swatch carries
/// shade-precise [ShadeAlternative]s (top-2 ΔE matches from the offline
/// `refresh_alternatives.py` pipeline) renders the anatomy header
/// plus a 2-column row of product cards.
///
/// Palette dots tap-scroll into these sub-sections via [anatomyAnchors];
/// each anatomy's header carries its anchor's GlobalKey.
///
/// Static data — the alternatives ride along on the LookBundle, so no
/// async fetch / skeleton state is needed. If an anatomy has no
/// alternatives (no shade passed the ΔE threshold) the row is skipped;
/// if every anatomy is empty the whole section collapses.
class _ShopSection extends StatelessWidget {
  final LookBundle look;
  final Map<String, GlobalKey>? anatomyAnchors;
  const _ShopSection({required this.look, this.anatomyAnchors});

  @override
  Widget build(BuildContext context) {
    final paletteByAnatomy = <String, PaletteSwatch>{
      for (final s in look.palette) s.name: s,
    };

    final groups = <Widget>[];
    for (final anatomy in _kAnatomyOrder) {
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
        _SectionLabel(AppLocalizations.of(context)!.fullLookShopTheVibe),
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
          _localizedAnatomyLabel(context, anatomy).toUpperCase(),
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

/// Production panel chrome (frosted glass + rim painter + black gradient
/// + the three content sections) lifted out as a public widget so the
/// dev-only PanelShowcase can render it without spinning up a
/// `DraggableScrollableSheet` / Compare-Save-Share header.
///
/// The chrome here is byte-identical to `_BottomPanel.build` — same
/// 28 px top radius, same `BackdropFilter` sigma, same
/// `_PanelTopEdgePainter`, same `LinearGradient(0.18 → 0.32)`. The
/// internal layout swaps the panel header for a plain Column and the
/// `Expanded(ListView)` for a flow-sized Column, so the widget reports
/// its natural intrinsic height to its parent. This is the only
/// deliberate divergence — production stays exactly as it was.
///
/// Used by `lib/app/dev/panel_showcase.dart` to stack all five panels
/// into one long scrollable page; that page is screenshotted and each
/// panel sliced out as a PNG for the App Preview video builder.
class FullLookPanelContent extends StatelessWidget {
  final LookBundle look;

  /// Bottom padding inside the panel content. Defaults to a generous
  /// gap so the last product chip doesn't kiss the panel's bottom edge
  /// when the panel is rendered standalone (no safe-area bottom inset
  /// to inherit from).
  final double bottomPadding;

  const FullLookPanelContent({
    super.key,
    required this.look,
    this.bottomPadding = AppSpace.xl,
  });

  @override
  Widget build(BuildContext context) {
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
            child: Padding(
              padding: EdgeInsets.fromLTRB(
                AppSpace.lg,
                AppSpace.lg, // top — replaces the panel header's drag pill gap
                AppSpace.lg,
                bottomPadding,
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  _PaletteSection(palette: look.palette),
                  const SizedBox(height: AppSpace.xl),
                  _FocusSection(applicationSteps: look.applicationSteps),
                  const SizedBox(height: AppSpace.xl),
                  _ShopSection(look: look),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
