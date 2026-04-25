import 'package:flutter/material.dart';
import 'package:flutter_animate/flutter_animate.dart';
import '../data/archetype_repository.dart';
import '../models/persona_result.dart';
import '../state/profile_store.dart';
import '../state/results_store.dart';
import '../ui/frosted_card.dart';
import '../ui/glow_backdrop.dart';
import '../ui/pill_button.dart';
import '../ui/tokens.dart';
import 'onboarding_name_screen.dart';
import 'quiz_screen.dart';
import 'result_screen.dart';

class HomeScreen extends StatelessWidget {
  const HomeScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final store = ResultsScope.of(context);
    final latest = store.latest;
    final past = store.history.length > 1
        ? store.history.sublist(1)
        : const <PersonaResult>[];

    return Scaffold(
      body: Stack(
        fit: StackFit.expand,
        children: [
          const GlowBackdrop(),
          SafeArea(
            child: CustomScrollView(
              slivers: [
                SliverToBoxAdapter(
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(
                        AppSpace.xl, AppSpace.md, AppSpace.xl, 0),
                    child: _Header(),
                  ),
                ),
                SliverToBoxAdapter(
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(AppSpace.xl,
                        AppSpace.xl, AppSpace.xl, AppSpace.md),
                    child: latest == null
                        ? _EmptyHero(
                            onStart: () => _openQuiz(context),
                          )
                        : _CurrentPersonaCard(
                            result: latest,
                            onTap: () => _openResult(context, latest, false),
                            onRetake: () => _openQuiz(context),
                          ),
                  ),
                ),
                SliverToBoxAdapter(
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(
                        AppSpace.xl, AppSpace.lg, AppSpace.xl, AppSpace.sm),
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Text('PAST RESULTS', style: AppText.eyebrow()),
                        Text(
                          past.isEmpty ? '—' : '${past.length}',
                          style: AppText.label(),
                        ),
                      ],
                    ),
                  ),
                ),
                if (past.isEmpty)
                  SliverToBoxAdapter(
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                          horizontal: AppSpace.xl, vertical: AppSpace.md),
                      child: FrostedCard(
                        padding: const EdgeInsets.all(AppSpace.lg),
                        child: Text(
                          'No past results yet. Retake the quiz when your mood shifts — we\'ll keep every one here.',
                          style: AppText.bodySoft(),
                        ),
                      ),
                    ),
                  )
                else
                  SliverList.separated(
                    itemCount: past.length,
                    separatorBuilder: (_, __) =>
                        const SizedBox(height: AppSpace.sm),
                    itemBuilder: (_, i) => Padding(
                      padding: const EdgeInsets.symmetric(
                          horizontal: AppSpace.xl),
                      child: _PastRow(
                        result: past[i],
                        onTap: () =>
                            _openResult(context, past[i], false),
                      ).animate().fadeIn(
                          delay: (60 * i).ms, duration: 320.ms),
                    ),
                  ),
                const SliverToBoxAdapter(child: SizedBox(height: 112)),
              ],
            ),
          ),
        ],
      ),
    );
  }

  void _openQuiz(BuildContext context) {
    Navigator.of(context).push(
      MaterialPageRoute(builder: (_) => const QuizScreen()),
    );
  }

  void _openResult(
      BuildContext context, PersonaResult r, bool isFresh) {
    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => ResultScreen(result: r, isFreshResult: isFresh),
      ),
    );
  }
}

class _Header extends StatelessWidget {
  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisAlignment: MainAxisAlignment.spaceBetween,
      children: [
        Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('APRICOT GLOW', style: AppText.eyebrow()),
            const SizedBox(height: 4),
            Text('Your personas', style: AppText.title()),
          ],
        ),
        Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            // TEMP dev-only — wipe in-memory profile and jump back to
            // the very start of onboarding (name → selfie). Lets us
            // re-test the first-run flow without nuking server state.
            // Remove (button + import + ProfileStore.resetLocal) once
            // the onboarding path is stable.
            const _DevResetButton(),
            const SizedBox(width: AppSpace.sm),
            Container(
              width: 44,
              height: 44,
              decoration: BoxDecoration(
                color: Colors.white,
                borderRadius: BorderRadius.circular(AppRadius.pill),
                boxShadow: const [AppShadow.soft],
              ),
              alignment: Alignment.center,
              child: Text('h',
                  style: AppText.subtitle().copyWith(
                    color: brand.accent,
                    fontWeight: FontWeight.w600,
                    height: 1.0,
                  )),
            ),
          ],
        ),
      ],
    );
  }
}

class _DevResetButton extends StatelessWidget {
  const _DevResetButton();

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: () {
        ProfileScope.of(context).resetLocal();
        Navigator.of(context).pushAndRemoveUntil(
          MaterialPageRoute(builder: (_) => const OnboardingNameScreen()),
          (_) => false,
        );
      },
      behavior: HitTestBehavior.opaque,
      child: Container(
        height: 32,
        padding: const EdgeInsets.symmetric(horizontal: AppSpace.sm),
        decoration: BoxDecoration(
          color: brand.ink.withValues(alpha: 0.08),
          borderRadius: BorderRadius.circular(AppRadius.pill),
          border: Border.all(
            color: brand.ink.withValues(alpha: 0.18),
            width: 0.6,
          ),
        ),
        alignment: Alignment.center,
        child: Text(
          'DEV · reset',
          style: AppText.eyebrow().copyWith(
            color: brand.inkSoft,
            fontSize: 10,
            letterSpacing: 1.6,
          ),
        ),
      ),
    );
  }
}

class _CurrentPersonaCard extends StatelessWidget {
  final PersonaResult result;
  final VoidCallback onTap;
  final VoidCallback onRetake;
  const _CurrentPersonaCard({
    required this.result,
    required this.onTap,
    required this.onRetake,
  });

  @override
  Widget build(BuildContext context) {
    final bundle = ArchetypeScope.of(context).bundle(result.archetypeId);
    final title = bundle?.title ?? '';
    final subtitle = bundle?.subtitle ?? '';
    return GestureDetector(
      onTap: onTap,
      behavior: HitTestBehavior.opaque,
      child: Container(
        padding: const EdgeInsets.all(AppSpace.xl),
        decoration: BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: [brand.accent, brand.accentHi],
          ),
          borderRadius: BorderRadius.circular(AppRadius.lg),
          boxShadow: [
            BoxShadow(
              color: brand.accent.withValues(alpha: 0.28),
              blurRadius: 32,
              offset: const Offset(0, 16),
            ),
          ],
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('CURRENT',
                style: AppText.eyebrow().copyWith(
                  color: Colors.white.withValues(alpha: 0.85),
                )),
            const SizedBox(height: AppSpace.lg),
            Text(title,
                style: AppText.display()
                    .copyWith(color: Colors.white)),
            const SizedBox(height: AppSpace.sm),
            _SubtitleTag(text: subtitle),
            const SizedBox(height: AppSpace.xl),
            Row(
              children: [
                _MiniStat(label: 'Presence', value: result.presence),
                const SizedBox(width: AppSpace.md),
                _MiniStat(label: 'Softness', value: result.softness),
                const SizedBox(width: AppSpace.md),
                _MiniStat(label: 'Refinement', value: result.refinement),
              ],
            ),
            const SizedBox(height: AppSpace.xl),
            Row(
              children: [
                Expanded(
                  child: _InnerPill(
                    label: 'Retake quiz',
                    dark: true,
                    onTap: onRetake,
                  ),
                ),
                const SizedBox(width: AppSpace.sm),
                Expanded(
                  child: _InnerPill(
                    label: 'Open',
                    onTap: onTap,
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class _SubtitleTag extends StatelessWidget {
  final String text;
  const _SubtitleTag({required this.text});

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(
          horizontal: AppSpace.md, vertical: AppSpace.xs),
      decoration: BoxDecoration(
        color: Colors.white.withValues(alpha: 0.22),
        borderRadius: BorderRadius.circular(AppRadius.pill),
        border: Border.all(
          color: Colors.white.withValues(alpha: 0.35),
          width: 0.5,
        ),
      ),
      child: Text(
        text,
        style: AppText.body().copyWith(
          color: Colors.white,
          fontWeight: FontWeight.w500,
          fontSize: 14,
        ),
      ),
    );
  }
}

class _InnerPill extends StatelessWidget {
  final String label;
  final VoidCallback onTap;
  final bool dark;
  const _InnerPill({
    required this.label,
    required this.onTap,
    this.dark = false,
  });

  @override
  Widget build(BuildContext context) {
    final bg = dark
        ? Colors.black.withValues(alpha: 0.18)
        : Colors.white;
    final fg = dark ? Colors.white : brand.accent;
    return GestureDetector(
      onTap: onTap,
      behavior: HitTestBehavior.opaque,
      child: Container(
        height: 44,
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color: bg,
          borderRadius: BorderRadius.circular(AppRadius.pill),
        ),
        child: Text(label,
            style: AppText.button().copyWith(
              color: fg,
              fontSize: 14,
            )),
      ),
    );
  }
}

class _MiniStat extends StatelessWidget {
  final String label;
  final double value;
  const _MiniStat({required this.label, required this.value});

  @override
  Widget build(BuildContext context) {
    return Expanded(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(label.toUpperCase(),
              style: AppText.eyebrow()
                  .copyWith(color: Colors.white.withValues(alpha: 0.85))),
          const SizedBox(height: 6),
          Text('${(value * 100).round()}',
              style: AppText.subtitle().copyWith(
                color: Colors.white,
                fontWeight: FontWeight.w600,
              )),
          const SizedBox(height: 6),
          ClipRRect(
            borderRadius: BorderRadius.circular(99),
            child: LinearProgressIndicator(
              value: value.clamp(0.0, 1.0),
              minHeight: 3,
              backgroundColor: Colors.white.withValues(alpha: 0.28),
              valueColor:
                  const AlwaysStoppedAnimation(Colors.white),
            ),
          ),
        ],
      ),
    );
  }
}

class _EmptyHero extends StatelessWidget {
  final VoidCallback onStart;
  const _EmptyHero({required this.onStart});

  @override
  Widget build(BuildContext context) {
    return SolidCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('NO PERSONA YET', style: AppText.eyebrow()),
          const SizedBox(height: AppSpace.sm),
          Text('Take the quiz', style: AppText.title()),
          const SizedBox(height: AppSpace.xs),
          Text(
            'Six quick questions to surface your current beauty persona.',
            style: AppText.bodySoft(),
          ),
          const SizedBox(height: AppSpace.lg),
          PillButton(
            label: 'Start the quiz',
            trailingIcon: Icons.arrow_forward_rounded,
            onPressed: onStart,
          ),
        ],
      ),
    );
  }
}

class _PastRow extends StatelessWidget {
  final PersonaResult result;
  final VoidCallback onTap;
  const _PastRow({required this.result, required this.onTap});

  @override
  Widget build(BuildContext context) {
    final bundle = ArchetypeScope.of(context).bundle(result.archetypeId);
    final title = bundle?.title ?? '';
    final subtitle = bundle?.subtitle ?? '';
    final initial = title.isNotEmpty
        ? title.substring(0, 1).toUpperCase()
        : '?';
    return GestureDetector(
      onTap: onTap,
      behavior: HitTestBehavior.opaque,
      child: SolidCard(
        padding: const EdgeInsets.symmetric(
            horizontal: AppSpace.lg, vertical: AppSpace.md),
        child: Row(
          children: [
            Container(
              width: 44,
              height: 44,
              alignment: Alignment.center,
              decoration: BoxDecoration(
                color: brand.bg1,
                borderRadius: BorderRadius.circular(AppRadius.md),
              ),
              child: Text(initial,
                  style: AppText.labelStrong().copyWith(
                    color: brand.accent,
                    fontSize: 16,
                    fontWeight: FontWeight.w600,
                  )),
            ),
            const SizedBox(width: AppSpace.md),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(title,
                      style: AppText.labelStrong()
                          .copyWith(fontSize: 16)),
                  const SizedBox(height: 2),
                  Text(
                    '$subtitle · ${_relative(result.takenAt)}',
                    style: AppText.label(),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ],
              ),
            ),
            Icon(Icons.chevron_right_rounded,
                color: brand.inkSoft, size: 22),
          ],
        ),
      ),
    );
  }

  String _relative(DateTime t) {
    final diff = DateTime.now().difference(t);
    if (diff.inDays >= 30) {
      final m = (diff.inDays / 30).round();
      return '$m ${m == 1 ? "month" : "months"} ago';
    }
    if (diff.inDays >= 1) {
      return '${diff.inDays} ${diff.inDays == 1 ? "day" : "days"} ago';
    }
    if (diff.inHours >= 1) {
      return '${diff.inHours} ${diff.inHours == 1 ? "hour" : "hours"} ago';
    }
    return 'Just now';
  }
}
