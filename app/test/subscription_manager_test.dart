import 'dart:async';

import 'package:beauty_persona/app/data/subscription_manager.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

class _RevenueCat extends SubscriptionManager {
  final users = <String>[];

  @override
  Future<void> configure({required String appUserId}) async =>
      users.add(appUserId);
}

AuthState _signedIn(AuthChangeEvent event, String user) => AuthState(
      event,
      Session(
        accessToken: 'token',
        tokenType: 'bearer',
        user: User(
          id: user,
          appMetadata: const {},
          userMetadata: const {},
          aud: 'authenticated',
          createdAt: '2026-06-10T00:00:00Z',
        ),
      ),
    );

void main() {
  test('RevenueCat hears of whoever signs in, also late and also twice',
      () async {
    final signIns = StreamController<AuthState>();
    final revenueCat = _RevenueCat()..follow(signIns.stream);
    addTearDown(revenueCat.dispose);
    signIns
      ..add(const AuthState(AuthChangeEvent.initialSession, null)) // offline
      ..addError(AuthException('no connection'))
      ..add(_signedIn(AuthChangeEvent.signedIn, 'me'))
      ..add(_signedIn(AuthChangeEvent.tokenRefreshed, 'me'))
      ..add(_signedIn(AuthChangeEvent.signedIn, 'somebody-new'));
    await pumpEventQueue();
    await revenueCat.customerIsSet;
    expect(revenueCat.users, ['me', 'somebody-new']);
  });
}
