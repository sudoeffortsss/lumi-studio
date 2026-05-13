import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';

import '../../l10n/app_localizations.dart';
import '../screens/legal_screen.dart';
import 'pill_button.dart';
import 'tokens.dart';

/// One-time-per-session consent prompt shown before any selfie is sent
/// to Google's Gemini API for AI makeup generation.
///
/// **Why this exists:** Apple App Review Guideline 5.1.2(i) (effective
/// 2025-11-13) requires apps to (a) explicitly name the third-party AI
/// service that will receive user data, (b) describe what data is sent,
/// and (c) obtain explicit consent BEFORE the data leaves the device.
/// Coverage via Privacy Policy link alone is no longer sufficient under
/// the new rule. This dialog is the in-app consent surface paired with
/// the Privacy Policy / Terms of Service updates on 2026-05-10.
///
/// **Persistence model (V1):** consent is tracked in-memory on
/// `ProfileStore.aiConsentGivenInSession`. The dialog re-shows on the
/// next cold launch. This is intentionally conservative for V1
/// compliance review; V1.1 can persist to the backend `users` table
/// once a migration ships.
///
/// **Behavior:**
///   - barrierDismissible: false — user MUST tap Cancel or Agree
///   - back button / system gesture: blocked via PopScope
///   - Cancel → returns false; caller should not proceed with upload
///   - I Agree → returns true; caller sets the consent flag and continues
class AIConsentDialog extends StatelessWidget {
  const AIConsentDialog({super.key});

  /// Convenience helper: show the dialog and return whether the user
  /// agreed. Use this at the call site rather than constructing the
  /// dialog widget directly.
  static Future<bool> show(BuildContext context) async {
    final agreed = await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      barrierColor: Colors.black.withValues(alpha: 0.4),
      builder: (_) => const AIConsentDialog(),
    );
    return agreed ?? false;
  }

  @override
  Widget build(BuildContext context) {
    return PopScope(
      canPop: false,
      child: Dialog(
        backgroundColor: Colors.transparent,
        insetPadding: const EdgeInsets.symmetric(
          horizontal: AppSpace.xl,
          vertical: AppSpace.xxl,
        ),
        child: Container(
          decoration: BoxDecoration(
            color: Colors.white,
            borderRadius: BorderRadius.circular(AppRadius.lg),
            boxShadow: [
              BoxShadow(
                color: Colors.black.withValues(alpha: 0.18),
                blurRadius: 32,
                offset: const Offset(0, 12),
              ),
            ],
          ),
          padding: const EdgeInsets.fromLTRB(
            AppSpace.xl,
            AppSpace.xl,
            AppSpace.xl,
            AppSpace.lg,
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              // Text-content group gets extra horizontal padding so the
              // copy breathes away from the card's left/right edges.
              // Buttons sit OUTSIDE this Padding so they keep their
              // full pill width flush with the card's inner gutter.
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: AppSpace.sm),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    // Small eyebrow icon row — signals this is an info /
                    // permission moment, not an error.
                    Row(
                      children: [
                        Container(
                          width: 36,
                          height: 36,
                          decoration: BoxDecoration(
                            color: brand.accentHi.withValues(alpha: 0.12),
                            shape: BoxShape.circle,
                          ),
                          child: Icon(
                            Icons.auto_awesome_rounded,
                            color: brand.accent,
                            size: 20,
                          ),
                        ),
                        const SizedBox(width: AppSpace.sm),
                        Expanded(
                          child: Text(
                            AppLocalizations.of(context)!.aiConsentTitle,
                            style: GoogleFonts.urbanist(
                              fontSize: 17,
                              fontWeight: FontWeight.w700,
                              color: brand.ink,
                              height: 1.2,
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: AppSpace.md),

                    // Headline body copy — names Google specifically per
                    // 5.1.2(i).
                    Text(
                      AppLocalizations.of(context)!.aiConsentBody1,
                      style: GoogleFonts.urbanist(
                        fontSize: 14,
                        fontWeight: FontWeight.w400,
                        color: brand.ink,
                        height: 1.45,
                      ),
                    ),
                    const SizedBox(height: AppSpace.sm),

                    // Secondary clarifying line — addresses the "is my photo
                    // used for training" concern explicitly, which is the
                    // most common Apple reviewer + user question.
                    Text(
                      AppLocalizations.of(context)!.aiConsentBody2,
                      style: GoogleFonts.urbanist(
                        fontSize: 13,
                        fontWeight: FontWeight.w400,
                        color: brand.inkSoft,
                        height: 1.45,
                      ),
                    ),
                    const SizedBox(height: AppSpace.md),

                    // Inline link to the Privacy Policy. Apple 5.1.2(i) lets
                    // the dialog be the primary consent surface, but linking
                    // the policy here is good hygiene + lets curious users
                    // dig deeper without leaving the consent flow.
                    GestureDetector(
                      onTap: () {
                        Navigator.of(context).push(
                          MaterialPageRoute(
                            builder: (_) => LegalScreen(
                              title: AppLocalizations.of(
                                context,
                              )!.legalPrivacyPolicyTitle,
                              assetPath: 'assets/legal/privacy_policy.txt',
                            ),
                          ),
                        );
                      },
                      behavior: HitTestBehavior.opaque,
                      child: Text(
                        AppLocalizations.of(context)!.aiConsentPrivacyLink,
                        style: GoogleFonts.urbanist(
                          fontSize: 13,
                          fontWeight: FontWeight.w600,
                          color: brand.accent,
                          height: 1.3,
                          decoration: TextDecoration.underline,
                          decorationColor: brand.accent.withValues(alpha: 0.5),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: AppSpace.xl),

              // Primary action: I Agree, Continue. Apple wants the
              // consent action to be an affirmative tap, not a default
              // pre-selection.
              PillButton(
                label: AppLocalizations.of(context)!.aiConsentAgree,
                expand: true,
                onPressed: () => Navigator.of(context).pop(true),
              ),
              const SizedBox(height: AppSpace.sm),

              // Secondary action: Cancel. Text-only button so the
              // primary CTA visually dominates; Apple is fine with this
              // hierarchy as long as both options are reachable.
              TextButton(
                onPressed: () => Navigator.of(context).pop(false),
                style: TextButton.styleFrom(
                  minimumSize: const Size.fromHeight(44),
                  foregroundColor: brand.inkSoft,
                ),
                child: Text(
                  AppLocalizations.of(context)!.commonCancel,
                  style: GoogleFonts.urbanist(
                    fontSize: 14,
                    fontWeight: FontWeight.w600,
                    color: brand.inkSoft,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
