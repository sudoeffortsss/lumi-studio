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

  test('without a connection, a new user stays a new user', () async {
    SharedPreferences.setMockInitialValues({});
    final store = ProfileStore(api: _Server(isOnline: false));
    await store.load();
    expect(store.isLoaded, isTrue);
    expect(store.isOnboarded, isFalse);
  });
}
