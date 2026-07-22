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
    required this.categories,
    required this.finalPrompt,
    required this.finalPlaceholder,
  });

  final LocalizedText intro;
  final LocalizedText submitCta;
  final LocalizedText thanks;

  final List<SurveyCategory> categories;
  final LocalizedText finalPrompt;
  final LocalizedText finalPlaceholder;

  /// Every question across every category, in document order.
  ///
  /// `showIf` targets and the screen's visibility/submit logic operate on a
  /// FLAT question list, so categories stay a presentation concern only —
  /// adding the grouping layer changes no branching behaviour.
  List<SurveyQuestion> get allQuestions =>
      categories.expand((c) => c.questions).toList(growable: false);

  /// Categories to render for a given entry point. The Home daily entry
  /// opens straight into the suggestion box; the first automatic prompt
  /// renders the full diagnostic audit plus the suggestion box.
  List<SurveyCategory> categoriesFor({required bool suggestionOnly}) =>
      suggestionOnly
          ? categories.where((c) => c.isSuggestion).toList(growable: false)
          : categories;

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
        //
        // Accepts BOTH shapes on purpose: v2 (`categories`) and the legacy
        // v1 (`questions`). The remote row wins over the bundled asset, so a
        // check that recognised only one shape would silently serve a stale
        // survey with no error and no log the moment the two versions drift
        // — which is exactly what happens between shipping a v2 client and
        // re-seeding the DB. Tolerating both removes that lockstep entirely.
        if (j != null && _looksLikeSurvey(j)) {
          return FeedbackSurvey.fromJson(j);
        }
      } catch (_) {
        // fall through to the bundled seed
      }
    }
    return loadBundled();
  }

  /// True when [j] carries at least one question, in either schema shape.
  static bool _looksLikeSurvey(Map<String, dynamic> j) {
    final cats = j['categories'];
    if (cats is List && cats.isNotEmpty) {
      return cats.any((c) =>
          c is Map && c['questions'] is List && (c['questions'] as List).isNotEmpty);
    }
    final qs = j['questions'];
    return qs is List && qs.isNotEmpty;
  }

  /// Load + parse the bundled seed. Throws (like other rootBundle loads)
  /// if the asset is missing from pubspec — caller shows a fail-soft state.
  static Future<FeedbackSurvey> loadBundled() async {
    final raw = await rootBundle.loadString('assets/feedback_survey.json');
    return FeedbackSurvey.fromJson(jsonDecode(raw) as Map<String, dynamic>);
  }

  factory FeedbackSurvey.fromJson(Map<String, dynamic> j) {
    final finalBox = (j['finalBox'] as Map).cast<String, dynamic>();
    // Tolerate both schema shapes (see [_looksLikeSurvey]). A v1 document
    // is lifted into a single unnamed category so the rest of the app only
    // ever deals with the v2 structure.
    final rawCats = j['categories'];
    final List<SurveyCategory> cats = rawCats is List
        ? rawCats
            .map((c) => SurveyCategory.fromJson((c as Map).cast<String, dynamic>()))
            .toList(growable: false)
        : [SurveyCategory.legacy(_questionsFrom(j['questions']))];

    return FeedbackSurvey(
      intro: LocalizedText.from(j['intro']),
      submitCta: LocalizedText.from(j['submitCta']),
      thanks: LocalizedText.from(j['thanks']),
      categories: cats,
      finalPrompt: LocalizedText.from(finalBox['prompt']),
      finalPlaceholder: LocalizedText.from(finalBox['placeholder']),
    );
  }

  static List<SurveyQuestion> _questionsFrom(dynamic raw) => (raw as List? ?? const [])
      .map((q) => SurveyQuestion.fromJson((q as Map).cast<String, dynamic>()))
      .toList(growable: false);
}

/// A named group of questions. Purely a presentation layer over the flat
/// question graph: `showIf` still targets question ids across categories,
/// so grouping never changes which questions appear.
class SurveyCategory {
  const SurveyCategory({
    required this.id,
    required this.title,
    required this.blurb,
    required this.questions,
    required this.mode,
  });

  final String id;
  final LocalizedText? title;
  final LocalizedText? blurb;
  final List<SurveyQuestion> questions;

  /// `diagnostic` (what went wrong) or `suggestion` (what to build next).
  /// The Home daily entry renders only the suggestion category.
  final String mode;

  bool get isSuggestion => mode == 'suggestion';

  /// Wraps a legacy v1 flat question list in one untitled category.
  factory SurveyCategory.legacy(List<SurveyQuestion> questions) =>
      SurveyCategory(
        id: '_legacy',
        title: null,
        blurb: null,
        questions: questions,
        mode: 'diagnostic',
      );

  factory SurveyCategory.fromJson(Map<String, dynamic> j) => SurveyCategory(
        id: j['id'] as String,
        title: j['title'] == null ? null : LocalizedText.from(j['title']),
        blurb: j['blurb'] == null ? null : LocalizedText.from(j['blurb']),
        mode: j['mode'] as String? ?? 'diagnostic',
        questions: FeedbackSurvey._questionsFrom(j['questions']),
      );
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
