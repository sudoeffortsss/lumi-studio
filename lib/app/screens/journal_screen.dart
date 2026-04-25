import 'package:flutter/material.dart';
import 'package:flutter_animate/flutter_animate.dart';
import '../data/archetype_repository.dart';
import '../models/persona_result.dart';
import '../state/results_store.dart';
import '../ui/frosted_card.dart';
import '../ui/glow_backdrop.dart';
import '../ui/tokens.dart';
import 'result_screen.dart';

class JournalScreen extends StatelessWidget {
  const JournalScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final all = ResultsScope.of(context).history;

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
                        AppSpace.xl, AppSpace.md, AppSpace.xl, AppSpace.lg),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text('JOURNAL', style: AppText.eyebrow()),
                        const SizedBox(height: 4),
                        Text('Every persona', style: AppText.title()),
                        const SizedBox(height: AppSpace.xs),
                        Text(
                          all.isEmpty
                              ? 'Nothing here yet — take your first quiz to log a persona.'
                              : '${all.length} ${all.length == 1 ? "entry" : "entries"} — tap any to revisit.',
                          style: AppText.bodySoft(),
                        ),
                      ],
                    ),
                  ),
                ),
                if (all.isEmpty)
                  SliverToBoxAdapter(
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                          horizontal: AppSpace.xl, vertical: AppSpace.md),
                      child: FrostedCard(
                        padding: const EdgeInsets.all(AppSpace.lg),
                        child: Text(
                          'Your journal will fill up as moods shift. We keep every result.',
                          style: AppText.bodySoft(),
                        ),
                      ),
                    ),
                  )
                else
                  SliverList.separated(
                    itemCount: all.length,
                    separatorBuilder: (_, __) =>
                        const SizedBox(height: AppSpace.sm),
                    itemBuilder: (_, i) => Padding(
                      padding: const EdgeInsets.symmetric(
                          horizontal: AppSpace.xl),
                      child: _JournalRow(
                        result: all[i],
                        isLatest: i == 0,
                        onTap: () => Navigator.of(context).push(
                          MaterialPageRoute(
                            builder: (_) => ResultScreen(
                              result: all[i],
                              isFreshResult: false,
                            ),
                          ),
                        ),
                      ).animate().fadeIn(
                          delay: (50 * i).ms, duration: 300.ms),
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
}

class _JournalRow extends StatelessWidget {
  final PersonaResult result;
  final bool isLatest;
  final VoidCallback onTap;
  const _JournalRow({
    required this.result,
    required this.isLatest,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final bundle = ArchetypeScope.of(context).bundle(result.archetypeId);
    final title = bundle?.title ?? '';
    final subtitle = bundle?.subtitle ?? '';
    return GestureDetector(
      onTap: onTap,
      behavior: HitTestBehavior.opaque,
      child: SolidCard(
        padding: const EdgeInsets.all(AppSpace.lg),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Container(
              width: 52,
              height: 52,
              alignment: Alignment.center,
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.topLeft,
                  end: Alignment.bottomRight,
                  colors: [brand.accent, brand.accentHi],
                ),
                borderRadius: BorderRadius.circular(AppRadius.md),
              ),
              child: Text(
                title.isNotEmpty
                    ? title.substring(0, 1).toUpperCase()
                    : '?',
                style: AppText.subtitle().copyWith(
                  color: Colors.white,
                  fontWeight: FontWeight.w600,
                  height: 1.0,
                ),
              ),
            ),
            const SizedBox(width: AppSpace.md),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Flexible(
                        child: Text(
                          title,
                          style: AppText.subtitle()
                              .copyWith(fontSize: 18),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                      if (isLatest) ...[
                        const SizedBox(width: AppSpace.xs),
                        Container(
                          padding: const EdgeInsets.symmetric(
                              horizontal: 8, vertical: 2),
                          decoration: BoxDecoration(
                            color: brand.accent.withValues(alpha: 0.14),
                            borderRadius:
                                BorderRadius.circular(AppRadius.pill),
                          ),
                          child: Text(
                            'NOW',
                            style: AppText.eyebrow().copyWith(
                              fontSize: 10,
                              letterSpacing: 1.4,
                            ),
                          ),
                        ),
                      ],
                    ],
                  ),
                  const SizedBox(height: 2),
                  Text(
                    subtitle,
                    style: AppText.bodySoft().copyWith(fontSize: 14),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                  const SizedBox(height: AppSpace.xs),
                  Text(
                    _relative(result.takenAt),
                    style: AppText.label(),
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
