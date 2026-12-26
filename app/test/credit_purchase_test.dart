import 'dart:async';

import 'package:beauty_persona/app/data/api_client.dart';
import 'package:beauty_persona/app/data/subscription_manager.dart';
import 'package:beauty_persona/app/state/entitlement_store.dart';
import 'package:flutter/services.dart';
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

/// Apple's side of it. What matters here is what the app makes of the answer.
class _Store extends SubscriptionManager {
  _Store(this.result);

  final PurchaseResult result;

  @override
  Future<PurchaseResult> purchaseConsumable(Package package) async => result;
}

/// A server that starts to see the purchase after [listedAfter] questions.
class _Server extends ApiClient {
  _Server({required this.listedAfter}) : super(baseUrl: '');

  final int listedAfter;
  final reports = <Object?>[];
  int asked = 0;

  int get _balance => asked > listedAfter ? 20 : 0;

  @override
  Future<Map<String, dynamic>> postJson(String path, {Object? body}) async {
    asked++;
    if (path != '/api/credits/purchase') return const {}; // the sync
    reports.add(body);
    return {
      'status': _balance > 0 ? 'added' : 'pending',
      'credit_balance': _balance,
    };
  }

  @override
  Future<Map<String, dynamic>> getJson(String path) async => {
        'allowed': _balance > 0,
        'reason': _balance > 0 ? 'credit_only' : 'trial_exhausted',
        'credit_balance': _balance,
      };
}

/// Down since the user paid.
class _DeadServer extends _Server {
  _DeadServer() : super(listedAfter: 0);

  @override
  Future<Map<String, dynamic>> postJson(String path, {Object? body}) =>
      Completer<Map<String, dynamic>>().future;
}

/// Answers a purchase at once, and other questions only when the test does.
class _SlowServer extends _Server {
  _SlowServer() : super(listedAfter: 0);

  final questions = <Completer<Map<String, dynamic>>>[];

  @override
  Future<Map<String, dynamic>> getJson(String path) {
    questions.add(Completer());
    return questions.last.future;
  }
}

/// Gives ten looks for the survey, to somebody who has none left.
class _Rewarding extends ApiClient {
  _Rewarding() : super(baseUrl: '');

  int left = 0;

  @override
  Future<Map<String, dynamic>> postJson(String path, {Object? body}) async {
    left = 10;
    return {
      'granted_bonus_gens': 10,
      'trial_gens_remaining': left,
      'reason': 'granted',
    };
  }

  @override
  Future<Map<String, dynamic>> getJson(String path) async => {
        'allowed': left > 0,
        'reason': left > 0 ? 'trial' : 'trial_exhausted',
        'trial_gens_remaining': left,
        'should_prompt_feedback': left == 0,
      };
}

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  (EntitlementStore, Future<CreditPackPurchaseOutcome>) buy(
    _Server server, [
    PurchaseResult apple = const PurchaseResult.success(),
  ]) {
    final store = EntitlementStore(api: server, subscription: _Store(apple));
    addTearDown(store.dispose);
    return (store, store.purchaseCreditPack(_package));
  }

  Future<void> wait(WidgetTester tester, int seconds) async {
    for (var i = 0; i < seconds; i++) {
      await tester.pump(const Duration(seconds: 1));
    }
  }

  testWidgets('a purchase confirmed on the third try shows as added',
      (tester) async {
    final server = _Server(listedAfter: 2);
    final (store, outcome) = buy(server);
    await wait(tester, 1);
    expect(store.creditBalance, 0);
    await wait(tester, 2);
    expect(await outcome, CreditPackPurchaseOutcome.success);
    expect(store.creditBalance, 20);
    expect(server.reports, hasLength(3));
    expect(
      server.reports.first,
      {'product_id': _productId, 'opened_seconds_ago': isA<int>()},
    );
  });

  testWidgets('an unconfirmed purchase never shows as added, and still arrives',
      (tester) async {
    // Four reports in the window, then the background looks.
    final server = _Server(listedAfter: 6);
    final (store, outcome) = buy(server);
    await wait(tester, 7);
    expect(await outcome, CreditPackPurchaseOutcome.serverProcessing);
    expect(store.creditBalance, 0);
    await wait(tester, 15);
    expect(store.creditBalance, 20);
    final asked = server.asked;
    await wait(tester, 120);
    expect(server.asked, asked, reason: 'it stops once the credits are there');
  });

  testWidgets('credits still arrive when Apple charged and the SDK failed',
      (tester) async {
    final (store, outcome) = buy(
      _Server(listedAfter: 1),
      const PurchaseResult.failure('networkError'),
    );
    expect(await outcome, CreditPackPurchaseOutcome.failure);
    await wait(tester, 6);
    expect(store.creditBalance, 20);
    await wait(tester, 60);
  });

  testWidgets('a server that does not answer holds the window for 15 seconds',
      (tester) async {
    final (_, outcome) = buy(_DeadServer());
    CreditPackPurchaseOutcome? ended;
    outcome.then((value) => ended = value);
    await wait(tester, 14);
    expect(ended, isNull);
    await wait(tester, 2);
    expect(ended, CreditPackPurchaseOutcome.serverProcessing);
  });

  test('credits that were just bought count, whatever was said before',
      () async {
    const refusal = {
      'allowed': false,
      'reason': 'trial_exhausted',
      'credit_balance': 0,
    };
    final server = _SlowServer();
    final store = EntitlementStore(
      api: server,
      subscription: _Store(const PurchaseResult.success()),
    );
    addTearDown(store.dispose);
    store.recordRefusal(refusal);
    final asked = store.refresh();

    final outcome = await store.purchaseCreditPack(_package);
    expect(outcome, CreditPackPurchaseOutcome.success);
    expect(store.allowed, isTrue);
    expect(await store.confirmShouldShowPaywall(), isFalse);

    server.questions.first.complete(refusal);
    await pumpEventQueue();
    expect(store.allowed, isTrue, reason: 'asked before the purchase');
    expect(server.questions, hasLength(2), reason: 'so it asks again');
    server.questions.last.complete({'allowed': true, 'reason': 'credit_only'});
    expect(await asked, isTrue);
  });

  test('the reward for the survey counts at once', () async {
    final store = EntitlementStore(
      api: _Rewarding(),
      subscription: _Store(const PurchaseResult.success()),
    );
    addTearDown(store.dispose);
    await store.refresh();
    expect(store.allowed, isFalse);
    await store.submitFeedback(const {}, null);
    await pumpEventQueue();
    expect(store.allowed, isTrue);
    expect(store.shouldPromptFeedback, isFalse);
  });

  test('waiting for a parent is not a failure', () {
    PurchaseResultKind kindOf(PurchasesErrorCode code) =>
        PurchaseResult.fromError(PlatformException(code: '${code.index}')).kind;

    expect(
      kindOf(PurchasesErrorCode.paymentPendingError),
      PurchaseResultKind.awaitingApproval,
    );
    expect(
      kindOf(PurchasesErrorCode.purchaseCancelledError),
      PurchaseResultKind.cancelled,
    );
    expect(kindOf(PurchasesErrorCode.networkError), PurchaseResultKind.failure);
  });
}
