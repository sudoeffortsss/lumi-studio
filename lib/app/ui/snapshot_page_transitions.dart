import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';

/// Master kill-switch. Flip to `false` to fall straight back to the plain
/// Cupertino slide (live widget tree, no snapshot) if any screen ever shows a
/// visual artifact during its transition. One constant reverts the whole app.
const bool kSnapshotPageTransitions = true;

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
/// The snapshot is active **only** while [animation] or [secondaryAnimation] is
/// mid-flight; at rest the live tree paints normally, so the blur is real and
/// nothing about the static screen changes. The shadow/parallax chrome stays
/// outside the snapshot (it is applied by the delegate, around this widget), so
/// it animates exactly as before.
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

  @override
  Widget buildTransitions<T>(
    PageRoute<T> route,
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
    Widget child,
  ) {
    final Widget wrapped = (kSnapshotPageTransitions && !kIsWeb)
        ? _SnapshotDuringTransition(
            animation: animation,
            secondaryAnimation: secondaryAnimation,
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

/// Drives a [SnapshotWidget]'s controller from the route's animations: snapshot
/// ON for the entire duration of any push/pop/interactive-drag, OFF the instant
/// the page settles.
class _SnapshotDuringTransition extends StatefulWidget {
  const _SnapshotDuringTransition({
    required this.animation,
    required this.secondaryAnimation,
    required this.child,
  });

  /// This page entering or being popped (value 0↔1).
  final Animation<double> animation;

  /// A page on *top* of this one moving — i.e. this page is the one being
  /// revealed underneath during a back-swipe (value 1↔0).
  final Animation<double> secondaryAnimation;

  final Widget child;

  @override
  State<_SnapshotDuringTransition> createState() =>
      _SnapshotDuringTransitionState();
}

class _SnapshotDuringTransitionState extends State<_SnapshotDuringTransition> {
  final SnapshotController _controller = SnapshotController();

  @override
  void initState() {
    super.initState();
    _attach(widget.animation, widget.secondaryAnimation);
    _sync();
  }

  @override
  void didUpdateWidget(covariant _SnapshotDuringTransition old) {
    super.didUpdateWidget(old);
    if (old.animation != widget.animation ||
        old.secondaryAnimation != widget.secondaryAnimation) {
      _detach(old.animation, old.secondaryAnimation);
      _attach(widget.animation, widget.secondaryAnimation);
      _sync();
    }
  }

  void _attach(Animation<double> a, Animation<double> s) {
    // Value listeners (not just status) so an interactive back-swipe — which
    // sets the controller's value directly without emitting forward/reverse
    // status — still toggles snapshotting correctly.
    a.addListener(_sync);
    a.addStatusListener(_onStatus);
    s.addListener(_sync);
    s.addStatusListener(_onStatus);
  }

  void _detach(Animation<double> a, Animation<double> s) {
    a.removeListener(_sync);
    a.removeStatusListener(_onStatus);
    s.removeListener(_sync);
    s.removeStatusListener(_onStatus);
  }

  void _onStatus(AnimationStatus _) => _sync();

  void _sync() {
    final double a = widget.animation.value;
    final double s = widget.secondaryAnimation.value;
    // Settled = this page fully present with nothing on top moving (a==1, s==0),
    // or fully gone (a==0). Any fractional value — including every frame of an
    // interactive drag — means a transition is in flight.
    final bool settled = (a == 1.0 || a == 0.0) && s == 0.0;
    // The setter is equality-guarded, so calling this every animation frame with
    // a stable `true` is a no-op and does NOT re-rasterise — the page is snapped
    // once on the false→true edge and the bitmap is reused for the whole slide.
    _controller.allowSnapshotting = !settled;
  }

  @override
  void dispose() {
    _detach(widget.animation, widget.secondaryAnimation);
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
