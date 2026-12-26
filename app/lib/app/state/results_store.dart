import 'dart:convert';
import 'dart:math' show max;

import 'package:flutter/widgets.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../data/api_client.dart';
import '../models/persona_result.dart';

/// Persistent PSR quiz history, newest first. Source of truth is the backend's
/// `quiz_results` table (scoped by authenticated user). The phone keeps a copy.
class ResultsStore extends ChangeNotifier {
  ResultsStore({required ApiClient api}) : _api = api;

  final ApiClient _api;
  final List<PersonaResult> _results = [];

  List<PersonaResult> get history => List.unmodifiable(_results);
  PersonaResult? get latest => _results.isEmpty ? null : _results.first;

  /// The results the server has, as it last listed them. Kept so that an app
  /// opened without a connection still knows the persona.
  static const String _savedKey = 'quiz_results';

  /// Results that still have to be sent.
  static const String _pendingKey = 'pending_quiz_results';

  /// Shows a new result at once and sends it. It waits on the phone until the
  /// server has it, so it is not lost when the connection drops or the app is
  /// closed. The first quiz is the whole start of the app, and nobody waits
  /// for this call.
  Future<void> add(PersonaResult r) async {
    _results.insert(0, r);
    notifyListeners();
    final item = jsonEncode({
      'archetype_id': r.archetypeId,
      'presence': r.presence,
      'softness': r.softness,
      'refinement': r.refinement,
      'taken_at': r.takenAt.toUtc().toIso8601String(),
    });
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setStringList(_pendingKey, [..._pending(prefs), item]);
    } catch (e) {
      debugPrint('quiz-results could not be kept: $e');
    }
    await _send(item);
  }

  /// Sends what is still waiting. Safe to call at every start and whenever the
  /// connection is back: callers at the same time share one round. If an
  /// answer is lost, the result is sent twice, and two equal rows do no harm.
  Future<void> flushPending() =>
      _flushing ??= _flush().whenComplete(() => _flushing = null);
  Future<void>? _flushing;

  Future<void> _flush() async {
    final prefs = await SharedPreferences.getInstance();
    for (final item in _pending(prefs)) {
      await _send(item);
    }
  }

  Future<void> _send(String item) async {
    try {
      final result = jsonDecode(item) as Map<String, dynamic>;
      // How long it has waited is right even when the phone's clock is wrong.
      final taken = DateTime.parse(result['taken_at'] as String);
      final waited = DateTime.now().difference(taken).inSeconds;
      final row = await _api.postJson(
        '/api/quiz-results',
        body: {...result, 'taken_seconds_ago': max(0, waited)},
      );
      // Only this one goes. Another quiz may have been finished meanwhile.
      final prefs = await SharedPreferences.getInstance();
      await prefs.setStringList(_pendingKey, _pending(prefs)..remove(item));
      await prefs.setString(_savedKey, jsonEncode([row, ..._saved(prefs)]));
    } catch (e) {
      debugPrint('quiz-results POST failed, kept on the phone: $e');
    }
  }

  /// What the phone knows, for the time until the server answers.
  Future<void> loadKnown() async {
    final prefs = await SharedPreferences.getInstance();
    _show(prefs);
  }

  /// Ask the server. Without an answer, what the phone knows stays.
  Future<void> load() async {
    try {
      final body = await _api.getJson('/api/quiz-results');
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_savedKey, jsonEncode(body['results'] ?? const []));
      _show(prefs);
    } catch (e) {
      debugPrint('quiz-results GET failed: $e');
    }
  }

  List<String> _pending(SharedPreferences prefs) => [
    ...?prefs.getStringList(_pendingKey),
  ];

  List<dynamic> _saved(SharedPreferences prefs) =>
      jsonDecode(prefs.getString(_savedKey) ?? '[]') as List<dynamic>;

  void _show(SharedPreferences prefs) {
    _results
      ..clear()
      ..addAll([
        for (final row in [
          ..._pending(prefs).map(jsonDecode),
          ..._saved(prefs),
        ])
          PersonaResult(
            id: row['id'] as String? ?? '',
            takenAt: DateTime.parse(row['taken_at'] as String),
            archetypeId: row['archetype_id'] as String,
            presence: (row['presence'] as num).toDouble(),
            softness: (row['softness'] as num).toDouble(),
            refinement: (row['refinement'] as num).toDouble(),
          ),
      ])
      ..sort((a, b) => b.takenAt.compareTo(a.takenAt));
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
