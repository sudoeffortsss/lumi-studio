import 'package:beauty_persona/app/data/api_client.dart';
import 'package:beauty_persona/app/data/subscription_manager.dart';
import 'package:beauty_persona/app/state/entitlement_store.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:purchases_flutter/purchases_flutter.dart';
import 'package:shared_preferences/shared_preferences.dart';

const _productId = 'tm_credits_20_499';
const _package = Package(
  'credits_20',
  PackageType.custom,
  StoreProduct(_productId, '', '20 credits', 4.99, r'$4.99', 'USD'),
  PresentedOfferingContext('credit_packs', null, null),
);

/// Apple's side always succeeds here. What matters is what happens after it.
class _PaidStore extends SubscriptionManager {
  @override
  Future<ConsumablePurchaseResult> purchaseConsumable(Package package) async =>
      const ConsumablePurchaseResult.success(productId: _productId);
}

/// A server that starts to see the purchase after [listedAfter] questions.
class _Server extends ApiClient {
  _Server({required this.listedAfter}) : super(baseUrl: '');

  final int listedAfter;
  final reports = <(String, Object?)>[];
  int asked = 0;

  int get _balance => asked > listedAfter ? 20 : 0;

  @override
  Future<Map<String, dynamic>> postJson(String path, {Object? body}) async {
    asked++;
    reports.add((path, body));
    return {
      'status': _balance > 0 ? 'added' : 'pending',
      'credit_balance': _balance,
    };
  }

  @override
  Future<Map<String, dynamic>> getJson(String path) async {
    asked++;
    return {
      'allowed': _balance > 0,
      'reason': _balance > 0 ? 'credit_only' : 'trial_exhausted',
      'credit_balance': _balance,
    };
  }
}

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  EntitlementStore storeFor(_Server server) {
    final store = EntitlementStore(api: server, subscription: _PaidStore());
    addTearDown(store.dispose);
    return store;
  }

  testWidgets('a purchase confirmed on the third try shows as added',
      (tester) async {
    final server = _Server(listedAfter: 2);
    final store = storeFor(server);
    final purchase = store.purchaseCreditPack(_package);
    await tester.pump(const Duration(milliseconds: 800));
    expect(store.creditBalance, 0);
    await tester.pump(const Duration(seconds: 2));
    final outcome = await purchase;
    expect(outcome.isSuccess, isTrue);
    expect(store.creditBalance, 20);
    final (path, body) = server.reports.first;
    expect(path, '/api/credits/purchase');
    expect(body, {'product_id': _productId, 'opened_seconds_ago': isA<int>()});
  });

  testWidgets('an unconfirmed purchase never shows as added, and still arrives',
      (tester) async {
    // Four questions in the window, then the background reads.
    final server = _Server(listedAfter: 6);
    final store = storeFor(server);
    final purchase = store.purchaseCreditPack(_package);
    await tester.pump(const Duration(milliseconds: 800));
    await tester.pump(const Duration(seconds: 2));
    await tester.pump(const Duration(seconds: 4));
    final outcome = await purchase;
    expect(outcome.kind, CreditPackPurchaseOutcomeKind.serverProcessing);
    expect(store.creditBalance, 0);
    await tester.pump(const Duration(seconds: 5));
    await tester.pump(const Duration(seconds: 10));
    expect(store.creditBalance, 20);
    final asked = server.asked;
    await tester.pump(const Duration(minutes: 2));
    expect(server.asked, asked, reason: 'it stops once the credits are there');
  });
}
