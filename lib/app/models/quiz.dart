enum PersonaDimension { presence, softness, refinement }

class QuizQuestion {
  final String index;
  final String topic;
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

/// 5-step slider labels, shared across every question.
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
const List<QuizQuestion> quizQuestions = [
  QuizQuestion(
    index: '01',
    topic: 'Statement',
    prompt:
        'I like makeup that makes a statement — a bold lip, a graphic eye, a real moment.',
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
        'I prefer makeup nobody notices — like I just happen to look well-rested.',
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
