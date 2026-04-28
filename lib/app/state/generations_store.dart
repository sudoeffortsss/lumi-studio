import 'dart:io';

import 'package:flutter/widgets.dart';

import '../data/api_client.dart';
import '../models/generation_job.dart';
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

  /// Onboarding path: user already uploaded their selfie once; the stored
  /// `user_image_path` is reused for every generation. No upload step.
  Future<void> startGenerationFromPath({
    required String archetypeId,
    required String userImagePath,
  }) async {
    final job = GenerationJob(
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
        'archetype_id': archetypeId,
      });
      job.signedUrl = body['signed_url'] as String?;
      job.generationId = body['generation_id'] as String?;
      job.isFavorite = body['is_favorite'] as bool? ?? false;
      job.status = GenerationStatus.complete;
      notifyListeners();
    } catch (e, st) {
      debugPrint('🔥 generation failed: $e');
      debugPrint('$st');
      job.status = GenerationStatus.failed;
      job.errorMessage = e.toString();
      notifyListeners();
    }
  }

  /// Fallback path: fresh selfie file, upload first then generate.
  Future<void> startGeneration({
    required String archetypeId,
    required File selfie,
  }) async {
    final job = GenerationJob(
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
        'archetype_id': archetypeId,
      });
      job.signedUrl = body['signed_url'] as String?;
      job.generationId = body['generation_id'] as String?;
      job.isFavorite = body['is_favorite'] as bool? ?? false;
      job.status = GenerationStatus.complete;
      notifyListeners();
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
    notifyListeners();
    try {
      final body = await _api.postJson(
        '/api/generations/${job.generationId}/favorite',
      );
      final actual = body['is_favorite'] as bool? ?? !original;
      if (job.isFavorite != actual) {
        job.isFavorite = actual;
        notifyListeners();
      }
    } catch (e) {
      debugPrint('toggleFavorite failed: $e — reverting');
      job.isFavorite = original;
      notifyListeners();
      rethrow;
    }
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
