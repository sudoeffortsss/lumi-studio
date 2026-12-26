import 'package:beauty_persona/app/data/api_client.dart';
import 'package:beauty_persona/app/data/look_bundle_repository.dart';
import 'package:beauty_persona/app/data/sources/remote_look_bundle_source.dart';
import 'package:beauty_persona/app/data/subscription_manager.dart';
import 'package:beauty_persona/app/state/connectivity_notifier.dart';
import 'package:beauty_persona/app/state/entitlement_store.dart';
import 'package:beauty_persona/app/state/generations_store.dart';
import 'package:beauty_persona/app/state/profile_store.dart';
import 'package:beauty_persona/app/ui/lumi_top_banner.dart';
import 'package:beauty_persona/demo/demo_backend.dart';
import 'package:beauty_persona/l10n/app_localizations.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:purchases_flutter/purchases_flutter.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

/// For setUpAll: somebody is signed in, on the demo backend, and texts have the
/// app's own font. The one that tests use is much wider and overflows buttons.
Future<void> signInToDemo() async {
  TestWidgetsFlutterBinding.ensureInitialized();
  SharedPreferences.setMockInitialValues({});
  await Supabase.initialize(
    url: 'demo',
    anonKey: 'demo',
    debug: false,
    httpClient: DemoBackend(newUser: false),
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
