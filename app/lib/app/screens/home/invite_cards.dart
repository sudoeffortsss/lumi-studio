import 'package:flutter/material.dart';
import 'package:flutter_animate/flutter_animate.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../../l10n/app_localizations.dart';
import '../../state/entitlement_store.dart';
import '../../ui/creator_handles_sheet.dart';
import '../../ui/frosted_card.dart';
import '../../ui/tokens.dart';
import '../feedback_survey_screen.dart';

/// Home reward card — the standing entry to the one-time +10-free-looks
/// survey. This is the safety net for the auto-prompt wall: dismissing the
/// wall with "Maybe later" latches [EntitlementStore.firstFeedbackPromptShown]
/// so the wall never re-fires, and this card is how such a user still finds
/// (and claims) the reward.
///
/// Visible ONLY while the +10 is still claimable, gated on the SERVER signal
/// [EntitlementStore.shouldPromptFeedback] (`total_generations >= 1 AND
/// feedback_submitted_at IS null`), the same verdict the wall uses. It
/// collapses to zero height the instant the reward is claimed (submit stamps
/// `feedback_submitted_at` and the signal flips false) and for a brand-new
/// user who has not generated yet, so we never advertise a reward we cannot
/// confirm. `maybeOf` + null-false: a missing scope hides the card.
///
/// **Surface**: joins the [SuggestionBoxCard] / [ForCreatorsCard] family
/// exactly (FrostedCard, AppRadius.md, same gutter, same asymmetric padding,
/// 26pt accent leading glyph, 18pt inkSoft trailing chevron). It differs only
/// by its gift glyph and reward copy, so it reads as a sibling in the stack,
/// never a new material. Tap opens the FULL survey (the richest feedback for
/// the one rewarded submission); the grant itself is card-agnostic.
class EarnLooksCard extends StatelessWidget {
  const EarnLooksCard({super.key});

  @override
  Widget build(BuildContext context) {
    final entitlement = EntitlementScope.maybeOf(context);
    // Only surface while the one-time reward is still claimable. This also
    // registers a dependency, so the card disappears the moment the submit
    // stamps feedback_submitted_at and shouldPromptFeedback flips false.
    if (entitlement?.shouldPromptFeedback != true) {
      return const SizedBox.shrink();
    }
    final l10n = AppLocalizations.of(context)!;
    final gutter = Responsive.gutter(context);

    return Padding(
      padding: EdgeInsets.fromLTRB(gutter, 0, gutter, AppSpace.md),
      child: GestureDetector(
        onTap: () => FeedbackSurveyScreen.show(context),
        behavior: HitTestBehavior.opaque,
        child: FrostedCard(
          radius: AppRadius.md,
          padding: const EdgeInsets.fromLTRB(
            AppSpace.md,
            AppSpace.md,
            AppSpace.xs,
            AppSpace.md,
          ),
          child: Row(
            children: [
              Icon(
                Icons.card_giftcard_rounded,
                size: 26,
                color: brand.accent,
              ),
              const SizedBox(width: AppSpace.md),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text.rich(
                      TextSpan(
                        text: l10n.homeEarnLooksCardTitle,
                        style: appText(15, FontWeight.w500, color: brand.ink),
                      ),
                    ),
                    const SizedBox(height: 3),
                    Text.rich(
                      TextSpan(
                        text: l10n.homeEarnLooksCardBody,
                        style: appText(
                          12.5,
                          FontWeight.w400,
                          color: brand.ink,
                          height: 1.35,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              // Passive chevron: the whole card is the tap target, same as
              // SuggestionBoxCard. Non-dismissible — the card removes itself
              // when the reward is claimed, so there is nothing to dismiss.
              Padding(
                padding: const EdgeInsets.all(AppSpace.sm),
                child: Icon(
                  Icons.chevron_right_rounded,
                  size: 18,
                  color: brand.inkSoft,
                ),
              ),
            ],
          ),
        ),
      ),
    ).animate().fadeIn(duration: 300.ms);
  }
}

/// Home suggestion-box card — the permanent entry point to the daily
/// "what should Lumi build next?" note. Opens the survey in
/// `suggestionOnly` mode (the single suggestion category + the free-text
/// box), NOT the full diagnostic audit — that longer form stays in
/// Settings where the user opts into it deliberately.
///
/// Always shown. Unlike [ForCreatorsCard] this card is NOT dismissible
/// and carries no prefs state: the suggestion box is a standing invitation
/// and a user who skipped it yesterday may well have something to say
/// today. It therefore renders unconditionally — no null-while-loading
/// pass, no zero-height branch.
///
/// **Surface**: mirrors [ForCreatorsCard] exactly — same FrostedCard,
/// same `AppRadius.md`, same gutter, same asymmetric padding, same 26pt
/// accent leading icon, same trailing 18pt `inkSoft` glyph inside an
/// `AppSpace.sm` pad. The two sit back to back, so any divergence in
/// opacity / radius / blur would fork them into two visibly different
/// materials. No new tone is introduced here; every value is lifted from
/// the sibling.
///
/// **Suggestion-only, always neutral (post-2026-07-27 re-scope).** The
/// one-time +10-free-looks reward ask now lives in its own [EarnLooksCard]
/// directly above this one, so this card no longer swaps copy on the reward
/// state. It is the standing "leave a suggestion" box and always opens the
/// survey in `suggestionOnly` mode. The first submission through EITHER card
/// still grants the bonus server-side (the grant is keyed on the first
/// `/api/feedback` post while `feedback_submitted_at` is null, not on which
/// card opened it), so routing a not-yet-rewarded user through here never
/// costs them the +10.
class SuggestionBoxCard extends StatelessWidget {
  const SuggestionBoxCard({super.key});

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final gutter = Responsive.gutter(context);

    return Padding(
      padding: EdgeInsets.fromLTRB(gutter, 0, gutter, AppSpace.md),
      child: GestureDetector(
        // Always the standing suggestion box. The rewarded full-survey ask
        // lives in EarnLooksCard above; either path grants the one-time +10
        // on the first submission, so this lighter entry never costs it.
        onTap: () => FeedbackSurveyScreen.show(context, suggestionOnly: true),
        behavior: HitTestBehavior.opaque,
        child: FrostedCard(
          radius: AppRadius.md,
          // Identical geometry to ForCreatorsCard: the tighter right
          // inset pairs with the trailing glyph's own AppSpace.sm pad so
          // both cards land their trailing icon on the same x.
          padding: const EdgeInsets.fromLTRB(
            AppSpace.md,
            AppSpace.md,
            AppSpace.xs,
            AppSpace.md,
          ),
          child: Row(
            children: [
              Icon(
                Icons.lightbulb_outline_rounded,
                size: 26,
                color: brand.accent,
              ),
              const SizedBox(width: AppSpace.md),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    // Text.rich for the same reason as the creator card:
                    // on a real iPhone a plain Text drifts our light
                    // weights heavier; span styles are composited in the
                    // engine and honour the requested weight.
                    Text.rich(
                      TextSpan(
                        text: l10n.homeSuggestionCardTitle,
                        style: appText(
                          15,
                          FontWeight.w500,
                          color: brand.ink,
                        ),
                      ),
                    ),
                    const SizedBox(height: 3),
                    Text.rich(
                      TextSpan(
                        text: l10n.homeSuggestionCardBody,
                        style: appText(
                          12.5,
                          FontWeight.w400,
                          color: brand.ink,
                          height: 1.35,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              // Non-dismissible: where the creator card puts a ✕ with its
              // own gesture target, this slot is a passive chevron. Same
              // size / color / padding, so the two rows stay aligned; the
              // whole card is the tap target.
              Padding(
                padding: const EdgeInsets.all(AppSpace.sm),
                child: Icon(
                  Icons.chevron_right_rounded,
                  size: 18,
                  color: brand.inkSoft,
                ),
              ),
            ],
          ),
        ),
      ),
    ).animate().fadeIn(duration: 300.ms);
  }
}

/// Home "For creators" card — a soft, dismissible nudge inviting content
/// creators to register their handle so the team can reach out about
/// paid partnerships. Sits just below Today's Edit on the Today tab.
///
/// Deliberately NOT a blocking modal (2026-05-25 decision): a creator
/// self-selects and taps it; a non-creator scrolls past at zero cost.
/// Shown to every post-onboarding user until they either tap through and
/// save a handle or dismiss it with the ✕. State is one SharedPreferences
/// flag, [creatorCardDismissedPrefKey], shared with the creator-handle
/// sheet — so saving a handle from anywhere (here or the Settings row)
/// also retires this card.
class ForCreatorsCard extends StatefulWidget {
  const ForCreatorsCard({super.key});

  @override
  State<ForCreatorsCard> createState() => _ForCreatorsCardState();
}

class _ForCreatorsCardState extends State<ForCreatorsCard> {
  /// null while the pref is still being read (render nothing, no flash);
  /// true = dismissed or handle already saved (render nothing);
  /// false = show the card.
  bool? _dismissed;

  @override
  void initState() {
    super.initState();
    _loadDismissed();
  }

  Future<void> _loadDismissed() async {
    bool dismissed = false;
    try {
      final prefs = await SharedPreferences.getInstance();
      dismissed = prefs.getBool(creatorCardDismissedPrefKey) ?? false;
    } catch (_) {
      // Fail-soft: if prefs can't be read, show the card.
    }
    if (!mounted) return;
    setState(() => _dismissed = dismissed);
  }

  Future<void> _dismiss() async {
    setState(() => _dismissed = true);
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setBool(creatorCardDismissedPrefKey, true);
    } catch (_) {
      // Non-fatal: worst case the card returns on the next cold start.
    }
  }

  Future<void> _openSheet() async {
    final saved = await showCreatorHandlesSheet(context);
    // The sheet writes the dismiss flag itself on a successful save;
    // mirror it into local state so the card vanishes without a reload.
    if (saved == true && mounted) setState(() => _dismissed = true);
  }

  @override
  Widget build(BuildContext context) {
    // Still loading, or already resolved → occupy zero space.
    if (_dismissed != false) return const SizedBox.shrink();

    final l10n = AppLocalizations.of(context)!;
    final gutter = Responsive.gutter(context);
    return Padding(
      padding: EdgeInsets.fromLTRB(gutter, 0, gutter, AppSpace.md),
      child: GestureDetector(
        onTap: _openSheet,
        behavior: HitTestBehavior.opaque,
        child: FrostedCard(
          radius: AppRadius.md,
          // Tighter on the right so the dismiss ✕ (which carries its own
          // padding for a comfortable tap target) sits near the corner.
          padding: const EdgeInsets.fromLTRB(
            AppSpace.md,
            AppSpace.md,
            AppSpace.xs,
            AppSpace.md,
          ),
          child: Row(
            children: [
              Icon(
                Icons.alternate_email_rounded,
                size: 26,
                color: brand.accent,
              ),
              const SizedBox(width: AppSpace.md),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    // Text.rich, not plain Text: on a real iPhone a
                    // plain Text renders our light weights heavier than
                    // asked (it drifts toward the system font). Span
                    // styles are composited in the engine, which honours
                    // the weight — same fix as the onboarding title.
                    Text.rich(
                      TextSpan(
                        text: l10n.creatorCardTitle,
                        style: appText(
                          15,
                          FontWeight.w500,
                          color: brand.ink,
                        ),
                      ),
                    ),
                    const SizedBox(height: 3),
                    Text.rich(
                      TextSpan(
                        text: l10n.creatorCardBody,
                        style: appText(
                          12.5,
                          FontWeight.w400,
                          color: brand.ink,
                          height: 1.35,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              // Dismiss ✕ — its own gesture target, so tapping it closes
              // the card instead of falling through to _openSheet. The
              // generous padding gives it a comfortable tap target.
              GestureDetector(
                onTap: _dismiss,
                behavior: HitTestBehavior.opaque,
                child: Padding(
                  padding: const EdgeInsets.all(AppSpace.sm),
                  child: Icon(
                    Icons.close_rounded,
                    size: 18,
                    color: brand.inkSoft,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    ).animate().fadeIn(duration: 300.ms);
  }
}
