import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter_animate/flutter_animate.dart';
import 'package:google_fonts/google_fonts.dart';
import '../state/profile_store.dart';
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
    // GlowBackdrop — the studio wordmark should breathe on a blank canvas,
    // the product chrome begins on the next screen.
    return Scaffold(
      backgroundColor: brand.bg1,
      body: Center(
        child: Text(
          'Lumi Studio',
          style: GoogleFonts.playfairDisplay(
            color: brand.accent,
            fontSize: 56,
            fontWeight: FontWeight.w900,
            fontStyle: FontStyle.italic,
            height: 1.0,
            letterSpacing: -0.5,
          ),
        )
            .animate()
            .fadeIn(duration: 600.ms, curve: Curves.easeOut)
            .scale(
              begin: const Offset(0.96, 0.96),
              end: const Offset(1, 1),
              duration: 700.ms,
              curve: Curves.easeOutCubic,
            ),
      ),
    );
  }
}
