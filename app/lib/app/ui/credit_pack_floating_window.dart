import 'package:flutter/material.dart';
import 'package:purchases_flutter/purchases_flutter.dart';

import '../../l10n/app_localizations.dart';
import '../screens/paywall_screen.dart';
import '../state/entitlement_store.dart';
import 'glass_chip.dart';
import 'lumi_top_banner.dart';
import 'pill_button.dart';
import 'tokens.dart';

/// V1.0.1 PAYG floating window. Shown when a subscriber hits their
/// daily or period cap and wants to keep generating without waiting
/// for reset.
///
/// **UX pattern (locked 2026-05-15, mirrors PaywallScreen):**
///   - 3 square tiles, close together (gap 6px).
///   - Recommended tile (Large, `tm_credits_50_999`) is preselected
///     by default with `SAVE 50%` badge. It costs the same $9.99 as
///     the Monthly subscription, so the two compare directly.
///   - Tap a tile = change selection (NOT immediate purchase).
///   - "Continue with N looks" PillButton at bottom triggers Apple IAP.
///   - Apple's purchase sheet is the actual confirmation step.
///   - No "Adjust plan" link — keeps focus on the PAYG decision.
///
/// **Visual palette aligned with PaywallScreen._TierRow:**
///   - Dialog background: light cream `#F8F5EE` (lighter than bg1's
///     #EFE9E0 which read too yellow; warmer than pure card white).
///   - Selected tile: `brand.accentHi α 0.10` fill + 1.8px accentHi border.
///   - Unselected tile: `Colors.white α 0.85` fill + 1px white α 0.9 border.
///   - SAVE % badge: `brand.accentHi` pill (matches paywall save badge).
///   - Continue CTA: `PillButton` (accentHi → accent gradient).
///
/// **Fall-back behavior (dormant period):** Until Apple approves the
/// 3 consumable IAP products, RevenueCat won't surface a `credit_packs`
/// Offering and the window can't render. In that case [show] gracefully
/// falls back to the legacy snackbar / upgrade-ladder paywall flow.
///
/// **Mock mode for ASC screenshots:** [showMock] renders the dialog
/// with hardcoded stub data (no RC dependency, no real purchase). The
/// dev-only entry in Profile → Settings → "Preview PAYG window" opens
/// it. Identical visual treatment to the real dialog.
class CreditPackFloatingWindow {
  CreditPackFloatingWindow._();

  /// Client-side mapping from SKU id to the credit count it grants.
  /// Mirrors the server-side authoritative table in
  /// `api/services/credit_manager.CREDIT_PACK_PRODUCTS`. Both must
  /// move together when SKUs are tuned.
  static const Map<String, int> creditsByProductId = {
    'tm_credits_5_199': 5,
    'tm_credits_20_499': 20,
    'tm_credits_50_999': 50,
  };

  /// Canonical SKU display order. Best value middle tile renders the
  /// recommendation badge regardless of selection state.
  static const List<String> _orderedProductIds = [
    'tm_credits_5_199',
    'tm_credits_20_499',
    'tm_credits_50_999',
  ];

  /// SKU id treated as the recommended pack — renders the SAVE %
  /// badge AND is the default preselected tile.
  ///
  /// Large since 2026-05-15: the best price per look, at the same $9.99
  /// as the Monthly subscription.
  static const String recommendedProductId = 'tm_credits_50_999';

  /// Savings % shown in the SAVE X% badge on the recommended pack.
  /// Computed from per-look pricing of Large vs Small:
  ///   Large $9.99 / 50 = $0.20 / look
  ///   Small $1.99 /  5 = $0.40 / look
  ///   Savings: 1 - (0.20 / 0.40) = 50% off per look
  /// Hardcoded because V1.0.1 prices are locked. If prices change,
  /// recompute here and update CREDIT_PACK_PRODUCTS table at top.
  static const int recommendedSavingsPercent = 50;

  /// Mock prices used for ASC screenshot preview. Must match ASC
  /// tier prices ($1.99, $4.99, $9.99).
  static const Map<String, String> _mockPriceStrings = {
    'tm_credits_5_199': '\$1.99',
    'tm_credits_20_499': '\$4.99',
    'tm_credits_50_999': '\$9.99',
  };

  /// Open the window. Returns true once the user can go on with what they
  /// wanted to do: they bought a pack here, or subscribed on the paywall this
  /// falls back to. False when they closed it, and also while a purchase is
  /// still being confirmed.
  ///
  /// **Atomic purchase flow (2026-05-18 v2):**
  ///   - Pre-Continue (window open, user hasn't committed yet): NO
  ///     global lock. User can dismiss via back chip OR system back
  ///     gesture (PopScope.canPop binds to !_purchasing). Tapping
  ///     templates behind the dialog is already blocked by Flutter's
  ///     ModalBarrier absorbing touches.
  ///   - Post-Continue (user tapped purchase): `_CreditPackDialog.
  ///     _purchase()` engages `entitlement.beginPurchaseFlow()` and
  ///     sets `_purchasing = true`, which flips canPop → false and
  ///     disables the back chip. Lock auto-releases in `_purchase()`'s
  ///     finally, regardless of success / cancel / failure.
  ///
  /// This is what prevents the race conditions observed 2026-05-18:
  ///   - PAYG popup re-spawning mid-purchase from rapid template taps
  ///     (fixed by isInPurchaseFlow guard in TryOnSelfieScreen.open)
  ///   - "Stuck — back button doesn't work" from over-eager modal lock
  ///     (fixed by canPop binding to !_purchasing instead of false)
  ///
  /// `barrierDismissible: false` is set at the showDialog level to
  /// prevent accidental dismiss from a tap outside the dialog edges;
  /// the explicit back chip remains the documented exit path.
  ///
  /// If the credit pack Offering isn't yet available (Apple IAP
  /// review pending), falls back to legacy cap-hit behavior.
  static Future<bool> show(
    BuildContext context, {
    required EntitlementReason reason,
    String? titleOverride,
    String? subtitleOverride,
    // True when the user reached this window by proactively choosing to
    // buy credits (Profile store entry), NOT because /api/generate
    // returned a cap-hit. Routes the "offering failed to load" fallback
    // to an honest network-error capsule instead of the cap-hit toast —
    // a proactive shopper never hit a limit. See [_onPacksUnavailable].
    bool proactive = false,
    // Preselected SKU. Defaults to [recommendedProductId] (Large) —
    // the default for subscribers since 2026-05-15. The trial wall
    // overrides to Small, so the first price a free user sees is $1.99
    // rather than $9.99 (PAYG-first, 2026-07-08). The SAVE badge stays
    // on Large regardless.
    String? defaultProductId,
    // Non-null → render a GhostButton under the CTA that closes the
    // window and reports the tap (caller then opens PaywallScreen).
    // Used by the trial wall so subscriptions stay one tap away.
    VoidCallback? onSeePlansTap,
  }) async {
    final subscription = SubscriptionScope.of(context);
    final entitlement = EntitlementScope.of(context);

    // Asked for again on every open. The SDK keeps the packs for the whole
    // session, so one that Apple releases in the meantime would stay missing.
    await subscription.loadOfferings();
    if (!context.mounted) return false;
    final offering = subscription.creditPackOffering;
    if (offering == null || offering.availablePackages.isEmpty) {
      debugPrint(
        '[PAYG] no credit_packs offering OR empty packages — '
        'falling back to legacy. offering=$offering',
      );
      return _onPacksUnavailable(context, reason, entitlement, proactive);
    }

    final tiles = <_TileSpec>[];
    for (final productId in _orderedProductIds) {
      Package? pkg;
      for (final p in offering.availablePackages) {
        if (p.storeProduct.identifier == productId) {
          pkg = p;
          break;
        }
      }
      if (pkg != null) {
        tiles.add(_TileSpec(
          productId: productId,
          priceString: pkg.storeProduct.priceString,
          package: pkg,
        ));
      } else {
        debugPrint('[Credits] $productId is not in the RevenueCat offering');
      }
    }
    if (tiles.isEmpty) {
      if (!context.mounted) return false;
      return _onPacksUnavailable(context, reason, entitlement, proactive);
    }

    // NOTE 2026-05-18 (revision): the global isInPurchaseFlow
    // lock used to wrap this entire showDialog call, but that locked
    // the dialog from the moment it opened. Reported: cap-hit
    // window pops, user wants to back out, but back chip and system
    // back gesture all do nothing. Root cause: PopScope(canPop:false)
    // blocks Navigator.maybePop, and lock-from-open is too eager.
    //
    // New design: the lock engages only when the user commits to a
    // purchase (taps Continue → enters _purchase()). Window-open to
    // pre-Continue is fully dismissible via the back chip OR system
    // back gesture (canPop=true via PopScope binding to !_purchasing).
    // Rapid template taps during the open-pre-Continue window are
    // already blocked by Flutter's ModalBarrier absorbing touches —
    // tap-throughs only become possible during Apple-sheet ↔ dialog-
    // dismiss transitions, which is exactly when _purchasing=true
    // engages the lock.
    final bought = await showDialog<bool>(
      context: context,
      barrierColor: Colors.black.withValues(alpha: 0.42),
      // barrierDismissible: false stays — prevents accidental dismiss
      // from a tap outside the dialog edges. Explicit back chip is
      // the documented exit path.
      barrierDismissible: false,
      builder: (ctx) => _CreditPackDialog(
        reason: reason,
        tiles: tiles,
        titleOverride: titleOverride,
        subtitleOverride: subtitleOverride,
        defaultProductId: defaultProductId,
        onSeePlansTap: onSeePlansTap,
      ),
    );
    return bought ?? false;
  }

  /// Trial wall entry (PAYG-first experiment 2026-07-08). Shows the
  /// credit-pack window with the Small pack preselected and a "see
  /// plans" ghost link. Returns `true` when the user is UNBLOCKED —
  /// either bought a pack (backend funds gens from credit_balance
  /// before the trial check, entitlement_manager branch 1.5) or went
  /// through to PaywallScreen and subscribed there.
  ///
  /// Callers must run the divergence-aware
  /// `entitlement.confirmShouldShowPaywall()` BEFORE this, exactly as
  /// they did for the subscription paywall — a stale trial_exhausted
  /// from a dropped renewal webhook should retry, not sell packs to a
  /// paying customer.
  static Future<bool> showForTrialExhausted(BuildContext context) async {
    var plansRequested = false;
    final bought = await show(
      context,
      reason: EntitlementReason.trialExhausted,
      defaultProductId: _orderedProductIds.first,
      onSeePlansTap: () => plansRequested = true,
    );
    if (bought || !plansRequested || !context.mounted) return bought;
    return PaywallScreen.show(context);
  }

  /// **DevOnly — for ASC IAP review screenshots.** Renders the dialog
  /// with hardcoded stub data. Tile taps update selection, Continue
  /// tap is a no-op (mock mode).
  static Future<void> showMock(
    BuildContext context, {
    EntitlementReason reason = EntitlementReason.dailyCapHit,
  }) async {
    final tiles = <_TileSpec>[
      for (final productId in _orderedProductIds)
        _TileSpec(
          productId: productId,
          priceString: _mockPriceStrings[productId] ?? '',
          package: null,
        ),
    ];

    // showMock is DevOnly (Profile → Preview PAYG window) and never
    // triggers a real purchase, so we don't engage beginPurchaseFlow
    // here — but barrierDismissible stays false for visual parity
    // with the real dialog (the ASC review screenshot should reflect
    // the actual modal behavior).
    await showDialog<bool>(
      context: context,
      barrierColor: Colors.black.withValues(alpha: 0.42),
      barrierDismissible: false,
      builder: (ctx) => _CreditPackDialog(
        reason: reason,
        tiles: tiles,
      ),
    );
  }

  /// Routes the "credit packs couldn't load" case (offering null/empty,
  /// or no package matched our product IDs). A PROACTIVE shopper hasn't
  /// hit any cap, so showing the cap-hit toast would be a lie — give them
  /// an honest network-error capsule instead. A real cap-hit caller
  /// (proactive=false) still routes to the unchanged [_showLegacyFallback]
  /// so its "Daily limit reached" / upgrade-ladder behavior is preserved.
  static Future<bool> _onPacksUnavailable(
    BuildContext context,
    EntitlementReason reason,
    EntitlementStore entitlement,
    bool proactive,
  ) async {
    if (proactive) {
      final l10n = AppLocalizations.of(context);
      if (l10n == null) return false;
      final available = SubscriptionScope.of(context).isAvailable;
      LumiNotifications.show(
        context,
        available ? l10n.creditPackLoadError : l10n.purchasesOff,
        icon: null,
        tone: available ? LumiCapsuleTone.error : LumiCapsuleTone.primary,
        duration: const Duration(seconds: 4),
      );
      return false;
    }
    return _showLegacyFallback(context, reason, entitlement);
  }

  static Future<bool> _showLegacyFallback(
    BuildContext context,
    EntitlementReason reason,
    EntitlementStore entitlement,
  ) async {
    final l10n = AppLocalizations.of(context);
    if (l10n == null) return false;
    final period = entitlement.subscriptionPeriod;

    if (reason == EntitlementReason.dailyCapHit) {
      LumiNotifications.show(
        context,
        l10n.capDailyHit,
        icon: null,
        duration: const Duration(seconds: 4),
      );
      return false;
    }

    if (reason == EntitlementReason.periodCapHit) {
      if (period == SubscriptionPeriod.yearly) {
        LumiNotifications.show(
          context,
          l10n.capPeriodHit,
          icon: null,
          duration: const Duration(seconds: 4),
        );
        return false;
      }
      String? headline;
      if (period == SubscriptionPeriod.weekly) {
        headline = l10n.capUpgradePromptWeekly;
      } else if (period == SubscriptionPeriod.monthly) {
        headline = l10n.capUpgradePromptMonthly;
      }
      return PaywallScreen.show(
        context,
        contextHeadline: headline,
        restrictToTiers: entitlement.upgradeLadderTargets,
      );
    }

    // Trial wall (PAYG-first, 2026-07-08): the credit-pack offering
    // couldn't load, so fall back to the pre-experiment behavior —
    // the subscription paywall. Without this branch a trial-exhausted
    // user in the offering-missing state would see nothing at all.
    if (reason == EntitlementReason.trialExhausted) {
      return PaywallScreen.show(context);
    }
    return false;
  }
}

/// Per-tile data shape. Decouples the dialog visual from RC Package
/// so the same widget renders both real (Offering-driven) and mock
/// (hardcoded) variants. `package == null` signals mock mode.
class _TileSpec {
  final String productId;
  final String priceString;
  final Package? package;

  const _TileSpec({
    required this.productId,
    required this.priceString,
    required this.package,
  });

  bool get isMock => package == null;
}

class _CreditPackDialog extends StatefulWidget {
  final EntitlementReason reason;
  final List<_TileSpec> tiles;

  /// Optional copy overrides for non-cap-hit entry points (e.g. the
  /// Profile "Buy generation credits" store row). When null, the
  /// cap-hit title/subtitle resolved from [reason] are used.
  final String? titleOverride;
  final String? subtitleOverride;

  /// Preselected SKU (falls back to the recommended SKU when null or
  /// not present among [tiles]).
  final String? defaultProductId;

  /// Non-null → render the "see plans" ghost link (trial wall).
  final VoidCallback? onSeePlansTap;

  const _CreditPackDialog({
    required this.reason,
    required this.tiles,
    this.titleOverride,
    this.subtitleOverride,
    this.defaultProductId,
    this.onSeePlansTap,
  });

  @override
  State<_CreditPackDialog> createState() => _CreditPackDialogState();
}

class _CreditPackDialogState extends State<_CreditPackDialog> {
  /// Currently selected product. Defaults to best-value SKU.
  /// Tap on a tile updates this; actual purchase only fires on
  /// the Continue button.
  late String _selectedProductId;
  bool _purchasing = false;
  String? _errorMessage;

  @override
  void initState() {
    super.initState();
    // Explicit caller preference (e.g. trial wall preselects Small)
    // wins; otherwise the recommended (Large) SKU; otherwise first.
    final preferred = widget.defaultProductId;
    if (preferred != null && widget.tiles.any((t) => t.productId == preferred)) {
      _selectedProductId = preferred;
      return;
    }
    final recommendedExists = widget.tiles.any(
      (t) => t.productId == CreditPackFloatingWindow.recommendedProductId,
    );
    _selectedProductId = recommendedExists
        ? CreditPackFloatingWindow.recommendedProductId
        : widget.tiles.first.productId;
  }

  _TileSpec? get _selectedTile {
    for (final t in widget.tiles) {
      if (t.productId == _selectedProductId) return t;
    }
    return null;
  }

  void _selectTile(_TileSpec tile) {
    if (_purchasing) return;
    if (tile.productId == _selectedProductId) return;
    setState(() {
      _selectedProductId = tile.productId;
      _errorMessage = null;
    });
  }

  Future<void> _purchase() async {
    if (_purchasing) return;
    final tile = _selectedTile;
    if (tile == null) return;

    // Mock mode (Profile → Preview PAYG window, DevOnly): no-op so
    // an ASC screenshot can be taken without triggering RC.
    if (tile.isMock) return;

    final entitlement = EntitlementScope.of(context);
    final package = tile.package!;

    // Engage the atomic-purchase-flow lock NOW (2026-05-18 v2).
    // From this moment forward:
    //   - Other template-tap entry points (Gallery / Home / Recent
    //     Creations) silently no-op via `isInPurchaseFlow` guard.
    //   - PopScope flips canPop → false (binds to _purchasing flag
    //     via setState below) → system back / edge-swipe blocked.
    //   - In-dialog back chip self-disables via `enabled: !_purchasing`.
    // Lock releases in finally regardless of success / cancel / failure.
    entitlement.beginPurchaseFlow();
    setState(() {
      _purchasing = true;
      _errorMessage = null;
    });

    try {
      final l10n = AppLocalizations.of(context);
      final navigator = Navigator.of(context);

      // Debug log — full purchase chain trace. Added 2026-05-18 after
      // a reported 50-credits-selected-but-only-5-granted incident.
      // The log triangulates which layer disagrees:
      //   - selectedProductId  : what the user SEES selected
      //   - tilePackageId      : the RC Package the tile points to
      //   - appleResultProdId  : what Apple actually charged for
      //   - backendCreditsResp : what server granted
      debugPrint(
        '[PAYG._purchase] BEGIN '
        'selectedProductId=$_selectedProductId '
        'tilePackageId=${package.identifier} '
        'tileProductId=${package.storeProduct.identifier}',
      );

      final outcome = await entitlement.purchaseCreditPack(package);
      if (!mounted) return;

      debugPrint(
        '[PAYG._purchase] OUTCOME '
        'kind=${outcome.kind} '
        'appleResultProductId=${outcome.productId} '
        'newBalance=${outcome.newBalance} '
        'error=${outcome.errorMessage}',
      );

      switch (outcome.kind) {
        case CreditPackPurchaseOutcomeKind.success:
          navigator.pop(true);
          if (l10n != null) {
            final credits =
                CreditPackFloatingWindow.creditsByProductId[tile.productId];
            LumiNotifications.show(
              context,
              credits != null
                  ? l10n.creditPackPurchaseSuccess(credits)
                  : l10n.creditPackPurchaseSuccessGeneric,
              tone: LumiCapsuleTone.success,
              icon: Icons.check_circle_outline,
              duration: const Duration(seconds: 3),
            );
          }
          return;
        case CreditPackPurchaseOutcomeKind.cancelled:
          // Stay in dialog. Reset _purchasing so the user can try
          // again or exit via back chip.
          setState(() => _purchasing = false);
          return;
        case CreditPackPurchaseOutcomeKind.failure:
          // Stay in dialog with error message visible. Reset
          // _purchasing so back chip / retry are usable again.
          // outcome.errorMessage is a dev detail (logged above) — show the
          // localized copy, never the raw exception.
          setState(() {
            _purchasing = false;
            _errorMessage = l10n?.creditPackPurchaseError ?? 'Purchase failed';
          });
          return;
        case CreditPackPurchaseOutcomeKind.serverProcessing:
          // Apple charged but our backend hasn't confirmed yet — NOT a
          // failure. Close the dialog and reassure via a primary capsule
          // (error-red inline copy or the word "failed" would invite a
          // double purchase). The store keeps refreshing until they land.
          navigator.pop(false);
          if (l10n != null) {
            LumiNotifications.show(
              context,
              l10n.creditPackServerProcessing,
              tone: LumiCapsuleTone.primary,
              icon: Icons.hourglass_top_rounded,
              duration: const Duration(seconds: 4),
            );
          }
          return;
      }
    } finally {
      // Release the global lock regardless of outcome. The dialog
      // may still be visible (cancel / failure paths) but other
      // template taps are no longer racing the in-flight purchase.
      entitlement.endPurchaseFlow();
    }
  }

  String _resolveTitle(AppLocalizations l10n) {
    if (widget.titleOverride != null) return widget.titleOverride!;
    if (widget.reason == EntitlementReason.trialExhausted) {
      return l10n.creditPackTitleTrialOver;
    }
    if (widget.reason == EntitlementReason.periodCapHit) {
      return l10n.creditPackTitlePeriodCap;
    }
    return l10n.creditPackTitleDailyCap;
  }

  String _resolveSubtitle(AppLocalizations l10n) {
    if (widget.subtitleOverride != null) return widget.subtitleOverride!;
    if (widget.reason == EntitlementReason.trialExhausted) {
      return l10n.creditPackSubtitleTrialOver;
    }
    if (widget.reason == EntitlementReason.periodCapHit) {
      return l10n.creditPackSubtitlePeriodCap;
    }
    return l10n.creditPackSubtitleDailyCap;
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final spec = brand;
    final selectedCredits =
        CreditPackFloatingWindow.creditsByProductId[_selectedProductId] ?? 0;

    // PopScope binds canPop to `!_purchasing` (2026-05-18 v2):
    //   - Pre-Continue (_purchasing == false): canPop = true. User
    //     can dismiss via system back gesture, edge swipe, OR the
    //     in-dialog back chip — they're free to back out without
    //     committing to a purchase.
    //   - Post-Continue (_purchasing == true): canPop = false. Once
    //     the user has committed and the Apple sheet has been
    //     triggered, the dialog locks down until the purchase chain
    //     resolves (success / cancel / failure). This prevents the
    //     "Apple sheet dismissed → I'm tapping templates and getting
    //     a second Apple sheet" race condition.
    // Combined with `barrierDismissible: false` on show(), the only
    // accidental-dismiss path is closed too.
    return PopScope(
      canPop: !_purchasing,
      child: Dialog(
      backgroundColor: Colors.transparent,
      elevation: 0,
      insetPadding: const EdgeInsets.symmetric(horizontal: AppSpace.md),
      child: Stack(
        clipBehavior: Clip.none,
        children: [
          Container(
            decoration: BoxDecoration(
              // V1.0.1 (2026-05-15): cream-tinted off-white.
              // Lighter than bg1 (#EFE9E0, which read too yellow); warmer than pure
              // card #FFFFFF. Sweet spot at #F8F5EE.
              color: const Color(0xFFF8F5EE),
              borderRadius: BorderRadius.circular(AppRadius.lg),
              boxShadow: [
                BoxShadow(
                  color: Colors.black.withValues(alpha: 0.18),
                  blurRadius: 24,
                  offset: const Offset(0, 10),
                ),
              ],
            ),
            padding: const EdgeInsets.fromLTRB(
              AppSpace.md,
              AppSpace.xxl + AppSpace.sm,
              AppSpace.md,
              AppSpace.md,
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                // ── Title ─────────────────────────────────────────
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: AppSpace.sm),
                  child: Text(
                    _resolveTitle(l10n),
                    textAlign: TextAlign.center,
                    style: AppText.subtitle().copyWith(
                      color: spec.ink,
                      fontSize: 22,
                      height: 1.2,
                    ),
                  ),
                ),
                const SizedBox(height: AppSpace.xs),
                // ── Subtitle ──────────────────────────────────────
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: AppSpace.md),
                  child: Text(
                    _resolveSubtitle(l10n),
                    textAlign: TextAlign.center,
                    style: AppText.bodySoft().copyWith(
                      color: spec.inkSoft,
                      fontSize: 13,
                      height: 1.35,
                    ),
                  ),
                ),
                const SizedBox(height: AppSpace.lg),
                // ── 3 square tiles, close together ────────────────
                // Best value badge stays above middle tile regardless
                // of which tile is selected. Tap = change selection,
                // NOT purchase (purchase only on Continue).
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    for (var i = 0; i < widget.tiles.length; i++) ...[
                      Expanded(
                        child: _PackTile(
                          productId: widget.tiles[i].productId,
                          priceString: widget.tiles[i].priceString,
                          isSelected:
                              widget.tiles[i].productId == _selectedProductId,
                          showSavingsBadge: widget.tiles[i].productId ==
                              CreditPackFloatingWindow.recommendedProductId,
                          enabled: !_purchasing,
                          onTap: () => _selectTile(widget.tiles[i]),
                        ),
                      ),
                      if (i < widget.tiles.length - 1)
                        const SizedBox(width: 6),
                    ],
                  ],
                ),
                if (_errorMessage != null) ...[
                  const SizedBox(height: AppSpace.sm),
                  Text(
                    _errorMessage!,
                    textAlign: TextAlign.center,
                    style: AppText.labelStrong().copyWith(
                      color: const Color(0xFFC65858),
                      fontSize: 12,
                    ),
                  ),
                ],
                const SizedBox(height: AppSpace.lg),
                // ── Continue CTA ──────────────────────────────────
                // PillButton matches PaywallScreen._ContinueButton.
                // Label reflects current selection so user has clear
                // feedback about what they're about to buy.
                PillButton(
                  label: l10n.creditPackContinueWith(selectedCredits),
                  onPressed: _purchasing ? null : _purchase,
                ),
                // Trial wall only: subscriptions one tap away. Ghost
                // (text-only) so the pack CTA stays the visual primary;
                // reuses GhostButton, so no new surface tones.
                // Pops with null; the tap is reported to
                // the caller which then opens PaywallScreen.
                if (widget.onSeePlansTap != null)
                  GhostButton(
                    label: l10n.creditPackSeeAllPlans,
                    onPressed: _purchasing
                        ? null
                        : () {
                            widget.onSeePlansTap!.call();
                            Navigator.of(context).maybePop();
                          },
                  ),
              ],
            ),
          ),
          // Top-left back chip — same dimensions as every other
          // top-corner navigation chip in the app.
          Positioned(
            top: AppSpace.sm,
            left: AppSpace.sm,
            child: GlassChip(
              icon: Icons.arrow_back_rounded,
              size: 44,
              iconSize: 20,
              enabled: !_purchasing,
              // Back chip pops with null outcome → caller sees the
              // user closed the dialog without purchasing and
              // returns to Gallery silently (2026-05-18).
              onTap: () => Navigator.of(context).maybePop(),
            ),
          ),
        ],
      ),
    ),
    );  // PopScope closing — wraps Dialog above
  }
}

class _PackTile extends StatelessWidget {
  final String productId;
  final String priceString;
  final bool isSelected;
  final bool showSavingsBadge;
  final bool enabled;
  final VoidCallback onTap;

  const _PackTile({
    required this.productId,
    required this.priceString,
    required this.isSelected,
    required this.showSavingsBadge,
    required this.enabled,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final spec = brand;
    final credits =
        CreditPackFloatingWindow.creditsByProductId[productId] ?? 0;

    // Paywall-aligned palette (paywall_screen.dart L916-927).
    // Selected: brand.accentHi α 0.10 fill + 1.8px accentHi border.
    // Unselected: white α 0.85 fill + 1px white α 0.9 border —
    // alpha bumped from paywall's 0.45 because our dialog backdrop
    // is cream (#F8F5EE) not the apricot glow gradient, so lower
    // alpha would dissolve the tile into the card.
    final fillColor = isSelected
        ? spec.accentHi.withValues(alpha: 0.10)
        : Colors.white.withValues(alpha: 0.85);
    final borderColor = isSelected
        ? spec.accentHi
        : Colors.white.withValues(alpha: 0.9);

    return Stack(
      clipBehavior: Clip.none,
      children: [
        AspectRatio(
          // 1.0 = square. Square tiles read as "credit chips" — a
          // common pattern across Glow, Glam AI, Lensa, Photoroom,
          // Midjourney credit pack screens (2024-2026).
          aspectRatio: 1.0,
          child: Opacity(
            opacity: enabled ? 1.0 : 0.55,
            child: Material(
              color: Colors.transparent,
              child: InkWell(
                borderRadius: BorderRadius.circular(AppRadius.lg),
                onTap: enabled ? onTap : null,
                child: Container(
                  decoration: BoxDecoration(
                    color: fillColor,
                    borderRadius: BorderRadius.circular(AppRadius.lg),
                    border: Border.all(
                      color: borderColor,
                      width: isSelected ? 1.8 : 1.0,
                    ),
                  ),
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      // Big number — visual hero of the tile. Tells
                      // the user "this is what you're buying".
                      Text(
                        '$credits',
                        style: AppText.subtitle().copyWith(
                          color: spec.ink,
                          fontSize: 28,
                          fontWeight: FontWeight.w700,
                          height: 1.0,
                          letterSpacing: -0.5,
                        ).vf,
                      ),
                      const SizedBox(height: 2),
                      // "looks" label — small, muted, below number.
                      Text(
                        l10n.creditPackUnitLabel,
                        style: AppText.label().copyWith(
                          color: spec.inkSoft,
                          fontSize: 11,
                          height: 1.0,
                          letterSpacing: 0.2,
                        ),
                      ),
                      const SizedBox(height: 10),
                      // Price — bold, on its own line below the unit.
                      Text(
                        priceString,
                        style: AppText.labelStrong().copyWith(
                          color: spec.ink,
                          fontSize: 13,
                          height: 1.0,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
        // Best value pill above the recommended tile. Stays put
        // regardless of selection state (the badge is editorial —
        // "we recommend this"; selection is the user's choice).
        if (showSavingsBadge)
          Positioned(
            top: -10,
            left: 0,
            right: 0,
            child: Center(
              child: Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: AppSpace.sm,
                  vertical: 3,
                ),
                decoration: BoxDecoration(
                  color: spec.accentHi,
                  borderRadius: BorderRadius.circular(AppRadius.pill),
                ),
                child: Text(
                  l10n.creditPackSaveBadge(
                    CreditPackFloatingWindow.recommendedSavingsPercent,
                  ),
                  style: AppText.labelStrong().copyWith(
                    color: Colors.white,
                    fontSize: 9.5,
                    letterSpacing: 0.5,
                    height: 1.0,
                  ),
                ),
              ),
            ),
          ),
      ],
    );
  }
}
