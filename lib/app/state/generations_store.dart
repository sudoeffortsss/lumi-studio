import 'dart:async';
import 'dart:io';

import 'package:flutter/widgets.dart';

import '../data/api_client.dart';
import '../models/generation_item.dart';
import '../models/generation_job.dart';
import '../models/product_recommendation.dart';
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
  GenerationsStore({required ApiClient api}) : _api = api;

  final ApiClient _api;
  GenerationJob? _current;

  GenerationJob? get current => _current;
  bool get isBusy => _current?.isInFlight ?? false;

  /// Product picks from the most recently completed generation.
  /// Empty when no job has completed in this app session (e.g. fresh
  /// launch before the first try-on). Home reads this to render the
  /// "MADE FOR YOUR LOOK" product strip.
  List<ProductRecommendation> get latestRecommendations {
    final job = _current;
    if (job != null && job.isComplete && job.recommendations.isNotEmpty) {
      return job.recommendations;
    }
    return const [];
  }

  /// Fetch real Sephora-synced products for a template (browse mode —
  /// FullLookScreen entered without a generation, e.g. Today's Edit
  /// "See in full" or Gallery preview). Returns empty on network /
  /// auth failure so the caller can fall back to the local
  /// `LookBundle.picks` mock cards.
  Future<List<ProductRecommendation>> fetchProductsForTemplate(
      String templateId) async {
    try {
      final list = await _api.getProductsForTemplate(templateId);
      return list.map(ProductRecommendation.fromJson).toList();
    } catch (e) {
      debugPrint('fetchProductsForTemplate($templateId) failed: $e');
      return const [];
    }
  }

  /// Persistent history of past generations for this user, mirrored
  /// from `GET /api/generations`. Empty until [loadHistory] runs;
  /// after that, freshly-completed jobs auto-prepend via the live
  /// flow (see end of `startGeneration` / `startGenerationFromPath`).
  final List<GenerationItem> _history = [];
  List<GenerationItem> get history => List.unmodifiable(_history);
  bool _historyLoaded = false;
  bool get historyLoaded => _historyLoaded;

  /// Reuse-existing-selfie path: the user's stored upload path is fed
  /// straight to `/api/generate`, no fresh upload step. Used by the
  /// "Use my saved selfie" affordance on the Gallery try-on screen
  /// and by the post-quiz Result CTA.
  Future<void> startGenerationFromPath({
    required String templateId,
    String? archetypeId,
    required String userImagePath,
  }) async {
    final job = GenerationJob(
      templateId: templateId,
      archetypeId: archetypeId,
      startedAt: DateTime.now(),
      status: GenerationStatus.generating,
      storagePath: userImagePath,
    );
    _current = job;
    notifyListeners();

    try {
      final body = await _api.postJson('/api/generate', body: {
        'user_image_path': userImagePath,
        'template_id': templateId,
        if (archetypeId != null) 'archetype_id': archetypeId,
      });
      job.signedUrl = body['signed_url'] as String?;
      job.generationId = body['generation_id'] as String?;
      job.isFavorite = body['is_favorite'] as bool? ?? false;
      job.recommendations = (body['recommendations'] as List? ?? const [])
          .cast<Map<String, dynamic>>()
          .map(ProductRecommendation.fromJson)
          .toList();
      job.status = GenerationStatus.complete;
      notifyListeners();
      // Fire-and-forget refresh so the new row shows up in Wardrobe
      // without waiting for the next app boot.
      unawaited(loadHistory());
    } catch (e, st) {
      debugPrint('🔥 generation failed: $e');
      debugPrint('$st');
      job.status = GenerationStatus.failed;
      job.errorMessage = e.toString();
      notifyListeners();
    }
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
    final job = GenerationJob(
      templateId: templateId,
      archetypeId: archetypeId,
      startedAt: DateTime.now(),
    );
    _current = job;
    notifyListeners();

    try {
      final path = await uploadSelfieToSupabase(selfie);
      job.storagePath = path;
      job.status = GenerationStatus.generating;
      notifyListeners();

      final body = await _api.postJson('/api/generate', body: {
        'user_image_path': path,
        'template_id': templateId,
        if (archetypeId != null) 'archetype_id': archetypeId,
      });
      job.signedUrl = body['signed_url'] as String?;
      job.generationId = body['generation_id'] as String?;
      job.isFavorite = body['is_favorite'] as bool? ?? false;
      job.recommendations = (body['recommendations'] as List? ?? const [])
          .cast<Map<String, dynamic>>()
          .map(ProductRecommendation.fromJson)
          .toList();
      job.status = GenerationStatus.complete;
      notifyListeners();
      // Fire-and-forget refresh so the new row shows up in Wardrobe
      // without waiting for the next app boot.
      unawaited(loadHistory());
    } catch (e, st) {
      debugPrint('🔥 generation failed at status=${job.status.name}: $e');
      debugPrint('$st');
      job.status = GenerationStatus.failed;
      job.errorMessage = e.toString();
      notifyListeners();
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

  /// Pull the user's full generation history from the backend. Replaces
  /// any previous in-memory list. Idempotent; safe to call repeatedly
  /// (e.g. on Profile pull-to-refresh). Failures are logged + swallowed
  /// — UI just shows the empty state.
  Future<void> loadHistory() async {
    try {
      final body = await _api.getJson('/api/generations');
      // ApiClient wraps top-level lists under `_list`.
      final list = (body['_list'] as List?)?.cast<Map<String, dynamic>>() ??
          const [];
      _history
        ..clear()
        ..addAll(list.map(GenerationItem.fromJson));
      _historyLoaded = true;
      notifyListeners();
    } catch (e) {
      debugPrint('history GET failed: $e');
      _historyLoaded = true; // mark loaded even on failure → empty state
      notifyListeners();
    }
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
      isFavorite: !original.isFavorite,
    );
    // Mirror onto the live `_current` job if it points at this row.
    if (_current?.generationId == generationId) {
      _current!.isFavorite = !original.isFavorite;
    }
    notifyListeners();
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
          isFavorite: actual,
        );
        if (_current?.generationId == generationId) {
          _current!.isFavorite = actual;
        }
        notifyListeners();
      }
    } catch (e) {
      debugPrint('toggleHistoryFavorite failed: $e — reverting');
      _history[i] = original;
      if (_current?.generationId == generationId) {
        _current!.isFavorite = original.isFavorite;
      }
      notifyListeners();
      rethrow;
    }
  }

  /// Permanently delete a past generation. Backend wipes both the
  /// generations table row and the result image from storage; we
  /// optimistically drop it from the history list locally and revert
  /// on failure.
  Future<void> deleteGeneration(String generationId) async {
    final i = _history.indexWhere((g) => g.id == generationId);
    if (i < 0) return;
    final removed = _history.removeAt(i);
    if (_current?.generationId == generationId) _current = null;
    notifyListeners();
    try {
      await _api.deleteJson('/api/generations/$generationId');
    } catch (e) {
      debugPrint('deleteGeneration failed: $e — restoring');
      _history.insert(i, removed);
      notifyListeners();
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
      isFavorite: value,
    );
  }

  /// Clear the finished (or failed) job once its result has been acknowledged.
  void dismiss() {
    if (_current != null && !_current!.isInFlight) {
      _current = null;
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
    final scope =
        context.dependOnInheritedWidgetOfExactType<GenerationsScope>();
    assert(scope != null, 'GenerationsScope missing above this context');
    return scope!.notifier!;
  }
}
