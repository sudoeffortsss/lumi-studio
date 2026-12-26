import 'dart:async';
import 'dart:io';

import 'package:beauty_persona/app/data/api_client.dart';
import 'package:beauty_persona/app/state/profile_store.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _Server extends ApiClient {
  _Server({this.isOnline = true}) : super(baseUrl: '');

  final bool isOnline;

  @override
  Future<Map<String, dynamic>> getJson(String path) async => isOnline
      ? {'display_name': 'Ava', 'onboarding_selfie_path': 'me/1.jpg'}
      : throw const SocketException('no connection');
}

/// The connection is there, and nothing comes back.
class _SilentServer extends _Server {
  @override
  Future<Map<String, dynamic>> getJson(String path) =>
      Completer<Map<String, dynamic>>().future;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('opened offline, a known user does not start from the beginning',
      () async {
    SharedPreferences.setMockInitialValues({});
    await ProfileStore(api: _Server()).load();

    final nextLaunch = ProfileStore(api: _Server(isOnline: false));
    await nextLaunch.load();
    expect(nextLaunch.isOnboarded, isTrue);
    expect(nextLaunch.profile.displayName, 'Ava');
    expect(nextLaunch.profile.hasSelfie, isTrue);
  });

  testWidgets('without an answer, a known user waits for three seconds',
      (tester) async {
    SharedPreferences.setMockInitialValues({});
    await ProfileStore(api: _Server()).load();

    final nextLaunch = ProfileStore(api: _SilentServer());
    nextLaunch.load();
    await tester.pump();
    await tester.pump(const Duration(seconds: 2));
    expect(nextLaunch.isLoaded, isFalse);
    await tester.pump(const Duration(seconds: 1));
    expect(nextLaunch.isLoaded, isTrue);
    expect(nextLaunch.isOnboarded, isTrue);
  });

  test('without a connection, a new user stays a new user', () async {
    SharedPreferences.setMockInitialValues({});
    final store = ProfileStore(api: _Server(isOnline: false));
    await store.load();
    expect(store.isLoaded, isTrue);
    expect(store.isOnboarded, isFalse);
  });
}
