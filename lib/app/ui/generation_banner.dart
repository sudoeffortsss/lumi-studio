import 'package:flutter/material.dart';

import '../data/look_bundle_repository.dart';
import '../models/generation_job.dart';
import '../screens/full_look_screen.dart';
import '../state/generations_store.dart';
import 'tokens.dart';

/// App-wide banner that appears whenever a GenerationJob is running or
/// has finished but hasn't been returned-to yet. Tap-to-resume: jumps
/// back to the in-progress (or completed) FullLookScreen from wherever
/// the user currently is.
///
/// Inserted via [MaterialApp.builder] so it sits above every route
/// without every screen opting in.
class GenerationBanner extends StatelessWidget {
  const GenerationBanner({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    final store = GenerationsScope.of(context);
    final job = store.current;

    return Stack(
      children: [
        child,
        if (job != null)
          Positioned(
            top: MediaQuery.of(context).padding.top + 8,
            left: 12,
            right: 12,
            child: SafeArea(
              bottom: false,
              child: _JobChip(job: job, onDismiss: store.dismiss),
            ),
          ),
      ],
    );
  }
}

class _JobChip extends StatelessWidget {
  final GenerationJob job;
  final VoidCallback onDismiss;
  const _JobChip({required this.job, required this.onDismiss});

  @override
  Widget build(BuildContext context) {
    final (label, icon, tone) = switch (job.status) {
      GenerationStatus.uploading =>
        ('Uploading selfie…', Icons.cloud_upload_outlined, _Tone.working),
      GenerationStatus.generating =>
        ('Creating your look…', Icons.brush_outlined, _Tone.working),
      GenerationStatus.complete =>
        ('Your look is ready', Icons.check_circle_outline, _Tone.done),
      GenerationStatus.failed =>
        ('Generation failed', Icons.error_outline, _Tone.error),
    };

    final bg = switch (tone) {
      _Tone.working => brand.accentHi,
      _Tone.done => brand.accent,
      _Tone.error => const Color(0xFFC65858),
    };

    return Material(
      color: Colors.transparent,
      child: InkWell(
        borderRadius: BorderRadius.circular(AppRadius.pill),
        onTap: () => _resume(context, job),
        child: Container(
          padding: const EdgeInsets.symmetric(
              horizontal: AppSpace.md, vertical: AppSpace.sm),
          decoration: BoxDecoration(
            color: bg,
            borderRadius: BorderRadius.circular(AppRadius.pill),
            boxShadow: [
              BoxShadow(
                color: Colors.black.withValues(alpha: 0.18),
                blurRadius: 18,
                offset: const Offset(0, 6),
              ),
            ],
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (tone == _Tone.working)
                const SizedBox(
                  width: 16,
                  height: 16,
                  child: CircularProgressIndicator(
                    strokeWidth: 2,
                    valueColor: AlwaysStoppedAnimation<Color>(Colors.white),
                  ),
                )
              else
                Icon(icon, color: Colors.white, size: 18),
              const SizedBox(width: AppSpace.sm),
              Flexible(
                child: Text(
                  label,
                  style: AppText.labelStrong().copyWith(
                    color: Colors.white,
                    fontSize: 13,
                  ),
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              if (!job.isInFlight) ...[
                const SizedBox(width: AppSpace.sm),
                GestureDetector(
                  onTap: onDismiss,
                  behavior: HitTestBehavior.opaque,
                  child: const Icon(Icons.close, color: Colors.white, size: 16),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }

  void _resume(BuildContext context, GenerationJob job) {
    final navigator = Navigator.of(context, rootNavigator: true);
    // Job is archetype-keyed; resume always lands on that archetype's
    // primary look (γ: at most 2 looks per archetype, primary is the
    // canonical one). Bail silently if there's no bound look — the
    // banner stays visible, user can re-tap if state changes.
    final lookId = LookBundleScope.of(context)
        .primaryBundleFor(job.archetypeId)
        ?.id;
    if (lookId == null) return;
    navigator.push(MaterialPageRoute(
      builder: (_) => FullLookScreen(lookBundleId: lookId),
    ));
  }
}

enum _Tone { working, done, error }
