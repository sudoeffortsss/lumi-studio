import 'dart:math' as math;
import 'package:flutter/material.dart';

import '../../l10n/app_localizations.dart';
import '../models/persona_result.dart';
import 'frosted_card.dart';
import 'tokens.dart';

/// Three-ring PSR persona summary — one ring per dimension
/// (Presence / Softness / Refinement), each rendering a percentage
/// arc + text label. Wrapped in a [FrostedCard] so callers just drop
/// it into any layout.
///
/// Used by both [ResultScreen] (post-quiz reveal) and
/// [ProfileScreen] (current-identity card). Keeping the visual
/// shared means the two screens stay in lockstep — same arc stroke,
/// same colours, same percentage typography. Visual tuning lives
/// here exclusively.
class DimensionRings extends StatelessWidget {
  final PersonaResult result;
  const DimensionRings({super.key, required this.result});

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    return FrostedCard(
      padding: const EdgeInsets.symmetric(
          horizontal: AppSpace.md, vertical: AppSpace.lg),
      child: Row(
        children: [
          Expanded(
              child: _Ring(label: l10n.dimensionPresence, value: result.presence)),
          Expanded(
              child: _Ring(label: l10n.dimensionSoftness, value: result.softness)),
          Expanded(
              child: _Ring(label: l10n.dimensionRefinement, value: result.refinement)),
        ],
      ),
    );
  }
}

class _Ring extends StatelessWidget {
  final String label;
  final double value;
  const _Ring({required this.label, required this.value});

  @override
  Widget build(BuildContext context) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        SizedBox(
          width: 88,
          height: 88,
          child: Stack(
            alignment: Alignment.center,
            children: [
              CustomPaint(
                size: const Size.square(88),
                painter: _RingArcPainter(value: value),
              ),
              Text(
                '${(value * 100).round()}%',
                style: AppText.title().copyWith(
                  fontSize: 22,
                  fontWeight: FontWeight.w600,
                  color: brand.ink,
                ).vf,
              ),
            ],
          ),
        ),
        const SizedBox(height: AppSpace.sm),
        Text(
          label,
          style: AppText.label().copyWith(
            color: brand.ink.withValues(alpha: 0.7),
            fontWeight: FontWeight.w500,
          ).vf,
        ),
      ],
    );
  }
}

/// Circular progress arc. Starts at 12 o'clock, sweeps clockwise.
/// The coloured stroke is pushed a touch brighter than the Continue
/// button by lerping `accentHi` 15% toward white; the track is a
/// soft white wash so the ring shape is visible even at 0%.
class _RingArcPainter extends CustomPainter {
  final double value;
  _RingArcPainter({required this.value});

  static const double _strokeWidth = 7;

  @override
  void paint(Canvas canvas, Size size) {
    final rect = Rect.fromLTWH(
      _strokeWidth / 2,
      _strokeWidth / 2,
      size.width - _strokeWidth,
      size.height - _strokeWidth,
    );

    final track = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = _strokeWidth
      ..color = Colors.white.withValues(alpha: 0.5);
    canvas.drawArc(rect, 0, 2 * math.pi, false, track);

    final sweep = value.clamp(0.0, 1.0) * 2 * math.pi;
    if (sweep <= 0) return;

    final bright = Color.lerp(brand.accentHi, Colors.white, 0.15)!;
    final progress = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = _strokeWidth
      ..strokeCap = StrokeCap.round
      ..color = bright;
    canvas.drawArc(rect, -math.pi / 2, sweep, false, progress);
  }

  @override
  bool shouldRepaint(_RingArcPainter oldDelegate) =>
      oldDelegate.value != value;
}
