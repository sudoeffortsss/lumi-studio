import 'package:flutter/material.dart';
import 'tokens.dart';

/// Viewfinder-style frame: an [AspectRatio] box with four L-shaped
/// corner brackets drawn on top of [child]. Reads as a document-
/// scanner / camera capture region without needing an explicit label.
///
/// The brackets are painted in an [IgnorePointer] layer so taps fall
/// through to whatever sits underneath (a selfie preview, a scanned
/// document, etc.).
class BracketFrame extends StatelessWidget {
  final Widget child;
  final double aspectRatio;
  final double armLength;
  final double stroke;
  final Color? color;

  const BracketFrame({
    super.key,
    required this.child,
    this.aspectRatio = 3 / 4,
    this.armLength = 24,
    this.stroke = 2.4,
    this.color,
  });

  @override
  Widget build(BuildContext context) {
    return AspectRatio(
      aspectRatio: aspectRatio,
      child: Stack(
        fit: StackFit.expand,
        children: [
          child,
          IgnorePointer(
            child: CustomPaint(
              painter: _BracketPainter(
                armLength: armLength,
                stroke: stroke,
                color: color ?? brand.accent,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _BracketPainter extends CustomPainter {
  final double armLength;
  final double stroke;
  final Color color;
  const _BracketPainter({
    required this.armLength,
    required this.stroke,
    required this.color,
  });

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = stroke
      ..strokeCap = StrokeCap.square
      ..color = color;

    final w = size.width;
    final h = size.height;
    final a = armLength;

    // Top-left
    canvas.drawLine(Offset(0, a), const Offset(0, 0), paint);
    canvas.drawLine(const Offset(0, 0), Offset(a, 0), paint);

    // Top-right
    canvas.drawLine(Offset(w - a, 0), Offset(w, 0), paint);
    canvas.drawLine(Offset(w, 0), Offset(w, a), paint);

    // Bottom-right
    canvas.drawLine(Offset(w, h - a), Offset(w, h), paint);
    canvas.drawLine(Offset(w, h), Offset(w - a, h), paint);

    // Bottom-left
    canvas.drawLine(Offset(a, h), Offset(0, h), paint);
    canvas.drawLine(Offset(0, h), Offset(0, h - a), paint);
  }

  @override
  bool shouldRepaint(covariant _BracketPainter oldDelegate) =>
      oldDelegate.armLength != armLength ||
      oldDelegate.stroke != stroke ||
      oldDelegate.color != color;
}
