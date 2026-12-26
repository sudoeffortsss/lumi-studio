import 'dart:io' show Platform;

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart' show MethodChannel, PlatformException;
import 'package:purchases_flutter/purchases_flutter.dart';

import 'env.dart';

/// Thin wrapper around the RevenueCat `purchases_flutter` SDK.
///
/// Responsibilities:
///   1. Configure RevenueCat at app boot, binding the SDK's
///      `appUserID` to the Supabase user's UUID so the entitlement
///      grant follows the user across devices / reinstalls.
///   2. Surface the live `CustomerInfo` as a `ChangeNotifier` so
///      Flutter widgets can react to subscription state changes
///      without each polling the SDK.
///   3. Expose typed helpers — `loadOfferings()`, `purchase(...)`,
///      `restore()` — that swallow SDK exceptions into typed results,
///      so PaywallScreen doesn't have to translate platform errors.
///
/// **Entitlement contract (V1, locked 2026-05-03):**
///   - The single entitlement granting full access is named
///     [proEntitlement] (currently `'pro'`, matches the RC
///     dashboard's Entitlements config). Attach ALL three products
///     (weekly/monthly/yearly) to it on the dashboard. UI checks
///     `customerInfo.entitlements.active.containsKey(proEntitlement)`.
///   - Trial logic (4 generations, lifetime) is enforced by the
///     backend's `EntitlementManager` against
///     `users.trial_started_at` + `users.trial_generations_used`.
///     RevenueCat is NOT used for free-trial gating — its intro-offer
///     trial fires only when a user opts into a paid product, while
///     V1 wants a no-payment-needed gen-counter trial.
///
/// **Failure mode: missing API key.** When the platform's RevenueCat
/// API key is empty (dev environments, contributors without RC
/// access), `configure()` is a logged no-op and all subsequent calls
/// short-circuit — `isConfigured` stays false, `isPro` stays false,
/// `loadOfferings()` returns null, `purchase()` returns
/// [PurchaseFailureReason.notConfigured]. The app continues to boot
/// and run; the paywall just doesn't function.
class SubscriptionManager extends ChangeNotifier {
  SubscriptionManager();

  /// The entitlement ID configured in RevenueCat dashboard that grants
  /// "Lumi Queen" access. Both the monthly and yearly products MUST be
  /// attached to this entitlement in the RC console, otherwise the
  /// app cannot detect a successful purchase.
  /// Must match the entitlement Identifier configured on the
  /// RevenueCat dashboard (Project Settings → Entitlements). The
  /// dashboard's current entitlement is `pro` — every product
  /// (weekly / monthly / yearly) is attached to it. Earlier the
  /// dashboard used `vip`, from the previous scaffold; when it was
  /// renamed to `pro`, this constant followed.
  ///
  /// Keep this string in lockstep with whichever Identifier the
  /// dashboard has right now — the backend
  /// `api/services/subscription_manager.py` looks for the same key
  /// when querying RC's V1 subscriber endpoint.
  static const String proEntitlement = 'pro';

  bool _configured = false;
  CustomerInfo? _customerInfo;
  Offerings? _offerings;

  bool get isConfigured => _configured;

  /// False when this build has no RevenueCat key for the platform, as in the
  /// browser demo. Nothing can be bought, so screens say that instead of
  /// blaming the connection.
  bool get isAvailable => _apiKeyForPlatform().isNotEmpty;
  CustomerInfo? get customerInfo => _customerInfo;
  Offerings? get offerings => _offerings;

  /// V1.0.1 PAYG: the dedicated `credit_packs` Offering containing the
  /// 3 consumable IAP products. Returns null until [loadOfferings]
  /// completes successfully or when Apple hasn't yet approved the IAP
  /// products (RC's response will lack the offering in that case).
  /// CreditPackFloatingWindow.show calls loadOfferings on demand and
  /// gracefully falls back to the legacy snackbar / paywall flow when
  /// this getter returns null.
  Offering? get creditPackOffering => _offerings?.all['credit_packs'];

  /// True if the user currently has an active "pro" entitlement —
  /// either a live subscription or grace period. Goes false the
  /// instant RevenueCat reports the entitlement expired (webhook OR
  /// the next listener tick).
  bool get isPro =>
      _customerInfo?.entitlements.active.containsKey(proEntitlement) ?? false;

  /// Optional future hook for non-Pro entitlement tiers (e.g. `'pro_plus'`).
  /// Returns the active entitlement IDs as a flat set for analytics /
  /// debug surfaces. Empty when not pro.
  Set<String> get activeEntitlementIds =>
      _customerInfo?.entitlements.active.keys.toSet() ?? const <String>{};

  /// Returns the platform-appropriate API key from [Env], or empty
  /// string if not configured for this platform. Web isn't supported
  /// in V1 (Lumi is iOS-first; Android ships in V1.1).
  String _apiKeyForPlatform() {
    if (kIsWeb) return ''; // RC Web SDK not wired in V1
    if (Platform.isIOS || Platform.isMacOS) return Env.revenueCatIosKey;
    if (Platform.isAndroid) return Env.revenueCatAndroidKey;
    return '';
  }

  /// Configure RevenueCat. Safe to call multiple times — only the
  /// first call wires the SDK; subsequent calls just refresh
  /// [_customerInfo].
  ///
  /// Pass the Supabase user UUID as [appUserId]. RevenueCat keys
  /// entitlements by this ID, so the user's subscription must use
  /// the same identifier server-side (the backend webhook also keys
  /// by it). Anonymous Supabase users still have a stable UUID,
  /// so this works even before name onboarding.
  Future<void> configure({required String appUserId}) async {
    final apiKey = _apiKeyForPlatform();
    if (apiKey.isEmpty) {
      debugPrint(
        'SubscriptionManager: no RevenueCat API key for this platform — '
        'paywall + entitlements will be inert. Pass via '
        '--dart-define=REVENUECAT_IOS_KEY=appl_xxx '
        '(or REVENUECAT_ANDROID_KEY=goog_xxx).',
      );
      return;
    }

    if (!_configured) {
      try {
        if (kDebugMode) {
          await Purchases.setLogLevel(LogLevel.warn);
        }
        await Purchases.configure(
          PurchasesConfiguration(apiKey)..appUserID = appUserId,
        );
        // Listen for entitlement changes — fires on purchase, restore,
        // renewal, expiration, and webhook-pushed updates.
        Purchases.addCustomerInfoUpdateListener(_onCustomerInfoUpdate);
        _configured = true;
      } catch (e, st) {
        debugPrint('SubscriptionManager.configure FAILED: $e\n$st');
        return;
      }
    } else {
      // Already configured — make sure the SDK is bound to the
      // current user (handles the rare case where Supabase signs the
      // user out + back in mid-session).
      try {
        await Purchases.logIn(appUserId);
      } catch (e) {
        debugPrint('SubscriptionManager.logIn failed: $e');
      }
    }

    // Pull initial state with a bounded retry — a transient RC network
    // blip at boot must not strand a paying user as isPro=false until the
    // listener's next tick (RC's 5-min CustomerInfo TTL or a foreground
    // refresh).
    for (var attempt = 1; attempt <= 3; attempt++) {
      try {
        final info = await Purchases.getCustomerInfo();
        _onCustomerInfoUpdate(info);
        break;
      } catch (e) {
        debugPrint(
          'SubscriptionManager.getCustomerInfo attempt $attempt failed: $e',
        );
        if (attempt < 3) {
          await Future<void>.delayed(Duration(milliseconds: 400 * attempt));
        }
      }
    }
  }

  void _onCustomerInfoUpdate(CustomerInfo info) {
    _customerInfo = info;
    notifyListeners();
  }

  /// Fetches the configured offerings from RevenueCat. The "current"
  /// offering is the one PaywallScreen renders — its packages map to
  /// the App Store Connect products you set up.
  ///
  /// Returns null on any failure or when not configured.
  Future<Offerings?> loadOfferings() async {
    if (!_configured) return null;
    try {
      // Bounded timeout so a flaky-network getOfferings can't hang a
      // synchronous caller (the credit-pack window awaits this inside a
      // tap gate with no spinner — an unbounded hang froze the tap).
      // Every caller (paywall + credit-pack) inherits this ceiling.
      final offerings =
          await Purchases.getOfferings().timeout(const Duration(seconds: 15));
      _offerings = offerings;
      notifyListeners();
      return offerings;
    } catch (e, st) {
      debugPrint('SubscriptionManager.loadOfferings failed: $e\n$st');
      return null;
    }
  }

  /// Initiate a purchase for the given package. The returned result
  /// tells PaywallScreen what to do next:
  ///   - success  → entitlement is now active, dismiss paywall
  ///   - cancelled→ silent (user backed out of the Apple sheet)
  ///   - other    → show user-facing error toast
  Future<PurchaseResult> purchase(Package package) async {
    if (!_configured) {
      return const PurchaseResult.failure(
        PurchaseFailureReason.notConfigured,
        'RevenueCat not configured',
      );
    }
    debugPrint(
      '[Purchase] start · package=${package.identifier} · '
      'product=${package.storeProduct.identifier}',
    );
    try {
      final info = await Purchases.purchasePackage(package);
      _onCustomerInfoUpdate(info);
      final active = info.entitlements.active.keys.toList();
      final allKeys = info.entitlements.all.keys.toList();
      final hasExpected = info.entitlements.active.containsKey(proEntitlement);
      debugPrint(
        '[Purchase] RC returned · active=$active · all=$allKeys · '
        'expected="$proEntitlement" · hasExpected=$hasExpected',
      );
      if (hasExpected) {
        return const PurchaseResult.success();
      }
      return const PurchaseResult.failure(
        PurchaseFailureReason.entitlementNotGranted,
        'Purchase completed but entitlement not granted — check RC dashboard',
      );
    } on PlatformException catch (e) {
      final code = PurchasesErrorHelper.getErrorCode(e);
      if (code == PurchasesErrorCode.purchaseCancelledError) {
        return const PurchaseResult.cancelled();
      }
      return PurchaseResult.failure(
        PurchaseFailureReason.platformError,
        e.message ?? code.toString(),
      );
    } catch (e) {
      return PurchaseResult.failure(
        PurchaseFailureReason.unknown,
        e.toString(),
      );
    }
  }

  /// V1.0.1 PAYG: purchase a consumable credit pack package.
  ///
  /// Mirrors [purchase] but returns a [ConsumablePurchaseResult] with
  /// the latest non-subscription transaction id for the just-purchased
  /// product. EntitlementStore.purchaseCreditPack uses this id to POST
  /// to the backend's /api/credits/purchase, which grants the credit
  /// balance idempotently.
  ///
  /// Why not reuse [purchase]: the existing method checks for the
  /// `pro` entitlement on success, which a consumable purchase never
  /// grants. This method instead inspects [CustomerInfo.nonSubscriptionTransactions]
  /// and returns the freshest tx for the requested product.
  Future<ConsumablePurchaseResult> purchaseConsumable(Package package) async {
    if (!_configured) {
      return const ConsumablePurchaseResult._failure(
        'RevenueCat not configured',
      );
    }
    final productId = package.storeProduct.identifier;
    debugPrint(
      '[Consumable Purchase] start · package=${package.identifier} · '
      'product=$productId',
    );
    try {
      final info = await Purchases.purchasePackage(package);
      _onCustomerInfoUpdate(info);

      // Find the most-recent non-subscription tx for this product.
      // The list returns ALL of the user's lifetime non-subs, so we
      // must filter by product and pick the latest by date.
      DateTime? latestDate;
      String? latestTxId;
      for (final tx in info.nonSubscriptionTransactions) {
        if (tx.productIdentifier != productId) continue;
        DateTime? txDate;
        try {
          txDate = DateTime.parse(tx.purchaseDate);
        } catch (_) {
          // Unparseable date — skip; if this is the only tx we'll
          // fall through to "no tx returned" below.
          continue;
        }
        if (latestDate == null || txDate.isAfter(latestDate)) {
          latestDate = txDate;
          latestTxId = tx.transactionIdentifier;
        }
      }

      if (latestTxId == null) {
        debugPrint(
          '[Consumable Purchase] succeeded on Apple side but RC returned '
          'no tx for product=$productId — webhook reconcile will recover',
        );
        // Treat as success with empty tx id; backend reconcile via
        // webhook will eventually pick it up. Pass empty string as
        // tx id so the POST still goes through (server doesn't strictly
        // need it; reconcile drives the actual grant).
        return ConsumablePurchaseResult._success(
          productId: productId,
          transactionId: '',
        );
      }

      debugPrint(
        '[Consumable Purchase] success · product=$productId · '
        'tx=$latestTxId',
      );
      return ConsumablePurchaseResult._success(
        productId: productId,
        transactionId: latestTxId,
      );
    } on PlatformException catch (e) {
      final code = PurchasesErrorHelper.getErrorCode(e);
      if (code == PurchasesErrorCode.purchaseCancelledError) {
        return const ConsumablePurchaseResult._cancelled();
      }
      return ConsumablePurchaseResult._failure(
        e.message ?? code.toString(),
      );
    } catch (e) {
      return ConsumablePurchaseResult._failure(e.toString());
    }
  }

  /// Offer-code redemption channel — see ios/Runner/AppDelegate.swift.
  static const MethodChannel _offerCodeChannel =
      MethodChannel('lumi/offer_codes');

  /// iOS offer-code redemption (V1.0.1) — opens the system StoreKit
  /// redemption sheet (App Store offer codes, creator codes).
  ///
  /// NOT implemented via RC's `presentCodeRedemptionSheet()`: that
  /// call routes through the SDK's StoreKit-1 wrapper, which is nil
  /// in StoreKit-2 mode (purchases_flutter 8.x default on iOS 16+),
  /// so it silently no-ops — confirmed on an iPhone 13 on
  /// 2026-06-11. We present the system sheet natively instead
  /// (SK2 `AppStore.presentOfferCodeRedeemSheet` on iOS 16+, SK1
  /// queue API on iOS 15).
  ///
  /// Timing contract: on iOS 16+ the returned Future resolves when
  /// the sheet is DISMISSED (not when presented), by which time a
  /// successful redemption's customer-info update may already have
  /// fired — callers must arm their listener BEFORE calling this
  /// (see PaywallScreen._redeemCode). After the sheet closes we poke
  /// `Purchases.syncPurchases()` so the redeemed transaction reaches
  /// RC (and our customer-info listener) promptly; harmless when the
  /// user simply cancelled.
  Future<bool> presentCodeRedemptionSheet() async {
    debugPrint('[RedeemCode] presenting sheet · configured=$_configured');
    if (!_configured) return false;
    try {
      await _offerCodeChannel.invokeMethod<bool>('present');
      try {
        await Purchases.syncPurchases();
      } catch (e) {
        debugPrint('[RedeemCode] syncPurchases after sheet failed: $e');
      }
      return true;
    } catch (e, st) {
      debugPrint('[RedeemCode] THREW: $e\n$st');
      return false;
    }
  }

  /// Restore purchases — required by App Store Review (Guideline
  /// 3.1.1). Surfaced from the paywall top bar (Restore · Terms ·
  /// Privacy). Paywall-only is the shipped V1 decision: a lapsed
  /// subscriber hits the paywall on any gated action, so Restore
  /// stays reachable whenever it's needed.
  Future<RestoreResult> restore() async {
    debugPrint(
      '[Restore] start · configured=$_configured · '
      'currentAppUserId=${_customerInfo?.originalAppUserId ?? "<unknown>"}',
    );
    if (!_configured) {
      debugPrint('[Restore] EARLY EXIT: RC SDK not configured');
      return const RestoreResult.failure('RevenueCat not configured');
    }
    try {
      final info = await Purchases.restorePurchases();
      _onCustomerInfoUpdate(info);
      final active = info.entitlements.active.keys.toList();
      final hasPro = info.entitlements.active.containsKey(proEntitlement);
      debugPrint(
        '[Restore] RC returned · active entitlements=$active · '
        'expected="$proEntitlement" · hasPro=$hasPro · '
        'originalPurchaseDate=${info.originalPurchaseDate} · '
        'latestExpirationDate=${info.latestExpirationDate}',
      );
      if (hasPro) {
        return const RestoreResult.success(restoredPro: true);
      }
      return const RestoreResult.success(restoredPro: false);
    } catch (e, st) {
      debugPrint('[Restore] THREW: $e\n$st');
      return RestoreResult.failure(e.toString());
    }
  }

  /// Refresh the cached CustomerInfo from the SDK. Useful after
  /// returning from background (entitlement may have expired) or
  /// when implementing pull-to-refresh on Profile.
  ///
  /// Respects the RC SDK's CustomerInfo cache (5-min TTL by default).
  /// If called within the cache window, returns the cached value
  /// without hitting RC cloud. Cheap.
  Future<void> refreshCustomerInfo() async {
    if (!_configured) return;
    try {
      final info = await Purchases.getCustomerInfo();
      _onCustomerInfoUpdate(info);
    } catch (e) {
      debugPrint('SubscriptionManager.refreshCustomerInfo failed: $e');
    }
  }

  /// Force-fetch CustomerInfo from RC cloud, bypassing the SDK's
  /// 5-min cache. Use this when there's a known divergence between
  /// backend state and SDK state — e.g. backend just learned (via
  /// webhook or self-heal) that the user's subscription expired, but
  /// `isPro` here still reports `true` because the SDK hasn't yet
  /// hit its periodic refresh.
  ///
  /// Implementation: `invalidateCustomerInfoCache` clears the SDK's
  /// in-memory cache, so the immediately-following `getCustomerInfo`
  /// HAS to hit RC cloud over the network.
  ///
  /// Caught 2026-05-14: at the precise moment a sandbox weekly sub
  /// expired, user tapped a template. Backend (via self-heal) knew
  /// sub was expired and returned `trial_exhausted`. But RC SDK's
  /// 5-min cache still said `isPro=true`. `confirmShouldShowPaywall`
  /// took the early-return on `!shouldShowPaywall` because the
  /// `&&` required RC SDK to agree — so no paywall was shown.
  /// Generation proceeded, backend correctly 402'd, FullLookScreen
  /// rendered the "Couldn't create your look" error placeholder
  /// (correct visually for the failed-job branch) — but the user
  /// SHOULD have seen the paywall, not the error message.
  Future<void> forceRefreshCustomerInfo() async {
    if (!_configured) return;
    try {
      await Purchases.invalidateCustomerInfoCache();
      final info = await Purchases.getCustomerInfo();
      _onCustomerInfoUpdate(info);
      debugPrint(
        '[SubscriptionManager] force-refreshed CustomerInfo — '
        'isPro=${info.entitlements.active.containsKey(proEntitlement)}',
      );
    } catch (e) {
      debugPrint('SubscriptionManager.forceRefreshCustomerInfo failed: $e');
    }
  }

  @override
  void dispose() {
    if (_configured) {
      try {
        Purchases.removeCustomerInfoUpdateListener(_onCustomerInfoUpdate);
      } catch (_) {}
    }
    super.dispose();
  }
}

// ────────────────────────────────────────────────────────────────────
// Typed result envelopes — keep PaywallScreen free of platform error
// translation.
// ────────────────────────────────────────────────────────────────────

enum PurchaseResultKind { success, cancelled, failure }

enum PurchaseFailureReason {
  notConfigured,
  platformError,
  entitlementNotGranted,
  unknown,
}

class PurchaseResult {
  final PurchaseResultKind kind;
  final PurchaseFailureReason? failureReason;
  final String? failureMessage;

  const PurchaseResult._(this.kind, this.failureReason, this.failureMessage);

  const PurchaseResult.success() : this._(PurchaseResultKind.success, null, null);
  const PurchaseResult.cancelled()
      : this._(PurchaseResultKind.cancelled, null, null);
  const PurchaseResult.failure(
    PurchaseFailureReason reason,
    String message,
  ) : this._(PurchaseResultKind.failure, reason, message);

  bool get isSuccess => kind == PurchaseResultKind.success;
  bool get isCancelled => kind == PurchaseResultKind.cancelled;
  bool get isFailure => kind == PurchaseResultKind.failure;
}

class RestoreResult {
  final bool ok;
  final bool restoredPro;
  final String? errorMessage;

  const RestoreResult._(this.ok, this.restoredPro, this.errorMessage);

  const RestoreResult.success({required bool restoredPro})
      : this._(true, restoredPro, null);
  const RestoreResult.failure(String message) : this._(false, false, message);
}

// ────────────────────────────────────────────────────────────────────
// V1.0.1 PAYG — typed result for purchaseConsumable.
// ────────────────────────────────────────────────────────────────────

enum ConsumablePurchaseResultKind { success, cancelled, failure }

class ConsumablePurchaseResult {
  final ConsumablePurchaseResultKind kind;
  final String? productId;
  final String? transactionId;
  final String? errorMessage;

  const ConsumablePurchaseResult._(
    this.kind,
    this.productId,
    this.transactionId,
    this.errorMessage,
  );

  const ConsumablePurchaseResult._success({
    required String productId,
    required String transactionId,
  }) : this._(
          ConsumablePurchaseResultKind.success,
          productId,
          transactionId,
          null,
        );

  const ConsumablePurchaseResult._cancelled()
      : this._(
          ConsumablePurchaseResultKind.cancelled,
          null,
          null,
          null,
        );

  const ConsumablePurchaseResult._failure(String message)
      : this._(
          ConsumablePurchaseResultKind.failure,
          null,
          null,
          message,
        );

  bool get isSuccess => kind == ConsumablePurchaseResultKind.success;
  bool get isCancelled => kind == ConsumablePurchaseResultKind.cancelled;
  bool get isFailure => kind == ConsumablePurchaseResultKind.failure;
}
