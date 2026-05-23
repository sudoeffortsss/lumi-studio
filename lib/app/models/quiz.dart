enum PersonaDimension { presence, softness, refinement }

class QuizQuestion {
  /// Two-digit string '01'..'06'. Doubles as the ARB resolver key
  /// (e.g. '01' → `AppLocalizations.of(context)!.quizPrompt01`) — see
  /// `_localizedQuizPrompt()` in quiz_screen.dart.
  final String index;

  /// Internal short tag for analytics / debugging only. NOT rendered
  /// in any screen — kept here so debug UIs (e.g. dev personas sheet)
  /// can label which dimension a question targets.
  final String topic;

  /// **DEPRECATED for render — use ARB key `quizPrompt<index>` via
  /// `_localizedQuizPrompt(context, q.index)` instead.** Kept here as
  /// the canonical English fallback for non-context call sites (none
  /// currently exist).
  final String prompt;

  final PersonaDimension dim;

  /// `true` → user's slider value is scored as-is (0..4).
  /// `false` → scored as (4 − value), inverting the statement.
  final bool isPositive;

  const QuizQuestion({
    required this.index,
    required this.topic,
    required this.prompt,
    required this.dim,
    required this.isPositive,
  });
}

/// 5-step slider labels — only first and last (poles) are rendered in
/// the slider UI. Middle three exist for future expansion but are
/// currently unused by any screen.
///
/// **For render: use ARB keys `quizSliderStopLow` / `quizSliderStopHigh`
/// via `AppLocalizations.of(context)!`.** This list is the English
/// fallback only.
const List<String> sliderStops = [
  'Not me at all',
  'Rarely me',
  'Neutral',
  'Mostly me',
  'Exactly me',
];

/// Six questions: two per dimension (one positive, one negative). Order
/// is intentionally interleaved so adjacent questions don't hammer the
/// same axis back-to-back.
///
/// **The `prompt` field here is the EN fallback only.** Active render
/// pulls from ARB key `quizPrompt<index>` (e.g. `quizPrompt01`) via
/// `_localizedQuizPrompt(context, q.index)` in quiz_screen.dart.
const List<QuizQuestion> quizQuestions = [
  QuizQuestion(
    index: '01',
    topic: 'Statement',
    prompt:
        'I like makeup that makes a statement. A bold lip, a graphic eye, a real moment.',
    dim: PersonaDimension.presence,
    isPositive: true,
  ),
  QuizQuestion(
    index: '02',
    topic: 'Softness',
    prompt:
        'Blurred edges, dewy glow, and romantic finishes feel the most like me.',
    dim: PersonaDimension.softness,
    isPositive: true,
  ),
  QuizQuestion(
    index: '03',
    topic: 'Polish',
    prompt:
        'I gravitate toward polished, intentional, quietly expensive finishes.',
    dim: PersonaDimension.refinement,
    isPositive: true,
  ),
  QuizQuestion(
    index: '04',
    topic: 'Restraint',
    prompt:
        'I prefer makeup nobody notices. Like I just happen to look well-rested.',
    dim: PersonaDimension.presence,
    isPositive: false,
  ),
  QuizQuestion(
    index: '05',
    topic: 'Edges',
    prompt:
        'I like a sharp contour, a defined brow, and crisp, graphic edges.',
    dim: PersonaDimension.softness,
    isPositive: false,
  ),
  QuizQuestion(
    index: '06',
    topic: 'Attitude',
    prompt:
        'I would rather look undone or a little rule-breaking than too perfect.',
    dim: PersonaDimension.refinement,
    isPositive: false,
  ),
];
