import 'package:flutter/material.dart';
import 'package:purchases_flutter/purchases_flutter.dart';

import '../../l10n/app_localizations.dart';
import '../data/subscription_manager.dart';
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

  /// Open the window. If the credit pack Offering isn't yet available
  /// (Apple IAP review pending), falls back to legacy cap-hit behavior.
  static Future<void> show(
    BuildContext context, {
    required EntitlementReason reason,
  }) async {
    final subscription = SubscriptionScope.of(context);
    final entitlement = EntitlementScope.of(context);

    // V1.0.1 debug: force fresh fetch on every open instead of reusing
    // the SDK-cached offering. RC SDK caches offerings per session; if
    // Apple sandbox propagation finished AFTER the first cache load,
    // the cached offering is missing the newly-available product.
    // Always re-fetching costs ~1 extra HTTP round-trip per cap-hit
    // (~200ms) but eliminates the "I added a product to ASC 10 min ago
    // and it's still missing from the floating window" bug class.
    await subscription.loadOfferings();
    if (!context.mounted) return;
    final offering = subscription.creditPackOffering;
    if (offering == null || offering.availablePackages.isEmpty) {
      debugPrint(
        '[PAYG] no credit_packs offering OR empty packages — '
        'falling back to legacy. offering=$offering',
      );
      _showLegacyFallback(context, reason, entitlement);
      return;
    }

    // Log what RC actually returned via Offering. Diagnoses "I only
    // see N of 3 tiles" — typically Apple sandbox propagation lag,
    // RC dashboard offering missing a package, or a product missing
    // localization for the user's locale.
    debugPrint(
      '[PAYG] offering=${offering.identifier} '
      'packages.count=${offering.availablePackages.length}',
    );
    for (final p in offering.availablePackages) {
      debugPrint(
        '[PAYG]   pkg.id=${p.identifier} '
        'product=${p.storeProduct.identifier} '
        'price=${p.storeProduct.priceString}',
      );
    }

    // V1.0.1 deep-dive debug — bypass the RC Offering layer entirely
    // and ask the underlying Purchases.getProducts API directly. This
    // splits the diagnosis cleanly:
    //   - returns 3/3 → Apple sandbox DOES have all products. The RC
    //     Offering layer is filtering one out (RC dashboard config
    //     issue, e.g. package not bound to product correctly).
    //   - returns 2/3 → Apple sandbox is NOT returning the missing
    //     product. Issue is on Apple side (ASC metadata, sandbox
    //     propagation, or some Apple processing quirk specific to
    //     that product). No amount of RC dashboard tweaking will fix
    //     it; need to fix it on the ASC side (often: edit + re-save
    //     a localization to force Apple to re-process the product).
    try {
      final directProducts =
          await Purchases.getProducts(_orderedProductIds);
      debugPrint(
        '[PAYG][direct] requested=${_orderedProductIds.length} '
        'returned=${directProducts.length}',
      );
      final returnedIds = <String>{};
      for (final p in directProducts) {
        returnedIds.add(p.identifier);
        debugPrint(
          '[PAYG][direct]   GOT ${p.identifier} '
          'price=${p.priceString}',
        );
      }
      for (final id in _orderedProductIds) {
        if (!returnedIds.contains(id)) {
          debugPrint(
            '[PAYG][direct]   MISSING $id — Apple sandbox StoreKit '
            'is NOT returning this product. Issue is Apple-side, not '
            'RC. Most common fix: edit + re-save a localization on '
            'this product in ASC to force Apple to re-process.',
          );
        }
      }
    } catch (e) {
      debugPrint('[PAYG][direct] fetch error: $e');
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
        debugPrint(
          '[PAYG]   MISSING product=$productId not in RC offering. '
          'Check (1) ASC product status is "准备提交" or higher, '
          '(2) RC dashboard credit_packs offering has a package bound '
          'to this product, (3) Apple sandbox 15-30 min propagation.',
        );
      }
    }
    if (tiles.isEmpty) {
      _showLegacyFallback(context, reason, entitlement);
      return;
    }

    await showDialog<void>(
      context: context,
      barrierColor: Colors.black.withValues(alpha: 0.42),
      barrierDismissible: true,
      builder: (ctx) => _CreditPackDialog(
        reason: reason,
        tiles: tiles,
      ),
    );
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

    await showDialog<void>(
      context: context,
      barrierColor: Colors.black.withValues(alpha: 0.42),
      barrierDismissible: true,
      builder: (ctx) => _CreditPackDialog(
        reason: reason,
        tiles: tiles,
      ),
    );
  }

  static void _showLegacyFallback(
    BuildContext context,
    EntitlementReason reason,
    EntitlementStore entitlement,
  ) {
    final l10n = AppLocalizations.of(context);
    if (l10n == null) return;
    final period = entitlement.subscriptionPeriod;

    if (reason == EntitlementReason.dailyCapHit) {
      LumiNotifications.show(
        context,
        l10n.capDailyHit,
        icon: null,
        duration: const Duration(seconds: 4),
      );
      return;
    }

    if (reason == EntitlementReason.periodCapHit) {
      if (period == SubscriptionPeriod.yearly) {
        LumiNotifications.show(
          context,
          l10n.capPeriodHit,
          icon: null,
          duration: const Duration(seconds: 4),
        );
        return;
      }
      String? headline;
      if (period == SubscriptionPeriod.weekly) {
        headline = l10n.capUpgradePromptWeekly;
      } else if (period == SubscriptionPeriod.monthly) {
        headline = l10n.capUpgradePromptMonthly;
      }
      PaywallScreen.show(
        context,
        contextHeadline: headline,
        restrictToTiers: entitlement.upgradeLadderTargets,
      );
    }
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

  const _CreditPackDialog({
    required this.reason,
    required this.tiles,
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

    final package = tile.package!;
    setState(() {
      _purchasing = true;
      _errorMessage = null;
    });

    final entitlement = EntitlementScope.of(context);
    final l10n = AppLocalizations.of(context);
    final navigator = Navigator.of(context);

    final outcome = await entitlement.purchaseCreditPack(package);
    if (!mounted) return;

    switch (outcome.kind) {
      case CreditPackPurchaseOutcomeKind.success:
        navigator.pop();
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
        setState(() => _purchasing = false);
        return;
      case CreditPackPurchaseOutcomeKind.failure:
        setState(() {
          _purchasing = false;
          _errorMessage = outcome.errorMessage ??
              (l10n?.creditPackPurchaseError ?? 'Purchase failed');
        });
        return;
    }
  }

  String _resolveTitle(AppLocalizations l10n) {
    if (widget.reason == EntitlementReason.periodCapHit) {
      return l10n.creditPackTitlePeriodCap;
    }
    return l10n.creditPackTitleDailyCap;
  }

  String _resolveSubtitle(AppLocalizations l10n) {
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

    return Dialog(
      backgroundColor: Colors.transparent,
      elevation: 0,
      insetPadding: const EdgeInsets.symmetric(horizontal: AppSpace.md),
      child: Stack(
        clipBehavior: Clip.none,
        children: [
          Container(
            decoration: BoxDecoration(
              // V1.0.1 (2026-05-15): cream-tinted off-white.
              // Lighter than bg1 (#EFE9E0, "太黄"); warmer than pure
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
              onTap: () => Navigator.of(context).maybePop(),
            ),
          ),
        ],
      ),
    );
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
                        ),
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
