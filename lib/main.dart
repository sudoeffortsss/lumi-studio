import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'app/data/api_client.dart';
import 'app/data/archetype_repository.dart';
import 'app/data/env.dart';
import 'app/data/look_bundle_repository.dart';
import 'app/data/sources/remote_archetype_source.dart';
import 'app/data/sources/remote_look_bundle_source.dart';
import 'app/data/subscription_manager.dart';
import 'app/screens/splash_screen.dart';
import 'app/state/entitlement_store.dart';
import 'app/state/generations_store.dart';
import 'app/state/profile_store.dart';
import 'app/state/results_store.dart';
import 'app/ui/generation_banner.dart';
import 'app/ui/tokens.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  SystemChrome.setSystemUIOverlayStyle(const SystemUiOverlayStyle(
    statusBarColor: Colors.transparent,
    statusBarIconBrightness: Brightness.dark,
    statusBarBrightness: Brightness.light,
  ));

  await Supabase.initialize(
    url: Env.supabaseUrl,
    anonKey: Env.supabaseAnonKey,
  );

  // Reuse any stored session across restarts; if expired, refresh via the
  // stored refresh_token; if that fails (or there's no session at all),
  // sign in anonymously. This gives every user a stable auth.users row so
  // the backend can attribute quiz history and generations to them, and
  // guarantees the first API call goes out with a live JWT.
  final auth = Supabase.instance.client.auth;
  final session = auth.currentSession;
  if (session == null) {
    try {
      await auth.signInAnonymously();
    } catch (e) {
      debugPrint('signInAnonymously failed: $e — app still runs on seed data');
    }
  } else if (session.isExpired) {
    try {
      await auth.refreshSession();
    } catch (e) {
      debugPrint('refreshSession failed: $e — falling back to new anon signin');
      try {
        await auth.signOut();
        await auth.signInAnonymously();
      } catch (e) {
        debugPrint('anon re-signin failed: $e — app still runs on seed data');
      }
    }
  }

  runApp(const BeautyPersonaApp());
}

class BeautyPersonaApp extends StatefulWidget {
  const BeautyPersonaApp({super.key});

  @override
  State<BeautyPersonaApp> createState() => _BeautyPersonaAppState();
}

class _BeautyPersonaAppState extends State<BeautyPersonaApp> {
  late final ApiClient _api;
  late final ArchetypeRepository _archetypes;
  late final LookBundleRepository _lookBundles;
  late final ResultsStore _results;
  late final GenerationsStore _generations;
  late final ProfileStore _profile;
  late final SubscriptionManager _subscription;
  late final EntitlementStore _entitlement;
  late final Future<void> _bootstrap;

  @override
  void initState() {
    super.initState();
    _api = ApiClient(baseUrl: Env.apiBaseUrl);
    _archetypes = ArchetypeRepository(
      remote: RemoteArchetypeSource(api: _api),
    );
    _lookBundles = LookBundleRepository(
      remote: RemoteLookBundleSource(api: _api),
    );
    _results = ResultsStore(api: _api);
    _generations = GenerationsStore(api: _api);
    _profile = ProfileStore(api: _api);
    _subscription = SubscriptionManager();
    _entitlement = EntitlementStore(
      api: _api,
      subscription: _subscription,
    );

    _bootstrap = _boot();
  }

  Future<void> _boot() async {
    // 1. Local seeds load first — guarantees bundle(id) is non-null
    //    on both repos before any screen builds. (Sub-frame latency.)
    await Future.wait([
      _archetypes.loadSeed(),
      _lookBundles.loadSeed(),
    ]);

    // 2. Everything else best-effort, in parallel. Each future is
    //    individually try-catch-wrapped — a rejection from any one
    //    must NOT short-circuit Future.wait and skip step 3.
    //    (Profile-mode iOS-sim sandbox wipes have surfaced this:
    //    auth + cache reset together, and a single transient API
    //    failure used to silently leave the RECENT PRODUCTS strip
    //    blank for the rest of the session.)
    Future<void> safe(String label, Future<void> Function() op) async {
      try {
        await op();
      } catch (e, st) {
        debugPrint('boot/$label failed: $e\n$st');
      }
    }

    // 2026-05-03: configure RevenueCat with the Supabase user UUID
    // BEFORE the parallel block so subsequent /api/entitlement calls
    // can correlate to a properly-bound RC customer. Safe-no-op when
    // the API key isn't set (dev environments).
    final supaUserId =
        Supabase.instance.client.auth.currentSession?.user.id;
    if (supaUserId != null) {
      await safe(
        'subscription.configure',
        () => _subscription.configure(appUserId: supaUserId),
      );
    }

    await Future.wait([
      safe('archetypes.refresh', _archetypes.refresh),
      // 2026-05-03: wire daily-update template content path. Backend
      // /api/templates was already serving; client now overlays remote
      // on top of seed so newly DB-published templates reach users
      // without an IPA bump + Apple review. Best-effort: any failure
      // leaves the IPA-bundled seed authoritative.
      safe('lookBundles.refresh', _lookBundles.refresh),
      safe('results.load', _results.load),
      safe('profile.load', _profile.load),
      safe('generations.loadHistory', _generations.loadHistory),
      safe('generations.loadRecentRecommendations',
          _generations.loadRecentRecommendations),
      // 2026-05-03: pull initial entitlement state so paywall trigger
      // decisions are based on real backend data from the first
      // generate-button tap onwards.
      safe('entitlement.refresh', _entitlement.refresh),
    ]);

    // 3. Backstop Home's "RECENT PRODUCTS" strip. Layered fallback:
    //    cache → history-template → caller-provided template (today's
    //    look) → any products on server. Last tier guarantees a
    //    non-empty strip whenever the products table has any rows.
    //    Wrapped so a transient network failure here can't poison
    //    the rest of boot (step 4 still needs to run).
    await safe(
      'generations.ensureRecentRecommendations',
      () => _generations.ensureRecentRecommendations(
        fallbackTemplateId: _lookBundles.all.isNotEmpty
            ? _lookBundles.all.first.id
            : null,
      ),
    );

    // 4. If the user has no persisted quiz history (fresh install or
    //    backend unreachable), seed a few mock rows so Home — when
    //    eventually reached post-onboarding — has something to render.
    if (!_results.hasHistory) {
      _results.seedMocksIfEmpty();
    }
  }

  @override
  void dispose() {
    _entitlement.dispose();
    _subscription.dispose();
    _profile.dispose();
    _generations.dispose();
    _results.dispose();
    _lookBundles.dispose();
    _archetypes.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return ArchetypeScope(
      repository: _archetypes,
      child: LookBundleScope(
        repository: _lookBundles,
        child: SubscriptionScope(
          manager: _subscription,
          child: EntitlementScope(
            store: _entitlement,
            child: ProfileScope(
        store: _profile,
        child: ResultsScope(
          store: _results,
          child: GenerationsScope(
            store: _generations,
            child: MaterialApp(
              title: 'Apricot Glow',
              debugShowCheckedModeBanner: false,
              theme: buildBrandTheme(),
              builder: (context, child) => GenerationBanner(
                child: child ?? const SizedBox.shrink(),
              ),
              home: FutureBuilder<void>(
                future: _bootstrap,
                builder: (context, snapshot) {
                  if (snapshot.connectionState != ConnectionState.done) {
                    return const _BootSplash();
                  }
                  return const SplashScreen();
                },
              ),
            ),
          ),
        ),
      ),
          ), // EntitlementScope
        ),   // SubscriptionScope
      ),     // LookBundleScope
    );       // ArchetypeScope
  }
}

class _BootSplash extends StatelessWidget {
  const _BootSplash();

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: brand.bg1,
      body: const SizedBox.shrink(),
    );
  }
}
