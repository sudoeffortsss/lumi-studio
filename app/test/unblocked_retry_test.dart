import 'dart:convert';

import 'package:beauty_persona/app/data/api_client.dart';
import 'package:beauty_persona/app/data/look_bundle_repository.dart';
import 'package:beauty_persona/app/data/sources/remote_look_bundle_source.dart';
import 'package:beauty_persona/app/data/subscription_manager.dart';
import 'package:beauty_persona/app/screens/full_look_screen.dart';
import 'package:beauty_persona/app/state/entitlement_store.dart';
import 'package:beauty_persona/app/state/generations_store.dart';
import 'package:beauty_persona/app/state/profile_store.dart';
import 'package:beauty_persona/demo/demo_backend.dart';
import 'package:beauty_persona/l10n/app_localizations.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

/// Refuses the first request for a look: the tries are used up.
class _Server extends ApiClient {
  _Server() : super(baseUrl: 'demo');

  final ids = <String>[];

  @override
  Future<Map<String, dynamic>> postJson(String path, {Object? body}) async {
    if (path != '/api/generate') return const {};
    ids.add((body! as Map)['client_request_id'] as String);
    if (ids.length == 1) {
      throw ApiException(402, jsonEncode({
        'detail': {'reason': 'trial_exhausted'},
      }));
    }
    return {'signed_url': 'https://signed.test/look', 'generation_id': 'look-1'};
  }

  @override
  Future<Map<String, dynamic>> getJson(String path) async => {'_list': []};
}

/// Asked before the paywall opens, it finds that this user has paid after all.
class _PaidEntitlement extends EntitlementStore {
  _PaidEntitlement(ApiClient api)
      : super(api: api, subscription: SubscriptionManager());

  @override
  Future<bool> confirmShouldShowPaywall() async => false;
}

void main() {
  setUpAll(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    SharedPreferences.setMockInitialValues({});
    await http.runWithClient(
      () => Supabase.initialize(url: 'demo', anonKey: 'demo'),
      () => DemoBackend(newUser: false),
    );
  });

  testWidgets('a look refused for payment is made once the user has paid',
      (tester) async {
    final server = _Server();
    final looks =
        LookBundleRepository(remote: RemoteLookBundleSource(api: server));
    await tester.runAsync(looks.loadSeed);
    final look = looks.all.first.id;
    final generations = GenerationsStore(api: server);
    await generations.startGenerationFromPath(
      templateId: look,
      userImagePath: 'me/selfie.jpg',
    );
    expect(generations.current!.paywallReason, 'trial_exhausted');

    await tester.pumpWidget(
      LookBundleScope(
        repository: looks,
        child: ProfileScope(
          store: ProfileStore(api: server),
          child: EntitlementScope(
            store: _PaidEntitlement(server),
            child: GenerationsScope(
              store: generations,
              child: MaterialApp(
                localizationsDelegates:
                    AppLocalizations.localizationsDelegates,
                supportedLocales: AppLocalizations.supportedLocales,
                home: FullLookScreen(lookBundleId: look),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pump();
    await tester.pump();

    expect(server.ids, hasLength(2));
    expect(server.ids[1], server.ids[0]);
    expect(generations.current!.generationId, 'look-1');
    await tester.pump(const Duration(seconds: 4));
  });
}
