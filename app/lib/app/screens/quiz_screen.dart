import 'dart:ui';
import 'package:flutter/material.dart';
import 'package:flutter_animate/flutter_animate.dart';
import '../../l10n/app_localizations.dart';
import '../data/archetype_repository.dart';
import '../models/persona_result.dart';
import '../models/quiz.dart';
import '../state/results_store.dart';
import '../ui/dev_only.dart';
import '../ui/glass_chip.dart';
import '../ui/glow_backdrop.dart';
import '../ui/lumi.dart';
import '../ui/tokens.dart';
import 'result_screen.dart';

class QuizScreen extends StatefulWidget {
  const QuizScreen({super.key});

  @override
  State<QuizScreen> createState() => _QuizScreenState();
}

class _QuizScreenState extends State<QuizScreen> {
  final Map<int, int> _answers = {};
  int _index = 0;

  QuizQuestion get _q => quizQuestions[_index];
  int get _total => quizQuestions.length;
  bool get _isLast => _index == _total - 1;

  /// Every slider is pre-seeded to NEUTRAL (2), so the Continue button is
  /// always enabled. The user adjusts only if NEUTRAL isn't accurate.
  int get _value => _answers[_index] ??= 2;

  void _setValue(int v) {
    setState(() => _answers[_index] = v);
  }

  void _advance() {
    if (_isLast) {
      final result = computeResult(_answers);
      ResultsScope.of(context).add(result);
      Navigator.of(context).pushReplacement(
        MaterialPageRoute(
          builder: (_) => ResultScreen(result: result, isFreshResult: true),
        ),
      );
    } else {
      setState(() => _index++);
    }
  }

  void _back() {
    // Q1 has no destination — onboarding got us here via
    // pushReplacement, popping leaves an empty Navigator stack and
    // the user lands on a black screen. The back affordance (button
    // + iOS swipe-back) is suppressed on Q1; this guard is the
    // belt-and-suspenders defense if something fires _back anyway.
    if (_index == 0) return;
    setState(() => _index--);
  }

  @override
  Widget build(BuildContext context) {
    // Intercept iOS swipe-back / Android back so a stray gesture mid-
    // quiz doesn't blow away every answer. Block the pop at every
    // index — Q1 has no clean "back to selfie" target (onboarding
    // pushReplaced into us, popping lands on a black screen); Q2+
    // step backward through the questions instead, mirroring the
    // dev-only back button. Answers stay in `_answers` because we
    // only mutate `_index`, so back+forward preserves prior input.
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (didPop) return;
        _back();
      },
      child: Scaffold(
        body: Stack(
          fit: StackFit.expand,
          children: [
            const GlowBackdrop(),
            SafeArea(
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: AppSpace.xl),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    const SizedBox(height: AppSpace.md),
                    _TopBar(
                      index: _index,
                      total: _total,
                      onDevPersonas: () => _showDevPersonas(context),
                    ),
                    Expanded(
                      child: Stack(
                        children: [
                          // Reactive mascot — reads the current slider
                          // value and mirrors the user's gesture: left
                          // slide (not me at all) shakes "no", right
                          // slide (exactly me) nods "yes". Amplitude +
                          // frequency scale with distance from neutral,
                          // so mild answers get subtle motion and strong
                          // answers get emphatic ones. Neutral (2) = still.
                          Align(
                            alignment: const Alignment(0, -0.7),
                            child: _ReactiveMascot(value: _value),
                          ),
                          // Question pulled down to near-center for
                          // visual balance — −0.45 left a heavy
                          // "title at top / slider at bottom" feel with
                          // an empty middle band. Tiny upper bias
                          // (−0.05) keeps the question reading as "above
                          // the slider" without sitting on the dead-
                          // center axis line.
                          Align(
                            alignment: const Alignment(0, -0.05),
                            child: _QuestionHeader(q: _q, keyIndex: _index),
                          ),
                          // Slider: tuned independently of the question.
                          Align(
                            alignment: const Alignment(0, 0.78),
                            child: KeyedSubtree(
                              key: ValueKey('slider-$_index'),
                              child:
                                  _SliderCard(
                                        value: _value,
                                        onChanged: _setValue,
                                      )
                                      .animate()
                                      .fadeIn(duration: 320.ms)
                                      .slideY(
                                        begin: 0.08,
                                        end: 0,
                                        duration: 320.ms,
                                        curve: Curves.easeOut,
                                      ),
                            ),
                          ),
                        ],
                      ),
                    ),
                    Padding(
                      padding: const EdgeInsets.only(bottom: AppSpace.xl),
                      child: Row(
                        children: [
                          // 44×44 slot reserved at every index so the
                          // bottom row's geometry doesn't reflow between
                          // Q1 (button hidden) and Q2+ (button visible).
                          // Same widget + size as the Continue chip — a
                          // matched pair of glass pebbles at the screen's
                          // bottom corners, sized to the app-wide back-
                          // chip standard (44/20 — see FullLookScreen
                          // page-level chrome). Q1 hides back entirely (no
                          // sensible destination; onboarding pushReplaced
                          // us in).
                          // 72pt — bumped twice 2026-05-18
                          // (first 44 → 56 was too subtle, then 56 → 72
                          // for clear visual weight as a primary quiz
                          // action). At 72 these read as "real button",
                          // not "small icon hint", while keeping the
                          // glass-pebble shape so they stay in the same
                          // chip family as the nav bar / FullLook chrome
                          // (those stay at 44 — quiz is the outlier).
                          SizedBox(
                            width: 72,
                            height: 72,
                            // Back chip is a real user-facing affordance —
                            // not a dev tool. Was previously wrapped in
                            // DevOnly which tree-shook it out of release
                            // builds, so TestFlight users couldn't return
                            // to the previous question. Hidden on the first
                            // question (nowhere to back to) via the
                            // shrink-fallback above; visible on Q2-Q6.
                            child: _index == 0
                                ? const SizedBox.shrink()
                                : GlassChip(
                                    size: 72,
                                    iconSize: 30,
                                    icon: Icons.arrow_back_rounded,
                                    onTap: _back,
                                  ),
                          ),
                          const Spacer(),
                          GlassChip(
                            size: 72,
                            iconSize: 30,
                            icon: Icons.arrow_forward_rounded,
                            onTap: _advance,
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  void _showDevPersonas(BuildContext context) {
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      barrierColor: Colors.black.withValues(alpha: 0.18),
      builder: (_) => _DevPersonaSheet(
        onSelect: (archetypeId) {
          Navigator.of(context).pop();
          final result = _devResultFor(archetypeId);
          ResultsScope.of(context).add(result);
          Navigator.of(context).pushReplacement(
            MaterialPageRoute(
              builder: (_) => ResultScreen(result: result, isFreshResult: true),
            ),
          );
        },
      ),
    );
  }

  PersonaResult _devResultFor(String archetypeId) {
    double scoreFor(int index) =>
        archetypeId.substring(4)[index] == 'h' ? 0.88 : 0.12;

    final now = DateTime.now();
    return PersonaResult(
      id: 'dev-$archetypeId-${now.microsecondsSinceEpoch}',
      takenAt: now,
      archetypeId: archetypeId,
      presence: scoreFor(0),
      softness: scoreFor(1),
      refinement: scoreFor(2),
    );
  }
}

class _TopBar extends StatelessWidget {
  final int index;
  final int total;
  final VoidCallback onDevPersonas;
  const _TopBar({
    required this.index,
    required this.total,
    required this.onDevPersonas,
  });

  @override
  Widget build(BuildContext context) {
    final progress = (index + 1) / total;
    // One-row layout: flexible progress bar | counter snug to the
    // bar's right end. Back affordance lives in the bottom row paired
    // with the Continue chip (same glass-pebble language); not here.
    return Row(
      crossAxisAlignment: CrossAxisAlignment.center,
      children: [
        Expanded(
          child: ClipRRect(
            borderRadius: BorderRadius.circular(99),
            child: LinearProgressIndicator(
              value: progress,
              minHeight: 4,
              backgroundColor: brand.inkSoft.withValues(alpha: 0.25),
              valueColor: AlwaysStoppedAnimation(brand.accentHi),
            ),
          ),
        ),
        const SizedBox(width: AppSpace.sm),
        Text(
          AppLocalizations.of(context)!.quizProgressLabel(index + 1, total),
          style: AppText.labelStrong().copyWith(
            fontSize: 15,
            letterSpacing: 0.3,
          ),
        ),
        DevOnly(
          child: Row(
            children: [
              const SizedBox(width: AppSpace.sm),
              _DevPersonaButton(onTap: onDevPersonas),
            ],
          ),
        ),
      ],
    );
  }
}

class _DevPersonaButton extends StatelessWidget {
  final VoidCallback onTap;
  const _DevPersonaButton({required this.onTap});

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      behavior: HitTestBehavior.opaque,
      child: ClipRRect(
        borderRadius: BorderRadius.circular(14),
        child: BackdropFilter(
          filter: ImageFilter.blur(sigmaX: 16, sigmaY: 16),
          child: Container(
            height: 36,
            padding: const EdgeInsets.symmetric(horizontal: AppSpace.sm),
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: Colors.white.withValues(alpha: 0.25),
              borderRadius: BorderRadius.circular(14),
              border: Border.all(
                color: Colors.white.withValues(alpha: 0.5),
                width: 0.5,
              ),
            ),
            child: Text(
              'DEV',
              style: AppText.labelStrong().copyWith(
                color: brand.ink,
                fontSize: 12,
                letterSpacing: 0.8,
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _DevPersonaSheet extends StatelessWidget {
  final ValueChanged<String> onSelect;
  const _DevPersonaSheet({required this.onSelect});

  static const _archetypeIds = [
    'psr_hhh',
    'psr_hhl',
    'psr_hlh',
    'psr_hll',
    'psr_lhh',
    'psr_lhl',
    'psr_llh',
    'psr_lll',
  ];

  @override
  Widget build(BuildContext context) {
    final archetypes = ArchetypeScope.of(context);

    return SafeArea(
      top: false,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(
          AppSpace.md,
          0,
          AppSpace.md,
          AppSpace.md,
        ),
        child: ClipRRect(
          borderRadius: BorderRadius.circular(AppRadius.lg),
          child: BackdropFilter(
            filter: ImageFilter.blur(sigmaX: 18, sigmaY: 18),
            child: Container(
              padding: const EdgeInsets.fromLTRB(
                AppSpace.lg,
                AppSpace.lg,
                AppSpace.lg,
                AppSpace.md,
              ),
              decoration: BoxDecoration(
                color: Colors.white.withValues(alpha: 0.35),
                borderRadius: BorderRadius.circular(AppRadius.lg),
                border: Border.all(
                  color: Colors.white.withValues(alpha: 0.5),
                  width: 0.5,
                ),
              ),
              child: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Text('DEV PERSONAS', style: AppText.eyebrow()),
                    const SizedBox(height: AppSpace.md),
                    for (final id in _archetypeIds)
                      _DevPersonaRow(
                        id: id,
                        title: archetypes.bundle(id)?.title ?? id,
                        subtitle: _dimensionLabel(id),
                        onTap: () => onSelect(id),
                      ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  static String _dimensionLabel(String id) {
    final bits = id.substring(4);
    String word(String high, String low, int index) =>
        bits[index] == 'h' ? high : low;
    return [
      word('High Presence', 'Low Presence', 0),
      word('High Softness', 'Low Softness', 1),
      word('High Refinement', 'Low Refinement', 2),
    ].join(' · ');
  }
}

class _DevPersonaRow extends StatelessWidget {
  final String id;
  final String title;
  final String subtitle;
  final VoidCallback onTap;

  const _DevPersonaRow({
    required this.id,
    required this.title,
    required this.subtitle,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(AppRadius.lg),
      child: Padding(
        padding: const EdgeInsets.symmetric(
          horizontal: AppSpace.sm,
          vertical: AppSpace.sm,
        ),
        child: Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    title,
                    style: AppText.labelStrong().copyWith(
                      color: brand.ink,
                      fontSize: 15,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    subtitle,
                    style: AppText.label().copyWith(
                      color: brand.inkSoft,
                      fontSize: 12,
                    ),
                  ),
                ],
              ),
            ),
            Text(
              id,
              style: AppText.label().copyWith(
                color: brand.inkSoft,
                fontSize: 12,
              ),
            ),
          ],
        ),
      ),
    );
  }
}


/// Lumi reacting to the current slider value as a head-shake ↔ nod
/// gesture. The face doesn't move — all motion is in the eyes.
///   • value < 2 → eyes dip and sweep horizontally (shake).
///   • value > 2 → eyes oscillate vertically (nod).
///   • value == 2 → still: default Lissajous gaze + blink resume.
///
/// Strength scales with distance from neutral (1 or 2). Stardust orbit
/// keeps twinkling regardless so Lumi's halo identity is preserved
/// during reactive states.
class _ReactiveMascot extends StatelessWidget {
  final int value;
  // Outer = mascot / 0.8 to match the selfie page's 130/160 ratio,
  // so the stardust orbit sits the same distance off the face.
  static const double mascotSize = 72;
  static const double outerSize = 90;
  const _ReactiveMascot({required this.value});

  @override
  Widget build(BuildContext context) {
    final dist = (value - 2).abs();
    final shake = value < 2 ? dist : 0;
    final nod = value > 2 ? dist : 0;
    return Lumi(
      size: outerSize,
      mascotSize: mascotSize,
      // Quiz mascot reads as a neutral observer asking the question;
      // the selfie-page tilt would conflict with that posture.
      tilt: 0,
      // Sparse orbit (every 3rd dot, ~5 total) — full halo would
      // compete with the slider for attention. Just an accent here.
      dotStride: 2,
      reactiveShake: shake,
      reactiveNod: nod,
    );
  }
}

/// Render-time mapping from QuizQuestion.index ('01'..'06') to the
/// active locale's prompt text. Mirrors the `_localizedAnatomyLabel`
/// pattern used in full_look_screen.dart — keep the const list's
/// `prompt` field as the English fallback / analytics anchor, look up
/// the localized form at render via ARB key `quizPrompt<index>`.
///
/// Falls back to the QuizQuestion.prompt field if index is outside the
/// 01..06 vocabulary (defensive — never happens with current data).
String _localizedQuizPrompt(BuildContext context, QuizQuestion q) {
  final l = AppLocalizations.of(context)!;
  switch (q.index) {
    case '01':
      return l.quizPrompt01;
    case '02':
      return l.quizPrompt02;
    case '03':
      return l.quizPrompt03;
    case '04':
      return l.quizPrompt04;
    case '05':
      return l.quizPrompt05;
    case '06':
      return l.quizPrompt06;
    default:
      return q.prompt;
  }
}

class _QuestionHeader extends StatelessWidget {
  final QuizQuestion q;
  final int keyIndex;
  const _QuestionHeader({required this.q, required this.keyIndex});

  @override
  Widget build(BuildContext context) {
    // Text.rich (style on the container span, text in a child span)
    // rather than a plain `Text`. On a real iPhone the plain-Text
    // render path applies our variable-font weight slightly heavier
    // than the Text.rich path — an iOS-engine quirk, observed
    // 2026-05-21. Using Text.rich keeps every quiz question at the
    // true AppText.title() weight.
    return Text.rich(
          TextSpan(
            style: AppText.title(),
            children: [
              TextSpan(text: _localizedQuizPrompt(context, q)),
            ],
          ),
          key: ValueKey('q-$keyIndex'),
          textAlign: TextAlign.center,
        )
        .animate()
        .fadeIn(duration: 260.ms)
        .slideY(begin: 0.06, end: 0, duration: 260.ms, curve: Curves.easeOut);
  }
}

/// 5-dot scale with pole labels, chrome-free. No frosted card wrapping:
/// the dots + labels sit directly on the backdrop so the slider reads
/// as a native page element rather than content in a container — the
/// rest of the product uses the same chrome-light approach for its
/// primary interactive surfaces (input pills, camera viewfinder).
class _SliderCard extends StatelessWidget {
  final int value;
  final ValueChanged<int> onChanged;
  const _SliderCard({required this.value, required this.onChanged});

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: AppSpace.xs),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          _DotScale(value: value, onChanged: onChanged),
          const SizedBox(height: AppSpace.md),
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text(
                AppLocalizations.of(context)!.quizSliderStopLow,
                style: AppText.labelStrong().copyWith(
                  fontSize: 15,
                  color: brand.ink,
                  fontWeight: FontWeight.w700,
                ).vf,
              ),
              Text(
                AppLocalizations.of(context)!.quizSliderStopHigh,
                style: AppText.labelStrong().copyWith(
                  fontSize: 15,
                  color: brand.ink,
                  fontWeight: FontWeight.w700,
                ).vf,
              ),
            ],
          ),
        ],
      ),
    );
  }
}

/// Five dots on a horizontal axis. Sizes taper toward the middle so the
/// poles read as "strong" opinions. Full row is one tap+drag surface: each
/// dot's slot is ~1/5 of the row width, so precise aim on the small middle
/// dot isn't required.
class _DotScale extends StatelessWidget {
  final int value;
  final ValueChanged<int> onChanged;
  const _DotScale({required this.value, required this.onChanged});

  static const List<double> _sizes = [24, 16, 10, 16, 24];

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final w = constraints.maxWidth;
        int slotAt(double dx) => (dx / w * 5).floor().clamp(0, 4);

        return GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTapDown: (d) => onChanged(slotAt(d.localPosition.dx)),
          onHorizontalDragUpdate: (d) => onChanged(slotAt(d.localPosition.dx)),
          child: SizedBox(
            height: 44,
            width: double.infinity,
            child: Stack(
              alignment: Alignment.center,
              children: [
                // Hairline track behind the dots — subtle drag affordance.
                Container(
                  height: 1,
                  color: brand.inkSoft.withValues(alpha: 0.3),
                ),
                Row(
                  children: [
                    for (int i = 0; i < 5; i++)
                      Expanded(
                        child: Center(
                          child: AnimatedContainer(
                            duration: const Duration(milliseconds: 180),
                            curve: Curves.easeOut,
                            width: _sizes[i],
                            height: _sizes[i],
                            decoration: BoxDecoration(
                              shape: BoxShape.circle,
                              color: value == i
                                  ? brand.accentHi
                                  : brand.inkSoft.withValues(alpha: 0.45),
                              boxShadow: value == i
                                  ? [
                                      BoxShadow(
                                        color: brand.accentHi.withValues(
                                          alpha: 0.4,
                                        ),
                                        blurRadius: 14,
                                        offset: const Offset(0, 4),
                                      ),
                                    ]
                                  : null,
                            ),
                          ),
                        ),
                      ),
                  ],
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}
