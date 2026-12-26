import 'dart:convert';

import 'package:beauty_persona/app/data/api_client.dart';
import 'package:beauty_persona/app/data/subscription_manager.dart';
import 'package:beauty_persona/app/screens/full_look_screen.dart';
import 'package:beauty_persona/app/screens/paywall_screen.dart';
import 'package:beauty_persona/app/ui/lumi_top_banner.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support.dart';

/// Refuses to make a look until the user has paid, or for ever. It hears of a
/// purchase at once, unless [isLate].
class _Server extends ApiClient {
  _Server(this.reason, {this.neverConvinced = false, this.isLate = false})
      : super(baseUrl: '');

  final String reason;
  final bool neverConvinced;
  final bool isLate;
  final ids = <String>[];
  int credits = 0;

  Map<String, Object> get _refusal =>
      {'allowed': false, 'reason': reason, 'credit_balance': credits};

  @override
  Future<Map<String, dynamic>> postJson(String path, {Object? body}) async {
    if (path == '/api/credits/purchase') {
      if (isLate) return {'status': 'pending', 'credit_balance': credits};
      credits = 50;
      return {'status': 'added', 'credit_balance': credits};
    }
    if (path != '/api/generate') return const {};
    ids.add((body! as Map)['client_request_id'] as String);
    if (neverConvinced || credits == 0) {
      throw ApiException(402, jsonEncode({'detail': _refusal}));
    }
    return {'signed_url': 'https://signed.test/look', 'generation_id': 'look-1'};
  }

  @override
  Future<Map<String, dynamic>> getJson(String path) async =>
      path == '/api/entitlement' ? _refusal : {'_list': []};
}

final _buy = find.text('Continue with 50 looks');
final _failed = find.text("Couldn't create your look");

void main() {
  setUpAll(signInToDemo);

  Future<void> openLook(WidgetTester tester, _Server server, [Shop? shop]) async {
    await pumpAppWithLook(
      tester,
      server: server,
      shop: shop,
      page: (look) => FullLookScreen(lookBundleId: look),
    );
    await frames(tester);
  }

  for (final reason in ['trial_exhausted', 'daily_cap_hit', 'period_cap_hit']) {
    testWidgets('$reason: the look is made once a pack is bought',
        (tester) async {
      final server = _Server(reason);
      await openLook(tester, server);
      expect(server.ids, hasLength(1));
      await tester.tap(_buy);
      await frames(tester);
      expect(server.ids, [server.ids.first, server.ids.first]);
      expect(_failed, findsNothing);
      await tester.pump(const Duration(seconds: 4));
    });
  }

  testWidgets('nothing is sold again while a paid pack is on its way',
      (tester) async {
    final server = _Server('trial_exhausted', isLate: true);
    await openLook(tester, server);
    await tester.tap(_buy);
    await frames(tester, 160); // the window gives up after 15 seconds
    expect(_buy, findsNothing);

    await tester.tap(_failed);
    await frames(tester);
    expect(server.ids, hasLength(2));
    expect(_buy, findsNothing, reason: 'a second pack would be paid twice');

    server.credits = 50;
    await frames(tester, 250);
    await tester.tap(_failed);
    await frames(tester);
    expect(_failed, findsNothing);
    await tester.pump(const Duration(minutes: 1));
  });

  testWidgets('credits that turn up after an error close the window',
      (tester) async {
    final server = _Server('trial_exhausted', isLate: true);
    await openLook(
      tester,
      server,
      Shop(apple: const PurchaseResult.failure('networkError')),
    );
    await tester.tap(_buy);
    await frames(tester);
    expect(_buy, findsNothing, reason: 'the button is busy, not for sale');
    expect(find.byIcon(Icons.arrow_back_rounded), findsWidgets);

    server.credits = 50;
    await frames(tester, 60);
    expect(server.ids, hasLength(2));
    expect(_failed, findsNothing);
    await tester.pump(const Duration(minutes: 1));
  });

  testWidgets('closing the paywall is not paying, also for a subscriber',
      (tester) async {
    final server = _Server('period_cap_hit');
    await openLook(tester, server, Shop(isPro: true, isOpen: false));
    expect(find.byType(PaywallScreen), findsOneWidget);
    tester.state<NavigatorState>(find.byType(Navigator).first).pop();
    await frames(tester);
    expect(server.ids, hasLength(1));
    expect(find.byType(PaywallScreen), findsNothing);
  });

  testWidgets('a look refused after its page was left is not lost',
      (tester) async {
    final server = _Server('trial_exhausted');
    await pumpAppWithLook(
      tester,
      server: server,
      page: (_) => const Scaffold(),
    );
    await frames(tester);
    await tester.tap(find.byType(LumiCapsule).first);
    await frames(tester);
    await tester.tap(_buy);
    await frames(tester);
    expect(server.ids, hasLength(2));
    await tester.pump(const Duration(seconds: 4));
  });

  testWidgets('closing the window leaves a way to try again', (tester) async {
    final server = _Server('trial_exhausted');
    await openLook(tester, server);
    await tester.tap(find.byIcon(Icons.arrow_back_rounded).last);
    await frames(tester);
    expect(_buy, findsNothing);
    await tester.tap(_failed);
    await frames(tester);
    expect(server.ids, hasLength(2));
    expect(_buy, findsOneWidget, reason: 'still not paid, so it asks again');
  });

  testWidgets('a server that does not believe RevenueCat is asked twice, not for ever',
      (tester) async {
    final server = _Server('trial_exhausted', neverConvinced: true);
    await openLook(tester, server, Shop(isPro: true));
    await frames(tester, 30);
    expect(server.ids, hasLength(2));
    await tester.tap(_failed);
    await frames(tester);
    expect(server.ids, hasLength(3), reason: 'but the user can still ask');
  });
}
