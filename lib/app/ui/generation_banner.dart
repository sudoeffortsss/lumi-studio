import 'package:flutter/material.dart';

import '../../l10n/app_localizations.dart';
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

    // Suppress the "Your look is ready" success toast — completion is
    // already discoverable by returning to FullLookScreen (or via the
    // Wardrobe tab). Also suppress the red error toast when the
    // failure is a paywall-routing entitlement gate (trial_exhausted /
    // needs_paywall / period_cap_hit) — PaywallScreen is already
    // covering the user's view in those cases and a stacked red
    // "Generation failed" toast on top of it reads like a real AI
    // failure (which it isn't). The banner only earns its space when
    // there's actual work in flight or a non-entitlement failure.
    final showBanner = job != null &&
        job.status != GenerationStatus.complete &&
        !(job.status == GenerationStatus.failed && job.paywallReason != null);

    return Stack(
      children: [
        child,
        if (showBanner)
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
    final l10n = AppLocalizations.of(context)!;
    final (label, icon, tone) = switch (job.status) {
      GenerationStatus.uploading =>
        (l10n.generationBannerUploading, Icons.cloud_upload_outlined, _Tone.working),
      GenerationStatus.generating =>
        (l10n.generationBannerCreating, Icons.brush_outlined, _Tone.working),
      GenerationStatus.complete =>
        (l10n.generationBannerReady, Icons.check_circle_outline, _Tone.done),
      GenerationStatus.failed =>
        (l10n.generationBannerFailed, Icons.error_outline, _Tone.error),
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
    // Resume the in-flight job's exact look — job.templateId is the
    // 1:1 stable id (== look bundle id), no need to detour through
    // archetype's primary lookup. This means γ doubles resume to the
    // specific variant the user kicked off (Burgundy stays Burgundy,
    // not Rouge primary).
    navigator.push(MaterialPageRoute(
      builder: (_) => FullLookScreen(lookBundleId: job.templateId),
    ));
  }
}

enum _Tone { working, done, error }
