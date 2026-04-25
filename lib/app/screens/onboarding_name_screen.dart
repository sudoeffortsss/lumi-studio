import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';

import '../state/profile_store.dart';
import '../ui/dev_only.dart';
import '../ui/frosted_icon_button.dart';
import '../ui/frosted_mascot.dart';
import '../ui/glass_chip.dart';
import '../ui/glow_backdrop.dart';
import '../ui/tokens.dart';
import 'onboarding_selfie_screen.dart';

/// First onboarding screen — asks for a display name. Composition mirrors
/// the "conversational greeter" reference: a brand character sits above
/// the fold, a two-line modern sans greeting anchors the page, and a
/// glass-pebble pill input echoes the bottom nav bar's tuned material.
/// CTA pins bottom. Anonymous Supabase session is already in place by
/// the time this mounts (main.dart awaited signInAnonymously before
/// runApp). Name persists to `users.display_name` via ProfileStore.save().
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
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Couldn\'t save your name — $e')),
      );
      setState(() => _saving = false);
      return;
    }
    if (!mounted) return;
    Navigator.of(context).pushReplacement(
      MaterialPageRoute(builder: (_) => const OnboardingSelfieScreen()),
    );
  }

  @override
  Widget build(BuildContext context) {
    final canSubmit = _controller.text.trim().isNotEmpty && !_saving;
    // Scaffold.resizeToAvoidBottomInset handles the keyboard: content
    // reflows upward. Everything lives in one scroll view so if the
    // intrinsic content ever overflows (landscape / tiny device / big
    // keyboard), it scrolls instead of blowing up into the 99494-pixel
    // overflow we hit when an Expanded child lost its bounds on the
    // warm-up frame.
    return Scaffold(
      body: Stack(
        fit: StackFit.expand,
        children: [
          const GlowBackdrop(),
          SafeArea(
            child: LayoutBuilder(
              builder: (context, constraints) => SingleChildScrollView(
                reverse: true,
                padding: const EdgeInsets.fromLTRB(
                    AppSpace.xl, AppSpace.lg, AppSpace.xl, AppSpace.lg),
                child: ConstrainedBox(
                  constraints: BoxConstraints(minHeight: constraints.maxHeight),
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.end,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const FrostedMascot(
                        size: 88,
                        ring: false,
                        blinkSpeed: 2.0,
                      ),
                      const SizedBox(height: AppSpace.lg),
                      // Modern sans. Light weight, slightly tightened
                      // tracking, no serif/italic.
                      // Lumi introduces herself, then asks the name.
                      // Same Urbanist w300 for both lines so it reads
                      // as one continuous spoken quote.
                      Text(
                        "Hi, I'm Lumi.",
                        style: GoogleFonts.urbanist(
                          fontSize: 30,
                          fontWeight: FontWeight.w300,
                          color: brand.ink,
                          height: 1.1,
                          letterSpacing: -0.4,
                        ),
                      ),
                      Text(
                        'What shall we call you?',
                        style: GoogleFonts.urbanist(
                          fontSize: 30,
                          fontWeight: FontWeight.w300,
                          color: brand.ink,
                          height: 1.15,
                          letterSpacing: -0.4,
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
            ),
          ),
          // Dev-only back. First onboarding step: maybePop is a no-op
          // when entered from splash's pushReplacement; the button is
          // parked in the layout for testing parity with the selfie
          // screen. DevOnly tree-shakes it out of release builds.
          DevOnly(
            child: SafeArea(
              child: Padding(
                padding: const EdgeInsets.all(AppSpace.md),
                child: Align(
                  alignment: Alignment.topLeft,
                  child: FrostedIconButton(
                    icon: Icons.arrow_back_ios_new_rounded,
                    iconColor: brand.ink,
                    iconSize: 16,
                    onTap: () => Navigator.of(context).maybePop(),
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// Pill-shaped TextField styled as a horizontal version of the inactive
/// nav chip: transparent fill + 10% uniform black darken + TL/BR corner
/// smudge + TL/BR bright white rim. Matches lib/app/ui/glass_nav_bar.dart
/// exactly — treat any tuning tweaks to either file as shared settings.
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
      child: CustomPaint(
        painter: const _GlassPillPainter(),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: AppSpace.xl),
          child: Center(
            child: TextField(
              controller: controller,
              focusNode: focus,
              autofocus: true,
              textCapitalization: TextCapitalization.words,
              textInputAction: TextInputAction.done,
              onChanged: onChanged,
              onSubmitted: onSubmitted,
              maxLength: 40,
              cursorColor: brand.accentHi,
              style: GoogleFonts.urbanist(
                fontSize: 16,
                fontWeight: FontWeight.w600,
                color: brand.ink,
                height: 1.2,
              ),
              decoration: InputDecoration(
                isCollapsed: true,
                hintText: 'Your name',
                hintStyle: GoogleFonts.urbanist(
                  fontSize: 16,
                  fontWeight: FontWeight.w500,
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
      ),
    );
  }
}

/// Single-stroke glass pill. Faint tinted fill for body + uniform
/// bright white rim all the way around.
class _GlassPillPainter extends CustomPainter {
  const _GlassPillPainter();

  @override
  void paint(Canvas canvas, Size size) {
    const stroke = 1.4;
    final inset = stroke / 2;
    final rimRect = Rect.fromLTWH(
      inset,
      inset,
      size.width - stroke,
      size.height - stroke,
    );
    final rimR = Radius.circular((size.height - stroke) / 2);
    final rrect = RRect.fromRectAndRadius(rimRect, rimR);

    // Faint tinted body so the pill reads as slightly lighter glass
    // over the backdrop, not just a floating outline.
    final bodyPaint = Paint()
      ..style = PaintingStyle.fill
      ..color = Colors.white.withValues(alpha: 0.08);
    canvas.drawRRect(rrect, bodyPaint);

    final rimPaint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = stroke
      ..color = Colors.white.withValues(alpha: 0.95);
    canvas.drawRRect(rrect, rimPaint);
  }

  @override
  bool shouldRepaint(covariant _GlassPillPainter oldDelegate) => false;
}

