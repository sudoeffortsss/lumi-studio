import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:lumi_studio/app/data/api_client.dart';
import 'package:lumi_studio/app/data/look_bundle_repository.dart';
import 'package:lumi_studio/app/data/sources/remote_look_bundle_source.dart';
import 'package:lumi_studio/app/data/subscription_manager.dart';
import 'package:lumi_studio/app/state/connectivity_notifier.dart';
import 'package:lumi_studio/app/state/entitlement_store.dart';
import 'package:lumi_studio/app/state/generations_store.dart';
import 'package:lumi_studio/app/state/profile_store.dart';
import 'package:lumi_studio/app/ui/lumi_top_banner.dart';
import 'package:lumi_studio/l10n/app_localizations.dart';
import 'package:purchases_flutter/purchases_flutter.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

/// The answers of Supabase that the tests need: to a sign-in without an account,
/// and to a photo that is sent. The token is not signed and opens nothing.
Future<http.Response> supabase(http.Request request) async {
  const id = '00000000-0000-4000-8000-000000000001';
  const lifetime = Duration(days: 1);
  final expires = DateTime.now().add(lifetime).millisecondsSinceEpoch ~/ 1000;
  String part(Map<String, Object> claims) =>
      base64Url.encode(utf8.encode(jsonEncode(claims))).replaceAll('=', '');

  final path = request.url.path;
  final answer = path.contains('/auth/')
      ? {
          'access_token': '${part({'alg': 'none', 'typ': 'JWT'})}'
              '.${part({'sub': id, 'role': 'authenticated', 'exp': expires})}'
              '.test',
          'token_type': 'bearer',
          'expires_in': lifetime.inSeconds,
          'refresh_token': 'test',
          'user': {
            'id': id,
            'aud': 'authenticated',
            'role': 'authenticated',
            'is_anonymous': true,
            'app_metadata': <String, Object>{},
            'user_metadata': <String, Object>{},
            'created_at': '2026-05-01T00:00:00Z',
          },
        }
      : path.contains('/object/sign/')
          ? {'signedURL': '/object/sign/selfie.jpg?token=test'}
          : {'Key': path};
  return http.Response(
    jsonEncode(answer),
    200,
    headers: {'content-type': 'application/json; charset=utf-8'},
    request: request,
  );
}

/// For setUpAll: somebody is signed in, and texts have the app's own font. The
/// one that tests use is much wider and overflows buttons.
Future<void> signIn({MockClientHandler server = supabase}) async {
  TestWidgetsFlutterBinding.ensureInitialized();
  SharedPreferences.setMockInitialValues({});
  await Supabase.initialize(
    url: 'https://supabase.test',
    anonKey: 'anon',
    debug: false,
    httpClient: MockClient(server),
  );
  await Supabase.instance.client.auth.signInAnonymously();
  final font = FontLoader('Urbanist')
    ..addFont(rootBundle.load('assets/fonts/Urbanist-SemiBold.ttf'));
  await font.load();
}

/// A shop with one pack in it. Every purchase goes through, unless [apple] says
/// something else.
class Shop extends SubscriptionManager {
  Shop({
    this.isPro = false,
    this.isOpen = true,
    this.apple = const PurchaseResult.success(),
  });

  /// Without packs, the pages fall back to the subscriptions.
  final bool isOpen;
  final PurchaseResult apple;

  static const pack = Package(
    'credits_50',
    PackageType.custom,
    StoreProduct('tm_credits_50_999', '', '50 credits', 9.99, r'$9.99', 'USD'),
    PresentedOfferingContext('credit_packs', null, null),
  );

  @override
  final bool isPro;

  @override
  Future<Offerings?> loadOfferings() async => null;

  @override
  Offering? get creditPackOffering =>
      isOpen ? const Offering('credit_packs', '', {}, [pack]) : null;

  @override
  Future<PurchaseResult> purchaseConsumable(Package package) async => apple;
}

class _Online extends ChangeNotifier implements ConnectivityNotifier {
  @override
  bool get isOnline => true;
}

/// The app around one page, put together as in main.dart, on a phone-sized
/// screen. A look has already been asked for, and [page] gets its id.
Future<void> pumpAppWithLook(
  WidgetTester tester, {
  required ApiClient server,
  required Widget Function(String look) page,
  Shop? shop,
}) async {
  tester.view.physicalSize = const Size(1179, 2556);
  tester.view.devicePixelRatio = 3;
  addTearDown(tester.view.reset);

  final looks =
      LookBundleRepository(remote: RemoteLookBundleSource(api: server));
  await tester.runAsync(looks.loadSeed);
  final look = looks.all.first.id;

  final manager = shop ?? Shop();
  final entitlement = EntitlementStore(api: server, subscription: manager);
  addTearDown(entitlement.dispose);
  final generations = GenerationsStore(
    api: server,
    onGenerationSuccess: entitlement.refresh,
    onRefused: entitlement.recordRefusal,
  );
  generations.startGenerationFromPath(
    templateId: look,
    userImagePath: 'me/selfie.jpg',
  );

  final navigator = GlobalKey<NavigatorState>();
  await tester.pumpWidget(
    LookBundleScope(
      repository: looks,
      child: SubscriptionScope(
        manager: manager,
        child: EntitlementScope(
          store: entitlement,
          child: ProfileScope(
            store: ProfileStore(api: server),
            child: GenerationsScope(
              store: generations,
              child: MaterialApp(
                localizationsDelegates: AppLocalizations.localizationsDelegates,
                supportedLocales: AppLocalizations.supportedLocales,
                navigatorKey: navigator,
                builder: (_, child) => GlobalAppBanner(
                  connectivity: _Online(),
                  navigator: navigator,
                  child: child!,
                ),
                home: page(look),
              ),
            ),
          ),
        ),
      ),
    ),
  );
}

/// Some frames. `pumpAndSettle` would wait for the spinner, which never ends.
Future<void> frames(WidgetTester tester, [int count = 10]) async {
  for (var i = 0; i < count; i++) {
    await tester.pump(const Duration(milliseconds: 100));
  }
}
