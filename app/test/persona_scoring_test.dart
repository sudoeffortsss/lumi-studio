import 'package:flutter_test/flutter_test.dart';
import 'package:beauty_persona/app/models/persona_result.dart';
import 'package:beauty_persona/app/models/quiz.dart';

/// Question index layout (from quiz.dart):
///   0  presence    positive
///   1  softness    positive
///   2  refinement  positive
///   3  presence    negative
///   4  softness    negative
///   5  refinement  negative
///
/// Formula: dim% = (positive_value + (4 - negative_value)) / 8.
/// Threshold: >50% High, ≤50% Low (50% is Low per spec).

/// Build a six-answer map from High/Low targets. `maxHigh` pushes a High
/// dimension to 100%; `maxLow` pushes a Low dimension to 0%. Use 0/4 at
/// the extremes so the thresholding is unambiguous.
Map<int, int> _answersFor({
  required bool highP,
  required bool highS,
  required bool highR,
}) {
  return {
    0: highP ? 4 : 0, // presence positive
    1: highS ? 4 : 0, // softness positive
    2: highR ? 4 : 0, // refinement positive
    3: highP ? 0 : 4, // presence negative (inverted)
    4: highS ? 0 : 4, // softness negative (inverted)
    5: highR ? 0 : 4, // refinement negative (inverted)
  };
}

void main() {
  group('quiz question shape', () {
    test('exactly six questions, two per dimension, one pos + one neg', () {
      expect(quizQuestions.length, 6);
      for (final dim in PersonaDimension.values) {
        final qs = quizQuestions.where((q) => q.dim == dim).toList();
        expect(qs.length, 2, reason: '$dim should have 2 questions');
        expect(qs.where((q) => q.isPositive).length, 1,
            reason: '$dim should have exactly 1 positive question');
        expect(qs.where((q) => !q.isPositive).length, 1,
            reason: '$dim should have exactly 1 negative question');
      }
    });
  });

  group('dimension scoring formula', () {
    test('positive question contributes raw value; negative contributes 4 − value',
        () {
      // Pos=3 on presence, neg=1 on presence → raw = 3 + (4-1) = 6 → 75%.
      // Other dims: pos=0, neg=4 → raw = 0 + 0 = 0 → 0%.
      final r = computeResult({0: 3, 1: 0, 2: 0, 3: 1, 4: 4, 5: 4});
      expect(r.presence, closeTo(0.75, 1e-9));
      expect(r.softness, closeTo(0.0, 1e-9));
      expect(r.refinement, closeTo(0.0, 1e-9));
    });

    test('all NEUTRAL answers give 50% on every dimension (Low by spec)', () {
      final r = computeResult({for (var i = 0; i < 6; i++) i: 2});
      expect(r.presence, 0.5);
      expect(r.softness, 0.5);
      expect(r.refinement, 0.5);
      expect(r.isHighPresence, isFalse);
      expect(r.isHighSoftness, isFalse);
      expect(r.isHighRefinement, isFalse);
      expect(r.archetypeId, 'psr_lll');
    });

    test('missing answers default to NEUTRAL (2)', () {
      final r = computeResult(const {});
      expect(r.presence, 0.5);
      expect(r.softness, 0.5);
      expect(r.refinement, 0.5);
      expect(r.archetypeId, 'psr_lll');
    });

    test('just-above-50% (raw 5/8 = 62.5%) is High', () {
      // presence: pos=3, neg=1 → 3+3 = 6 → 75% High
      // softness: pos=3, neg=2 → 3+2 = 5 → 62.5% High
      // refinement: pos=2, neg=3 → 2+1 = 3 → 37.5% Low
      final r = computeResult({0: 3, 1: 3, 2: 2, 3: 1, 4: 2, 5: 3});
      expect(r.isHighPresence, isTrue);
      expect(r.isHighSoftness, isTrue);
      expect(r.softness, closeTo(5 / 8, 1e-9));
      expect(r.isHighRefinement, isFalse);
    });
  });

  group('archetype mapping — all 8 combinations', () {
    test('H P / L S / H R → psr_hlh (Editorial Classic)', () {
      final r = computeResult(
          _answersFor(highP: true, highS: false, highR: true));
      expect(r.archetypeId, 'psr_hlh');
    });

    test('L P / L S / H R → psr_llh (Quiet Luxury)', () {
      final r = computeResult(
          _answersFor(highP: false, highS: false, highR: true));
      expect(r.archetypeId, 'psr_llh');
    });

    test('L P / H S / H R → psr_lhh (Polished Romantic)', () {
      final r = computeResult(
          _answersFor(highP: false, highS: true, highR: true));
      expect(r.archetypeId, 'psr_lhh');
    });

    test('H P / H S / H R → psr_hhh (Radiant Heiress)', () {
      final r = computeResult(
          _answersFor(highP: true, highS: true, highR: true));
      expect(r.archetypeId, 'psr_hhh');
      expect(r.presence, 1.0);
      expect(r.softness, 1.0);
      expect(r.refinement, 1.0);
    });

    test('L P / H S / L R → psr_lhl (Soft Ingénue)', () {
      final r = computeResult(
          _answersFor(highP: false, highS: true, highR: false));
      expect(r.archetypeId, 'psr_lhl');
    });

    test('L P / L S / L R → psr_lll (Cool Purist)', () {
      final r = computeResult(
          _answersFor(highP: false, highS: false, highR: false));
      expect(r.archetypeId, 'psr_lll');
      expect(r.presence, 0.0);
      expect(r.softness, 0.0);
      expect(r.refinement, 0.0);
    });

    test('H P / L S / L R → psr_hll (Graphic Rebel)', () {
      final r = computeResult(
          _answersFor(highP: true, highS: false, highR: false));
      expect(r.archetypeId, 'psr_hll');
    });

    test('H P / H S / L R → psr_hhl (Golden It-Girl)', () {
      final r = computeResult(
          _answersFor(highP: true, highS: true, highR: false));
      expect(r.archetypeId, 'psr_hhl');
    });
  });
}
