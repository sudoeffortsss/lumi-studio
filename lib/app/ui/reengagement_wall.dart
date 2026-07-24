import 'package:flutter/material.dart';

import '../../l10n/app_localizations.dart';
import '../screens/feedback_survey_screen.dart';
import 'glow_backdrop.dart';
import 'lumi.dart';
import 'pill_button.dart';
import 'tokens.dart';

/// Full-screen re-engagement wall pitching the one-time feedback survey
/// (+10 free looks). The first-survey nudge that used to live as a top
/// capsule on FullLookScreen now lives here, auto-shown once on Home
/// when the server signals the user qualifies (see [HomeScreen] and
/// [EntitlementStore.shouldPromptFeedback] / [firstFeedbackPromptShown]).
///
/// Pushed as a fullscreen [MaterialPageRoute] (a fullscreenDialog) — NOT
/// a [ShellRoute]: ShellRoute is reserved for MainShell, and a screen
/// pushed ON TOP of MainShell must stay a MaterialPageRoute or MainShell
/// silently drops off the delegated back-swipe-parallax path (see
/// shell_route.dart invariants).
///
/// Visual language: [GlowBackdrop] behind, centered content, the Lumi
/// mascot, a headline + subline, a primary [PillButton] ("Start") and a
/// text [GhostButton] ("Maybe later"). All copy via l10n.
class ReengagementWall extends StatelessWidget {
  const ReengagementWall({super.key});

  /// Open the wall. Resolves when it is dismissed (Start opens the survey
  /// and pops; Maybe later just pops). Mirrors [FeedbackSurveyScreen.show].
  static Future<void> show(BuildContext context) {
    return Navigator.of(context).push<void>(
      MaterialPageRoute<void>(
        fullscreenDialog: true,
        builder: (_) => const ReengagementWall(),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    return Scaffold(
      backgroundColor: Colors.transparent,
      body: Stack(
        fit: StackFit.expand,
        children: [
          const GlowBackdrop(),
          SafeArea(
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: AppSpace.xl),
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  // Canonical halo'd Lumi (0.8125 face/outer ratio).
                  const Center(child: Lumi(size: 150, mascotSize: 122)),
                  const SizedBox(height: AppSpace.xxl),
                  Text(
                    l10n.reengagementWallTitle,
                    textAlign: TextAlign.center,
                    style: appText(
                      28,
                      FontWeight.w600,
                      color: brand.ink,
                      height: 1.2,
                    ),
                  ),
                  const SizedBox(height: AppSpace.md),
                  Text(
                    l10n.reengagementWallBody,
                    textAlign: TextAlign.center,
                    style: AppText.bodySoft(),
                  ),
                  const SizedBox(height: AppSpace.xxl),
                  PillButton(
                    label: l10n.reengagementWallStartCta,
                    trailingIcon: Icons.arrow_forward_rounded,
                    onPressed: () {
                      // Pop the wall, then open the FULL survey on the same
                      // navigator. `navigator.context` (captured before pop)
                      // stays valid and sits under EntitlementScope /
                      // LocaleScope, which the survey needs — this widget's
                      // own context is defunct the instant we pop.
                      final navigator = Navigator.of(context);
                      navigator.pop();
                      FeedbackSurveyScreen.show(navigator.context);
                    },
                  ),
                  const SizedBox(height: AppSpace.xs),
                  GhostButton(
                    label: l10n.reengagementWallLaterCta,
                    onPressed: () => Navigator.of(context).pop(),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}
