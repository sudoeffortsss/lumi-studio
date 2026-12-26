import 'package:flutter/material.dart';
import 'package:purchases_flutter/purchases_flutter.dart';

import '../../l10n/app_localizations.dart';
import '../data/subscription_manager.dart';
import '../state/entitlement_store.dart';
import '../ui/glass_chip.dart';
import '../ui/glow_backdrop.dart';
import '../ui/lumi.dart';
import '../ui/shell_route.dart';
import '../ui/lumi_top_banner.dart';
import '../ui/pill_button.dart';
import '../ui/tokens.dart';
import '../services/legal_launcher.dart';
import 'main_shell.dart';

/// Safe pop helper for the paywall's exit paths (close chip, Restore
/// success, Purchase success). Falls back to a clean `pushReplacement`
/// of [MainShell] when the navigator stack would otherwise be empty
/// after the pop — without this, certain push-replace navigation
/// paths can land the user on a black screen because no route sits
/// below the paywall.
void _safePopFromPaywall(BuildContext context) {
  final nav = Navigator.of(context);
  if (nav.canPop()) {
    nav.pop();
    return;
  }
  nav.pushReplacement(
    ShellRoute(builder: (_) => const MainShell()),
  );
}

/// PaywallScreen — V1 carousel layout (rewritten 2026-05-03).
///
/// Layout (top → bottom):
///   1. Close (X) + Restore in [_TopBar]
///   2. Lumi (halo off) + headline only — no feature table / subcopy
///   3. Row-list tiers: Annual / Monthly / Weekly selectable rows
///   4. Bottom-anchored Continue CTA + concise billing disclaimer
///
/// **Why no "Free Trial" copy on this paywall:** Lumi uses a
/// server-side gen-counter trial (4 generations, lifetime, enforced
/// by `entitlement_manager.py`). By the time a user reaches this
/// paywall, they've already exhausted that trial. Apple's intro-offer
/// trial pattern (the one that auto-bills after the trial period) is
/// NOT used, so showing "Start Free Trial" copy here would be both
/// misleading AND a 3.1.2 risk. CTA reads "Subscribe."
///
/// **Apple 2026 compliance contract:**
///   1. NO toggle UI — three independent cards in a horizontal
///      carousel, each with its own Subscribe button. Toggle paywalls
///      have been auto-rejected under Guideline 3.1.2 since mid-Jan
///      2026.
///   2. Billed amount is the most prominent text on each card
///      (38px Urbanist w800 vs 13px subordinate copy).
///   3. Restore button is in the paywall top bar. Paywall-only is
///      the shipped V1 decision — a lapsed subscriber hits the
///      paywall on any gated action, and Apple 3.1.1 doesn't
///      mandate a specific surface.
///   4. Terms of Use + Privacy Policy links open GitHub Pages (hot-updatable).
///   5. Auto-renewal disclosure copy in the small-print footer.
///
/// **Push pattern:** Pushed full-screen modally from any surface
/// that hits a `needs_paywall` / `trial_exhausted` / `period_cap_hit`
/// (non-yearly) entitlement reason. See
/// `try_on_selfie_screen.dart` and `full_look_screen.dart` for the
/// call sites that route ladder context through `restrictToTiers`.
class PaywallScreen extends StatefulWidget {
  /// Optional copy override above the carousel. Lets callers
  /// contextualize ("You've used your free trial — continue with
  /// Lumi Queen" / "Save $60/year with Annual") vs the default
  /// headline.
  final String? contextHeadline;

  /// Optional set of tiers to show. Implements the upgrade ladder:
  ///   - non-subscriber + needsPaywall/trialExhausted → null (show
  ///     all 3 tiers)
  ///   - weekly subscriber hit period cap → {monthly, yearly}
  ///     (hide weekly — they already have it; push up the ladder)
  ///   - monthly subscriber hit period cap → {yearly} (only the
  ///     upgrade target)
  ///   - yearly subscriber hit period cap → caller should show
  ///     a friendly snackbar, NOT push this screen
  ///
  /// Null means "no filter" (show all available tiers).
  final Set<SubscriptionPeriod>? restrictToTiers;

  /// Render hardcoded V1 cards ($6.99/wk + $9.99/mo + $59.99/yr)
  /// without consulting RevenueCat at all. Used to capture the
  /// App Store Connect "Review Screenshot" before ASC products are
  /// approved (chicken-and-egg: ASC product review needs a
  /// screenshot, but the real paywall can't render without
  /// approved products being fetched via RC).
  ///
  /// Only reachable in debug builds (via `DevOnly`-gated entry
  /// points). Subscribe-button taps in mock mode are no-ops —
  /// purchase flow is disabled because there's no real product to
  /// buy.
  final bool mockMode;

  const PaywallScreen({
    super.key,
    this.contextHeadline,
    this.restrictToTiers,
    this.mockMode = false,
  });

  /// Convenience push helper — same MaterialPageRoute / fullscreenDialog
  /// pattern used elsewhere in the app. Returns true if the user is
  /// pro after dismiss (caller can chain a retry).
  static Future<bool> show(
    BuildContext context, {
    String? contextHeadline,
    Set<SubscriptionPeriod>? restrictToTiers,
  }) async {
    // fullscreenDialog dropped 2026-05-18. With
    // fullscreenDialog:true iOS uses modal slide-up animation AND
    // disables the edge-swipe-back gesture — users have no way out
    // except the X chip. As a non-Cupertino-modal pushed route,
    // MaterialPageRoute on iOS uses CupertinoPageTransitionsBuilder
    // which natively supports right-edge swipe to dismiss.
    await Navigator.of(context, rootNavigator: true).push<void>(
      MaterialPageRoute(
        builder: (_) => PaywallScreen(
          contextHeadline: contextHeadline,
          restrictToTiers: restrictToTiers,
        ),
      ),
    );
    if (!context.mounted) return false;
    return EntitlementScope.of(context).isPro;
  }

  /// Push the paywall in MOCK mode for App Store Connect review-
  /// screenshot capture. Renders 3 hardcoded V1 cards without
  /// touching RevenueCat. Subscribe-button taps are no-ops in this
  /// mode (no real product to buy).
  ///
  /// Use ONLY from DevOnly-gated entry points. Tree-shaking ensures
  /// any caller wrapped in [DevOnly] disappears in release builds,
  /// so this screen can never be reached in production.
  static Future<void> showMock(BuildContext context) async {
    // Same fullscreenDialog drop as PaywallScreen.show — see comment there.
    await Navigator.of(context, rootNavigator: true).push<void>(
      MaterialPageRoute(
        builder: (_) => const PaywallScreen(mockMode: true),
      ),
    );
  }

  @override
  State<PaywallScreen> createState() => _PaywallScreenState();
}

class _PaywallScreenState extends State<PaywallScreen> {
  bool _loadingOfferings = true;
  bool _purchasing = false;
  Offerings? _offerings;
  String? _errorMessage;

  /// Currently selected tier. Defaults to Yearly. The user can tap any
  /// of the stacked tier rows to swap selection; the Continue button at
  /// the bottom always reflects the current pick.
  SubscriptionPeriod _selectedTier = SubscriptionPeriod.yearly;

  @override
  void initState() {
    super.initState();
    if (widget.mockMode) {
      // Mock mode (Profile → Preview Paywall, DevOnly): renders
      // hardcoded V1 cards without touching RC. No round-trip,
      // no loader.
      _loadingOfferings = false;
      return;
    }
    // Deferred to post-frame because `_loadOfferings` calls
    // `SubscriptionScope.of(context)`, which walks the inherited
    // widget tree via `dependOnInheritedWidgetOfExactType` — Flutter
    // forbids that during initState (the dependency would resolve
    // before the State is fully attached). Post-frame guarantees the
    // first build has completed, so InheritedNotifier lookups work.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _loadOfferings();
    });
  }

  Future<void> _loadOfferings() async {
    final manager = SubscriptionScope.of(context);
    debugPrint(
      '[Paywall] _loadOfferings start · '
      'manager.isConfigured=${manager.isConfigured}',
    );
    setState(() {
      _loadingOfferings = true;
      _errorMessage = null;
    });

    // 20s timeout + one silent retry. Apple's sandbox StoreKit (and a
    // cold first fetch in production) routinely takes several seconds
    // to return products — well past the old 6s ceiling, which made
    // App Review see the "couldn't load" error state instead of the
    // tiers and report "cannot locate the In-App Purchases" (Guideline
    // 2.1(b), 2026-06-05). A healthy fetch still returns in < 1s; the
    // generous ceiling + retry only cost time in the rare slow case,
    // and the loader keeps spinning rather than flashing a false error.
    Future<Offerings?> fetchOnce() async {
      try {
        return await manager.loadOfferings().timeout(
          const Duration(seconds: 20),
          onTimeout: () {
            debugPrint('[Paywall] _loadOfferings TIMED OUT after 20s');
            return null;
          },
        );
      } catch (e) {
        debugPrint('[Paywall] _loadOfferings threw: $e');
        return null;
      }
    }

    var offerings = await fetchOnce();
    if (offerings == null) {
      debugPrint('[Paywall] first offerings fetch failed — retrying once');
      offerings = await fetchOnce();
    }
    debugPrint(
      '[Paywall] _loadOfferings done · '
      'offerings=${offerings == null ? "null" : "ok"} · '
      'current=${offerings?.current?.identifier ?? "<none>"} · '
      'packages=${offerings?.current?.availablePackages.length ?? 0}',
    );
    if (!mounted) return;
    setState(() {
      _loadingOfferings = false;
      _offerings = offerings;
      if (offerings == null) {
        _errorMessage = AppLocalizations.of(context)!.paywallLoadError;
      }
    });
  }

  Future<void> _purchase(Package package) async {
    if (_purchasing) return;
    final manager = SubscriptionScope.of(context);
    final entitlement = EntitlementScope.of(context);

    // Atomic-purchase-flow lock (2026-05-18 v2). Engages the
    // moment the user commits to subscribing — from this point any
    // template tap (Gallery / Home / Recent Creations) silently
    // no-ops via isInPurchaseFlow guard, and the screen's PopScope
    // blocks system back / edge-swipe (canPop binds to _purchasing).
    // Releases in finally regardless of success / cancel / failure.
    //
    // Previously Apple's "You're All Set" sheet would dismiss → the
    // brief gap before our Scaffold regained focus → user rapid-tap
    // template → second Apple sheet — race observed
    // 2026-05-18.
    entitlement.beginPurchaseFlow();
    setState(() => _purchasing = true);

    try {
      final result = await manager.purchase(package);
      if (!mounted) return;

      if (result.isSuccess) {
        // Close the webhook race: tell the backend to query RC right
        // now and update `users.is_subscribed` before the next
        // `/api/generate` fires. Without this the caller's fall-
        // through to startGeneration sees a 402 trial_exhausted and
        // the user lands on FullLookScreen's template-model fallback
        // instead of their generation. EntitlementScope.isPro is
        // already true client-side (RC SDK updated synchronously);
        // the sync just propagates it server-side.
        await entitlement.syncSubscriptionAndRefresh();
        if (!mounted) return;
      }
      setState(() => _purchasing = false);

      if (result.isSuccess) {
        // Capture the welcome message before pop disposes our
        // context's localization scope (we pass the message into the
        // overlay-based notification system which uses the root
        // navigator's context).
        final welcomeMessage =
            AppLocalizations.of(context)!.paywallWelcomeQueen;
        _safePopFromPaywall(context);
        if (!mounted) return;
        LumiNotifications.show(
          context,
          welcomeMessage,
          icon: Icons.workspace_premium_rounded,
          tone: LumiCapsuleTone.success,
        );
      } else if (result.isCancelled) {
        // Silent — Apple sheet was dismissed.
      } else {
        // result.failureMessage is a dev detail (PlatformException text /
        // "check RC dashboard") — log it, never show it. User gets the
        // localized capsule.
        debugPrint(
          '[Paywall] purchase failed: reason=${result.failureReason} '
          'detail=${result.failureMessage}',
        );
        LumiNotifications.show(
          context,
          AppLocalizations.of(context)!.paywallPurchaseFailed,
          icon: Icons.error_outline_rounded,
          tone: LumiCapsuleTone.error,
        );
      }
    } finally {
      entitlement.endPurchaseFlow();
    }
  }

  Future<void> _restore() async {
    if (_purchasing) return;
    final manager = SubscriptionScope.of(context);
    final entitlement = EntitlementScope.of(context);

    // Restore also goes through an Apple sheet — same race surface
    // as _purchase. Engage the atomic lock.
    entitlement.beginPurchaseFlow();
    setState(() => _purchasing = true);

    try {
      final result = await manager.restore();
      if (!mounted) return;
      debugPrint(
        '[Restore] UI · ok=${result.ok} · '
        'restoredPro=${result.restoredPro} · '
        'errorMessage=${result.errorMessage}',
      );

      if (result.ok && result.restoredPro) {
        await entitlement.syncSubscriptionAndRefresh();
        if (!mounted) return;
      }
      setState(() => _purchasing = false);

      if (result.ok && result.restoredPro) {
        final restoredMessage =
            AppLocalizations.of(context)!.paywallSubscriptionRestored;
        _safePopFromPaywall(context);
        if (!mounted) return;
        LumiNotifications.show(
          context,
          restoredMessage,
          icon: Icons.refresh_rounded,
          tone: LumiCapsuleTone.success,
        );
      } else if (result.ok && !result.restoredPro) {
        LumiNotifications.show(
          context,
          AppLocalizations.of(context)!.paywallNoPriorSubscription,
          icon: Icons.info_outline_rounded,
        );
      } else {
        // result.errorMessage already logged above — show only the
        // localized capsule, never the raw exception text.
        LumiNotifications.show(
          context,
          AppLocalizations.of(context)!.paywallRestoreFailed,
          icon: Icons.error_outline_rounded,
          tone: LumiCapsuleTone.error,
          duration: const Duration(seconds: 4),
        );
      }
    } finally {
      entitlement.endPurchaseFlow();
    }
  }

  // ── Offer-code redemption (V1.0.1) ────────────────────────────────
  // Opens the App Store offer-code sheet (creator codes).
  // StoreKit gives no completion callback, so we arm a one-shot
  // listener on SubscriptionManager: when RC's customer-info update
  // flips `pro` active, run the same success path as _restore
  // (backend sync → pop → success capsule). The listener is disarmed
  // on first fire, when a regular purchase flow takes over, and in
  // dispose — a dismissed or failed redemption leaves no residue.
  bool _redeemListenerArmed = false;
  SubscriptionManager? _redeemManager;

  Future<void> _redeemCode() async {
    if (_purchasing) return;
    final manager = SubscriptionScope.of(context);
    // Arm BEFORE presenting: on iOS 16+ the native sheet call only
    // resolves at DISMISSAL, by which time a successful redemption's
    // customer-info update may already have fired. Arming first means
    // we can't miss the flip; a cancelled sheet disarms below (and
    // dispose covers the rest).
    if (!_redeemListenerArmed) {
      _redeemManager = manager;
      _redeemListenerArmed = true;
      manager.addListener(_onRedeemInfoUpdate);
    }
    final presented = await manager.presentCodeRedemptionSheet();
    if (!presented) _disarmRedeemListener();
  }

  void _disarmRedeemListener() {
    if (_redeemListenerArmed) {
      _redeemManager?.removeListener(_onRedeemInfoUpdate);
      _redeemListenerArmed = false;
      _redeemManager = null;
    }
  }

  Future<void> _onRedeemInfoUpdate() async {
    // A concurrent purchase flow owns the success UX — stand down so
    // the paywall can't pop twice.
    if (_purchasing) {
      _disarmRedeemListener();
      return;
    }
    final manager = _redeemManager;
    if (manager == null || !manager.isPro) return;
    _disarmRedeemListener();
    if (!mounted) return;
    final entitlement = EntitlementScope.of(context);
    // Same webhook-race close as _purchase/_restore: push the fresh
    // RC state to the backend before the next /api/generate.
    await entitlement.syncSubscriptionAndRefresh();
    if (!mounted) return;
    final redeemedMessage = AppLocalizations.of(context)!.paywallCodeRedeemed;
    _safePopFromPaywall(context);
    if (!mounted) return;
    LumiNotifications.show(
      context,
      redeemedMessage,
      icon: Icons.workspace_premium_rounded,
      tone: LumiCapsuleTone.success,
    );
  }

  @override
  void dispose() {
    _disarmRedeemListener();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final headline = widget.contextHeadline ??
        AppLocalizations.of(context)!.paywallHeadlineDefault;
    final headlineParts = headline.split('\n');
    final headlineBase = AppText.display().copyWith(
      fontSize: 36,
      fontWeight: FontWeight.w700,
      height: 1.1,
    ).vf;
    final restoreEnabled = !widget.mockMode && !_purchasing;

    // Resolve the tier list & a tap handler that triggers purchase
    // for whichever row is currently selected. Mock mode renders
    // hardcoded V1 prices so the layout works for ASC review
    // screenshots even before live RC products land.
    final resolution = _resolveCards(context);

    // PopScope binds canPop to `!_purchasing` (2026-05-18 v2).
    // Pre-Continue the screen accepts iOS edge-swipe-back normally
    // (per the fullscreenDialog:false change we made earlier).
    // Post-Continue (Apple sheet in flight or just dismissed), the
    // swipe-back is blocked so the user can't escape mid-purchase
    // and rapid-tap into a second Apple sheet — the race observed
    // 2026-05-18 with annual subscription confirmation.
    return PopScope(
      canPop: !_purchasing,
      child: Scaffold(
      body: Stack(
        fit: StackFit.expand,
        children: [
          const GlowBackdrop(),
          SafeArea(
            child: Column(
              children: [
                _TopBar(
                  onClose: () => _safePopFromPaywall(context),
                  onRestore: restoreEnabled ? _restore : null,
                ),
                Expanded(
                  child: SingleChildScrollView(
                    physics: const ClampingScrollPhysics(),
                    padding: const EdgeInsets.fromLTRB(
                      AppSpace.xl,
                      AppSpace.sm,
                      AppSpace.xl,
                      AppSpace.md,
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        const _QueenMascotHero(),
                        const SizedBox(height: AppSpace.md),
                        // Hero headline mirrors Home's big headline:
                        // brand display type with a soft lead and
                        // stronger closing phrase.
                        Text.rich(
                          TextSpan(
                            style: headlineBase.copyWith(color: brand.ink),
                            children: headlineParts.length > 1
                                ? [
                                    TextSpan(
                                      text: '${headlineParts.first}\n',
                                      style: headlineBase.copyWith(
                                        color: brand.inkSoft,
                                      ),
                                    ),
                                    TextSpan(
                                      text: headlineParts.skip(1).join('\n'),
                                    ),
                                  ]
                                : [TextSpan(text: headline)],
                          ),
                          textAlign: TextAlign.center,
                        ),
                        const SizedBox(height: AppSpace.md),
                        // Tier list — stacked rows, single-select.
                        // Tap anywhere on a row to select it; the
                        // Continue button below tracks the current
                        // selection.
                        if (_loadingOfferings)
                          const _LoadingState()
                        else if (_errorMessage != null)
                          _ErrorState(
                            message: _errorMessage!,
                            onRetry: _loadOfferings,
                          )
                        else
                          _TierStack(
                            cards: resolution,
                            selected: _selectedTier,
                            onSelect: (t) => setState(() => _selectedTier = t),
                          ),
                      ],
                    ),
                  ),
                ),
                // Bottom anchored CTA + small disclaimer. SafeArea
                // includes bottom by default at the outer wrap so
                // the home-indicator clears the button.
                Padding(
                  padding: const EdgeInsets.fromLTRB(
                    AppSpace.xl,
                    AppSpace.xs,
                    AppSpace.xl,
                    AppSpace.md,
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      _ContinueButton(
                        selected: _selectedTier,
                        cards: resolution,
                        purchasing: _purchasing,
                        onPurchase: _purchase,
                      ),
                      // Offer-code entry (V1.0.1): sits directly under the
                      // CTA in the slot the centered billing disclaimer
                      // used to occupy — that line just duplicated each
                      // tier card's "Billed … · cancel anytime" copy, so
                      // the 3.1.2 price/term disclosure still lives on the
                      // cards + the Terms link. Reuses the exact _TopBarLink
                      // style — no new tones or materials. Hidden in mock
                      // mode / mid-purchase, same gating as Restore.
                      if (restoreEnabled) ...[
                        const SizedBox(height: AppSpace.sm),
                        Center(
                          child: _TopBarLink(
                            label: AppLocalizations.of(context)!
                                .paywallRedeemCodeLink,
                            onTap: _redeemCode,
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    ),
    );  // PopScope closing — wraps Scaffold above
  }

  /// Build the tier-card list for the current state. Mock mode
  /// (Profile → Preview Paywall, DevOnly) returns hardcoded V1 prices;
  /// every other path uses the real RC offerings. When RC returned
  /// nothing usable, this returns an empty map — the build branch
  /// above gates that case with the error state, so _TierStack only
  /// ever receives a populated map in non-mock mode.
  ///
  /// Takes [context] so localized strings (plan name, cadence suffix,
  /// billed-copy disclosure, save badge) can be resolved here at
  /// construction time, rather than threading AppLocalizations down
  /// through every _PlanCardData consumer widget.
  Map<SubscriptionPeriod, _PlanCardData> _resolveCards(BuildContext context) {
    if (widget.mockMode) {
      return _mockCards(context);
    }
    final offerings = _offerings;
    if (offerings == null) return const {};
    return _resolveFromOfferings(context, offerings);
  }

  Map<SubscriptionPeriod, _PlanCardData> _mockCards(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    // Mock prices stay USD-hardcoded — these cards exist only for the
    // ASC review-screenshot capture path (DevOnly-gated). Real prices
    // come from RC's storeProduct.priceString which is locale-aware.
    return {
      SubscriptionPeriod.yearly: _PlanCardData(
        name: l10n.paywallPlanAnnual,
        price: r'$59.99',
        cadenceSuffix: l10n.paywallCadenceSuffixYearly,
        billedCopy: l10n.paywallMonthlyEquiv(r'$5.00'),
        saveBadge: l10n.paywallSaveBadge(50),
        isFeatured: true,
      ),
      SubscriptionPeriod.monthly: _PlanCardData(
        name: l10n.paywallPlanMonthly,
        price: r'$9.99',
        cadenceSuffix: l10n.paywallCadenceSuffixMonthly,
        billedCopy: l10n.paywallBilledMonthly,
      ),
      SubscriptionPeriod.weekly: _PlanCardData(
        name: l10n.paywallPlanWeekly,
        price: r'$6.99',
        cadenceSuffix: l10n.paywallCadenceSuffixWeekly,
        billedCopy: l10n.paywallBilledWeekly,
      ),
    };
  }

  Map<SubscriptionPeriod, _PlanCardData> _resolveFromOfferings(
    BuildContext context,
    Offerings offerings,
  ) {
    final l10n = AppLocalizations.of(context)!;
    final current = offerings.current;
    if (current == null) return const {};
    Package? weekly;
    Package? monthly;
    Package? yearly;
    for (final pkg in current.availablePackages) {
      switch (pkg.packageType) {
        case PackageType.weekly:
          weekly = pkg;
        case PackageType.annual:
          yearly = pkg;
        case PackageType.monthly:
          monthly = pkg;
        default:
          final pid = pkg.storeProduct.identifier.toLowerCase();
          if (yearly == null &&
              (pid.contains('year') ||
                  pid.contains('annual') ||
                  pid.contains('yr'))) {
            yearly = pkg;
          } else if (weekly == null &&
              (pid.contains('week') || pid.contains('wk'))) {
            weekly = pkg;
          } else if (monthly == null &&
              (pid.contains('month') || pid.contains('mo'))) {
            monthly = pkg;
          }
      }
    }

    String? saveBadgeForYearly() {
      if (yearly == null || monthly == null) return null;
      final saved =
          (1 - yearly.storeProduct.price / (monthly.storeProduct.price * 12)) *
          100;
      if (saved <= 0) return null;
      return l10n.paywallSaveBadge(saved.round());
    }

    String? monthlyEquivLine() {
      if (yearly == null) return null;
      final m = yearly.storeProduct.price / 12;
      final priceStr = yearly.storeProduct.priceString;
      final symbol =
          RegExp(r'^[^\d\-\s]+').firstMatch(priceStr)?.group(0) ?? '';
      return l10n.paywallMonthlyEquiv('$symbol${m.toStringAsFixed(2)}');
    }

    final restrict = widget.restrictToTiers;
    bool show(SubscriptionPeriod t) => restrict == null || restrict.contains(t);

    final result = <SubscriptionPeriod, _PlanCardData>{};
    if (yearly != null && show(SubscriptionPeriod.yearly)) {
      result[SubscriptionPeriod.yearly] = _PlanCardData(
        name: l10n.paywallPlanAnnual,
        price: yearly.storeProduct.priceString,
        cadenceSuffix: l10n.paywallCadenceSuffixYearly,
        billedCopy: monthlyEquivLine() ?? l10n.paywallBilledAnnually,
        saveBadge: saveBadgeForYearly(),
        isFeatured: true,
        onSubscribe: () => _purchase(yearly!),
      );
    }
    if (monthly != null && show(SubscriptionPeriod.monthly)) {
      result[SubscriptionPeriod.monthly] = _PlanCardData(
        name: l10n.paywallPlanMonthly,
        price: monthly.storeProduct.priceString,
        cadenceSuffix: l10n.paywallCadenceSuffixMonthly,
        billedCopy: l10n.paywallBilledMonthly,
        onSubscribe: () => _purchase(monthly!),
      );
    }
    if (weekly != null && show(SubscriptionPeriod.weekly)) {
      result[SubscriptionPeriod.weekly] = _PlanCardData(
        name: l10n.paywallPlanWeekly,
        price: weekly.storeProduct.priceString,
        cadenceSuffix: l10n.paywallCadenceSuffixWeekly,
        billedCopy: l10n.paywallBilledWeekly,
        onSubscribe: () => _purchase(weekly!),
      );
    }
    return result;
  }
}

class _QueenMascotHero extends StatelessWidget {
  const _QueenMascotHero();

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          const SizedBox(
            width: 132,
            height: 126,
            // Forced `showCrown: true` — Paywall renders the crowned
            // mascot to non-pro users as aspirational imagery (the
            // user isn't pro yet, but the mascot already wears the
            // crown). Every other Lumi in the app auto-resolves the
            // crown from EntitlementScope, so flipping isPro at runtime
            // (purchase / expiry) updates them all without call-site
            // changes — only this one site needs the override.
            child: Center(
              child: Lumi(
                size: 118,
                mascotSize: 96,
                tilt: 0,
                dotStride: 2,
                lockGaze: true,
                blinkSpeed: 1.0,
                showCrown: true,
              ),
            ),
          ),
          const SizedBox(height: AppSpace.xs),
          Text(
            AppLocalizations.of(context)!.paywallLumiQueenLabel,
            textAlign: TextAlign.center,
            style: appText(
              13,
              FontWeight.w800,
              color: brand.accent,
              letterSpacing: 2.4,
            ),
          ),
        ],
      ),
    );
  }
}

// ────────────────────────────────────────────────────────────────────
// Top bar — close (X) on the left, then Restore + Terms + Privacy
// as compact text links on the right. All chrome lives here so the
// carousel lands flush with the screen bottom (2026-05-03 —
// the card lands flush). Apple Guideline 3.1.2 requires Terms of Use +
// Privacy Policy links on the paywall; they live here instead of
// the (deleted) bottom legal footer.
// ────────────────────────────────────────────────────────────────────

class _TopBar extends StatelessWidget {
  final VoidCallback onClose;

  /// Null when restore should be disabled (mock mode, in-flight
  /// purchase). The link is hidden entirely when null.
  final VoidCallback? onRestore;

  const _TopBar({required this.onClose, required this.onRestore});

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(
        AppSpace.lg,
        AppSpace.md,
        AppSpace.lg,
        AppSpace.xs,
      ),
      child: Row(
        children: [
          // App-wide back-chip standard: GlassChip 44/20 with
          // arrow_back_rounded — matches every other top-corner back
          // affordance (try-on, onboarding-selfie, full-look, legal,
          // quiz). Semantically this dismisses the paywall modal, but
          // we keep the same visual + icon as elsewhere for design
          // consistency (the user's mental model is "this corner
          // pebble takes me out of this screen").
          GlassChip(
            icon: Icons.arrow_back_rounded,
            onTap: onClose,
            size: 44,
            iconSize: 20,
          ),
          const Spacer(),
          // Compact link cluster: Restore · Terms · Privacy.
          if (onRestore != null) ...[
            _TopBarLink(
              label: AppLocalizations.of(context)!.paywallRestoreLink,
              onTap: onRestore!,
            ),
            _TopBarSep(),
          ],
          _TopBarLink(
            label: AppLocalizations.of(context)!.paywallTermsLink,
            onTap: () => LegalLauncher.open(
              context,
              document: LegalDocument.terms,
            ),
          ),
          _TopBarSep(),
          _TopBarLink(
            label: AppLocalizations.of(context)!.paywallPrivacyLink,
            onTap: () => LegalLauncher.open(
              context,
              document: LegalDocument.privacy,
            ),
          ),
        ],
      ),
    );
  }
}

/// Underlined small text link used in the paywall top bar.
class _TopBarLink extends StatelessWidget {
  final String label;
  final VoidCallback onTap;
  const _TopBarLink({required this.label, required this.onTap});

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      behavior: HitTestBehavior.opaque,
      child: Padding(
        padding: const EdgeInsets.symmetric(
          horizontal: 6,
          vertical: AppSpace.xs,
        ),
        child: Text(
          label,
          style: AppText.label().copyWith(
            color: brand.ink,
            fontSize: 12,
            fontWeight: FontWeight.w600,
            decoration: TextDecoration.underline,
            decorationColor: brand.ink.withValues(alpha: 0.4),
          ).vf,
        ),
      ),
    );
  }
}

/// Tiny middle-dot separator between top-bar links.
class _TopBarSep extends StatelessWidget {
  const _TopBarSep();
  @override
  Widget build(BuildContext context) {
    return Text(
      '·',
      style: AppText.label().copyWith(
        color: brand.inkSoft.withValues(alpha: 0.6),
        fontSize: 12,
      ),
    );
  }
}

// ────────────────────────────────────────────────────────────────────
// Plan card data — common shape between RC-package mode and mock mode.
// Kept here so _TierStack + _TierRow don't depend on RC SDK
// types directly (lets mock mode reuse the exact same render path).
// ────────────────────────────────────────────────────────────────────

@immutable
class _PlanCardData {
  /// Plan label rendered as the top eyebrow ("WEEKLY" / "MONTHLY" /
  /// "ANNUAL").
  final String name;

  /// Pre-formatted price ("$59.99"). RC priceString already
  /// handles locale (e.g. "€59,99"); we just show as-is.
  final String price;

  /// Cadence suffix shown next to price ("/year" / "/month" / "/week").
  final String cadenceSuffix;

  /// Subordinate billing-cadence copy ("Billed annually · cancel
  /// anytime"). Apple-mandated transparency below the headline price.
  final String billedCopy;

  /// Optional savings badge text ("Save 50%"). Yearly only.
  final String? saveBadge;

  /// True for the most-anchored plan (yearly). Drives accent border
  /// + slight contrast lift in the card chrome.
  final bool isFeatured;

  /// Tap handler for the in-card Subscribe button. Null = disabled
  /// (mock mode, or purchase in progress).
  final VoidCallback? onSubscribe;

  const _PlanCardData({
    required this.name,
    required this.price,
    required this.cadenceSuffix,
    required this.billedCopy,
    this.saveBadge,
    this.isFeatured = false,
    this.onSubscribe,
  });
}

// ────────────────────────────────────────────────────────────────────
// Tier stack — vertical list of selectable subscription rows.
// One single-select group; tap a row to select it. The Continue
// button at the bottom of the screen reads the current selection.
//
// Row order: Annual (top, default-selected, BEST VALUE badge) →
// Monthly → Weekly.
//
// Visual: selected row has brand.accent border + faint accent fill
// tint; unselected rows have neutral white-glass surface.
// ────────────────────────────────────────────────────────────────────

class _TierStack extends StatelessWidget {
  final Map<SubscriptionPeriod, _PlanCardData> cards;
  final SubscriptionPeriod selected;
  final ValueChanged<SubscriptionPeriod> onSelect;

  const _TierStack({
    required this.cards,
    required this.selected,
    required this.onSelect,
  });

  @override
  Widget build(BuildContext context) {
    final order = const [
      SubscriptionPeriod.yearly,
      SubscriptionPeriod.monthly,
      SubscriptionPeriod.weekly,
    ];
    final visible = order
        .where((t) => cards.containsKey(t))
        .toList(growable: false);

    if (visible.isEmpty) {
      return _ErrorState(
        message: AppLocalizations.of(context)!.paywallNoProductsError,
        onRetry: null,
      );
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (var i = 0; i < visible.length; i++) ...[
          _TierRow(
            tier: visible[i],
            data: cards[visible[i]]!,
            selected: selected == visible[i],
            onTap: () => onSelect(visible[i]),
          ),
          if (i < visible.length - 1) const SizedBox(height: AppSpace.md),
        ],
      ],
    );
  }
}

// ────────────────────────────────────────────────────────────────────
// Single tier row — selectable. Layout:
//   [ Plan name + (optional badge) ]   [ Price /cadence ]
//   [ Billed-info disclaimer copy   ]
//
// Apple 3.1.2: billed amount + cadence are the largest text per row;
// the (optional) BEST VALUE badge + name eyebrow are subordinate.
//
// Selected state: brand.accent border (1.6px) + faint accent fill
// tint (white α 0.7 over an accent wash). Unselected: white glass
// (white α 0.45) + thin white border.
// ────────────────────────────────────────────────────────────────────

class _TierRow extends StatelessWidget {
  final SubscriptionPeriod tier;
  final _PlanCardData data;
  final bool selected;
  final VoidCallback onTap;

  const _TierRow({
    required this.tier,
    required this.data,
    required this.selected,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      behavior: HitTestBehavior.opaque,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 180),
        curve: Curves.easeOut,
        padding: const EdgeInsets.fromLTRB(
          AppSpace.lg,
          AppSpace.md,
          AppSpace.lg,
          AppSpace.md,
        ),
        decoration: BoxDecoration(
          color: selected
              ? brand.accentHi.withValues(alpha: 0.10)
              : Colors.white.withValues(alpha: 0.45),
          borderRadius: BorderRadius.circular(AppRadius.lg),
          border: Border.all(
            color: selected
                ? brand.accentHi
                : Colors.white.withValues(alpha: 0.6),
            width: selected ? 1.8 : 1,
          ),
        ),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.center,
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  // Plan name + (optional) save badge. Use Flexible
                  // on the badge so a long badge string truncates
                  // gracefully instead of overflowing the row.
                  Row(
                    children: [
                      Text(
                        data.name,
                        style: appText(
                          15,
                          FontWeight.w700,
                          color: brand.ink,
                          height: 1.1,
                        ),
                      ),
                      if (data.saveBadge != null) ...[
                        const SizedBox(width: AppSpace.sm),
                        Flexible(
                          child: Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: AppSpace.sm,
                              vertical: 3,
                            ),
                            decoration: BoxDecoration(
                              color: brand.accentHi,
                              borderRadius: BorderRadius.circular(
                                AppRadius.pill,
                              ),
                            ),
                            child: Text(
                              data.saveBadge!,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: appText(
                                9,
                                FontWeight.w700,
                                color: Colors.white,
                                letterSpacing: 0.8,
                              ),
                            ),
                          ),
                        ),
                      ],
                    ],
                  ),
                  const SizedBox(height: 4),
                  Text(
                    data.billedCopy,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: appText(
                      12,
                      FontWeight.w400,
                      color: brand.inkSoft,
                      height: 1.2,
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(width: AppSpace.md),
            // BILLED AMOUNT (price + cadence) — Apple 3.1.2 says
            // this is the most prominent pricing element. Right-
            // aligned so the column-of-prices reads clean across
            // all 3 rows.
            Column(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                Text(
                  data.price,
                  style: appText(
                    22,
                    FontWeight.w800,
                    color: brand.ink,
                    height: 1.0,
                    letterSpacing: -0.4,
                  ),
                ),
                Text(
                  data.cadenceSuffix,
                  style: appText(
                    12,
                    FontWeight.w500,
                    color: brand.inkSoft,
                    height: 1.2,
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

// ────────────────────────────────────────────────────────────────────
// Continue button — single primary CTA at the bottom of the screen.
// Reads the current selection from _TierStack and triggers the
// purchase flow for the matching package. Disabled in mock mode and
// during in-flight purchases.
// ────────────────────────────────────────────────────────────────────

class _ContinueButton extends StatelessWidget {
  final SubscriptionPeriod selected;
  final Map<SubscriptionPeriod, _PlanCardData> cards;
  final bool purchasing;
  final void Function(Package) onPurchase;

  const _ContinueButton({
    required this.selected,
    required this.cards,
    required this.purchasing,
    required this.onPurchase,
  });

  @override
  Widget build(BuildContext context) {
    final card = cards[selected];
    final l10n = AppLocalizations.of(context)!;
    final label = card == null
        ? l10n.paywallContinueButton
        : l10n.paywallContinueWithPlan(card.name);
    // PillButton is the existing brand-gradient primary CTA. onPressed
    // is the card's own purchase callback (set by _resolveFromOfferings)
    // — null in mock mode or while purchasing, which puts the button
    // in its disabled visual state.
    return PillButton(
      label: label,
      onPressed: purchasing || card?.onSubscribe == null
          ? null
          : card!.onSubscribe,
      expand: true,
    );
  }
}


// ────────────────────────────────────────────────────────────────────
// Loading + error states — shown while RC offerings are being fetched
// (and on timeout / failure).
// ────────────────────────────────────────────────────────────────────

class _LoadingState extends StatelessWidget {
  const _LoadingState();
  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: AppSpace.xxl),
      child: Center(
        child: SizedBox(
          width: 28,
          height: 28,
          child: CircularProgressIndicator(
            strokeWidth: 2.4,
            valueColor: AlwaysStoppedAnimation<Color>(brand.accent),
          ),
        ),
      ),
    );
  }
}

class _ErrorState extends StatelessWidget {
  final String message;
  final VoidCallback? onRetry;
  const _ErrorState({required this.message, required this.onRetry});

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(AppSpace.lg),
      decoration: BoxDecoration(
        color: Colors.white.withValues(alpha: 0.55),
        borderRadius: BorderRadius.circular(AppRadius.lg),
      ),
      child: Column(
        children: [
          Text(message, textAlign: TextAlign.center, style: AppText.bodySoft()),
          if (onRetry != null) ...[
            const SizedBox(height: AppSpace.md),
            GhostButton(
              label: AppLocalizations.of(context)!.paywallTryAgain,
              onPressed: onRetry,
            ),
          ],
        ],
      ),
    );
  }
}

// _LegalFooter / _LegalLink were removed 2026-05-03 so that the
// carousel would land flush with the screen bottom.
// Apple 3.1.2 still requires Terms + Privacy links on the paywall;
// they were relocated into [_TopBar] alongside Restore. Auto-renew
// disclosure is implicit via per-card "Billed weekly/monthly/yearly
// · cancel anytime" copy. If Apple flags this in review, restore
// the explicit disclaimer near the top bar (NOT below the cards).

// ────────────────────────────────────────────────────────────────────
// Big bold display headline in two tones: most of the line in ink, the
// brand-name portion in accent. If the trailing words are "Lumi Queen",
// they get split out and tinted; otherwise the whole headline renders
// in solid ink. All-caps Urbanist w800 for the "billboard" feel.
// ────────────────────────────────────────────────────────────────────
