import 'dart:async';
import 'package:flutter/foundation.dart' show kReleaseMode;
import 'package:flutter/material.dart';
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
      // In dev builds, always restart at the name step so hot restart
      // replays onboarding from the beginning without clearing stored data.
      final profile = ProfileScope.of(context).profile;
      final next = profile.isOnboarded && kReleaseMode
          ? const MainShell()
          : const OnboardingNameScreen();
      Navigator.of(context).pushReplacement(
        PageRouteBuilder(
          transitionDuration: const Duration(milliseconds: 420),
          pageBuilder: (_, _, _) => next,
          transitionsBuilder: (_, a, _, child) =>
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
    final screen = MediaQuery.sizeOf(context);
    final sphereSize = (screen.width * 1.55).clamp(520.0, 640.0);

    // Brand opener: the wordmark stays centered while a giant Lumi face
    // rises from the bottom like a soft apricot sphere. The lower half
    // is intentionally clipped by the screen edge; no crown or extra
    // ornament competes with the wink.
    return Scaffold(
      backgroundColor: brand.bg1,
      body: ClipRect(
        child: Stack(
          fit: StackFit.expand,
          children: [
            Positioned(
              left: (screen.width - sphereSize) / 2,
              bottom: -sphereSize * 0.48,
              child: Lumi(
                size: sphereSize,
                mascotSize: sphereSize * 0.8125,
                tilt: 0,
                lockGaze: true,
                wink: true,
                blinkSpeed: 4.0,
                gradientRadius: 0.95,
                showHalo: false,
              ),
            ),
            Center(
              child: Text.rich(
                TextSpan(
                  style: GoogleFonts.urbanist(
                    fontSize: 34,
                    fontWeight: FontWeight.w300,
                    color: brand.ink,
                    height: 1.1,
                    letterSpacing: -0.4,
                  ),
                  children: [
                    TextSpan(
                      text: 'Lumi',
                      style: TextStyle(color: brand.accentHi),
                    ),
                    const TextSpan(text: ' Studio'),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
