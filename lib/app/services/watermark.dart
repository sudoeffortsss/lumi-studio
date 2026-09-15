import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart' show debugPrint;
import 'package:flutter/painting.dart' show TextPainter, TextSpan, TextStyle;
import 'package:path_provider/path_provider.dart';

import '../ui/tokens.dart' show fontUrbanist, brand;

/// Composites the Lumi wordmark into the bottom-right corner of
/// [source] (encoded PNG/JPEG bytes) and returns the result as PNG
/// bytes.
///
/// The mark is a frosted-glass capsule carrying the "Lumi Studio"
/// wordmark — two-tone ("Lumi" in the brand accent, " Studio" in ink),
/// Urbanist Light, to match the launch splash screen.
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

    final double fontSize = h * 0.023;

    // Two-tone wordmark, matching the splash screen: "Lumi" in the
    // brand accent, " Studio" in ink. Urbanist Regular, lightly tracked.
    final painter = TextPainter(
      text: TextSpan(
        style: TextStyle(
          fontFamily: fontUrbanist,
          fontWeight: ui.FontWeight.w400,
          fontSize: fontSize,
          letterSpacing: fontSize * 0.04,
        ),
        children: [
          TextSpan(text: 'Lumi', style: TextStyle(color: brand.accent)),
          TextSpan(text: ' Studio', style: TextStyle(color: brand.ink)),
        ],
      ),
      textDirection: ui.TextDirection.ltr,
    )..layout();

    // Frosted-glass capsule sized around the wordmark, pinned
    // bottom-right.
    final double padH = fontSize * 0.8;
    final double padV = fontSize * 0.45;
    final double margin = h * 0.028;
    final double capW = painter.width + padH * 2;
    final double capH = painter.height + padV * 2;
    final ui.Rect capRect = ui.Rect.fromLTWH(
      w - margin - capW,
      h - margin - capH,
      capW,
      capH,
    );
    final ui.RRect capsule = ui.RRect.fromRectAndRadius(
      capRect,
      ui.Radius.circular(capH / 2),
    );

    // Soft drop shadow so the capsule lifts off a busy photo.
    canvas.drawRRect(
      capsule.shift(ui.Offset(0, fontSize * 0.10)),
      ui.Paint()
        ..color = const ui.Color(0x2E000000)
        ..maskFilter =
            ui.MaskFilter.blur(ui.BlurStyle.normal, fontSize * 0.30),
    );

    // Frosted-glass effect: blur the photo behind the capsule, then a
    // translucent white fill on top.
    canvas.save();
    canvas.clipRRect(capsule);
    canvas.drawImage(
      image,
      ui.Offset.zero,
      ui.Paint()
        ..imageFilter =
            ui.ImageFilter.blur(sigmaX: h * 0.012, sigmaY: h * 0.012),
    );
    canvas.drawRRect(
      capsule,
      ui.Paint()..color = const ui.Color(0x99FFFFFF),
    );
    canvas.restore();

    // Hairline glass rim.
    canvas.drawRRect(
      capsule,
      ui.Paint()
        ..style = ui.PaintingStyle.stroke
        ..strokeWidth = fontSize * 0.045
        ..color = const ui.Color(0xB3FFFFFF),
    );

    painter.paint(
      canvas,
      ui.Offset(capRect.left + padH, capRect.top + padV),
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
