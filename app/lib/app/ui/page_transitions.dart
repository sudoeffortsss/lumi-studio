import 'package:flutter/material.dart';

/// Fraction of the screen width the page UNDERNEATH travels while the page on
/// top slides the full width. 1/3 is the iOS-native parallax (the SDK's
/// private `_kMiddleLeftTween`). Raise toward 1.0 to make the below page
/// shadow the top page more closely.
const double kUnderneathParallax = 1.0 / 3.0;

/// The SDK's `_kMiddleLeftTween` with the travel distance exposed via
/// [kUnderneathParallax]: parked at -kUnderneathParallax of the width while
/// covered, pulled back to 0 as the page on top slides away.
final Animatable<Offset> _underneathTween = Tween<Offset>(
  begin: Offset.zero,
  end: const Offset(-kUnderneathParallax, 0.0),
);

/// The iOS slide with its back-swipe, and the page underneath moving along.
///
/// For a while this also drew each page into one bitmap before sliding it, so
/// that the blurs would not be computed again for every frame. That froze the
/// page underneath, and it was taken out. See docs/findings.md F8.
class ParallaxPageTransitionsBuilder extends PageTransitionsBuilder {
  const ParallaxPageTransitionsBuilder();

  /// The page-UNDERNEATH transition. Since Flutter 3.27 the parallax of the
  /// page revealed beneath a push/back-swipe is driven by the builder's
  /// `delegatedTransition` (see PageTransitionsTheme.delegatedTransition
  /// → matchingBuilder.delegatedTransition), NOT by `buildTransitions`. The
  /// base PageTransitionsBuilder returns null here, so a builder that only
  /// overrides `buildTransitions` (as this one did) silently drops the
  /// underneath parallax app-wide — the recurring "the page below doesn't move
  /// on back-swipe" bug.
  ///
  /// We hand out [_underneathParallax] rather than forwarding the Cupertino
  /// delegate's [CupertinoPageTransition.delegatedTransition]: the SDK static
  /// ALWAYS applies [Curves.linearToEaseOut], whose slope is nearly flat at
  /// the covered end — so for the first half of an interactive back-swipe the
  /// below page barely moves and the two-layer linkage reads as slack
  /// (reported 2026-07-08: the page underneath lagged). Ours tracks raw-linear
  /// while a
  /// back-gesture drives the transition, identical to what the classic
  /// in-route Cupertino path does with `linearTransition: true`.
  @override
  DelegatedTransitionBuilder? get delegatedTransition => _underneathParallax;

  /// Same geometry as [CupertinoPageTransition.delegatedTransition] (slide the
  /// below page between -[kUnderneathParallax] width and 0), with one change:
  /// while [NavigatorState.userGestureInProgress] is true the position is
  /// driven RAW-LINEAR from `secondaryAnimation` instead of through
  /// linearToEaseOut, so the below page tracks the finger proportionally from
  /// the first pixel of the drag.
  ///
  /// No seam when the mapping switches: this builder re-runs every frame (the
  /// receiving route rebuilds its transition inside an AnimatedBuilder), the
  /// gesture flag flips to true at finger-down while the animation still sits
  /// at 1.0 (both mappings agree there), and it flips back to false only after
  /// the post-release settle completes at 0.0 or 1.0 (the back-gesture
  /// controller defers `didStopUserGesture` until the settle animation ends —
  /// both mappings agree at the endpoints too). Programmatic push/pop never
  /// sets the flag, so animated transitions keep the iOS-native curve.
  static Widget? _underneathParallax(
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
    bool allowSnapshotting,
    Widget? child,
  ) {
    final Animation<Offset> position;
    if (Navigator.of(context).userGestureInProgress) {
      position = secondaryAnimation.drive(_underneathTween);
    } else {
      final CurvedAnimation curved = CurvedAnimation(
        parent: secondaryAnimation,
        curve: Curves.linearToEaseOut,
        reverseCurve: Curves.easeInToLinear,
      );
      position = curved.drive(_underneathTween);
      // Mirrors the SDK static: the driven animation forwards listeners to the
      // parent, so the CurvedAnimation wrapper itself can be released here.
      curved.dispose();
    }
    assert(debugCheckHasDirectionality(context));
    return SlideTransition(
      position: position,
      textDirection: Directionality.of(context),
      transformHitTests: false,
      child: child,
    );
  }

  @override
  Widget buildTransitions<T>(
    PageRoute<T> route,
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
    Widget child,
  ) =>
      const CupertinoPageTransitionsBuilder().buildTransitions<T>(
        route,
        context,
        animation,
        secondaryAnimation,
        child,
      );
}
