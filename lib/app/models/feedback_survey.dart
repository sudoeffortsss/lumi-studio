import 'dart:convert';

import 'package:flutter/services.dart' show rootBundle;

/// Client model for the in-trial dissatisfaction survey.
///
/// Content lives in `assets/feedback_survey.json` (EN + ES inline, same
/// locale-fallback pattern as look_bundles.json) rather than ARB, so copy
/// can be iterated without touching ~180 ARB keys and later swapped to a
/// remote `/api/feedback-survey` endpoint without changing the UI — the
/// same seed-JSON-then-remote-overlay arc as templates/archetypes.
class FeedbackSurvey {
  const FeedbackSurvey({
    required this.intro,
    required this.submitCta,
    required this.thanks,
    required this.alreadyDoneNote,
    required this.questions,
    required this.finalPrompt,
    required this.finalPlaceholder,
  });

  final LocalizedText intro;
  final LocalizedText submitCta;
  final LocalizedText thanks;
  final LocalizedText alreadyDoneNote;
  final List<SurveyQuestion> questions;
  final LocalizedText finalPrompt;
  final LocalizedText finalPlaceholder;

  /// Remote-first load with the bundled seed as fallback.
  ///
  /// [fetchRemote] returns the `/api/feedback-survey` document (same shape
  /// as the asset). When it succeeds the remote wins, so survey copy can
  /// be edited in the DB and goes live without an App Store release. Any
  /// failure — offline, 404 before the row is seeded, malformed payload —
  /// degrades silently to the bundled asset, so the survey always opens.
  static Future<FeedbackSurvey> load({
    Future<Map<String, dynamic>?> Function()? fetchRemote,
  }) async {
    if (fetchRemote != null) {
      try {
        final j = await fetchRemote();
        // Only accept a payload that actually looks like a survey —
        // a truncated/garbage row must fall back, not render an empty form.
        if (j != null && j['questions'] is List && (j['questions'] as List).isNotEmpty) {
          return FeedbackSurvey.fromJson(j);
        }
      } catch (_) {
        // fall through to the bundled seed
      }
    }
    return loadBundled();
  }

  /// Load + parse the bundled seed. Throws (like other rootBundle loads)
  /// if the asset is missing from pubspec — caller shows a fail-soft state.
  static Future<FeedbackSurvey> loadBundled() async {
    final raw = await rootBundle.loadString('assets/feedback_survey.json');
    return FeedbackSurvey.fromJson(jsonDecode(raw) as Map<String, dynamic>);
  }

  factory FeedbackSurvey.fromJson(Map<String, dynamic> j) {
    final finalBox = (j['finalBox'] as Map).cast<String, dynamic>();
    return FeedbackSurvey(
      intro: LocalizedText.from(j['intro']),
      submitCta: LocalizedText.from(j['submitCta']),
      thanks: LocalizedText.from(j['thanks']),
      alreadyDoneNote: LocalizedText.from(j['alreadyDoneNote']),
      questions: (j['questions'] as List)
          .map((q) => SurveyQuestion.fromJson(q as Map<String, dynamic>))
          .toList(growable: false),
      finalPrompt: LocalizedText.from(finalBox['prompt']),
      finalPlaceholder: LocalizedText.from(finalBox['placeholder']),
    );
  }
}

class SurveyQuestion {
  const SurveyQuestion({
    required this.id,
    required this.multi,
    required this.prompt,
    required this.subtitle,
    required this.options,
    required this.showIf,
  });

  final String id;

  /// Multi-select vs single-select. All V1 questions are multi.
  final bool multi;
  final LocalizedText prompt;
  final LocalizedText? subtitle;
  final List<SurveyOption> options;

  /// Branching gate: `{triggerQuestionId: [optionIds]}`. The question is
  /// shown only when that trigger question has ANY of those options
  /// selected. Empty map → always shown (the triage + feature questions).
  final Map<String, List<String>> showIf;

  bool get alwaysShown => showIf.isEmpty;

  /// Whether this question should be visible given the current selections
  /// (`questionId -> selected optionIds`).
  bool isVisible(Map<String, Set<String>> selected) {
    if (showIf.isEmpty) return true;
    for (final entry in showIf.entries) {
      final picked = selected[entry.key];
      if (picked == null) continue;
      if (entry.value.any(picked.contains)) return true;
    }
    return false;
  }

  factory SurveyQuestion.fromJson(Map<String, dynamic> j) => SurveyQuestion(
        id: j['id'] as String,
        multi: (j['type'] as String? ?? 'multi') == 'multi',
        prompt: LocalizedText.from(j['prompt']),
        subtitle:
            j['subtitle'] == null ? null : LocalizedText.from(j['subtitle']),
        options: (j['options'] as List)
            .map((o) => SurveyOption.fromJson(o as Map<String, dynamic>))
            .toList(growable: false),
        showIf: ((j['showIf'] as Map?) ?? const {}).map(
          (k, v) => MapEntry(k as String, (v as List).cast<String>()),
        ),
      );
}

class SurveyOption {
  const SurveyOption({
    required this.id,
    required this.label,
    required this.hasText,
  });

  final String id;
  final LocalizedText label;

  /// True for an "Other (please specify)" option that reveals a text field.
  final bool hasText;

  factory SurveyOption.fromJson(Map<String, dynamic> j) => SurveyOption(
        id: j['id'] as String,
        label: LocalizedText.from(j['label']),
        hasText: j['text'] as bool? ?? false,
      );
}

/// A localized string with English fallback. `text('es')` returns the
/// Spanish value when present, otherwise English, otherwise anything.
class LocalizedText {
  const LocalizedText(this._byLocale);

  final Map<String, String> _byLocale;

  factory LocalizedText.from(dynamic j) => LocalizedText(
        (j as Map).map((k, v) => MapEntry(k as String, v as String)),
      );

  String text(String localeCode) =>
      _byLocale[localeCode] ?? _byLocale['en'] ?? _byLocale.values.first;
}
