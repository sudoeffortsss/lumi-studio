import 'dart:async';
import 'dart:math';

import 'package:flutter/material.dart';
import 'tokens.dart';

/// Renders **Lumi** — the Lumi Studio brand character. Minimalist:
/// pale-apricot gradient blob with optional thin white ring and two
/// vertical-oval eyes. Same widget shows up at every mascot site
/// (onboarding, empty states, upcoming quiz / result beats), so
/// product copy can consistently voice her as "Lumi" across screens.
///
/// Animation has three layers so the character reads as alive instead
/// of looping robotically:
///
///   1. Smooth Lissajous path (figure-8) for the eyes' drifting gaze —
///      passes through lower-left, upper-middle, lower-right every
///      cycle with sinusoidal (corner-less) velocity.
///   2. Periodic blink — full vertical squash fired on a randomized
///      2.8–5.3s timer. This is the single biggest "alive" cue any
///      mascot rig has; Duolingo / Memoji / character UIs all lean on
///      it to break the uncanny stillness of otherwise-static faces.
///   3. Asymmetric blink lag — the right eye starts closing ~17ms
///      after the left, mirroring how real binocular blinks aren't
///      perfectly synchronized. Subtle but reads distinctly non-CGI.
class FrostedMascot extends StatefulWidget {
  final double size;
  final bool ring;
  /// Multiplier on blink frequency. 1.0 = default pacing (every
  /// 2.8–5.3s random). Values > 1 blink more often; < 1 slower.
  final double blinkSpeed;
  /// Radial-gradient extent on the face. 0.72 (default) leaves a
  /// noticeable pale apricot rim; 1.0+ pushes the deep-orange center
  /// out further so the face stays saturated to the edge — useful
  /// when Lumi sits over a darker bg region (e.g. the bottom of the
  /// GlowBackdrop's cream→grey gradient) where the pale rim would
  /// otherwise read as washed-out.
  final double gradientRadius;
  /// Head-shake intensity, 0–2. When > 0 the eyes pick up a small
  /// downward bias (averted-gaze cue) and sweep horizontally at
  /// large amplitude — reads as the mascot shaking its head "no".
  /// Suppresses the default Lissajous gaze while active.
  final int reactiveShake;
  /// Nod intensity, 0–2. When > 0 the eyes oscillate vertically at
  /// large amplitude — reads as the mascot nodding "yes". Ignored if
  /// `reactiveShake` is also non-zero.
  final int reactiveNod;
  /// Static gaze bias — Alignment(x, y) in [-1, 1] (up/left negative).
  /// When non-null, the eyes lock to that vertical position and run
  /// the default horizontal Lissajous sweep at that height; bias x is
  /// applied as a static center offset on top of the sweep. So
  /// `Alignment(0, -0.85)` parks the eyes near top-of-head and sweeps
  /// left↔right; `Alignment(0.5, 0)` shifts the sweep slightly right
  /// of center. Ignored if reactive-shake/nod is active.
  final Alignment? gazeBias;
  /// When true, the eyes lock dead-center facing the camera — no
  /// Lissajous drift, no bias offset. Useful for splash / hero
  /// frames where Lumi should read as "looking at the user," not
  /// scanning the room. Reactive shake/nod still override.
  final bool lockGaze;
  /// When true, only the right eye blinks; the left stays open. Reads
  /// as a wink, not a blink. Asymmetric blink lag is bypassed (left
  /// eye scaleY pinned to 1.0). Combine with [lockGaze] for a "Lumi
  /// is winking right at you" effect on splash / mascot beats.
  final bool wink;
  /// "Queen idle" mode — eyes drift gently up and down on a slow
  /// sinusoidal cycle with no horizontal motion. Used by Lumi when
  /// the crown is on: full Lissajous drift creates the perception of
  /// head rotation (which makes the crown read as a floating sticker
  /// since it doesn't follow), while pure `lockGaze` reads as
  /// deadpan / frozen. Slow vertical-only drift keeps the face
  /// "alive" without giving the brain any horizontal turn cue.
  /// Reactive shake / nod still override this when active.
  final bool queenIdle;
  const FrostedMascot({
    super.key,
    this.size = 160,
    this.ring = true,
    this.reactiveShake = 0,
    this.reactiveNod = 0,
    this.gazeBias,
    this.lockGaze = false,
    this.wink = false,
    this.blinkSpeed = 1.0,
    this.gradientRadius = 0.72,
    this.queenIdle = false,
  });

  @override
  State<FrostedMascot> createState() => _FrostedMascotState();
}

class _FrostedMascotState extends State<FrostedMascot>
    with TickerProviderStateMixin {
  late final AnimationController _gaze;
  late final AnimationController _blink;
  /// Dedicated controller for queenIdle's vertical eye drift. Kept
  /// separate from `_gaze` so its period (a slow 6s) doesn't have to
  /// be an integer multiple of the gaze controller's 3.2s — and,
  /// critically, so the sine wave completes exactly one cycle per
  /// controller cycle. That guarantees `sin(2π × value)` is continuous
  /// in both value (0 → 0) AND derivative (2π → 2π) at the wrap from
  /// `value = 1` back to `value = 0`, so the eye never jumps or
  /// reverses direction abruptly. (Earlier we tried piggybacking on
  /// `_gaze` with frequency 0.4 — value at wrap was ~0.588 → 0, a
  /// visible stutter every 3.2s.)
  late final AnimationController _queenIdle;
  final Random _rnd = Random();
  Timer? _blinkTimer;

  // Phase lag between left and right eye blinks, in blink-cycle units.
  // 0.12 of 140ms ≈ 17ms — below conscious detection, above perceptible
  // synchrony.
  static const double _blinkLag = 0.12;

  @override
  void initState() {
    super.initState();
    _gaze = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 3200),
    )..repeat();
    _blink = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 140),
    );
    _queenIdle = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 6000),
    )..repeat();
    _scheduleBlink();
  }

  void _scheduleBlink() {
    // Randomized interval keeps the blink cadence from locking into an
    // audible rhythm — real blinks are highly irregular. blinkSpeed
    // scales the whole range so a >1 multiplier blinks more often.
    final speed = max(widget.blinkSpeed, 0.1);
    final baseMs = max(200, (2800 / speed).round());
    final rangeMs = max(200, (2500 / speed).round());
    _blinkTimer = Timer(
      Duration(milliseconds: baseMs + _rnd.nextInt(rangeMs)),
      () async {
        if (!mounted) return;
        await _blink.forward(from: 0);
        if (!mounted) return;
        _blink.value = 0;
        _scheduleBlink();
      },
    );
  }

  @override
  void dispose() {
    _blinkTimer?.cancel();
    _gaze.dispose();
    _blink.dispose();
    _queenIdle.dispose();
    super.dispose();
  }

  /// Parabolic open→closed→open curve. `t` is the blink controller's
  /// normalized progress; returns scaleY ∈ [0, 1]. Clamped above zero
  /// so the eye never completely disappears (a 1px slit reads as
  /// "blinking" rather than "gone").
  double _scaleY(double t) {
    if (t <= 0 || t >= 1) return 1.0;
    return max(0.08, 1 - 4 * t * (1 - t));
  }

  @override
  Widget build(BuildContext context) {
    final outer = widget.size;
    final face = outer * 0.90;
    final pad = (outer - face) / 2;
    final maxShift = face * 0.030;

    return SizedBox(
      width: outer,
      height: outer,
      child: Padding(
        padding: EdgeInsets.all(pad),
        child: Stack(
          fit: StackFit.expand,
          children: [
            // Apricot radial gradient face — deepest near center,
            // fading to pale cream-apricot at the edge. Optional thin
            // white ring (ring: true) traces the outer boundary.
            DecoratedBox(
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                gradient: RadialGradient(
                  center: Alignment.center,
                  radius: widget.gradientRadius,
                  colors: const [
                    Color(0xFFFC822C),
                    Color(0xFFFFE2C6),
                  ],
                ),
                border: widget.ring
                    ? Border.all(
                        color: Colors.white.withValues(alpha: 0.92),
                        width: 1.4,
                      )
                    : null,
                boxShadow: [
                  BoxShadow(
                    color: brand.accent.withValues(alpha: 0.18),
                    blurRadius: 18,
                    offset: const Offset(0, 8),
                  ),
                ],
              ),
            ),
            AnimatedBuilder(
              animation: Listenable.merge([_gaze, _blink, _queenIdle]),
              builder: (context, _) {
                final g = _gaze.value;
                // Reactive override: shake = horizontal sweep + small
                // downward bias; nod = vertical sweep. Frequency rides
                // on the existing 3.2s gaze cycle via a phase
                // multiplier so we don't need a separate controller.
                double dx;
                double dy;
                if (widget.reactiveShake > 0) {
                  final s = widget.reactiveShake;
                  final freq = s == 1 ? 5.0 : 8.0;
                  final amp = (s == 1 ? 0.07 : 0.13) * face;
                  dx = sin(2 * pi * g * freq) * amp;
                  dy = face * 0.022 * s;
                } else if (widget.reactiveNod > 0) {
                  final n = widget.reactiveNod;
                  final freq = n == 1 ? 4.0 : 6.5;
                  final amp = (n == 1 ? 0.10 : 0.18) * face;
                  // Small rightward bias — real nodding rarely
                  // happens with eyes locked dead-center; a slight
                  // off-axis lean before the bob reads as natural
                  // affirmation rather than a metronome.
                  dx = face * 0.022 * n;
                  dy = sin(2 * pi * g * freq) * amp;
                } else if (widget.queenIdle) {
                  // Queen idle: gentle vertical-only drift. Driven by
                  // the dedicated 6s _queenIdle controller at
                  // frequency 1.0, so exactly one sine cycle fits per
                  // controller cycle. At the controller's 1→0 wrap,
                  // sin(2π·1)=sin(0)=0 AND cos(2π·1)=cos(0)=1 — both
                  // position and velocity are continuous, so the eye
                  // glides up-down forever without a perceptible
                  // stutter. Amplitude face × 0.04 ≈ 2–4px depending
                  // on size; horizontal stays at 0 because the brain
                  // reads horizontal eye drift as head rotation
                  // (which would un-anchor the crown above), while
                  // vertical drift does not.
                  dx = 0;
                  dy = sin(2 * pi * _queenIdle.value) * face * 0.04;
                } else if (widget.lockGaze) {
                  // Eyes pinned dead-center, no Lissajous, no offset —
                  // reads as Lumi looking straight at the user. Splash
                  // / hero beats use this so the only motion on the
                  // face is the (single-eye) blink.
                  dx = 0;
                  dy = 0;
                } else if (widget.gazeBias != null) {
                  // Parked gaze: y locked to the bias height, x runs
                  // the default Lissajous horizontal sweep with the
                  // bias.x as a static center offset. Reads as "eyes
                  // pinned to a vertical zone (top of head, etc.) and
                  // scanning side-to-side."
                  final bias = widget.gazeBias!;
                  dx = bias.x * face * 0.07 - cos(2 * pi * g) * maxShift;
                  dy = bias.y * face * 0.18;
                } else {
                  dx = -cos(2 * pi * g) * maxShift;
                  dy = 0;
                }
                final bl = _blink.value;
                // Wink mode: only the right eye participates. Left
                // stays scaleY=1 (open). Skips the asymmetric blink
                // lag — a wink IS the asymmetry.
                final leftScale = widget.wink ? 1.0 : _scaleY(bl);
                final rightScale = widget.wink
                    ? _scaleY(bl)
                    : _scaleY(bl - _blinkLag);

                Widget eye(double scale) => Transform.translate(
                      offset: Offset(dx, dy),
                      child: Transform.scale(
                        scaleY: scale,
                        child: _Eye(size: face),
                      ),
                    );

                return Stack(
                  fit: StackFit.expand,
                  children: [
                    Positioned(
                      left: face * 0.30,
                      top: face * 0.38,
                      child: eye(leftScale),
                    ),
                    Positioned(
                      right: face * 0.30,
                      top: face * 0.38,
                      child: eye(rightScale),
                    ),
                  ],
                );
              },
            ),
          ],
        ),
      ),
    );
  }
}

class _Eye extends StatelessWidget {
  final double size;
  const _Eye({required this.size});

  @override
  Widget build(BuildContext context) {
    return Container(
      width: size * 0.055,
      height: size * 0.13,
      decoration: BoxDecoration(
        color: brand.ink,
        borderRadius: BorderRadius.circular(size * 0.04),
      ),
    );
  }
}
