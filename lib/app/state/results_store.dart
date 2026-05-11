import 'package:flutter/widgets.dart';

import '../data/api_client.dart';
import '../models/persona_result.dart';

/// Persistent PSR quiz history. Source of truth is the backend's
/// `quiz_results` table (scoped by authenticated user); the in-memory
/// list mirrors it for synchronous UI access.
class ResultsStore extends ChangeNotifier {
  ResultsStore({required ApiClient api}) : _api = api;

  final ApiClient _api;
  final List<PersonaResult> _results = [];

  List<PersonaResult> get history => List.unmodifiable(_results);
  PersonaResult? get latest => _results.isEmpty ? null : _results.first;
  bool get hasHistory => _results.isNotEmpty;

  /// Append a new result locally and write it to the backend.
  /// UI is updated immediately; network failures are logged but don't
  /// block the user. Callers can `await` to know when persistence
  /// completes, or fire-and-forget.
  Future<void> add(PersonaResult r) async {
    _results.insert(0, r);
    notifyListeners();
    try {
      await _api.postJson(
        '/api/quiz-results',
        body: {
          'archetype_id': r.archetypeId,
          'presence': r.presence,
          'softness': r.softness,
          'refinement': r.refinement,
          'taken_at': r.takenAt.toUtc().toIso8601String(),
        },
      );
    } catch (e) {
      debugPrint('quiz-results POST failed: $e');
    }
  }

  /// Pull history from the backend into memory. Call once at app boot
  /// after the user has a Supabase session.
  Future<void> load() async {
    try {
      final body = await _api.getJson('/api/quiz-results');
      final list =
          (body['results'] as List?)?.cast<Map<String, dynamic>>() ?? [];
      _results
        ..clear()
        ..addAll(
          list.map(
            (row) => PersonaResult(
              id: row['id'] as String,
              takenAt: DateTime.parse(row['taken_at'] as String),
              archetypeId: row['archetype_id'] as String,
              presence: (row['presence'] as num).toDouble(),
              softness: (row['softness'] as num).toDouble(),
              refinement: (row['refinement'] as num).toDouble(),
            ),
          ),
        );
      notifyListeners();
    } catch (e) {
      debugPrint('quiz-results GET failed: $e — keeping in-memory mocks');
    }
  }

  /// Offline fallback: seed a few mock results so Home still renders
  /// when the backend is unreachable. Only populates when the list is empty.
  void seedMocksIfEmpty() {
    if (_results.isNotEmpty) return;
    final now = DateTime.now();
    _results.addAll([
      PersonaResult(
        id: 'mock-3',
        takenAt: now.subtract(const Duration(days: 2, hours: 4)),
        archetypeId: 'psr_lhl',
        presence: 0.38,
        softness: 0.81,
        refinement: 0.44,
      ),
      PersonaResult(
        id: 'mock-2',
        takenAt: now.subtract(const Duration(days: 11)),
        archetypeId: 'psr_hlh',
        presence: 0.72,
        softness: 0.34,
        refinement: 0.78,
      ),
      PersonaResult(
        id: 'mock-1',
        takenAt: now.subtract(const Duration(days: 34)),
        archetypeId: 'psr_hhh',
        presence: 0.74,
        softness: 0.68,
        refinement: 0.71,
      ),
    ]);
    notifyListeners();
  }
}

class ResultsScope extends InheritedNotifier<ResultsStore> {
  const ResultsScope({
    super.key,
    required ResultsStore store,
    required super.child,
  }) : super(notifier: store);

  static ResultsStore of(BuildContext context) {
    final scope = context.dependOnInheritedWidgetOfExactType<ResultsScope>();
    assert(scope != null, 'ResultsScope missing above this context');
    return scope!.notifier!;
  }
}
