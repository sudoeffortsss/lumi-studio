import 'dart:async';
import 'dart:io' show Platform;

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart' show MethodChannel, PlatformException;
import 'package:purchases_flutter/purchases_flutter.dart';
import 'package:supabase_flutter/supabase_flutter.dart' show AuthState;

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
/// `loadOfferings()` returns null, `purchase()` fails. The app continues
/// to boot and run; the paywall just doesn't function.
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

  /// Who is signed in, and who RevenueCat thinks is.
  String? _user;
  String? _customer;
  Future<void> _telling = Future.value();
  StreamSubscription<AuthState>? _signIns;

  /// Keeps RevenueCat on the user who is signed in. An app that was opened
  /// offline signs in later, and the server can refuse an old user while the
  /// app runs. If RevenueCat stayed on another user, Apple would charge, and
  /// the server would look for the purchase in the wrong account.
  void follow(Stream<AuthState> signIns) {
    _signIns = signIns.listen(
      (change) {
        _user = change.session?.user.id;
        customerIsSet();
      },
      onError: (_) {}, // a refresh that failed. The library has logged it.
    );
  }

  /// Tells RevenueCat who is signed in, unless it knows, and says whether it
  /// does now. When that fails, the next call tries again.
  Future<bool> customerIsSet() async {
    await (_telling = _telling.then((_) async {
      final user = _user;
      if (user == null || user == _customer) return;
      if (await configure(appUserId: user)) _customer = user;
    }));
    return _user != null && _customer == _user;
  }

  /// Configure RevenueCat. Safe to call multiple times — only the
  /// first call wires the SDK; subsequent calls just refresh
  /// [_customerInfo]. Returns false when RevenueCat could not be told.
  ///
  /// Pass the Supabase user UUID as [appUserId]. RevenueCat keys
  /// entitlements by this ID, so the user's subscription must use
  /// the same identifier server-side (the backend webhook also keys
  /// by it). Anonymous Supabase users still have a stable UUID,
  /// so this works even before name onboarding.
  Future<bool> configure({required String appUserId}) async {
    final apiKey = _apiKeyForPlatform();
    if (apiKey.isEmpty) {
      debugPrint(
        'SubscriptionManager: no RevenueCat API key for this platform — '
        'paywall + entitlements will be inert. Pass via '
        '--dart-define=REVENUECAT_IOS_KEY=appl_xxx '
        '(or REVENUECAT_ANDROID_KEY=goog_xxx).',
      );
      return true; // there is nobody to tell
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
        return false;
      }
    } else {
      // Already configured — make sure the SDK is bound to the
      // current user (handles the rare case where Supabase signs the
      // user out + back in mid-session).
      try {
        await Purchases.logIn(appUserId);
      } catch (e) {
        debugPrint('SubscriptionManager.logIn failed: $e');
        return false;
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
    return true;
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

  /// Subscribe. Apple's sheet, then a check that the plan is really on.
  Future<PurchaseResult> purchase(Package package) async {
    final result = await purchaseConsumable(package);
    if (!result.isSuccess || isPro) return result;
    return const PurchaseResult.failure(
      'paid, but no "$proEntitlement" entitlement, check the RevenueCat '
      'dashboard',
    );
  }

  /// Buy a credit pack, which gives credits and no entitlement.
  ///
  /// The result has no transaction id. [CustomerInfo] can still be without the
  /// new purchase here, and its latest transaction is then an older one.
  Future<PurchaseResult> purchaseConsumable(Package package) async {
    if (!await customerIsSet() || !_configured) {
      return const PurchaseResult.notAsked();
    }
    try {
      _onCustomerInfoUpdate(await Purchases.purchasePackage(package));
      return const PurchaseResult.success();
    } on PlatformException catch (e) {
      return PurchaseResult.fromError(e);
    } catch (e) {
      return PurchaseResult.failure('$e');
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
    if (!await customerIsSet() || !_configured) {
      debugPrint('[Restore] EARLY EXIT: RevenueCat does not know the user');
      return const RestoreResult.failure('RevenueCat does not know the user');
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
    _signIns?.cancel();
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

enum PurchaseResultKind {
  success,
  cancelled,
  notAsked,
  awaitingApproval,
  failure,
}

class PurchaseResult {
  final PurchaseResultKind kind;
  final String? failureMessage;

  const PurchaseResult.success()
      : kind = PurchaseResultKind.success,
        failureMessage = null;

  /// The user closed Apple's sheet.
  const PurchaseResult.cancelled()
      : kind = PurchaseResultKind.cancelled,
        failureMessage = null;

  /// Apple was never asked, because RevenueCat does not know the user yet.
  const PurchaseResult.notAsked()
      : kind = PurchaseResultKind.notAsked,
        failureMessage = null;

  /// Somebody else has to agree first, such as a parent (Ask to Buy).
  const PurchaseResult.awaitingApproval()
      : kind = PurchaseResultKind.awaitingApproval,
        failureMessage = null;

  /// Not proof that nothing was paid. RevenueCat's SDK also ends in an error
  /// when Apple has charged and its own server could not be told.
  const PurchaseResult.failure(String this.failureMessage)
      : kind = PurchaseResultKind.failure;

  factory PurchaseResult.fromError(PlatformException error) =>
      switch (PurchasesErrorHelper.getErrorCode(error)) {
        PurchasesErrorCode.purchaseCancelledError =>
          const PurchaseResult.cancelled(),
        PurchasesErrorCode.paymentPendingError =>
          const PurchaseResult.awaitingApproval(),
        final code => PurchaseResult.failure('${code.name}: ${error.message}'),
      };

  bool get isSuccess => kind == PurchaseResultKind.success;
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
