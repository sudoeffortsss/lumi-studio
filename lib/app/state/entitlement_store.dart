import 'package:flutter/widgets.dart';
import 'package:purchases_flutter/purchases_flutter.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../data/api_client.dart';
import '../data/subscription_manager.dart';

/// Reason the backend returned for an allowed/blocked generate.
/// Mirrors `EntitlementReason` in `api/services/entitlement_manager.py`
/// — keep in sync. Values are received as raw strings from the JSON
/// payload; unknown values fall through to `unknown` so the client
/// never crashes on a backend rev that ships new states.
enum EntitlementReason {
  /// Active paid subscription, under both daily + period caps.
  /// Generate freely.
  subscribed,

  /// In trial window, under trial gen cap. Generate freely.
  trial,

  /// Subscription expired but `credit_balance > 0`. Generation is
  /// allowed (funded by credits), but the user is NOT a Lumi Queen —
  /// crown / Queen badge / membership chip stay off. Distinct from
  /// `subscribed` so `isPro` doesn't conflate paid-access with
  /// active-subscriber. Once credits hit 0, backend falls through to
  /// `trialExhausted` (typical for ex-subscribers).
  creditOnly,

  /// No subscription, no trial open yet OR trial active and we
  /// haven't been told otherwise. Generic "needs paywall" trigger.
  needsPaywall,

  /// Subscribed but hit today's daily cap. UI should show a friendly
  /// "Lumi resets tomorrow" snackbar — NOT a paywall, NOT an upgrade
  /// nag (the user already pays).
  dailyCapHit,

  /// Subscribed but hit the period cap (35/wk, 80/mo, 60/mo for
  /// yearly). UI should route to the upgrade ladder:
  ///   - weekly user → PaywallScreen filtered to monthly+yearly
  ///   - monthly user → PaywallScreen filtered to yearly
  ///   - yearly user → friendly "Resets in X days" snackbar (V1.1
  ///     will add Credit Pack consumable IAP)
  periodCapHit,

  /// Trial used up, no subscription → push paywall (all 3 tiers
  /// shown, weekly often the entry-point chosen).
  trialExhausted,

  /// Backend returned a string we don't understand. Treat as block;
  /// safer than allowing.
  unknown;

  static EntitlementReason fromString(String? raw) {
    switch (raw) {
      case 'subscribed':
        return EntitlementReason.subscribed;
      case 'trial':
        return EntitlementReason.trial;
      case 'credit_only':
        return EntitlementReason.creditOnly;
      case 'needs_paywall':
        return EntitlementReason.needsPaywall;
      case 'daily_cap_hit':
        return EntitlementReason.dailyCapHit;
      case 'period_cap_hit':
        return EntitlementReason.periodCapHit;
      // Backward-compat: pre-2026-05-03 backends used 'usage_cap'
      // for what's now 'period_cap_hit'. Map it through to keep
      // older deployed backends working with this client.
      case 'usage_cap':
        return EntitlementReason.periodCapHit;
      case 'trial_exhausted':
        return EntitlementReason.trialExhausted;
      default:
        return EntitlementReason.unknown;
    }
  }

  /// The reasons that should route to PaywallScreen (with various
  /// tier filters — see [SubscriptionPeriod.upgradeLadderTargets]).
  /// `dailyCapHit` is deliberately NOT here — that's a snackbar,
  /// not a paywall. `periodCapHit` IS here for non-yearly users
  /// (yearly users get a snackbar in V1; V1.1 swaps to Credit Pack).
  bool shouldShowPaywallFor(SubscriptionPeriod? currentPeriod) {
    if (this == EntitlementReason.needsPaywall ||
        this == EntitlementReason.trialExhausted) {
      return true;
    }
    if (this == EntitlementReason.periodCapHit) {
      // Yearly users have no upgrade tier to push — V1 just shows
      // the snackbar. V1.1 will offer Credit Pack instead.
      return currentPeriod != SubscriptionPeriod.yearly;
    }
    return false;
  }
}

/// User's current subscription cadence. Drives the upgrade-ladder
/// decision tree on cap-hit. Mirrors backend `subscription_period`
/// string field.
enum SubscriptionPeriod {
  weekly,
  monthly,
  yearly;

  static SubscriptionPeriod? fromString(String? raw) {
    switch (raw) {
      case 'weekly':
        return SubscriptionPeriod.weekly;
      case 'monthly':
        return SubscriptionPeriod.monthly;
      case 'yearly':
        return SubscriptionPeriod.yearly;
      default:
        return null;
    }
  }

  /// Which tiers should the post-cap PaywallScreen show?
  /// Implements the upgrade ladder (no downgrade options shown):
  ///   weekly cap-hit  → ['monthly', 'yearly']
  ///   monthly cap-hit → ['yearly']
  ///   yearly cap-hit  → []   (no upgrade — caller should snackbar)
  Set<SubscriptionPeriod> upgradeLadderTargets() {
    switch (this) {
      case SubscriptionPeriod.weekly:
        return {SubscriptionPeriod.monthly, SubscriptionPeriod.yearly};
      case SubscriptionPeriod.monthly:
        return {SubscriptionPeriod.yearly};
      case SubscriptionPeriod.yearly:
        return const {};
    }
  }
}

/// Single source of truth for "can the current user generate right
/// now?" Combines:
///   1. Backend state (`/api/entitlement`) — trial countdown, daily
///      + period cap remaining, subscription cadence
///   2. RevenueCat client state (`SubscriptionManager.isPro`) —
///      authoritative for the moment a purchase completes (before
///      the webhook lands at the backend)
///
/// UI usage:
///   - Pre-flight a generation: `await store.refresh(); if
///     (!store.allowed) { /* route per store.reason */ }`
///   - Render trial badges: `store.trialGensRemaining`
///   - React to subscription state: this is a ChangeNotifier; widgets
///     that observe it rebuild when state changes (purchase
///     completed, period rolled over, trial expired)
///
/// Backend remains the security boundary — `/api/generate` enforces
/// its own check via `entitlement_manager.can_generate()`. This store
/// is a UX shortcut so users don't see "generation failed" toasts when
/// they could have been routed to the paywall in advance.
class EntitlementStore extends ChangeNotifier {
  EntitlementStore({
    required ApiClient api,
    required SubscriptionManager subscription,
  })  : _api = api,
        _subscription = subscription {
    // React to RevenueCat state changes (purchase / restore /
    // background-refreshed CustomerInfo). After a purchase completes
    // we want UI to flip to "subscribed" immediately — without
    // waiting for the next /api/entitlement round-trip.
    _subscription.addListener(_onSubscriptionChanged);
    // Load the persisted low-trial-reminder floor so the countdown capsule
    // never re-fires on a cold restart for a count already announced.
    unawaited(_loadTrialAnnounceFloor());
  }

  final ApiClient _api;
  final SubscriptionManager _subscription;

  bool _allowed = true; // start optimistic; backend gates the actual call
  EntitlementReason _reason = EntitlementReason.trial;
  int? _trialGensRemaining;
  int? _dailyGensRemaining;
  int? _periodGensRemaining;
  SubscriptionPeriod? _subscriptionPeriod;
  // V1.0.1 PAYG state. credit_balance + can_buy_credits surface from
  // /api/entitlement and the 402 detail body of /api/generate.
  int _creditBalance = 0;
  bool _canBuyCredits = false;
  // Feedback-survey signal. SERVER-DERIVED and must never be recomputed
  // client-side from [trialGensRemaining] — the backend owns the total
  // generation count and the one-time submitted flag, and any local arithmetic
  // would drift the moment the +10 bonus lands on another device. Absent on
  // older backends → false (no prompt).
  bool _shouldPromptFeedback = false;

  // ── Low-trial reminder de-dup (persisted) ──────────────────────────────
  // The "X free tries left" countdown capsule must fire only on the DECREMENT
  // event — the moment the user consumes the generation that drops them to 2
  // remaining, then again to 1 — never on a cold restart at the same count.
  // We persist the lowest remaining-count already announced; a count only
  // shows if it is a strictly-newer low. [_announceFloorLoaded] blocks any
  // show until that persisted value is read, so a restart can't flash the
  // capsule during the pre-load window. Was previously widget-State only,
  // which is recreated every launch → the "shows on every restart" bug.
  //
  // 2026-07-19 — the floor's original design assumed `trial_gens_remaining`
  // is MONOTONICALLY DECREASING. The repeatable feedback survey breaks that:
  // a granted bonus raises `effective_cap`, so remaining can jump UP (2 → 3).
  // With a plain monotonic floor the user would then burn back down to 2 and
  // get NO capsule, because 2 is not "strictly lower than the floor" anymore
  // — the last two free tries of the earned bonus would pass silently. The
  // fix is [_observeTrialRemaining]: we also persist the last remaining count
  // we actually saw, and when the new count is HIGHER than that, we release
  // the floor. Rationale for why that is still safe against the original bug:
  // a cold restart re-reads the SAME count (no upward jump), so the floor
  // survives and the capsule stays quiet — only a real cap increase, which
  // only the server can produce, clears it. Announcing after a genuine
  // upward jump is correct, not a regression: reaching 2-left again is a NEW
  // decrement event on a NEW allowance, not a replay of one already seen.
  static const String _kTrialAnnounceFloorKey = 'trial_announce_floor';
  // Last `trial_gens_remaining` observed from the server. Persisted purely to
  // detect the upward jump across a restart (bonus granted on another device,
  // or granted right before the app was killed).
  static const String _kTrialLastRemainingKey = 'trial_last_remaining';
  int? _trialAnnounceFloor;
  int? _trialLastRemaining;
  bool _announceFloorLoaded = false;

  Future<void> _loadTrialAnnounceFloor() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      _trialAnnounceFloor = prefs.getInt(_kTrialAnnounceFloorKey);
      _trialLastRemaining = prefs.getInt(_kTrialLastRemainingKey);
      _firstFeedbackPromptShown =
          await _readFirstPromptShown(prefs);
      _resultFeedbackCapsuleDismissed =
          prefs.getBool(_kResultFeedbackCapsuleDismissedKey) ?? false;
      _resultFeedbackActedIds
        ..clear()
        ..addAll(prefs.getStringList(_kResultFeedbackActedKey) ?? const []);
    } catch (e) {
      debugPrint('trial_announce_floor load failed: $e');
    } finally {
      _announceFloorLoaded = true;
      // Let the banner re-evaluate now that the floor is known.
      notifyListeners();
    }
  }

  // ── Feedback survey: first AUTOMATIC prompt latch ──────────────────────
  // Completing the full survey ONCE grants +10 free looks (server-side, into
  // users.feedback_bonus_gens). The survey stays reachable from Home so a user
  // who submitted can still leave notes, but only the first submission earns.
  // What we persist here is whether the ONE automatic top-capsule prompt has
  // already been pushed at the user, so we don't re-interrupt them on every
  // FullLookScreen entry. The trigger condition itself is server-derived
  // ([shouldPromptFeedback], which flips off once feedback_submitted_at is set).
  //
  // Renamed from `feedback_submitted` on 2026-07-19: the old key's value is
  // migrated across on first read, so a user who had submitted under the old
  // build is treated as already-prompted and never auto-prompted again.
  static const String _kFeedbackFirstPromptShownKey =
      'feedback_first_prompt_shown';
  static const String _kLegacyFeedbackSubmittedKey = 'feedback_submitted';
  bool _firstFeedbackPromptShown = false;

  /// True once the one automatic feedback prompt has been shown to this user.
  /// **Not** "has the user ever submitted" — the survey is repeatable and the
  /// manual Home / Settings entries are never gated on this.
  bool get firstFeedbackPromptShown => _firstFeedbackPromptShown;

  Future<bool> _readFirstPromptShown(SharedPreferences prefs) async {
    final current = prefs.getBool(_kFeedbackFirstPromptShownKey);
    if (current != null) return current;
    // Migration: carry the retired one-shot flag across exactly once, then
    // drop it so we never read it again.
    final legacy = prefs.getBool(_kLegacyFeedbackSubmittedKey) ?? false;
    try {
      await prefs.setBool(_kFeedbackFirstPromptShownKey, legacy);
      await prefs.remove(_kLegacyFeedbackSubmittedKey);
    } catch (e) {
      debugPrint('feedback first-prompt migration failed: $e');
    }
    return legacy;
  }

  /// Latch the automatic prompt as shown. The auto-prompt call site must
  /// `await` this BEFORE it navigates, so a screen rebuilt mid-flow (or a
  /// second FullLookScreen pushed immediately after) can't race a second
  /// prompt in. Idempotent; notifies so any widget observing the latch
  /// (e.g. a "share feedback" nudge dot) settles.
  Future<void> markFirstFeedbackPromptShown() async {
    if (_firstFeedbackPromptShown) return;
    _firstFeedbackPromptShown = true;
    notifyListeners();
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setBool(_kFeedbackFirstPromptShownKey, true);
    } catch (e) {
      debugPrint('feedback_first_prompt_shown persist failed: $e');
    }
  }

  // ── Result-page quick-feedback capsule dismissal (persisted) ───────────
  // The B-line quick-feedback capsule on FullLookScreen auto-shows after each
  // generation UNTIL the user dismisses it once; from then on it never
  // auto-shows again (the Home entry stays the manual path). This flag records
  // that first dismiss. It carries NO reward semantics — quick feedback never
  // grants and never touches feedback_submitted_at.
  static const String _kResultFeedbackCapsuleDismissedKey =
      'result_feedback_capsule_dismissed';
  bool _resultFeedbackCapsuleDismissed = false;

  /// True once the user has dismissed the result-page quick-feedback capsule
  /// at least once. The capsule should stop auto-showing after this flips.
  bool get resultFeedbackCapsuleDismissed => _resultFeedbackCapsuleDismissed;

  /// Latch the result-page quick-feedback capsule as dismissed. Idempotent;
  /// notifies so any FullLookScreen currently showing it settles.
  Future<void> markResultFeedbackCapsuleDismissed() async {
    if (_resultFeedbackCapsuleDismissed) return;
    _resultFeedbackCapsuleDismissed = true;
    notifyListeners();
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setBool(_kResultFeedbackCapsuleDismissedKey, true);
    } catch (e) {
      debugPrint('result_feedback_capsule_dismissed persist failed: $e');
    }
  }

  // A result is "acted on" the moment the user gives it ANY quick feedback
  // (thumb up/down or a note). Keyed by the result identity — the generation
  // id, or the look id when browsing without a generation — and PERSISTED, so
  // re-opening that exact result never re-shows its capsule. Distinct from the
  // global dismiss latch above: an action silences THAT one result; the ✕
  // silences ALL results. (The old bug: only the ✕ persisted, so re-entering a
  // result the user had liked/noted showed the prompt again.)
  static const String _kResultFeedbackActedKey = 'result_feedback_acted_ids';
  final Set<String> _resultFeedbackActedIds = <String>{};

  /// Whether the user has already given quick feedback on [resultKey], so its
  /// capsule must not auto-show again.
  bool isResultFeedbackActed(String resultKey) =>
      _resultFeedbackActedIds.contains(resultKey);

  /// Record that the user acted on [resultKey]'s capsule. Idempotent + persisted.
  /// Deliberately does NOT notify: the capsule owns its thanks->gone animation
  /// for the current view, and a notify could unmount it mid-confirmation; the
  /// suppression only needs to hold on the NEXT open of that result.
  Future<void> markResultFeedbackActed(String resultKey) async {
    if (!_resultFeedbackActedIds.add(resultKey)) return;
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setStringList(
        _kResultFeedbackActedKey,
        _resultFeedbackActedIds.toList(growable: false),
      );
    } catch (e) {
      debugPrint('result_feedback_acted persist failed: $e');
    }
  }

  /// Submit a result-page quick-feedback note (B-line). Fire-and-forget and
  /// fail-soft: a dropped note must never interrupt the user looking at their
  /// result. NEVER grants a bonus and NEVER sets feedback_submitted_at — it is
  /// pure product-feedback collection, distinct from the rewarded full survey.
  Future<void> submitQuickFeedback({
    String? templateId,
    String? generationId,
    String? sentiment,
    String? message,
  }) async {
    try {
      await _api.postJson('/api/feedback/quick', body: {
        'template_id': ?templateId,
        'generation_id': ?generationId,
        'sentiment': ?sentiment,
        if (message != null && message.trim().isNotEmpty)
          'message': message.trim(),
      });
    } catch (e) {
      debugPrint('submitQuickFeedback failed (ignored): $e');
    }
  }

  /// Fetch the remote survey definition (`GET /api/feedback-survey`).
  /// Returns null when there is no active row yet or the call fails —
  /// [FeedbackSurvey.load] then falls back to the bundled asset, so the
  /// survey still opens offline. Lives here because the store already
  /// owns the client-side feedback concern (submit + the auto-prompt latch)
  /// and holds the only ApiClient reference reachable from the survey screen.
  Future<Map<String, dynamic>?> fetchFeedbackSurvey() async {
    try {
      return await _api.getJson('/api/feedback-survey');
    } catch (e) {
      debugPrint('feedback survey fetch failed (using bundled): $e');
      return null;
    }
  }

  /// Submit the feedback survey. Returns the bonus granted only; prefer
  /// [submitFeedbackDetailed] when the caller needs to explain WHY nothing
  /// was granted. Throws on network failure so the UI can offer retry.
  Future<int> submitFeedback(
    Map<String, dynamic> answers,
    String? message,
  ) async =>
      (await submitFeedbackDetailed(answers, message)).grantedBonus;

  /// Submit the full feedback survey and keep the backend's verdict.
  ///
  /// The reward is one-time: the FIRST completed submission grants +10 free
  /// looks (server-side, into the additive trial-bonus bucket); every later
  /// submission is stored but grants nothing and returns `already_submitted`.
  /// The server owns that decision and names it in `reason`; the client only
  /// maps the name to copy and never re-derives it locally.
  ///
  /// When the +10 lands, the fresh `trial_gens_remaining` is folded into
  /// [trialGensRemaining] here so the "X free left" capsule updates without a
  /// round-trip.
  Future<FeedbackSubmitResult> submitFeedbackDetailed(
    Map<String, dynamic> answers,
    String? message,
  ) async {
    final resp = await _api.postJson('/api/feedback', body: {
      'answers': answers,
      if (message != null && message.trim().isNotEmpty)
        'message': message.trim(),
    });
    final granted = (resp['granted_bonus_gens'] as num?)?.toInt() ?? 0;
    final remaining = (resp['trial_gens_remaining'] as num?)?.toInt();
    if (remaining != null) {
      _trialGensRemaining = remaining;
      // The +10 is exactly the upward jump the announce floor has to survive —
      // hand it to the observer so the capsule can fire again on the way back
      // down. See [shouldAnnounceTrial].
      unawaited(_observeTrialRemaining(remaining));
    }
    // The user has now been asked at least once — never auto-prompt again,
    // whatever route brought them here.
    unawaited(markFirstFeedbackPromptShown());
    notifyListeners();
    return FeedbackSubmitResult(
      grantedBonus: granted,
      reason: resp['reason'] as String? ??
          (granted > 0
              ? FeedbackSubmitResult.granted
              : FeedbackSubmitResult.alreadySubmitted),
    );
  }

  // V1.0.1 atomic-purchase-flow lock (2026-05-18).
  //
  // True from the moment the PAYG floating window OR PaywallScreen
  // opens, until that flow closes (purchase success, cancel, OR
  // user manually closes the window). Provides the architectural
  // guarantee that the user cannot rapid-tap a different template
  // during an in-progress purchase chain — which previously caused
  // 2 distinct bugs:
  //   1. PAYG floating window re-spawning multiple times mid-purchase
  //      because rapid taps each fired their own cap-check.
  //   2. Suspected wrong-credit-grant (50 selected, 5 granted) — most
  //      likely triggered by accidental tile re-selection on a
  //      respawned window during the race.
  //
  // Read by gallery / home / try-on entry points to short-circuit
  // template taps. Set via beginPurchaseFlow / endPurchaseFlow which
  // CreditPackFloatingWindow.show wraps around its showDialog call.
  bool _purchaseFlowActive = false;

  bool _loaded = false;
  bool _refreshing = false;
  // Separate lock from _refreshing so a sync (which is heavier — extra
  // RC REST round-trip) doesn't pile up if RC SDK fires CustomerInfo
  // updates rapidly (e.g. listener storms during a quick background-
  // foreground bounce).
  bool _syncing = false;

  // Shared in-flight futures for coalescing concurrent callers.
  //
  // Without these, the old `if (_refreshing) return;` early-return
  // silently broke explicit `await refresh()` callers: they thought
  // they were waiting for the refresh to land, but actually just
  // received an immediate no-op and read stale cached state on the
  // next line.
  //
  // Caught 2026-05-14 in sandbox testing: user returned from
  // background after sub expired via webhook → _onSubscriptionChanged
  // fired an unawaited syncSubscriptionAndRefresh → user tapped a
  // tile within the in-flight window → TryOnSelfieScreen.open's
  // upcoming `await refresh()` would early-return → cached
  // `_reason = dailyCapHit` (from before sub expired) was read →
  // wrong snackbar shown. Second tap a couple seconds later saw the
  // correct (fresh) state because by then sync had landed.
  //
  // Fix: coalesce concurrent callers onto a single in-flight future
  // and have all callers actually await that future's completion.
  Future<void>? _refreshFuture;
  Future<void>? _syncFuture;

  /// True if the most recent backend / RC check says generate is
  /// allowed. Optimistic on first boot — flips to false once
  /// /api/entitlement returns a blocking reason.
  bool get allowed => _subscription.isPro || _allowed;

  /// The most recent backend reason. Use [shouldShowPaywall] for the
  /// routing decision rather than comparing this directly.
  EntitlementReason get reason => _reason;

  /// True if the next attempted generation should route to the
  /// paywall (vs. snackbar). Considers current subscription period
  /// — yearly users hitting period cap get a snackbar, not paywall.
  bool get shouldShowPaywall => !_subscription.isPro &&
      _reason.shouldShowPaywallFor(_subscriptionPeriod);

  /// True if the user is in their trial window (generate allowed,
  /// counters ticking). Useful for "X gens left" badges.
  bool get isInTrial => !_subscription.isPro &&
      _reason == EntitlementReason.trial &&
      (_trialGensRemaining ?? 0) > 0;

  /// True iff the user is currently an **active subscriber** (Lumi
  /// Queen). Drives crown / Queen badge / membership chip / "Manage
  /// subscription" UI. Deliberately does NOT include
  /// [EntitlementReason.creditOnly] — an ex-subscriber burning down
  /// leftover credits can still generate ([allowed] is true) but is
  /// not a Queen and shouldn't render Queen chrome.
  bool get isPro =>
      _subscription.isPro || _reason == EntitlementReason.subscribed;

  /// User's current subscription period (weekly / monthly / yearly)
  /// or null if not subscribed. Drives the upgrade-ladder paywall
  /// filter on cap-hit.
  SubscriptionPeriod? get subscriptionPeriod => _subscriptionPeriod;

  /// Which tiers a post-cap PaywallScreen should show. Empty set
  /// means caller should NOT push the paywall (yearly user hit
  /// period cap → snackbar instead). Non-subscribers get null →
  /// caller decides (typically: show all tiers).
  Set<SubscriptionPeriod>? get upgradeLadderTargets {
    final p = _subscriptionPeriod;
    if (p == null) return null;
    return p.upgradeLadderTargets();
  }

  int? get trialGensRemaining => _trialGensRemaining;
  int? get dailyGensRemaining => _dailyGensRemaining;
  int? get periodGensRemaining => _periodGensRemaining;

  /// Server's verdict on whether to fire the ONE automatic feedback prompt:
  /// true once the user has generated at least once (after the first
  /// generation) and has never submitted. Pair it with
  /// [firstFeedbackPromptShown] at the call site —
  /// this getter says "the user qualifies", the latch says "we already
  /// asked". Never derive this from [trialGensRemaining]; the backend counts
  /// total generations, which is not the same series as trial remaining once
  /// a subscription or a bonus is in play.
  bool get shouldPromptFeedback => _shouldPromptFeedback;

  /// Whether the low-trial reminder capsule should show for [remaining] RIGHT
  /// NOW: it's in the last-two window (1 or 2 left) AND a strictly-newer low
  /// than anything already announced + persisted. Returns false until the
  /// persisted floor has loaded, so a cold restart never re-flashes a count
  /// the user already saw. Pure — the caller invokes [markTrialAnnounced] once
  /// the capsule has actually been shown (on dismiss).
  ///
  /// **Non-monotonic remaining (2026-07-19).** The floor alone was sufficient
  /// while `trial_gens_remaining` only ever fell. The repeatable feedback
  /// bonus raises `effective_cap`, so remaining can rise (2 → 3), and a pure
  /// floor would then swallow the capsule forever after: the user burns the
  /// bonus back down to 2 and 1 with no warning at all. The floor is NOT
  /// deleted — it is *released* by [_observeTrialRemaining] at the exact
  /// moment the server reports a higher count than the one we last saw. So:
  ///   - same count re-read on a cold restart → floor intact → no capsule
  ///     (the original bug stays fixed);
  ///   - genuine new low after an upward jump → floor was released → the
  ///     capsule fires once per newly-earned decrement, as designed.
  bool shouldAnnounceTrial(int remaining) =>
      _announceFloorLoaded &&
      remaining > 0 &&
      remaining <= 2 &&
      (_trialAnnounceFloor == null || remaining < _trialAnnounceFloor!);

  /// Record the latest server-reported [remaining] and release the announce
  /// floor when the count went UP (feedback bonus granted → higher
  /// `effective_cap`). Only an upward move clears the floor; equal or lower
  /// counts leave it exactly as-is, which is what keeps a cold restart from
  /// re-flashing an already-seen count. Called from every path that learns a
  /// fresh remaining: [_doRefresh], [submitFeedbackDetailed],
  /// [recordBackendBlock].
  Future<void> _observeTrialRemaining(int? remaining) async {
    if (remaining == null) return;
    final previous = _trialLastRemaining;
    final jumpedUp = previous != null && remaining > previous;
    _trialLastRemaining = remaining;
    if (jumpedUp) _trialAnnounceFloor = null;
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setInt(_kTrialLastRemainingKey, remaining);
      if (jumpedUp) await prefs.remove(_kTrialAnnounceFloorKey);
    } catch (e) {
      debugPrint('trial_last_remaining write failed: $e');
    }
  }

  /// Persist that the reminder for [remaining] has been shown, so it won't
  /// re-appear (this session or after a restart). Idempotent; only ever lowers
  /// the floor. Deliberately does NOT notify — the capsule owns its own
  /// visibility, and a notify here would rebuild the banner mid-dismiss.
  Future<void> markTrialAnnounced(int remaining) async {
    if (_trialAnnounceFloor != null && remaining >= _trialAnnounceFloor!) {
      return;
    }
    _trialAnnounceFloor = remaining;
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setInt(_kTrialAnnounceFloorKey, remaining);
    } catch (e) {
      debugPrint('trial_announce_floor write failed: $e');
    }
  }
  bool get isLoaded => _loaded;
  bool get isRefreshing => _refreshing;

  /// V1.0.1 PAYG: cached `users.credit_balance` from the last
  /// /api/entitlement refresh. Drives "X credits remaining" UI hints
  /// and lets the floating window surface a balance after purchase.
  int get creditBalance => _creditBalance;

  /// V1.0.1 PAYG: True when the most recent /api/generate 402 (or
  /// /api/entitlement) said the user is a subscriber sitting at a
  /// daily or period cap with zero credits — i.e. the perfect moment
  /// to open the credit pack floating window.
  bool get canBuyCredits => _canBuyCredits;

  /// V1.0.1 atomic-purchase-flow lock (2026-05-18). True while the
  /// PAYG floating window OR PaywallScreen is open and the user is
  /// in the middle of a purchase decision / Apple confirmation /
  /// backend reconciliation.
  ///
  /// **Read this BEFORE every template tap.** When true, template
  /// taps from Gallery / Home / Recent Creations should be ignored
  /// (silent return — no toast, no haptic) so the user cannot
  /// trigger another cap-check that would re-spawn the PAYG window
  /// or duplicate-purchase. Drains naturally when the window closes.
  ///
  /// See `CreditPackFloatingWindow.show` which wraps its showDialog
  /// in beginPurchaseFlow / endPurchaseFlow.
  bool get isInPurchaseFlow => _purchaseFlowActive;

  /// Set the purchase-flow lock. Idempotent — calling twice with the
  /// flag already set is a no-op. Caller must pair with
  /// [endPurchaseFlow] in a try/finally to guarantee the lock drains
  /// even on exception.
  void beginPurchaseFlow() {
    if (_purchaseFlowActive) return;
    _purchaseFlowActive = true;
    notifyListeners();
  }

  /// Clear the purchase-flow lock. Idempotent.
  void endPurchaseFlow() {
    if (!_purchaseFlowActive) return;
    _purchaseFlowActive = false;
    notifyListeners();
  }

  /// Pull the latest entitlement state from the backend. Cheap (~1
  /// round-trip, no AI involvement). Call:
  ///   - At app boot (after auth)
  ///   - On app foreground
  ///   - After a successful generation (counter incremented backend-
  ///     side, client should refresh to know how many gens are left)
  ///   - After a purchase completes (RC listener will also notify,
  ///     but explicit refresh closes the race with backend webhook
  ///     latency)
  ///
  /// **Coalescing semantic (post-2026-05-14):** if another caller has
  /// already kicked off a refresh, this await joins the same future
  /// and returns once that operation lands. Earlier behavior was
  /// `if (_refreshing) return;` which gave awaiters a silent no-op,
  /// causing them to read stale cached state on the next line.
  ///
  /// Failures are swallowed — the store keeps its previous state
  /// rather than flapping to a "blocked" UI on a network blip.
  Future<void> refresh() async {
    final pending = _refreshFuture;
    if (pending != null) return pending;
    final future = _doRefresh();
    _refreshFuture = future;
    try {
      await future;
    } finally {
      _refreshFuture = null;
    }
  }

  Future<void> _doRefresh() async {
    _refreshing = true;
    try {
      final body = await _api.getJson('/api/entitlement');
      _allowed = body['allowed'] as bool? ?? false;
      _reason = EntitlementReason.fromString(body['reason'] as String?);
      _trialGensRemaining = body['trial_gens_remaining'] as int?;
      _dailyGensRemaining = body['daily_gens_remaining'] as int?;
      _periodGensRemaining = body['period_gens_remaining'] as int?;
      _subscriptionPeriod =
          SubscriptionPeriod.fromString(body['subscription_period'] as String?);
      // V1.0.1 PAYG fields. Older backends without these keys safely
      // default to (0, false) which means "no credits, no buy option" —
      // the floating window won't open and we fall through to legacy.
      _creditBalance = body['credit_balance'] as int? ?? 0;
      _canBuyCredits = body['can_buy_credits'] as bool? ?? false;
      // Feedback-survey signal — taken verbatim from the server. A backend
      // that predates it simply omits the key and we stay silent.
      _shouldPromptFeedback = body['should_prompt_feedback'] as bool? ?? false;
      // Fold the fresh count into the announce bookkeeping BEFORE notifying,
      // so a bonus-driven upward jump releases the floor in the same frame
      // the capsule re-evaluates.
      unawaited(_observeTrialRemaining(_trialGensRemaining));
      _loaded = true;
      notifyListeners();
    } catch (e) {
      debugPrint('EntitlementStore.refresh failed: $e');
    } finally {
      _refreshing = false;
    }
  }

  /// Force the backend to query RevenueCat for this user's current
  /// entitlement state and write it through to the `users` table,
  /// then refresh the cached gate. Use this:
  ///
  /// 1. Immediately after a successful RC purchase or restore — the
  ///    RC webhook to our backend can lag 1-10s, and any
  ///    `/api/generate` call inside that window otherwise re-fires
  ///    the trial-exhausted 402 even though the user just paid.
  ///
  /// 2. On any RC SDK CustomerInfo update (auto-fired by the SDK on
  ///    app foreground after a 5-min cache TTL, see
  ///    [_onSubscriptionChanged]). This propagates the SDK-side
  ///    state freshness to backend Supabase, closing the gap when a
  ///    RENEWAL/EXPIRATION webhook to our backend was dropped but
  ///    RC SDK picked up the state from RC cloud directly.
  ///
  /// 3. Before pushing PaywallScreen if RC SDK reports `isPro=true`
  ///    but cached gate state says paywall — see
  ///    [confirmShouldShowPaywall]. Last-mile defense against
  ///    "paying user got paywalled by stale backend state".
  ///
  /// **Coalescing semantic (post-2026-05-14):** concurrent callers
  /// share a single in-flight future — if one is already running,
  /// this await joins it rather than early-returning. This guarantees
  /// `await syncSubscriptionAndRefresh()` actually waits for the
  /// sync to land before the caller's next line reads cached state.
  /// (Earlier `if (_syncing) return;` early-return was the same
  /// silent-noop trap as `refresh()`.)
  ///
  /// Failures are swallowed (logged); the subsequent `refresh()`
  /// runs regardless.
  Future<void> syncSubscriptionAndRefresh() async {
    final pending = _syncFuture;
    if (pending != null) return pending;
    final future = _doSyncAndRefresh();
    _syncFuture = future;
    try {
      await future;
    } finally {
      _syncFuture = null;
    }
  }

  Future<void> _doSyncAndRefresh() async {
    _syncing = true;
    try {
      try {
        await _api.postJson('/api/subscription/sync', body: const {});
      } catch (e) {
        debugPrint('EntitlementStore.syncSubscriptionAndRefresh sync failed: $e');
      }
      await refresh();
    } finally {
      _syncing = false;
    }
  }

  /// Defense-in-depth check at any tap-site about to push
  /// PaywallScreen. Resolves the two-way divergence between RC SDK's
  /// CustomerInfo cache and our backend's cached gate state:
  ///
  ///   (A) Backend says paywall, RC SDK says pro:
  ///       e.g. sub expired → webhook updated Supabase → cached
  ///       reason is trial_exhausted; but RC SDK's 5-min CustomerInfo
  ///       cache hasn't refreshed yet so isPro still reports true.
  ///       Without force-refresh of RC SDK, the `shouldShowPaywall`
  ///       getter's `!_subscription.isPro` clause makes it false, and
  ///       a naive early-return would skip the paywall entirely —
  ///       generation proceeds, backend correctly 402s, user lands
  ///       on FullLook with the "Couldn't create your look" error
  ///       placeholder instead of the paywall they should have seen.
  ///       (Caught 2026-05-14 in sandbox: user canceled sub, waited
  ///       for expiry, tapped template at the expiry moment.)
  ///
  ///   (B) RC SDK says pro, backend says paywall:
  ///       e.g. user just paid → RC SDK got the CustomerInfo update →
  ///       but RC's webhook to our backend hasn't landed and the
  ///       client-triggered /api/subscription/sync is in flight.
  ///       Without a backend sync round-trip, a naive "trust RC SDK"
  ///       would skip the paywall — correct here — but only because
  ///       backend will eventually agree, not because backend's
  ///       paywall reason was wrong.
  ///
  /// Strategy: if the backend's cached `_reason` implies paywall, we
  /// trust THAT signal as authoritative and force BOTH sides to
  /// refresh (RC SDK cache invalidation + backend sync). After both
  /// settle, re-read `shouldShowPaywall` and return that.
  ///
  /// Returns:
  ///   - `true`  → push paywall
  ///   - `false` → don't push paywall (user is genuinely pro)
  ///
  /// Caller pattern:
  ///   ```dart
  ///   if (await entitlement.confirmShouldShowPaywall()) {
  ///     await PaywallScreen.show(context, ...);
  ///   } else {
  ///     // user IS pro after refresh — retry whatever they were doing
  ///   }
  ///   ```
  Future<bool> confirmShouldShowPaywall() async {
    // Backend's cached reason is the authoritative paywall signal.
    // If it doesn't say paywall, we're done — no paywall regardless
    // of what RC SDK thinks.
    final reasonImpliesPaywall =
        _reason.shouldShowPaywallFor(_subscriptionPeriod);
    if (!reasonImpliesPaywall) return false;

    // Backend says paywall. If RC SDK also agrees (not pro), fast-
    // path the decision — no need to round-trip.
    if (!_subscription.isPro) return true;

    // Divergence: backend says paywall but RC SDK still reports pro.
    // Force RC SDK to bust its CustomerInfo cache (5-min TTL) and
    // re-fetch from RC cloud; in parallel, sync backend so it's also
    // current. After both settle, the cached state on both sides
    // reflects RC cloud's actual current entitlement state.
    debugPrint(
      '[EntitlementStore] paywall divergence: backend reason=$_reason '
      '(paywall-implying) but RC SDK.isPro=true; forcing both sides '
      'to refresh from RC cloud before deciding',
    );
    await Future.wait([
      _subscription.forceRefreshCustomerInfo(),
      syncSubscriptionAndRefresh(),
    ]);

    // Re-read after both refresh paths landed. shouldShowPaywall now
    // reflects RC cloud's truth on both sides.
    return shouldShowPaywall;
  }

  /// Report a 402 outcome from /api/generate. Some calls might
  /// surprise the client (e.g. another device just used the last
  /// trial gen). Pass the parsed `detail` map from the API exception
  /// so the store can update its cached state without a full
  /// round-trip.
  void recordBackendBlock({
    required String reason,
    int? trialGensRemaining,
    int? dailyGensRemaining,
    int? periodGensRemaining,
    String? subscriptionPeriod,
    int? creditBalance,
    bool? canBuyCredits,
  }) {
    _allowed = false;
    _reason = EntitlementReason.fromString(reason);
    _trialGensRemaining = trialGensRemaining ?? _trialGensRemaining;
    if (trialGensRemaining != null) {
      unawaited(_observeTrialRemaining(trialGensRemaining));
    }
    _dailyGensRemaining = dailyGensRemaining ?? _dailyGensRemaining;
    _periodGensRemaining = periodGensRemaining ?? _periodGensRemaining;
    if (subscriptionPeriod != null) {
      _subscriptionPeriod = SubscriptionPeriod.fromString(subscriptionPeriod);
    }
    if (creditBalance != null) _creditBalance = creditBalance;
    if (canBuyCredits != null) _canBuyCredits = canBuyCredits;
    notifyListeners();
  }

  /// V1.0.1 PAYG: orchestrate a credit pack purchase end-to-end.
  ///
  /// Flow:
  ///   1. Hand the package to SubscriptionManager which calls
  ///      `Purchases.purchasePackage` (Apple's IAP sheet).
  ///   2. On Apple-side success, extract the latest non-subscription
  ///      transaction id for that product.
  ///   3. POST {product_id, rc_transaction_id} to /api/credits/purchase
  ///      which triggers backend RC sync + idempotent grant.
  ///   4. Refresh /api/entitlement to pick up the new credit_balance
  ///      and reset can_buy_credits.
  ///   5. Return an outcome the floating window can render.
  ///
  /// Failure modes:
  ///   - User cancels Apple sheet → [CreditPackPurchaseOutcomeKind.cancelled]
  ///   - Apple charge fails → [CreditPackPurchaseOutcomeKind.failure]
  ///     with the platform error message.
  ///   - Apple charges but our backend POST fails → still treated as
  ///     [CreditPackPurchaseOutcomeKind.success]; the RC webhook will
  ///     reconcile within seconds. Better to confirm the purchase
  ///     than alarm a paying user with a "purchase failed" toast.
  Future<CreditPackPurchaseOutcome> purchaseCreditPack(Package package) async {
    final result = await _subscription.purchaseConsumable(package);

    if (result.isCancelled) {
      return CreditPackPurchaseOutcome._cancelled();
    }
    if (!result.isSuccess) {
      return CreditPackPurchaseOutcome._failure(
        result.errorMessage ?? 'Purchase failed',
      );
    }

    // Apple side succeeded. Notify backend with bounded retry to ride
    // out RC's eventual-consistency window for consumable purchases
    // (typically 0-30s between StoreKit callback and RC REST API
    // surfacing the tx). The 2026-05-16 silent-grant-fail bug was
    // partly caused by a single best-effort POST being swallowed.
    Map<String, dynamic>? backendResp;
    Object? lastErr;
    const retryDelaysMs = [0, 800, 2000, 4000];
    for (final delayMs in retryDelaysMs) {
      if (delayMs > 0) {
        await Future.delayed(Duration(milliseconds: delayMs));
      }
      try {
        backendResp = await _api.postJson(
          '/api/credits/purchase',
          body: {
            'product_id': result.productId,
            'rc_transaction_id': result.transactionId,
          },
        );
        debugPrint(
          'EntitlementStore.purchaseCreditPack backend OK '
          '(attempt after ${delayMs}ms): $backendResp',
        );
        break;
      } catch (e) {
        lastErr = e;
        debugPrint(
          'EntitlementStore.purchaseCreditPack backend POST failed '
          '(attempt after ${delayMs}ms): $e',
        );
      }
    }

    if (backendResp == null) {
      // Every retry failed. Surface explicitly instead of fake-
      // success — user already paid Apple, this is a transient
      // server-side issue. Background-refresh anyway in case the
      // server's webhook reconcile path catches up before the user
      // checks Profile.
      unawaited(refresh());
      return CreditPackPurchaseOutcome._serverProcessing(
        'credits POST failed after retries: $lastErr',
      );
    }

    // Backend POST returned authoritative new balance. Update local
    // state IMMEDIATELY from the response so the dialog can pop fast
    // (don't block on /api/entitlement round-trip). Also flip
    // _canBuyCredits → false: user just bought, no longer needs the
    // PAYG offer surface. Fire-and-forget the full refresh in the
    // background to also sync subscription_period / cap remaining /
    // other non-credit fields that don't gate window closing.
    //
    // Trimmed 2026-05-17: previous version awaited refresh()
    // here, adding 200-500ms of perceived wait between Apple's "thank
    // you" sheet and our dialog closing. Window now closes within ~50ms
    // of backend POST returning success.
    final serverBalance = backendResp['credit_balance'] as int?;
    if (serverBalance != null) {
      _creditBalance = serverBalance;
      _canBuyCredits = false;
      notifyListeners();
    }
    unawaited(refresh());

    return CreditPackPurchaseOutcome._success(
      productId: result.productId,
      newBalance: serverBalance ?? _creditBalance,
    );
  }

  void _onSubscriptionChanged() {
    // RC SDK CustomerInfo update. Fires on:
    //   - successful purchase / restore (post-2026-05-14 PaywallScreen
    //     already calls syncSubscriptionAndRefresh explicitly before
    //     control returns, but doing it again here is harmless via
    //     the _syncing lock)
    //   - app foreground after the SDK's 5-min cache TTL has elapsed
    //     (RC SDK auto-refreshes CustomerInfo from RC cloud, then
    //     fires this listener)
    //   - server-pushed CustomerInfo updates from RC (rare)
    //
    // Why we call syncSubscriptionAndRefresh (not just refresh):
    // RC SDK state and our backend's cached Supabase state are
    // independent caches of the same underlying RC truth. If the
    // RENEWAL/EXPIRATION webhook to backend was dropped, RC SDK
    // can still pick up the change from RC cloud directly on its
    // periodic foreground refresh. Without propagating that to
    // backend, the next /api/generate sees stale Supabase state
    // and returns a wrong 402 to a user RC SDK already knows is
    // pro. The sync closes that gap deterministically.
    //
    // Cost: ~200ms extra per CustomerInfo update (one POST to
    // /api/subscription/sync triggers one backend RC REST call).
    // Throttled by _syncing lock, so rapid SDK listener storms
    // collapse to one round-trip.
    notifyListeners(); // immediate UI flip via [isPro] / [allowed]
    unawaited(syncSubscriptionAndRefresh());
  }

  @override
  void dispose() {
    _subscription.removeListener(_onSubscriptionChanged);
    super.dispose();
  }
}

/// InheritedNotifier wrapper so any widget under MainShell can
/// `EntitlementScope.of(context)` for the store.
class EntitlementScope extends InheritedNotifier<EntitlementStore> {
  const EntitlementScope({
    super.key,
    required EntitlementStore store,
    required super.child,
  }) : super(notifier: store);

  static EntitlementStore of(BuildContext context) {
    final scope =
        context.dependOnInheritedWidgetOfExactType<EntitlementScope>();
    assert(scope != null, 'EntitlementScope missing above this context');
    return scope!.notifier!;
  }

  /// Nullable variant of [of]. Returns `null` when the calling
  /// context has no `EntitlementScope` ancestor — useful for widgets
  /// like `Lumi` that need to observe pro state for visual variants
  /// but should degrade gracefully (no crown, just the base mascot)
  /// when used outside a fully-wired scope tree (test scaffolds,
  /// boot transient frames before main.dart finishes provider setup).
  static EntitlementStore? maybeOf(BuildContext context) {
    return context
        .dependOnInheritedWidgetOfExactType<EntitlementScope>()
        ?.notifier;
  }
}

/// Sibling scope that exposes the raw SubscriptionManager — used by
/// PaywallScreen to drive purchase / restore actions, and by Profile
/// screen for "Manage Subscription" deep links.
class SubscriptionScope extends InheritedNotifier<SubscriptionManager> {
  const SubscriptionScope({
    super.key,
    required SubscriptionManager manager,
    required super.child,
  }) : super(notifier: manager);

  static SubscriptionManager of(BuildContext context) {
    final scope =
        context.dependOnInheritedWidgetOfExactType<SubscriptionScope>();
    assert(scope != null, 'SubscriptionScope missing above this context');
    return scope!.notifier!;
  }
}

// Tiny helper — `unawaited()` is in dart:async but importing dart:async
// just for it is overkill. Inline it.
void unawaited(Future<void> _) {}

// ────────────────────────────────────────────────────────────────────
// V1.0.1 PAYG — outcome envelope returned by purchaseCreditPack.
// ────────────────────────────────────────────────────────────────────

enum CreditPackPurchaseOutcomeKind { success, cancelled, failure, serverProcessing }

class CreditPackPurchaseOutcome {
  final CreditPackPurchaseOutcomeKind kind;
  final String? productId;
  final int? newBalance;
  final String? errorMessage;

  const CreditPackPurchaseOutcome._(
    this.kind,
    this.productId,
    this.newBalance,
    this.errorMessage,
  );

  factory CreditPackPurchaseOutcome._success({
    required String? productId,
    required int? newBalance,
  }) =>
      CreditPackPurchaseOutcome._(
        CreditPackPurchaseOutcomeKind.success,
        productId,
        newBalance,
        null,
      );

  factory CreditPackPurchaseOutcome._cancelled() =>
      const CreditPackPurchaseOutcome._(
        CreditPackPurchaseOutcomeKind.cancelled,
        null,
        null,
        null,
      );

  factory CreditPackPurchaseOutcome._failure(String message) =>
      CreditPackPurchaseOutcome._(
        CreditPackPurchaseOutcomeKind.failure,
        null,
        null,
        message,
      );

  // Apple charged but our backend POST didn't confirm in time. NOT a
  // failure — credits land via the webhook reconcile / next refresh. The
  // [message] is a dev-only detail; the UI shows localized "processing"
  // copy. See EntitlementStore.purchaseCreditPack.
  factory CreditPackPurchaseOutcome._serverProcessing(String message) =>
      CreditPackPurchaseOutcome._(
        CreditPackPurchaseOutcomeKind.serverProcessing,
        null,
        null,
        message,
      );

  bool get isSuccess => kind == CreditPackPurchaseOutcomeKind.success;
  bool get isCancelled => kind == CreditPackPurchaseOutcomeKind.cancelled;
  bool get isFailure => kind == CreditPackPurchaseOutcomeKind.failure;
}

/// The backend's verdict on one full-survey submission.
///
/// [reason] is the server's own name for the outcome — the client maps it to
/// copy and never re-computes the one-time-grant rule locally.
class FeedbackSubmitResult {
  const FeedbackSubmitResult({
    required this.grantedBonus,
    required this.reason,
  });

  /// Free looks added by this submission: 10 on the first completed survey,
  /// 0 on every later one.
  final int grantedBonus;

  /// One of the `k*` constants below. Unknown values are tolerated and fall
  /// back to the generic thanks, so a new server reason never breaks an
  /// older build.
  final String reason;

  /// First completed survey — the +10 grant landed.
  static const String granted = 'granted';

  /// The user had already completed the survey before; the note is stored but
  /// nothing is granted.
  static const String alreadySubmitted = 'already_submitted';

  /// The RPC found no users row for this id — an internal error, not a user
  /// mistake. The submission was NOT stored, and no success tick should show.
  static const String unknownUser = 'unknown_user';
}
