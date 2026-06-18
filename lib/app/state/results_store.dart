import 'dart:convert';

import 'package:flutter/widgets.dart';
import 'package:shared_preferences/shared_preferences.dart';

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
    final payload = {
      'archetype_id': r.archetypeId,
      'presence': r.presence,
      'softness': r.softness,
      'refinement': r.refinement,
      'taken_at': r.takenAt.toUtc().toIso8601String(),
    };
    // Persist to a disk outbox BEFORE the POST so the canonical PSR result
    // survives a network drop / app kill. The quiz result is the core
    // onboarding artifact and the caller fire-and-forgets (then navigates
    // straight to ResultScreen), so without this a first-run user on flaky
    // data could finish the quiz, see their persona, and have the result
    // silently never reach the backend. flushPending() drains it at boot.
    await _enqueuePending(payload);
    try {
      await _api.postJson('/api/quiz-results', body: payload);
      await _removePending(payload);
    } catch (e) {
      debugPrint('quiz-results POST failed — kept in offline outbox: $e');
    }
  }

  // ── Offline outbox for the canonical quiz result ──────────────────
  // Disk-backed (SharedPreferences) so a failed write survives app kill
  // and is re-sent on the next connected boot. Note: a timeout AFTER a
  // server-side success would re-send and could create a duplicate row;
  // a benign duplicate is strictly preferable to losing the user's
  // persona result (backend dedup on a client id would close that edge).
  static const String _pendingKey = 'pending_quiz_results';

  Future<void> _enqueuePending(Map<String, dynamic> payload) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final list = prefs.getStringList(_pendingKey) ?? <String>[];
      list.add(jsonEncode(payload));
      await prefs.setStringList(_pendingKey, list);
    } catch (e) {
      debugPrint('quiz-results outbox enqueue failed: $e');
    }
  }

  Future<void> _removePending(Map<String, dynamic> payload) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final list = prefs.getStringList(_pendingKey) ?? <String>[];
      list.remove(jsonEncode(payload));
      await prefs.setStringList(_pendingKey, list);
    } catch (e) {
      debugPrint('quiz-results outbox remove failed: $e');
    }
  }

  /// Re-POST any quiz result that never reached the backend (offline at
  /// submit time). Safe to call every boot — a successful re-POST clears
  /// it, persistent failure leaves it queued. Call BEFORE [load] so a
  /// drained result is included in the refresh.
  Future<void> flushPending() async {
    final SharedPreferences prefs;
    try {
      prefs = await SharedPreferences.getInstance();
    } catch (_) {
      return;
    }
    final raw = prefs.getStringList(_pendingKey) ?? <String>[];
    if (raw.isEmpty) return;
    final remaining = <String>[];
    for (final item in raw) {
      try {
        final payload = jsonDecode(item) as Map<String, dynamic>;
        await _api.postJson('/api/quiz-results', body: payload);
      } catch (e) {
        debugPrint('quiz-results outbox flush failed — still queued: $e');
        remaining.add(item);
      }
    }
    await prefs.setStringList(_pendingKey, remaining);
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
