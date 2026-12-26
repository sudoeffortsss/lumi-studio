import 'dart:async';
import 'dart:convert';

import 'package:beauty_persona/app/data/api_client.dart';
import 'package:beauty_persona/app/screens/paywall_screen.dart';
import 'package:beauty_persona/app/screens/try_on_selfie_screen.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support.dart';

/// Has refused a look, because the free ones are used up. Whether that is still
/// so, it says at once or never.
class _Server extends ApiClient {
  _Server({required this.isSlow}) : super(baseUrl: '');

  final bool isSlow;

  static const _refusal = {
    'allowed': false,
    'reason': 'trial_exhausted',
    'credit_balance': 0,
  };

  @override
  Future<Map<String, dynamic>> getJson(String path) async =>
      isSlow ? Completer<Map<String, dynamic>>().future : _refusal;

  @override
  Future<Map<String, dynamic>> postJson(String path, {Object? body}) async =>
      throw ApiException(402, jsonEncode({'detail': _refusal}));
}

void main() {
  setUpAll(signInToDemo);

  Future<void> openCamera(WidgetTester tester, {required bool isSlow}) async {
    await pumpAppWithLook(
      tester,
      server: _Server(isSlow: isSlow),
      page: (look) => TryOnSelfieScreen(templateId: look),
    );
    await frames(tester, 20);
  }

  testWidgets('the camera page stays open while the server says nothing new',
      (tester) async {
    await openCamera(tester, isSlow: true);
    expect(find.byType(TryOnSelfieScreen), findsOneWidget);
    expect(find.byType(PaywallScreen), findsNothing);
  });

  testWidgets('the camera page gives way when the server says no',
      (tester) async {
    await openCamera(tester, isSlow: false);
    expect(find.byType(PaywallScreen), findsOneWidget);
  });
}
