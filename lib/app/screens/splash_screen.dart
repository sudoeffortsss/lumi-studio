import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter_animate/flutter_animate.dart';
import 'package:google_fonts/google_fonts.dart';
import '../state/profile_store.dart';
import '../ui/lumi.dart';
import '../ui/tokens.dart';
import 'main_shell.dart';
import 'onboarding_name_screen.dart';

class SplashScreen extends StatefulWidget {
  const SplashScreen({super.key});

  @override
  State<SplashScreen> createState() => _SplashScreenState();
}

class _SplashScreenState extends State<SplashScreen> {
  Timer? _timer;

  @override
  void initState() {
    super.initState();
    _timer = Timer(const Duration(milliseconds: 1500), () {
      if (!mounted) return;
      // Route based on onboarding completeness: fresh users go through
      // name + selfie first; returning users land on MainShell directly.
      final profile = ProfileScope.of(context).profile;
      final next = profile.isOnboarded
          ? const MainShell()
          : const OnboardingNameScreen();
      Navigator.of(context).pushReplacement(
        PageRouteBuilder(
          transitionDuration: const Duration(milliseconds: 420),
          pageBuilder: (_, __, ___) => next,
          transitionsBuilder: (_, a, __, child) =>
              FadeTransition(opacity: a, child: child),
        ),
      );
    });
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    // Flat cream splash (brand.bg1 = #EFE9E0). Deliberately skips
    // GlowBackdrop — the studio wordmark should breathe on a blank
    // canvas, the product chrome begins on the next screen.
    //
    // Composition: Lumi mascot above, "Lumi Studio" wordmark below.
    // Mascot is locked face-camera (no Lissajous drift) and configured
    // to wink (single-eye blink) at an accelerated cadence — the 1.5s
    // splash window is short, so blinkSpeed is bumped to ~4.0 to make
    // sure the wink fires at least once before the fade-out.
    return Scaffold(
      backgroundColor: brand.bg1,
      body: Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Lumi(
              // Slight downsize from canonical 160/130. Keeps the
              // 0.8125 outer-to-face ratio (130 × 0.8125 ≈ 106) so
              // the orbit and gradient stay balanced — only the
              // overall footprint shrinks.
              size: 130,
              mascotSize: 106,
              tilt: 0,
              lockGaze: true,
              wink: true,
              blinkSpeed: 4.0,
            )
                .animate()
                .fadeIn(duration: 480.ms, curve: Curves.easeOut)
                .scale(
                  begin: const Offset(0.94, 0.94),
                  end: const Offset(1, 1),
                  duration: 560.ms,
                  curve: Curves.easeOutCubic,
                ),
            const SizedBox(height: AppSpace.xl),
            Text(
              'Lumi Studio',
              style: GoogleFonts.playfairDisplay(
                color: brand.accentHi,
                fontSize: 44,
                fontWeight: FontWeight.w900,
                fontStyle: FontStyle.italic,
                height: 1.0,
                letterSpacing: -0.4,
              ),
            )
                .animate()
                .fadeIn(
                  delay: 180.ms,
                  duration: 520.ms,
                  curve: Curves.easeOut,
                )
                .slideY(
                  begin: 0.10,
                  end: 0,
                  delay: 180.ms,
                  duration: 520.ms,
                  curve: Curves.easeOutCubic,
                ),
          ],
        ),
      ),
    );
  }
}
