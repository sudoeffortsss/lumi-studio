import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';

/// Master kill-switch. Flip to `false` to fall straight back to the plain
/// Cupertino slide (live widget tree, no snapshot) if any screen ever shows a
/// visual artifact during its transition. One constant reverts the whole app.
const bool kSnapshotPageTransitions = false;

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

/// A [PageTransitionsBuilder] that keeps the exact iOS slide-and-parallax +
/// interactive back-swipe of [CupertinoPageTransitionsBuilder], but rasterises
/// each page into a single bitmap **while the transition is animating** and
/// translates that bitmap instead of re-compositing the live widget tree every
/// frame.
///
/// ## Why
///
/// Every screen in this app is glassmorphism over [GlowBackdrop] — `BackdropFilter`
/// blur, full-screen gradients, soft shadows. During a normal Flutter page pop
/// both the outgoing and incoming pages are painted *live* on every frame, so
/// the blur (a multi-pass Gaussian on the raster thread) re-runs ~60×/s for the
/// whole ~250 ms slide. On a 60 Hz device with reduced GPU headroom (thermal
/// throttle, profile-mode tracing) that overflows the 16.6 ms raster budget and
/// every swipe-back janks — while the same gesture out of an *SFSafariViewController*
/// stays smooth because iOS composites that natively with ~zero per-frame GPU work.
///
/// Wrapping the page in a [SnapshotWidget] collapses that per-frame cost: the
/// page is rasterised **once** when the transition starts (the slide is applied
/// by an ancestor `Transform`/`SlideTransition`, which does not dirty the
/// snapshot's child paint, so the raster is reused frame-to-frame). Raster work
/// for the slide drops from "two full glass screens re-blurred per frame" to "a
/// bitmap blit" — the same class of work iOS does for a native modal dismiss.
///
/// The snapshot is active **only** while the page's *own* primary [animation]
/// is mid-flight — i.e. only the page that is actually sliding the full width
/// (entering on a push, leaving on a pop / back-swipe) is rasterised. At rest
/// the live tree paints normally, so the blur is real and nothing about the
/// static screen changes. The shadow/parallax chrome stays outside the snapshot
/// (it is applied by the delegate, around this widget), so it animates exactly
/// as before.
///
/// ## Why we do NOT snapshot the page revealed underneath (parallax layer)
///
/// During a back-swipe iOS moves *two* layers: the top page slides right while
/// the page underneath slides with it (Cupertino parks it at -1/3 width and
/// pulls it back to 0, driven by [secondaryAnimation]). Rasterising that
/// underneath page froze it to a single bitmap captured the instant it was
/// revealed — often a stale or not-yet-painted frame — so although its
/// transform still moved, there was nothing visibly moving inside it: the
/// two-layer parallax read as "only the top page slides, the one underneath is
/// static" (reported 2026-06-07). So we snapshot a page **only** while its
/// primary `animation` drives it (0 < value < 1); a page whose primary is at
/// rest and is merely being parallaxed by `secondaryAnimation` paints live, so
/// its real content travels with the slide. During any one transition exactly
/// one page (the full-width slider) is snapshotted and the other paints live —
/// the underneath page only translates 1/3 and its blur regions are bounded, so
/// the per-frame cost is still well below the original "both full glass screens
/// re-blurred every frame".
///
/// ## Caveats
///
/// - [SnapshotMode.permissive]: if a page ever contains a *platform view*
///   (embedded native view in the Flutter tree), it cannot be rasterised, so
///   that page silently falls back to live rendering for its transition — no
///   crash, no blank frame. (The in-app browser is a separate native controller,
///   not in the Flutter tree, so today no transitioning page hits this path.)
/// - A page driving a *continuous* inner animation during the slide would
///   re-snapshot each frame and lose the win. This app's screens are static when
///   idle (Flutter even stops producing frames), so the raster is taken once.
class SnapshotPageTransitionsBuilder extends PageTransitionsBuilder {
  const SnapshotPageTransitionsBuilder({
    this.delegate = const CupertinoPageTransitionsBuilder(),
  });

  /// The underlying transition that supplies the actual slide/parallax/shadow
  /// and (for Cupertino) the edge-swipe back gesture. We only graft the
  /// snapshot onto its `child`; the motion is 100% the delegate's.
  final PageTransitionsBuilder delegate;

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
  ) {
    // Note: only `animation` is handed to the snapshot driver — the page is
    // rasterised solely while *it* is the one sliding. `secondaryAnimation`
    // still reaches the delegate below (it drives the parallax of the page
    // underneath), but that page paints live so its parallax shows real,
    // moving content. See the class doc for the rationale.
    final Widget wrapped = (kSnapshotPageTransitions && !kIsWeb)
        ? _SnapshotDuringOwnSlide(
            animation: animation,
            child: child,
          )
        : child;
    return delegate.buildTransitions<T>(
      route,
      context,
      animation,
      secondaryAnimation,
      wrapped,
    );
  }
}

/// Drives a [SnapshotWidget]'s controller from the page's **own** primary
/// [animation]: snapshot ON while this page is itself sliding the full width
/// (push enter, pop/back-swipe leave), OFF the instant it settles. A page that
/// is merely being parallaxed underneath (its primary at rest, only the route
/// above's `secondaryAnimation` moving) is intentionally NOT driven here, so it
/// paints live and its parallax shows real moving content — see the
/// [SnapshotPageTransitionsBuilder] class doc.
class _SnapshotDuringOwnSlide extends StatefulWidget {
  const _SnapshotDuringOwnSlide({
    required this.animation,
    required this.child,
  });

  /// This page entering or being popped (value 0↔1). Only while this is
  /// strictly between 0 and 1 is the page rasterised.
  final Animation<double> animation;

  final Widget child;

  @override
  State<_SnapshotDuringOwnSlide> createState() =>
      _SnapshotDuringOwnSlideState();
}

class _SnapshotDuringOwnSlideState extends State<_SnapshotDuringOwnSlide> {
  final SnapshotController _controller = SnapshotController();

  @override
  void initState() {
    super.initState();
    _attach(widget.animation);
    _sync();
  }

  @override
  void didUpdateWidget(covariant _SnapshotDuringOwnSlide old) {
    super.didUpdateWidget(old);
    if (old.animation != widget.animation) {
      _detach(old.animation);
      _attach(widget.animation);
      _sync();
    }
  }

  void _attach(Animation<double> a) {
    // Value listener (not just status) so an interactive back-swipe — which
    // sets the controller's value directly without emitting forward/reverse
    // status — still toggles snapshotting correctly.
    a.addListener(_sync);
    a.addStatusListener(_onStatus);
  }

  void _detach(Animation<double> a) {
    a.removeListener(_sync);
    a.removeStatusListener(_onStatus);
  }

  void _onStatus(AnimationStatus _) => _sync();

  void _sync() {
    final double a = widget.animation.value;
    // Snapshot ONLY while THIS page's own slide is in flight (0 < a < 1).
    // At rest (a == 1.0, present) or gone (a == 0.0) we paint live — which also
    // means a page being parallaxed underneath (a == 1.0, only secondary
    // moving) stays live, so its revealed content travels with the slide.
    // The setter is equality-guarded, so calling this every frame with a stable
    // `true` is a no-op and does NOT re-rasterise — the page is snapped once on
    // the false→true edge and the bitmap is reused for the whole slide.
    _controller.allowSnapshotting = a > 0.0 && a < 1.0;
  }

  @override
  void dispose() {
    _detach(widget.animation);
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return SnapshotWidget(
      controller: _controller,
      mode: SnapshotMode.permissive,
      child: widget.child,
    );
  }
}
