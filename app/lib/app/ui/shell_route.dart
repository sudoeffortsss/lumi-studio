import 'package:flutter/cupertino.dart' show CupertinoPageRoute;
import 'package:flutter/material.dart';

/// The one and only route type used to present `MainShell`.
///
/// ## Why this exists (back-swipe parallax consistency)
///
/// MainShell is the page the user most often swipes *back to*. During that
/// back-swipe the revealed page must parallax — Cupertino parks it at -1/3
/// width and pulls it back to 0. Since Flutter 3.27 there are TWO framework
/// code paths that can drive that below-page parallax, and which one runs is
/// decided by a reference-IDENTITY check in `ModalRoute.didChangeNext` /
/// `didPopNext` (`nextRoute.delegatedTransition != delegatedTransition`,
/// widgets/routes.dart):
///
///   * If MainShell's [delegatedTransition] DIFFERS from the route pushed on
///     top of it, the framework sets `receivedTransition` and drives the
///     parallax via the theme's `ParallaxPageTransitionsBuilder._underneathParallax`
///     (raw-linear finger tracking during a back-gesture, `linearToEaseOut`
///     for programmatic transitions). This is the tightly-linked parallax
///     to keep.
///   * If they are the SAME reference — which is what happens when both are
///     plain [MaterialPageRoute]s, because `MaterialRouteTransitionMixin`
///     exposes one shared static `_delegatedTransition` for every instance —
///     `receivedTransition` stays null and the parallax falls back to the
///     route's own `buildTransitions` (the in-route Cupertino secondary path).
///     That path is ALSO raw-linear during a gesture, so Material-over-Material
///     pairs (Result under FullLook etc.) look right without ShellRoute — but
///     its geometry is hardwired to the SDK's -1/3 tween, and which of the two
///     paths ran for MainShell depended on how it happened to be pushed.
///
/// Historically MainShell was pushed as a [MaterialPageRoute] from every
/// "go home" button but as a Cupertino route from the splash — so the two
/// path selections split by entry point and the back-swipe parallax onto
/// MainShell was inconsistent (and at times entirely absent, when the theme
/// builder dropped its `delegatedTransition`). Routing EVERY MainShell push
/// through this single route type removes that split: MainShell's
/// [delegatedTransition] is always [_belowStaysStill], a reference distinct
/// from Material's static, so the theme's delegated path always wins.
///
/// ## Invariants (do NOT break — this bug has regressed many times)
///
///   * Use [ShellRoute] ONLY for `MainShell`. Any screen pushed *on top of*
///     MainShell (Quiz / Result / FullLook / OnboardingSelfie) must stay a
///     [MaterialPageRoute]. If an above-route were also a [ShellRoute], its
///     [delegatedTransition] would EQUAL MainShell's [_belowStaysStill], the
///     `!=` check would fail, and MainShell would silently drop off the
///     delegated path — re-splitting the behavior this class exists to unify.
///   * [_belowStaysStill] MUST remain a single shared static that is a
///     DISTINCT reference from `MaterialRouteTransitionMixin._delegatedTransition`.
///     Never point it at the Material static and never make it a per-instance
///     closure — the reference-inequality is load-bearing.
class ShellRoute<T> extends CupertinoPageRoute<T> {
  ShellRoute({required super.builder, this.fade = false});

  /// When true (splash → MainShell) the primary entrance is a cross-dissolve
  /// instead of the iOS slide-in, so the static launch splash melts into the
  /// shell rather than being shoved off-screen (the slide flashed as a vertical
  /// seam on the right during launch). When false (every "go home" push) the
  /// normal Cupertino slide-in is kept.
  final bool fade;

  @override
  Duration get transitionDuration =>
      fade ? const Duration(milliseconds: 420) : super.transitionDuration;

  /// Identity token handed to the route BELOW MainShell to tell it how to move
  /// while MainShell covers it. Returning the child unchanged keeps that page
  /// perfectly still — required by the splash, which must NOT slide as the
  /// shell dissolves in.
  ///
  /// Its OTHER, load-bearing job: being a reference DISTINCT from
  /// `MaterialRouteTransitionMixin._delegatedTransition`, so that when a
  /// [MaterialPageRoute] is pushed OVER MainShell the framework's identity
  /// check (`nextRoute.delegatedTransition != delegatedTransition`) passes and
  /// the smooth curved parallax path runs. See the class-doc invariants —
  /// never repoint this at the Material static.
  @override
  DelegatedTransitionBuilder? get delegatedTransition => _belowStaysStill;

  static Widget? _belowStaysStill(
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
    bool allowSnapshotting,
    Widget? child,
  ) => child;

  @override
  Widget buildTransitions(
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
    Widget child,
  ) {
    if (!fade) {
      // Normal iOS slide-in entrance + the framework's secondary / parallax /
      // edge-swipe machinery, untouched.
      return super.buildTransitions(
        context,
        animation,
        secondaryAnimation,
        child,
      );
    }
    // Fade entrance (splash dissolve). SECONDARY still goes straight to
    // Cupertino (parallax of the page underneath + delegated transition);
    // only the primary entrance becomes a fade. kAlwaysCompleteAnimation
    // disables Cupertino's own primary slide-in so the slide and the fade
    // don't fight.
    return super.buildTransitions(
      context,
      kAlwaysCompleteAnimation,
      secondaryAnimation,
      FadeTransition(opacity: animation, child: child),
    );
  }
}
