// TEMP (2026-05-26): kReleaseMode only needed by the dev-replay gate
// below, which is commented out. Restore both this import and the gate
// together when re-enabling.
// import 'package:flutter/foundation.dart' show kReleaseMode;
import 'package:flutter/cupertino.dart' show CupertinoPageRoute;
import 'package:flutter/material.dart';
import '../state/profile_store.dart';
import '../ui/tokens.dart';
import 'main_shell.dart';
import 'onboarding_name_screen.dart';

/// Splash → MainShell/Onboarding route: a fade ENTRANCE (splash dissolve)
/// that otherwise behaves EXACTLY like a CupertinoPageRoute.
///
/// Why subclass CupertinoPageRoute instead of a bare PageRouteBuilder: the
/// iOS back-swipe gesture AND the parallax of the page underneath are baked
/// into CupertinoPageRoute's machinery (incl. `delegatedTransition`, which
/// tells routes pushed on top how to move the page below). A bare
/// PageRouteBuilder opts out of all of it, forcing a hand-rolled secondary
/// parallax that kept silently regressing (flutter#109533 / #47441). Here we
/// keep 100% of the framework's secondary/parallax/gesture/delegated
/// behavior and override ONLY the primary entrance to a fade — so the
/// page-underneath parallax can't drift again.
class _FadeInCupertinoRoute<T> extends CupertinoPageRoute<T> {
  _FadeInCupertinoRoute({required super.builder});

  @override
  Duration get transitionDuration => const Duration(milliseconds: 420);

  @override
  Widget buildTransitions(
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
    Widget child,
  ) {
    // SECONDARY goes straight to Cupertino (parallax of the page underneath
    // + the delegated transition); only the primary entrance becomes a fade.
    // kAlwaysCompleteAnimation disables Cupertino's own primary slide-in so
    // the slide and the fade don't fight.
    return super.buildTransitions(
      context,
      kAlwaysCompleteAnimation,
      secondaryAnimation,
      FadeTransition(opacity: animation, child: child),
    );
  }
}

/// Stage 2 of the launch experience — a STATIC splash.
///
/// This is `MaterialApp.home`, the first thing Flutter paints. It shows
/// the exact same PNG as the iOS launch storyboard (Stage 1):
/// `assets/images/launch_splash.png` is a copy of the iOS LaunchImage.
/// Displaying the identical asset — not a widget rebuild — makes the
/// storyboard → Flutter handoff pixel-identical on every device.
///
/// History: an earlier version reconstructed the splash with widgets
/// (animated Lumi + Text). That rebuild was sized by per-device math,
/// so it could never line up with Stage 1's static image across screen
/// sizes. Trade chosen 2026-05-24: drop the mascot wink in exchange for
/// a rock-stable, mismatch-proof first screen.
///
/// It holds until BOTH:
///   1. [bootstrap] (main.dart's `_boot()`) has completed — the route
///      decision needs a loaded ProfileStore;
///   2. [_minDisplay] has elapsed.
/// Then it routes: returning users → MainShell, fresh → onboarding.
class SplashScreen extends StatefulWidget {
  /// main.dart's boot future. Errors are swallowed — a failed boot
  /// still routes (the app is fail-soft on seed data).
  final Future<void> bootstrap;

  const SplashScreen({super.key, required this.bootstrap});

  @override
  State<SplashScreen> createState() => _SplashScreenState();
}

class _SplashScreenState extends State<SplashScreen> {
  /// Minimum on-screen time. The splash is static (no animation), so
  /// this is kept tight — long enough to register, short enough not to
  /// feel like a stall. Actual time on screen = max(_minDisplay, boot).
  static const _minDisplay = Duration(seconds: 2);

  @override
  void initState() {
    super.initState();
    _holdThenRoute();
  }

  Future<void> _holdThenRoute() async {
    // Wait for boot AND the minimum display time, whichever is longer.
    // `catchError` keeps a failed boot from stalling the route.
    await Future.wait<void>([
      widget.bootstrap.catchError((_) {}),
      Future<void>.delayed(_minDisplay),
    ]);
    if (!mounted) return;
    // Returning users (have a saved name) go straight to MainShell;
    // fresh users start onboarding. In dev builds always replay
    // onboarding so hot restart exercises it without clearing data.
    final profile = ProfileScope.of(context).profile;
    // TEMP (2026-05-26): dev-only "always replay onboarding" gate
    // commented out. Splash now honors `isOnboarded` in dev
    // builds too, so hot restart skips onboarding for returning users.
    // Restore the `&& kReleaseMode` clause to re-enable the dev replay.
    // final next = profile.isOnboarded && kReleaseMode
    //     ? const MainShell()
    //     : const OnboardingNameScreen();
    final next = profile.isOnboarded
        ? const MainShell()
        : const OnboardingNameScreen();
    // Fade the splash→MainShell entrance, but inherit the framework's
    // secondary parallax + back-swipe + delegatedTransition wholesale (see
    // _FadeInCupertinoRoute) — so the page-underneath parallax can't drift
    // the way the old hand-rolled PageRouteBuilder kept doing.
    Navigator.of(context).pushReplacement(
      _FadeInCupertinoRoute<void>(builder: (_) => next),
    );
  }

  @override
  Widget build(BuildContext context) {
    // The same PNG the iOS launch storyboard renders (Stage 1).
    // Displaying the identical asset — not a widget rebuild — is what
    // makes the two stages align perfectly on every screen size.
    // BoxFit.contain mirrors the storyboard's scaleAspectFit; the cream
    // Scaffold matches the storyboard background, so any letterbox on
    // odd-aspect devices is invisible.
    return Scaffold(
      backgroundColor: brand.bg1,
      body: SizedBox.expand(
        child: Image.asset(
          'assets/images/launch_splash.png',
          fit: BoxFit.contain,
        ),
      ),
    );
  }
}
