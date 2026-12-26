import 'quiz.dart';

/// One quiz completion. Stores the stable PSR-octant id + the three raw
/// scores + a timestamp. All user-visible archetype content (title,
/// subtitle, aboutYou, focus, picks, palette) is looked up from
/// ArchetypeRepository at render time — this record is intentionally
/// decoupled from content so past history auto-reflects future content
/// updates.
class PersonaResult {
  final String id;
  final DateTime takenAt;
  final String archetypeId;

  /// Dimension percentages, 0.0..1.0.
  final double presence;
  final double softness;
  final double refinement;

  const PersonaResult({
    required this.id,
    required this.takenAt,
    required this.archetypeId,
    required this.presence,
    required this.softness,
    required this.refinement,
  });

  /// true  → dimension > 50%
  /// false → dimension ≤ 50%  (50% is Low per the spec)
  bool get isHighPresence => presence > 0.5;
  bool get isHighSoftness => softness > 0.5;
  bool get isHighRefinement => refinement > 0.5;
}

/// Score a completed quiz. [answers] maps question-index → slider value (0..4).
/// Missing answers default to 2 (NEUTRAL) — the quiz UI pre-fills that.
PersonaResult computeResult(Map<int, int> answers) {
  final raw = <PersonaDimension, int>{
    PersonaDimension.presence: 0,
    PersonaDimension.softness: 0,
    PersonaDimension.refinement: 0,
  };

  for (var i = 0; i < quizQuestions.length; i++) {
    final q = quizQuestions[i];
    final v = (answers[i] ?? 2).clamp(0, 4);
    raw[q.dim] = raw[q.dim]! + (q.isPositive ? v : 4 - v);
  }

  // Each dimension has 2 questions, each max 4 → max 8.
  final presence = raw[PersonaDimension.presence]! / 8.0;
  final softness = raw[PersonaDimension.softness]! / 8.0;
  final refinement = raw[PersonaDimension.refinement]! / 8.0;

  return PersonaResult(
    id: DateTime.now().microsecondsSinceEpoch.toString(),
    takenAt: DateTime.now(),
    archetypeId: _pickArchetype(
      highPresence: presence > 0.5,
      highSoftness: softness > 0.5,
      highRefinement: refinement > 0.5,
    ),
    presence: presence,
    softness: softness,
    refinement: refinement,
  );
}

/// IDs encode the PSR octant: `psr_<P><S><R>` where each letter is `h` or `l`.
/// e.g. `psr_hlh` → High Presence · Low Softness · High Refinement.
String _pickArchetype({
  required bool highPresence,
  required bool highSoftness,
  required bool highRefinement,
}) {
  final p = highPresence ? 'h' : 'l';
  final s = highSoftness ? 'h' : 'l';
  final r = highRefinement ? 'h' : 'l';
  return 'psr_$p$s$r';
}
