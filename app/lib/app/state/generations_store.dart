import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/widgets.dart';
import 'package:http/http.dart' as http;
import 'package:path_provider/path_provider.dart';

import '../data/api_client.dart';
import '../models/generation_item.dart';
import '../models/generation_job.dart';
import '../models/product_recommendation.dart';
import '../services/app_review.dart';
import '../services/selfie_uploader.dart';

/// Owns the currently in-flight Gemini generation job so any screen can
/// observe it. Only one active job at a time — if a second start fires
/// while one is running, it replaces the current job (we don't queue).
///
/// Jobs live independently of the screen that started them — user can
/// pop FullLookScreen, browse elsewhere, and come back when Gemini is
/// done. GenerationsScope sits high in the tree so the in-flight state
/// persists across route transitions.
class GenerationsStore extends ChangeNotifier {
  GenerationsStore({
    required ApiClient api,
    this.onGenerationSuccess,
    this.onRefused,
  }) : _api = api;

  final ApiClient _api;

  /// Fires after every successful /api/generate (status flips to
  /// complete). Wired in main.dart to `EntitlementStore.refresh()`
  /// so the cached entitlement state — which drives every tap-site
  /// paywall gate (Gallery/Home/Profile) — reflects the just-
  /// incremented trial counter immediately, without waiting for the
  /// next screen to fire its own refresh. Without this hook, the
  /// last free generation succeeds but the cached state still says
  /// "1 remaining"; the user taps another template and gets a flicker
  /// of TryOnSelfie before the paywall surfaces.
  ///
  /// Failed jobs do NOT fire this — `record_generation` only runs on
  /// the backend after success, so cached state stays correct for
  /// failures.
  final void Function()? onGenerationSuccess;

  /// /api/generate refused a look for payment. Wired in main.dart to
  /// `EntitlementStore.recordRefusal()`, so every screen knows at once.
  final void Function(Map<String, dynamic> detail)? onRefused;

  GenerationJob? _current;

  GenerationJob? get current => _current;
  bool get isBusy => _current?.isInFlight ?? false;

  /// Wardrobe's view of `_current` — surfaces an in-flight job as a
  /// placeholder tile in the grid so the user sees "your new look is
  /// coming" while Gemini bakes, instead of staring at the same N
  /// thumbnails until the success capsule fires.
  ///
  /// Lifecycle covered:
  ///   - uploading / generating → return the job (placeholder visible)
  ///   - complete BUT not yet in `_history` → return the job
  ///     (loadHistory races the status flip; this prevents a
  ///     one-frame gap where the placeholder vanishes before the real
  ///     thumbnail appears)
  ///   - complete AND in `_history` → return null (real cell takes
  ///     over)
  ///   - failed / null → return null (banner already tells the user)
  GenerationJob? get pendingJob {
    final j = _current;
    if (j == null) return null;
    if (j.status == GenerationStatus.uploading ||
        j.status == GenerationStatus.generating) {
      return j;
    }
    if (j.status == GenerationStatus.complete && j.generationId != null) {
      final inHistory = _history.any((g) => g.id == j.generationId);
      if (!inHistory) return j;
    }
    return null;
  }

  /// Local-file cache of the most recently completed generation's
  /// product picks. Persisted across app launches so Home's "RECENT
  /// PRODUCTS" strip survives cold-start until the next try-on
  /// overwrites it. Hydrated by [loadRecentRecommendations] at boot,
  /// rewritten by `startGeneration*` on each successful run.
  List<ProductRecommendation> _recentRecommendations = const [];

  /// Product picks from the most recently completed generation. Falls
  /// back to the locally cached list from a prior session when no
  /// in-flight job has completed yet, so Home's "RECENT PRODUCTS"
  /// strip persists across cold starts until the next generation
  /// replaces it.
  List<ProductRecommendation> get latestRecommendations {
    final job = _current;
    if (job != null && job.isComplete && job.recommendations.isNotEmpty) {
      return job.recommendations;
    }
    return _recentRecommendations;
  }

  static const _recentCacheFile = 'recent_recommendations.json';

  Future<File> _recentCachePath() async {
    final dir = await getApplicationDocumentsDirectory();
    return File('${dir.path}/$_recentCacheFile');
  }

  /// Drop entries that are unrenderable (no image_url) — those are
  /// `templates.picks` mock-data leakage from `/api/generate` (the
  /// curated picks in `look_bundles.json` only carry name/brand and
  /// were authored before the Sephora products table was synced).
  /// Surfacing them yields blank-white-tile cards, which is worse
  /// than an empty section that lets the fallback chain re-fetch.
  static List<ProductRecommendation> _filterRenderable(
    List<ProductRecommendation> recs,
  ) {
    return recs
        .where((r) => r.imageUrl != null && r.imageUrl!.isNotEmpty)
        .toList();
  }

  /// Read the cached recommendations from disk into memory. Called
  /// once at boot. Failures are swallowed — the strip just stays
  /// hidden until the next successful generation.
  ///
  /// Also drops cached entries with null/empty `image_url` and, if
  /// nothing renderable survives the filter, deletes the corrupt
  /// cache file so the boot fallback chain can refresh from server.
  Future<void> loadRecentRecommendations() async {
    try {
      final f = await _recentCachePath();
      if (!await f.exists()) {
        debugPrint('recentRecs cache miss at ${f.path}');
        return;
      }
      final raw = await f.readAsString();
      if (raw.isEmpty) {
        debugPrint('recentRecs cache empty at ${f.path}');
        return;
      }
      final list = (jsonDecode(raw) as List).cast<Map<String, dynamic>>();
      final parsed = list.map(ProductRecommendation.fromJson).toList();
      final renderable = _filterRenderable(parsed);
      if (renderable.isEmpty) {
        debugPrint(
          'recentRecs cache had ${parsed.length} entries but '
          'none have image_url — purging corrupt cache at ${f.path}',
        );
        try {
          await f.delete();
        } catch (e) {
          debugPrint('cache file delete failed: $e');
        }
        return;
      }
      if (renderable.length != parsed.length) {
        debugPrint(
          'recentRecs filtered ${parsed.length - renderable.length} '
          'unrenderable entries from cache (kept ${renderable.length})',
        );
      }
      _recentRecommendations = renderable;
      debugPrint(
        'recentRecs loaded ${_recentRecommendations.length} from ${f.path}',
      );
      notifyListeners();
    } catch (e) {
      debugPrint('loadRecentRecommendations failed: $e');
    }
  }

  /// Atomic write: stage to a sibling `.tmp` then rename. iOS / macOS
  /// guarantee the rename is atomic, so a crash or hot-restart mid-
  /// write leaves either the old file or the new file — never a
  /// half-written one. Awaited by callers so the file is on disk
  /// before the generation flow returns control to the UI.
  Future<void> _persistRecentRecommendations(
    List<ProductRecommendation> recs,
  ) async {
    try {
      final f = await _recentCachePath();
      final tmp = File('${f.path}.tmp');
      await tmp.writeAsString(
        jsonEncode(recs.map((r) => r.toJson()).toList()),
        flush: true,
      );
      await tmp.rename(f.path);
      debugPrint('recentRecs persisted ${recs.length} to ${f.path}');
    } catch (e) {
      debugPrint('persistRecentRecommendations failed: $e');
    }
  }

  /// Fetch real Sephora-synced products for a template (browse mode —
  /// FullLookScreen entered without a generation, e.g. Today's Edit
  /// "See in full" or Gallery preview). Returns empty on network /
  /// auth failure so the caller can fall back to the local
  /// `LookBundle.picks` mock cards.
  final Map<String, List<ProductRecommendation>> _productsByTemplate = {};
  final Map<String, Future<List<ProductRecommendation>>> _productFetches = {};

  Future<List<ProductRecommendation>> fetchProductsForTemplate(
    String templateId,
  ) async {
    final cached = _productsByTemplate[templateId];
    if (cached != null) return cached;
    final inFlight = _productFetches[templateId];
    if (inFlight != null) return inFlight;

    final future = _fetchProductsForTemplateUncached(templateId);
    _productFetches[templateId] = future;
    final products = await future;
    _productFetches.remove(templateId);
    if (products.isNotEmpty) {
      _productsByTemplate[templateId] = products;
      notifyListeners();
    }
    return products;
  }

  void prefetchProductsForTemplate(String templateId) {
    if (templateId.isEmpty || _productsByTemplate.containsKey(templateId)) {
      return;
    }
    unawaited(fetchProductsForTemplate(templateId));
  }

  Future<List<ProductRecommendation>> _fetchProductsForTemplateUncached(
    String templateId,
  ) async {
    try {
      final list = await _api.getProductsForTemplate(templateId);
      return _filterRenderable(
        list.map(ProductRecommendation.fromJson).toList(),
      );
    } catch (e) {
      debugPrint('fetchProductsForTemplate($templateId) failed: $e');
      return const [];
    }
  }

  Future<List<ProductRecommendation>> _fetchAnyProducts({int limit = 6}) async {
    try {
      final list = await _api.getAnyProducts();
      final parsed = list.map(ProductRecommendation.fromJson).toList();
      return _filterRenderable(parsed).take(limit).toList();
    } catch (e) {
      debugPrint('_fetchAnyProducts failed: $e');
      return const [];
    }
  }

  /// Backstop the "RECENT PRODUCTS" strip when the local cache is
  /// empty (fresh install, sandbox wipe — common when toggling between
  /// `flutter run` debug and `flutter run --profile` on iOS sim, since
  /// each install gets a fresh container UUID and the previous
  /// Documents dir is orphaned).
  ///
  /// Layered fallback — picks the first tier that returns rows:
  ///
  ///   1. **history.first.templateId** — truest "recent" (last
  ///      generation the user actually performed).
  ///   2. **[fallbackTemplateId]** — caller-provided (typically the
  ///      first look bundle, so brand-new users see real products).
  ///   3. **any-products** — `/api/products` with no filter, pulls
  ///      whatever rows exist server-side. Last-resort guarantee that
  ///      the strip never goes blank as long as the products table
  ///      has any rows.
  ///
  /// Each tier independently logged so failures are diagnosable.
  /// Result is persisted at every tier — same alpha-equivalent UX
  /// regardless of which tier hydrated; next real generation
  /// overwrites everything.
  Future<void> ensureRecentRecommendations({String? fallbackTemplateId}) async {
    if (_recentRecommendations.isNotEmpty) {
      debugPrint(
        'recentRecs already in memory '
        '(${_recentRecommendations.length}) — skipping ensure',
      );
      return;
    }

    // Tier 1 — history-based. `templateId` is nullable on
    // GenerationItem (legacy archetype-only rows can lack it), so
    // we walk the history until we find the first row that has one.
    final firstWithTemplate = _history
        .where((g) => g.templateId != null && g.templateId!.isNotEmpty)
        .firstOrNull;
    if (firstWithTemplate != null) {
      final tid = firstWithTemplate.templateId!;
      final products = await fetchProductsForTemplate(tid);
      if (products.isNotEmpty) {
        _recentRecommendations = products;
        await _persistRecentRecommendations(products);
        debugPrint(
          'recentRecs T1/history hydrated from $tid: '
          '${products.length} products',
        );
        notifyListeners();
        return;
      }
      debugPrint('recentRecs T1/history miss for $tid — falling through');
    }

    // Tier 2 — caller-provided fallback (e.g. today's look).
    if (fallbackTemplateId != null) {
      final products = await fetchProductsForTemplate(fallbackTemplateId);
      if (products.isNotEmpty) {
        _recentRecommendations = products;
        await _persistRecentRecommendations(products);
        debugPrint(
          'recentRecs T2/fallback hydrated from '
          '$fallbackTemplateId: ${products.length} products',
        );
        notifyListeners();
        return;
      }
      debugPrint(
        'recentRecs T2/fallback miss for $fallbackTemplateId '
        '— falling through',
      );
    }

    // Tier 3 — any products on the server.
    final any = await _fetchAnyProducts(limit: 6);
    if (any.isNotEmpty) {
      _recentRecommendations = any;
      await _persistRecentRecommendations(any);
      debugPrint(
        'recentRecs T3/any-products backstop hydrated: '
        '${any.length} products',
      );
      notifyListeners();
      return;
    }

    debugPrint(
      'recentRecs hydration FAILED at all tiers '
      '(history=${_history.length}, fallback=$fallbackTemplateId)',
    );
  }

  /// Persistent history of past generations for this user, mirrored
  /// from `GET /api/generations`. Empty until [loadHistory] runs;
  /// after that, freshly-completed jobs auto-prepend via the live
  /// flow (see end of `startGeneration` / `startGenerationFromPath`).
  final List<GenerationItem> _history = [];
  List<GenerationItem> get history => List.unmodifiable(_history);
  bool _historyLoaded = false;
  bool get historyLoaded => _historyLoaded;
  static const _historyCacheFile = 'generation_history.json';

  Future<File> _historyCachePath() async {
    final dir = await getApplicationDocumentsDirectory();
    return File('${dir.path}/$_historyCacheFile');
  }

  /// Deletes the on-disk JSON caches this store writes — the generation
  /// history and recent-recommendations files, plus any orphaned `.tmp`
  /// siblings from an interrupted atomic write.
  ///
  /// Static so the account-deletion flow can call it without a store
  /// instance (see [ProfileStore.deleteAccount]). Best-effort: a
  /// missing file is not an error.
  static Future<void> clearLocalCacheFiles() async {
    final dir = await getApplicationDocumentsDirectory();
    for (final name in const [_historyCacheFile, _recentCacheFile]) {
      for (final path in ['${dir.path}/$name', '${dir.path}/$name.tmp']) {
        try {
          final f = File(path);
          if (await f.exists()) await f.delete();
        } catch (e) {
          debugPrint('clearLocalCacheFiles: $path — $e');
        }
      }
    }
  }

  /// Hydrate Wardrobe from the last successful `/api/generations`
  /// response before the network refresh finishes. Signed image URLs
  /// are 24h TTL on the backend, so same-day relaunches can paint the
  /// grid immediately; stale URLs self-heal via the existing image
  /// error retry path that calls [loadHistory].
  Future<void> loadCachedHistory() async {
    try {
      final f = await _historyCachePath();
      if (!await f.exists()) return;
      final raw = await f.readAsString();
      if (raw.isEmpty) return;
      final list = (jsonDecode(raw) as List).cast<Map<String, dynamic>>();
      _history
        ..clear()
        ..addAll(list.map(GenerationItem.fromJson));
      _historyLoaded = true;
      notifyListeners();
      debugPrint('history cache loaded ${_history.length} from ${f.path}');
    } catch (e) {
      debugPrint('loadCachedHistory failed: $e');
    }
  }

  Future<void> _persistHistoryCache() async {
    try {
      final f = await _historyCachePath();
      final tmp = File('${f.path}.tmp');
      await tmp.writeAsString(
        jsonEncode(_history.map((g) => g.toJson()).toList()),
        flush: true,
      );
      await tmp.rename(f.path);
    } catch (e) {
      debugPrint('persistHistoryCache failed: $e');
    }
  }

  /// Store-boundary backstop against a double charge: a re-tap or
  /// cross-screen re-entry for the SAME template while a job is already
  /// running would fire a second /api/generate = a second credit/trial
  /// charge. The backend cannot tell, because every tap makes its own
  /// client_request_id. Per-screen UI booleans are the first line; this
  /// makes the store self-protecting regardless.
  bool _isDuplicateInFlight(String templateId) {
    final job = _current;
    if (job != null && job.isInFlight && job.templateId == templateId) {
      debugPrint(
        '[Generations] in-flight guard: $templateId already generating — '
        'ignoring duplicate start',
      );
      return true;
    }
    return false;
  }

  /// Idempotency key for /api/generate, one for each job. A resend by the
  /// network and a second try by the user both send the job's own key, and
  /// the server makes one look for it. Scoped per user by the backend's
  /// unique index.
  String _newClientRequestId(String templateId) =>
      '$templateId-${DateTime.now().microsecondsSinceEpoch}';

  /// Reuse-existing-selfie path: the user's stored upload path is fed
  /// straight to `/api/generate`, no fresh upload step. Used by the
  /// "Use my saved selfie" affordance on the Gallery try-on screen
  /// and by the post-quiz Result CTA.
  Future<void> startGenerationFromPath({
    required String templateId,
    String? archetypeId,
    required String userImagePath,
    String? clientRequestId,
  }) async {
    if (_isDuplicateInFlight(templateId)) return;
    prefetchProductsForTemplate(templateId);
    final job = GenerationJob(
      templateId: templateId,
      archetypeId: archetypeId,
      clientRequestId: clientRequestId ?? _newClientRequestId(templateId),
      startedAt: DateTime.now(),
      status: GenerationStatus.generating,
      storagePath: userImagePath,
    );
    _current = job;
    notifyListeners();

    try {
      final body = await _api.postJson(
        '/api/generate',
        body: {
          'user_image_path': userImagePath,
          'template_id': templateId,
          if (archetypeId != null) 'archetype_id': archetypeId,
          'client_request_id': job.clientRequestId,
        },
      );
      job.signedUrl = body['signed_url'] as String?;
      job.generationId = body['generation_id'] as String?;
      job.isFavorite = body['is_favorite'] as bool? ?? false;
      job.recommendations = _filterRenderable(
        (body['recommendations'] as List? ?? const [])
            .cast<Map<String, dynamic>>()
            .map(ProductRecommendation.fromJson)
            .toList(),
      );
      job.status = GenerationStatus.complete;
      if (job.recommendations.isNotEmpty) {
        _recentRecommendations = job.recommendations;
        await _persistRecentRecommendations(job.recommendations);
      }
      notifyListeners();
      // Refresh entitlement so the cached trial-counter that drives
      // tap-site paywall gates (Gallery/Home/Profile) reflects the
      // just-incremented backend state.
      onGenerationSuccess?.call();
      // Fire-and-forget refresh so the new row shows up in Wardrobe
      // without waiting for the next app boot.
      unawaited(loadHistory());
      _scheduleCompleteAutoDismiss(job);
    } catch (e, st) {
      debugPrint('🔥 generation failed: $e');
      debugPrint('$st');
      job.status = GenerationStatus.failed;
      // DEV-ONLY: raw exception text for diagnostics. NEVER bind this to a
      // user-facing Text — it's an untranslated stack-y string. The UI
      // shows generic failure copy; PaywallScreen routing keys off
      // `paywallReason` set just below.
      job.errorMessage = e.toString();
      _annotatePaywallReason(job, e);
      notifyListeners();
    }
  }

  /// Try a failed job again with the same photo and the same request id.
  /// The phone may have stopped waiting while the server went on and made
  /// the look. Then the server returns that one, and charges nothing.
  Future<void> retry(GenerationJob failed) => startGenerationFromPath(
        templateId: failed.templateId,
        archetypeId: failed.archetypeId,
        userImagePath: failed.storagePath!,
        clientRequestId: failed.clientRequestId,
      );

  /// Auto-dismiss the "Your look is ready" capsule after 3 seconds.
  /// The user shouldn't have to manually tap the close X each time —
  /// completion is a momentary event, not a persistent state.
  ///
  /// Identity check on `startedAt`: if a new generation kicked off
  /// during the 3-second window, `_current` will be that new job
  /// (with a different `startedAt`) and the dismiss is skipped so we
  /// don't accidentally cancel the new job's banner. `dismiss()` is
  /// also internally idempotent — it only nulls `_current` when the
  /// job is not in-flight.
  void _scheduleCompleteAutoDismiss(GenerationJob job) {
    final completedAt = job.startedAt;
    Timer(const Duration(seconds: 3), () {
      if (_current?.startedAt == completedAt &&
          _current?.status == GenerationStatus.complete) {
        dismiss();
      }
    });
  }

  /// Fresh-capture path: takes a selfie File from the picker, uploads
  /// it to user_uploads, then fires `/api/generate`. Used by the
  /// onboarding selfie screen ("first selfie ever") and the Gallery
  /// try-on's "Take a new photo" affordance.
  Future<void> startGeneration({
    required String templateId,
    String? archetypeId,
    required File selfie,
  }) async {
    if (_isDuplicateInFlight(templateId)) return;
    prefetchProductsForTemplate(templateId);
    final job = GenerationJob(
      templateId: templateId,
      archetypeId: archetypeId,
      clientRequestId: _newClientRequestId(templateId),
      startedAt: DateTime.now(),
      // The on-device file is known immediately — bind it so the
      // Compare "BEFORE" photo shows the selfie being generated right
      // now, even before the upload fills storagePath. Without this the
      // BEFORE falls back to the onboarding selfie during the upload
      // window (the 2026-06-06 "before shows look-one's selfie" bug).
      localImagePath: selfie.path,
    );
    _current = job;
    notifyListeners();

    try {
      final path = await uploadSelfieToSupabase(selfie);
      job.storagePath = path;
      job.status = GenerationStatus.generating;
      notifyListeners();

      final body = await _api.postJson(
        '/api/generate',
        body: {
          'user_image_path': path,
          'template_id': templateId,
          if (archetypeId != null) 'archetype_id': archetypeId,
          'client_request_id': job.clientRequestId,
        },
      );
      job.signedUrl = body['signed_url'] as String?;
      job.generationId = body['generation_id'] as String?;
      job.isFavorite = body['is_favorite'] as bool? ?? false;
      job.recommendations = _filterRenderable(
        (body['recommendations'] as List? ?? const [])
            .cast<Map<String, dynamic>>()
            .map(ProductRecommendation.fromJson)
            .toList(),
      );
      job.status = GenerationStatus.complete;
      if (job.recommendations.isNotEmpty) {
        _recentRecommendations = job.recommendations;
        await _persistRecentRecommendations(job.recommendations);
      }
      notifyListeners();
      // Refresh entitlement so the cached trial-counter that drives
      // tap-site paywall gates (Gallery/Home/Profile) reflects the
      // just-incremented backend state.
      onGenerationSuccess?.call();
      // Fire-and-forget refresh so the new row shows up in Wardrobe
      // without waiting for the next app boot.
      unawaited(loadHistory());
      _scheduleCompleteAutoDismiss(job);
    } catch (e, st) {
      debugPrint('🔥 generation failed at status=${job.status.name}: $e');
      debugPrint('$st');
      job.status = GenerationStatus.failed;
      // DEV-ONLY: raw exception text for diagnostics. NEVER bind this to a
      // user-facing Text — it's an untranslated stack-y string. The UI
      // shows generic failure copy; PaywallScreen routing keys off
      // `paywallReason` set just below.
      job.errorMessage = e.toString();
      _annotatePaywallReason(job, e);
      notifyListeners();
    }
  }

  /// If the failure was a 402 from /api/generate (entitlement gate
  /// fired backend-side), pull the typed reason out of the JSON body
  /// and stash it on the job so observers (FullLookScreen) can route
  /// to PaywallScreen instead of the generic error UI.
  ///
  /// Defensive: any parse failure leaves paywallReason null, the
  /// generic error path takes over. We never want a malformed 402
  /// to swallow a real generation error and send the user to the
  /// paywall by mistake.
  void _annotatePaywallReason(GenerationJob job, Object error) {
    if (error is! ApiException) return;
    if (error.statusCode != 402) return;
    try {
      final decoded = jsonDecode(error.body);
      if (decoded is Map<String, dynamic>) {
        // FastAPI HTTPException wraps the detail under `detail`.
        final detail = decoded['detail'];
        if (detail is Map<String, dynamic> && detail['reason'] is String) {
          job.paywallReason = detail['reason'] as String;
          onRefused?.call(detail);
        }
      }
    } catch (_) {
      // Body wasn't JSON or didn't have the expected shape — leave
      // paywallReason null and let the generic error path render.
    }
  }

  /// Toggle the current job's favourite flag. Optimistic UI: flip
  /// in-memory immediately so the bookmark chip fills/unfills
  /// instantly, then send `POST /api/generations/{id}/favorite`.
  /// Server is the source of truth; if the response disagrees we
  /// adopt the server value. On network failure we revert.
  Future<void> toggleFavorite() async {
    final job = _current;
    if (job == null || job.generationId == null) return;
    final original = job.isFavorite;
    job.isFavorite = !original;
    _syncFavoriteToHistory(job.generationId!, job.isFavorite);
    notifyListeners();
    // A "like" is an explicit moment of delight — the cue to ask for an
    // App Store review (StoreKit decides if/when to actually show it).
    // Only on favoriting, never on un-favoriting.
    if (!original) unawaited(AppReview.onFavorite());
    try {
      final body = await _api.postJson(
        '/api/generations/${job.generationId}/favorite',
      );
      final actual = body['is_favorite'] as bool? ?? !original;
      if (job.isFavorite != actual) {
        job.isFavorite = actual;
        _syncFavoriteToHistory(job.generationId!, actual);
        notifyListeners();
      }
    } catch (e) {
      debugPrint('toggleFavorite failed: $e — reverting');
      job.isFavorite = original;
      _syncFavoriteToHistory(job.generationId!, original);
      notifyListeners();
      rethrow;
    }
  }

  /// In-flight guard so multiple thumb errorBuilders firing
  /// simultaneously (each calling `loadHistory()` to refresh expired
  /// signed URLs) coalesce into one API request, not a flood. Cleared
  /// in the finally below.
  bool _historyLoading = false;

  /// Set when [loadHistory] aborts on a transient network failure. Lets
  /// the UI tell "genuinely no creations yet" (loaded + clear) apart from
  /// "couldn't reach the server" (a retry can re-fetch). Cleared on the
  /// next successful fetch. Without this, a network blip on a returning
  /// user with a full wardrobe flips to the populated-but-empty state and
  /// renders "no creations yet" over real history.
  bool _historyLoadError = false;
  bool get historyLoadError => _historyLoadError;

  /// True only when a fetch genuinely succeeded with zero rows — i.e.
  /// safe to present the empty state. A transient network failure does
  /// NOT count, so callers don't paint "no creations yet" on a blip.
  bool get historyIsEmpty =>
      _historyLoaded && !_historyLoadError && _history.isEmpty;

  /// Pull the user's full generation history from the backend. Replaces
  /// any previous in-memory list. Idempotent; safe to call repeatedly
  /// (e.g. on Profile pull-to-refresh, or thumb errorBuilder retry).
  /// Transient network failures are logged + swallowed but flagged via
  /// [_historyLoadError] so the UI keeps any prior data instead of
  /// flipping to the loaded-empty state; a genuine empty success still
  /// shows empty.
  Future<void> loadHistory() async {
    if (_historyLoading) return;
    _historyLoading = true;
    try {
      final body = await _api.getJson('/api/generations');
      // ApiClient wraps top-level lists under `_list`.
      final list =
          (body['_list'] as List?)?.cast<Map<String, dynamic>>() ?? const [];
      _history
        ..clear()
        ..addAll(list.map(GenerationItem.fromJson));
      _historyLoaded = true;
      _historyLoadError = false;
      notifyListeners();
      unawaited(_persistHistoryCache());
    } on TimeoutException catch (e) {
      // Transient — keep prior data, don't present loaded-empty state.
      debugPrint('history GET timed out: $e — keeping prior data');
      _historyLoadError = true;
      notifyListeners();
    } on SocketException catch (e) {
      // Transient — keep prior data, don't present loaded-empty state.
      debugPrint('history GET socket error: $e — keeping prior data');
      _historyLoadError = true;
      notifyListeners();
    } on http.ClientException catch (e) {
      // Transient — keep prior data, don't present loaded-empty state.
      debugPrint('history GET client error: $e — keeping prior data');
      _historyLoadError = true;
      notifyListeners();
    } catch (e) {
      // Non-transient (auth/RLS/4xx/parse) — a definitive answer from
      // the backend, so mark loaded; if `_history` is empty the empty
      // state is correct here.
      debugPrint('history GET failed: $e');
      _historyLoaded = true;
      _historyLoadError = false;
      notifyListeners();
    } finally {
      _historyLoading = false;
    }
  }

  /// After [loadHistory] runs, if the live `_current` job has a
  /// `generationId` matching a row in [_history], rebind the live
  /// job's `signedUrl` to the freshly-minted history URL. Used by
  /// FullLookScreen's hero-photo errorBuilder to recover from a
  /// stale / negative-cached signedUrl on the in-flight job — same
  /// playbook as the avatar / thumb retry hooks elsewhere, but for
  /// the live-job path which doesn't go through `_history` for its
  /// rendering URL.
  void refreshCurrentSignedUrlFromHistory() {
    final job = _current;
    if (job == null || job.generationId == null) return;
    final i = _history.indexWhere((h) => h.id == job.generationId);
    if (i < 0) return;
    final freshUrl = _history[i].imageUrl;
    if (freshUrl == job.signedUrl) return;
    job.signedUrl = freshUrl;
    notifyListeners();
  }

  /// Toggle a historical generation's favourite flag (Profile / Gallery
  /// thumbnails, where there's no live `_current` to lean on). Optimistic
  /// + revert-on-failure, same shape as the live `toggleFavorite`.
  Future<void> toggleHistoryFavorite(String generationId) async {
    final i = _history.indexWhere((g) => g.id == generationId);
    if (i < 0) return;
    final original = _history[i];
    _history[i] = GenerationItem(
      id: original.id,
      imageUrl: original.imageUrl,
      originalImageUrl: original.originalImageUrl,
      createdAt: original.createdAt,
      templateId: original.templateId,
      archetypeId: original.archetypeId,
      thumbPreview: original.thumbPreview,
      isFavorite: !original.isFavorite,
    );
    // Mirror onto the live `_current` job if it points at this row.
    if (_current?.generationId == generationId) {
      _current!.isFavorite = !original.isFavorite;
    }
    notifyListeners();
    unawaited(_persistHistoryCache());
    // Same review cue as the live `toggleFavorite` — only on favoriting.
    if (!original.isFavorite) unawaited(AppReview.onFavorite());
    try {
      final body = await _api.postJson(
        '/api/generations/$generationId/favorite',
      );
      final actual = body['is_favorite'] as bool? ?? !original.isFavorite;
      if (_history[i].isFavorite != actual) {
        _history[i] = GenerationItem(
          id: original.id,
          imageUrl: original.imageUrl,
          originalImageUrl: original.originalImageUrl,
          createdAt: original.createdAt,
          templateId: original.templateId,
          archetypeId: original.archetypeId,
          thumbPreview: original.thumbPreview,
          isFavorite: actual,
        );
        if (_current?.generationId == generationId) {
          _current!.isFavorite = actual;
        }
        notifyListeners();
        unawaited(_persistHistoryCache());
      }
    } catch (e) {
      debugPrint('toggleHistoryFavorite failed: $e — reverting');
      _history[i] = original;
      if (_current?.generationId == generationId) {
        _current!.isFavorite = original.isFavorite;
      }
      notifyListeners();
      unawaited(_persistHistoryCache());
      rethrow;
    }
  }

  /// Delete a past generation. The backend hides it (a soft delete) and
  /// keeps the row and the image until the account is deleted; we
  /// optimistically drop it from the history list locally and revert
  /// on failure.
  Future<void> deleteGeneration(String generationId) async {
    final i = _history.indexWhere((g) => g.id == generationId);
    if (i < 0) return;
    final removed = _history.removeAt(i);
    if (_current?.generationId == generationId) _current = null;
    notifyListeners();
    unawaited(_persistHistoryCache());
    try {
      await _api.deleteJson('/api/generations/$generationId');
    } catch (e) {
      debugPrint('deleteGeneration failed: $e — restoring');
      _history.insert(i, removed);
      notifyListeners();
      unawaited(_persistHistoryCache());
      rethrow;
    }
  }

  void _syncFavoriteToHistory(String generationId, bool value) {
    final i = _history.indexWhere((g) => g.id == generationId);
    if (i < 0) return;
    final h = _history[i];
    if (h.isFavorite == value) return;
    _history[i] = GenerationItem(
      id: h.id,
      imageUrl: h.imageUrl,
      originalImageUrl: h.originalImageUrl,
      createdAt: h.createdAt,
      templateId: h.templateId,
      archetypeId: h.archetypeId,
      thumbPreview: h.thumbPreview,
      isFavorite: value,
    );
    unawaited(_persistHistoryCache());
  }

  /// Acknowledge the finished (or failed) job's success/failure
  /// capsule. Sets `bannerDismissed=true` on the job so the global
  /// top capsule hides — but **does NOT null out `_current`**.
  /// FullLookScreen reads `_current` to render the hero photo from
  /// `signedUrl`; nulling it here would make FullLook fall back to
  /// the template model image (caught 2026-05-14 when the
  /// post-complete 3-second auto-dismiss timer first shipped).
  ///
  /// `_current` is replaced (not nulled) when the next generation
  /// starts. If no next generation ever starts, the completed job
  /// stays in memory — harmless, it's a tiny dict; and FullLook's
  /// `isThisLook` guard (`job.templateId == widget.look.id`) prevents
  /// it from polluting other looks' hero rendering.
  void dismiss() {
    final job = _current;
    if (job != null && !job.isInFlight && !job.bannerDismissed) {
      job.bannerDismissed = true;
      notifyListeners();
    }
  }
}

class GenerationsScope extends InheritedNotifier<GenerationsStore> {
  const GenerationsScope({
    super.key,
    required GenerationsStore store,
    required super.child,
  }) : super(notifier: store);

  static GenerationsStore of(BuildContext context) {
    final scope = context
        .dependOnInheritedWidgetOfExactType<GenerationsScope>();
    assert(scope != null, 'GenerationsScope missing above this context');
    return scope!.notifier!;
  }
}
