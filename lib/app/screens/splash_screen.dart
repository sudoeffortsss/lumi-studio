import 'package:flutter/foundation.dart' show kReleaseMode;
import 'package:flutter/material.dart';
import '../state/profile_store.dart';
import '../ui/lumi.dart';
import '../ui/tokens.dart';
import 'main_shell.dart';
import 'onboarding_name_screen.dart';

/// Stage 2 of the launch experience — the live, animated splash.
///
/// This is `MaterialApp.home`, so it is the FIRST thing Flutter paints.
/// It renders the exact same composition as the iOS launch storyboard
/// (Stage 1) — cream bg1, the giant haloless Lumi face rising from the
/// bottom, the centered wordmark — so the storyboard → Flutter handoff
/// is seamless: no blank/"white" frame, the mascot + logo never vanish.
///
/// It holds on screen until BOTH conditions are met, then routes:
///   1. [bootstrap] (main.dart's `_boot()`) has completed — the route
///      decision needs a loaded ProfileStore to send returning users
///      straight to MainShell instead of back through onboarding;
///   2. [_minDisplay] has elapsed — so the user actually registers the
///      splash and sees the wink, instead of a sub-perceptual flash on
///      a fast boot.
///
/// Replaces the old two-widget design (a blank `_BootSplash` shown
/// while booting, then this screen on a fixed 1.5s timer) — that blank
/// intermediate was the "white screen" between the launch image and
/// the animated splash.
class SplashScreen extends StatefulWidget {
  /// main.dart's boot future. The splash holds until this resolves;
  /// errors are swallowed — a failed boot still routes (the app is
  /// fail-soft on seed data and must always enter).
  final Future<void> bootstrap;

  const SplashScreen({super.key, required this.bootstrap});

  @override
  State<SplashScreen> createState() => _SplashScreenState();
}

class _SplashScreenState extends State<SplashScreen> {
  /// Minimum on-screen time. Long enough to register the splash and
  /// catch at least one wink — FrostedMascot's first blink at
  /// blinkSpeed 4.0 fires ~0.7–1.3s in. On a fast boot the splash
  /// routes around this mark (~2s door-to-door with the fade); on a
  /// slow network it waits for `bootstrap`.
  static const _minDisplay = Duration(milliseconds: 1900);

  @override
  void initState() {
    super.initState();
    _holdThenRoute();
  }

  Future<void> _holdThenRoute() async {
    // Wait for boot AND the minimum display time, whichever is longer.
    // `catchError` keeps a failed boot from stalling the route — the
    // app runs fail-soft on seed data and must still enter.
    await Future.wait<void>([
      widget.bootstrap.catchError((_) {}),
      Future<void>.delayed(_minDisplay),
    ]);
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
                  style: appText(
                    34,
                    FontWeight.w300,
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
