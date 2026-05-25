import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart' show debugPrint;
import 'package:flutter/painting.dart' show TextPainter, TextSpan, TextStyle;
import 'package:path_provider/path_provider.dart';

import '../ui/tokens.dart' show fontPlayfair;

/// The mark stamped onto every image that leaves the app via Share.
/// Brand wordmark — intentionally NOT localized. Change this single
/// constant to swap the text (e.g. to append a social @handle).
const String kShareWatermarkText = 'Lumi Studio';

/// Composites the [kShareWatermarkText] wordmark into the bottom-right
/// corner of [source] (encoded PNG/JPEG bytes) and returns the result
/// as PNG bytes.
///
/// This is the distribution hook: a shared Lumi look is free
/// advertising only if the viewer can tell which app made it. The
/// in-app image and the on-disk cache are never touched — only the
/// exported copy is stamped.
///
/// Sizing is derived from the image height so the mark looks identical
/// regardless of the resolution Gemini returns. Throws on a
/// decode/encode failure — [watermarkedShareFile] catches that and
/// falls back to the un-stamped original.
Future<Uint8List> watermarkImageBytes(Uint8List source) async {
  final codec = await ui.instantiateImageCodec(source);
  final frame = await codec.getNextFrame();
  final ui.Image image = frame.image;
  try {
    final double w = image.width.toDouble();
    final double h = image.height.toDouble();

    final recorder = ui.PictureRecorder();
    final canvas = ui.Canvas(recorder);
    canvas.drawImage(image, ui.Offset.zero, ui.Paint());

    final double fontSize = h * 0.034;
    final double margin = h * 0.030;

    final painter = TextPainter(
      text: TextSpan(
        text: kShareWatermarkText,
        style: TextStyle(
          fontFamily: fontPlayfair,
          fontStyle: ui.FontStyle.italic,
          fontWeight: ui.FontWeight.w700,
          fontSize: fontSize,
          letterSpacing: fontSize * 0.01,
          color: const ui.Color(0xFFFFFFFF),
          // Two shadows (soft + crisp) keep white text legible on a
          // bright selfie as well as a dark one.
          shadows: [
            ui.Shadow(
              color: const ui.Color(0x73000000),
              blurRadius: fontSize * 0.5,
              offset: ui.Offset(0, fontSize * 0.04),
            ),
            const ui.Shadow(
              color: ui.Color(0x59000000),
              blurRadius: 2,
            ),
          ],
        ),
      ),
      textDirection: ui.TextDirection.ltr,
    )..layout();

    painter.paint(
      canvas,
      ui.Offset(w - painter.width - margin, h - painter.height - margin),
    );

    final ui.Picture picture = recorder.endRecording();
    try {
      final ui.Image out = await picture.toImage(image.width, image.height);
      try {
        final data = await out.toByteData(format: ui.ImageByteFormat.png);
        if (data == null) {
          throw StateError('watermark: toByteData returned null');
        }
        return data.buffer.asUint8List();
      } finally {
        out.dispose();
      }
    } finally {
      picture.dispose();
    }
  } finally {
    image.dispose();
  }
}

/// Stamps [source] with the watermark and writes the result to a temp
/// PNG file, returning its path — ready to hand to `XFile` / share_plus.
///
/// Fail-soft: if compositing throws (corrupt bytes, decode failure) the
/// *original* [source] is written instead, so the share still goes
/// through. A mark-less share beats a failed share.
Future<String> watermarkedShareFile(Uint8List source) async {
  Uint8List bytes;
  try {
    bytes = await watermarkImageBytes(source);
  } catch (e) {
    debugPrint('watermark: compositing failed, sharing original — $e');
    bytes = source;
  }
  final dir = await getTemporaryDirectory();
  final file = File('${dir.path}/lumi_studio_share.png');
  await file.writeAsBytes(bytes, flush: true);
  return file.path;
}
