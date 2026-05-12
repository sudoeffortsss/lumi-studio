import 'dart:async';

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
  SystemChrome.setSystemUIOverlayStyle(
    const SystemUiOverlayStyle(
      statusBarColor: Colors.transparent,
      statusBarIconBrightness: Brightness.dark,
      statusBarBrightness: Brightness.light,
    ),
  );

  await Supabase.initialize(url: Env.supabaseUrl, anonKey: Env.supabaseAnonKey);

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
    _archetypes = ArchetypeRepository(remote: RemoteArchetypeSource(api: _api));
    _lookBundles = LookBundleRepository(
      remote: RemoteLookBundleSource(api: _api),
    );
    _results = ResultsStore(api: _api);
    _profile = ProfileStore(api: _api);
    _subscription = SubscriptionManager();
    _entitlement = EntitlementStore(api: _api, subscription: _subscription);
    // After a successful generation the backend bumps trial_generations_used;
    // refresh the entitlement cache so the next tap-site gate sees accurate
    // remaining-count without waiting for another screen-entry refresh.
    _generations = GenerationsStore(
      api: _api,
      onGenerationSuccess: _entitlement.refresh,
    );

    _bootstrap = _boot();
  }

  Future<void> _boot() async {
    // 1. Local seeds load first — guarantees bundle(id) is non-null
    //    on both repos before any screen builds. (Sub-frame latency.)
    await Future.wait([_archetypes.loadSeed(), _lookBundles.loadSeed()]);
    await _safeBoot(
      'generations.loadCachedHistory',
      _generations.loadCachedHistory,
    );

    // Eagerly warm the disk image cache for the 10 template PNGs.
    // Onboarding never displays a template image, so this runs
    // concurrently with name → quiz → persona → selfie and is reliably
    // done well before MainShell shows Today's Edit. Fire-and-forget;
    // CachedNetworkImage on the render path will retry per-URL on first
    // display if any prefetch happens to fail.
    unawaited(
      _safeBoot('lookBundles.prefetchImages', _lookBundles.prefetchImages),
    );

    // Profile is the only remote read that still gates first paint:
    // SplashScreen needs it to avoid sending returning users back to
    // onboarding. Everything else refreshes in the background so
    // Cloud Run / Supabase latency cannot hold the whole app hostage.
    final profileLoad = _safeBoot('profile.load', _profile.load);
    unawaited(_refreshContentAfterLaunch());
    await profileLoad;
  }

  Future<void> _safeBoot(String label, Future<void> Function() op) async {
    try {
      await op();
    } catch (e, st) {
      debugPrint('boot/$label failed: $e\n$st');
    }
  }

  Future<void> _refreshContentAfterLaunch() async {
    // 2026-05-03: configure RevenueCat with the Supabase user UUID
    // before entitlement refresh so backend and client agree on the
    // same customer id. Safe-no-op when keys are absent in dev.
    final supaUserId = Supabase.instance.client.auth.currentSession?.user.id;
    if (supaUserId != null) {
      await _safeBoot(
        'subscription.configure',
        () => _subscription.configure(appUserId: supaUserId),
      );
    }

    await Future.wait([
      _safeBoot('archetypes.refresh', _archetypes.refresh),
      // Remote templates overlay the IPA seed. Best-effort: local
      // seed remains visible while the network copy catches up.
      // Re-prefetch after refresh so any DB-only URLs added since the
      // last cold start (e.g. a publish_template.py run) land in the
      // disk cache too. Idempotent — already-cached URLs no-op.
      _safeBoot('lookBundles.refresh', () async {
        await _lookBundles.refresh();
        unawaited(_lookBundles.prefetchImages());
      }),
      _safeBoot('results.load', _results.load),
      _safeBoot('generations.loadHistory', _generations.loadHistory),
      _safeBoot(
        'generations.loadRecentRecommendations',
        _generations.loadRecentRecommendations,
      ),
      _safeBoot('entitlement.refresh', _entitlement.refresh),
    ]);

    // Backstop Home's "RECENT PRODUCTS" strip. This can involve
    // products endpoints, so it must not block first paint.
    await _safeBoot(
      'generations.ensureRecentRecommendations',
      () => _generations.ensureRecentRecommendations(
        fallbackTemplateId: _lookBundles.all.isNotEmpty
            ? _lookBundles.all.first.id
            : null,
      ),
    );

    // If the user has no persisted quiz history (fresh install or
    // backend unreachable), seed a few mock rows so Home has a stable
    // identity panel after the background history load settles.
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
        ), // SubscriptionScope
      ), // LookBundleScope
    ); // ArchetypeScope
  }
}

class _BootSplash extends StatelessWidget {
  const _BootSplash();

  @override
  Widget build(BuildContext context) {
    return Scaffold(backgroundColor: brand.bg1, body: const SizedBox.shrink());
  }
}
