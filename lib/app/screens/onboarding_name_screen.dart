import 'package:flutter/foundation.dart' show kReleaseMode;
import 'package:flutter/material.dart';

import '../../l10n/app_localizations.dart';
import '../state/profile_store.dart';
import '../ui/frosted_mascot.dart';
import '../ui/glass_chip.dart';
import '../ui/glass_panel.dart';
import '../ui/shell_route.dart';
import '../ui/glow_backdrop.dart';
import '../ui/lumi_top_banner.dart';
import '../ui/tokens.dart';
import 'main_shell.dart';
import 'quiz_screen.dart';

/// First onboarding screen — asks for a display name. Composition mirrors
/// the "conversational greeter" reference: a brand character sits above
/// the fold, a two-line modern sans greeting anchors the page, and a
/// glass-pebble pill input echoes the bottom nav bar's tuned material.
/// CTA pins bottom. The anonymous Supabase session is normally in place
/// by the time this mounts (main.dart establishes it before runApp), but a
/// cold/offline launch can leave it pending — so ProfileStore.save()'s
/// ApiClient ensures a session and retries once on a 401 instead of
/// failing outright. Name persists to `users.display_name`.
class OnboardingNameScreen extends StatefulWidget {
  const OnboardingNameScreen({super.key});

  @override
  State<OnboardingNameScreen> createState() => _OnboardingNameScreenState();
}

class _OnboardingNameScreenState extends State<OnboardingNameScreen> {
  final _controller = TextEditingController();
  final _focus = FocusNode();
  bool _saving = false;

  @override
  void dispose() {
    _controller.dispose();
    _focus.dispose();
    super.dispose();
  }

  Future<void> _continue() async {
    final name = _controller.text.trim();
    if (name.isEmpty || _saving) return;

    setState(() => _saving = true);
    try {
      await ProfileScope.of(context).save(displayName: name);
    } catch (e) {
      debugPrint('[Onboarding] name save failed: $e');
      if (!mounted) return;
      LumiNotifications.show(
        context,
        AppLocalizations.of(context)!.onboardingNameSaveError,
        icon: Icons.error_outline_rounded,
        tone: LumiCapsuleTone.error,
      );
      setState(() => _saving = false);
      return;
    }
    if (!mounted) return;
    // 2026-05-03: Onboarding restructured — quiz comes before selfie
    // capture. Rationale: lower friction (selfie is the highest drop-off
    // point in onboarding), better commitment (user invested in quiz
    // before being asked for a photo), matches industry standard for
    // quiz-driven AI photo apps (Glow Up, Glam AI). Selfie now happens
    // post-result via ResultScreen "Try this look on me" CTA.
    Navigator.of(context).pushReplacement(
      MaterialPageRoute(builder: (_) => const QuizScreen()),
    );
  }

  @override
  Widget build(BuildContext context) {
    final canSubmit = _controller.text.trim().isNotEmpty && !_saving;
    // Keyboard handling — "conversational greeter slides up as one
    // unit" model:
    //   • Initial state (no keyboard): the whole column —
    //     mascot + greeting + input + CTA — is bottom-left
    //     anchored via `mainAxisAlignment.end`. Empty negative
    //     space dominates the upper half so the cluster reads as
    //     a single conversational message.
    //   • On input focus: the Scaffold's auto-resize stays OFF
    //     (`resizeToAvoidBottomInset: false`) so the viewport
    //     keeps its full height. AnimatedPadding adds bottom
    //     padding equal to the keyboard inset, which pushes the
    //     entire bottom-anchored column upward by exactly that
    //     amount — mascot + greeting + input slide up together
    //     and the input lands just above the keyboard.
    // We deliberately do NOT split the column into a static top +
    // floating bottom; that earlier shape lifted only the input
    // and left a stale mascot at the top, and the greeter should
    // follow the conversation upward.
    final keyboardInset = MediaQuery.of(context).viewInsets.bottom;
    return Scaffold(
      resizeToAvoidBottomInset: false,
      body: Stack(
        fit: StackFit.expand,
        children: [
          const GlowBackdrop(),
          SafeArea(
            child: AnimatedPadding(
              duration: const Duration(milliseconds: 180),
              curve: Curves.easeOut,
              padding: EdgeInsets.fromLTRB(
                AppSpace.xl,
                AppSpace.lg,
                AppSpace.xl,
                AppSpace.lg + keyboardInset,
              ),
              child: Column(
                mainAxisAlignment: MainAxisAlignment.end,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  // Mascot also doubles as the hidden DEV escape
                  // hatch on this screen — double-tap → bail straight
                  // to MainShell, mirroring the selfie screen. Replaces
                  // the visible top-left back chip; production-feeling
                  // onboarding shouldn't carry dev chrome on this
                  // signature greeter beat. `kReleaseMode` const-gates
                  // the GestureDetector so release builds tree-shake
                  // it entirely — end users never see the gesture.
                  if (kReleaseMode)
                    const FrostedMascot(
                      size: 88,
                      ring: false,
                      blinkSpeed: 2.0,
                    )
                  else
                    GestureDetector(
                      behavior: HitTestBehavior.opaque,
                      onDoubleTap: () => _devSkipToHome(context),
                      child: const FrostedMascot(
                        size: 88,
                        ring: false,
                        blinkSpeed: 2.0,
                      ),
                    ),
                  const SizedBox(height: AppSpace.lg),
                  // Modern sans. Light weight, slightly tightened
                  // tracking, no serif/italic.
                  // Lumi introduces herself, then asks the name.
                  // Same Urbanist w300 for both lines so it reads
                  // as one continuous spoken quote.
                  // "Lumi" picks up brand.accentHi (the bright apricot
                  // — F7 #FC822C) so the mascot's name reads as a
                  // signature beat in the greeting; "Hi, I'm" and the
                  // trailing period stay in brand.ink to keep the line
                  // reading as one spoken phrase, not a logo + label.
                  Text.rich(
                    TextSpan(
                      style: appText(
                        30,
                        FontWeight.w300,
                        color: brand.ink,
                        height: 1.1,
                        letterSpacing: -0.4,
                      ),
                      children: [
                        TextSpan(
                          text: AppLocalizations.of(
                            context,
                          )!.onboardingNameGreetingPrefix,
                        ),
                        // 'Lumi' is the product brand name — intentionally
                        // NOT localized. Same rule applies to 'LUMI QUEEN'
                        // on the paywall.
                        TextSpan(
                          text: 'Lumi',
                          style: TextStyle(color: brand.accentHi),
                        ),
                        TextSpan(
                          text: AppLocalizations.of(
                            context,
                          )!.onboardingNameGreetingSuffix,
                        ),
                      ],
                    ),
                  ),
                  // Byte-identical widget structure to the greeting
                  // line above (Text.rich → TextSpan style on the
                  // container + text in a child span). A plain `Text`
                  // here rendered the variable-font weight slightly
                  // heavier than the Text.rich greeting on a real
                  // iPhone — an iOS-engine quirk in the plain-Text
                  // render path that style tweaks alone can't equalise
                  // (2026-05-21). Matching the structure makes
                  // the two lines render at an identical w300.
                  Text.rich(
                    TextSpan(
                      style: appText(
                        30,
                        FontWeight.w300,
                        color: brand.ink,
                        height: 1.15,
                        letterSpacing: -0.4,
                      ),
                      children: [
                        TextSpan(
                          text: AppLocalizations.of(
                            context,
                          )!.onboardingNameQuestion,
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: AppSpace.xl),
                  _GlassPillInput(
                    controller: _controller,
                    focus: _focus,
                    onChanged: (_) => setState(() {}),
                    onSubmitted: (_) => _continue(),
                  ),
                  const SizedBox(height: AppSpace.xl),
                  Align(
                    alignment: Alignment.centerRight,
                    child: GlassChip(
                      icon: Icons.arrow_forward_rounded,
                      enabled: canSubmit,
                      onTap: _continue,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  /// DEV-only escape hatch: bail out of onboarding into MainShell.
  /// Mirrors the selfie screen's affordance for parity — wherever the
  /// dev is in the onboarding stack, double-tap Lumi escapes to home.
  /// Caller is `kReleaseMode`-gated so this never fires in release.
  void _devSkipToHome(BuildContext context) {
    Navigator.of(context).pushAndRemoveUntil(
      ShellRoute(builder: (_) => const MainShell()),
      (_) => false,
    );
  }
}

/// Pill-shaped TextField wrapping a [GlassPanel] — same backdrop blur,
/// four-wall gradients, and tapered rim with TR/BL corner gaps as every
/// other glass surface in the app. Height 56 with radius = height / 2
/// makes the panel's lg-radius into a fully-rounded pill.
class _GlassPillInput extends StatelessWidget {
  static const double _height = 56;

  final TextEditingController controller;
  final FocusNode focus;
  final ValueChanged<String> onChanged;
  final ValueChanged<String> onSubmitted;

  const _GlassPillInput({
    required this.controller,
    required this.focus,
    required this.onChanged,
    required this.onSubmitted,
  });

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: _height,
      child: GlassPanel(
        radius: _height / 2,
        padding: const EdgeInsets.symmetric(horizontal: AppSpace.xl),
        child: Center(
          child: TextField(
            controller: controller,
            focusNode: focus,
            textCapitalization: TextCapitalization.words,
            textInputAction: TextInputAction.done,
            onChanged: onChanged,
            onSubmitted: onSubmitted,
            maxLength: 40,
            cursorColor: brand.accentHi,
            style: appText(
              16,
              FontWeight.w600,
              color: brand.ink,
              height: 1.2,
            ),
            decoration: InputDecoration(
              isCollapsed: true,
              hintText: AppLocalizations.of(context)!.onboardingNamePlaceholder,
              hintStyle: appText(
                16,
                FontWeight.w500,
                color: brand.inkSoft.withValues(alpha: 0.55),
              ),
              border: InputBorder.none,
              enabledBorder: InputBorder.none,
              focusedBorder: InputBorder.none,
              counterText: '',
            ),
          ),
        ),
      ),
    );
  }
}

