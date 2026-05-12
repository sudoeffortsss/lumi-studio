import 'package:flutter/widgets.dart';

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
  }

  final ApiClient _api;
  final SubscriptionManager _subscription;

  bool _allowed = true; // start optimistic; backend gates the actual call
  EntitlementReason _reason = EntitlementReason.trial;
  int? _trialGensRemaining;
  int? _dailyGensRemaining;
  int? _periodGensRemaining;
  SubscriptionPeriod? _subscriptionPeriod;
  bool _loaded = false;
  bool _refreshing = false;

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

  /// True if the user has an active paid entitlement (RC OR backend
  /// agreement). Use this to drive Profile-screen UI like "Manage
  /// subscription" vs "Upgrade".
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
  bool get isLoaded => _loaded;
  bool get isRefreshing => _refreshing;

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
  /// Failures are swallowed — the store keeps its previous state
  /// rather than flapping to a "blocked" UI on a network blip.
  Future<void> refresh() async {
    if (_refreshing) return;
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
  /// then refresh the cached gate. Use this immediately after a
  /// successful RC purchase or restore — the RC webhook to our
  /// backend can lag 1-10s, and any `/api/generate` call inside that
  /// window otherwise re-fires the trial-exhausted 402 even though
  /// the user just paid. Calling `/api/subscription/sync` short-
  /// circuits that race by having the backend ask RC directly.
  Future<void> syncSubscriptionAndRefresh() async {
    try {
      await _api.postJson('/api/subscription/sync', body: const {});
    } catch (e) {
      debugPrint('EntitlementStore.syncSubscriptionAndRefresh sync failed: $e');
    }
    await refresh();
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
  }) {
    _allowed = false;
    _reason = EntitlementReason.fromString(reason);
    _trialGensRemaining = trialGensRemaining ?? _trialGensRemaining;
    _dailyGensRemaining = dailyGensRemaining ?? _dailyGensRemaining;
    _periodGensRemaining = periodGensRemaining ?? _periodGensRemaining;
    if (subscriptionPeriod != null) {
      _subscriptionPeriod = SubscriptionPeriod.fromString(subscriptionPeriod);
    }
    notifyListeners();
  }

  void _onSubscriptionChanged() {
    // RC state changed (purchase / restore / expiration). Refresh
    // backend so /api/entitlement reflects the new pro state.
    // Webhook usually delivers within seconds; this refresh closes
    // the gap for users actively in the paywall flow.
    notifyListeners(); // immediate UI flip via [isPro] / [allowed]
    unawaited(refresh());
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
