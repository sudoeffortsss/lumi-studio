import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:image/image.dart' as img;

/// Lightweight, FILE-BASED selfie quality checks — run on the captured photo
/// (not the live camera stream), so they're reliable + testable and never
/// touch the fragile image-stream / rotation path.
///
/// Currently: an under-exposure ("too dark") check used as a SOFT
/// post-capture nudge — never a hard block. Pairs with the persistent
/// pre-capture hints ([SelfieSetupHints]) and the existing post-capture face
/// gate (FaceDetectionService.hasFace).
class SelfieQuality {
  SelfieQuality._();

  /// Mean-luminance threshold (0-255) below which a shot reads as too dim
  /// for a good makeup result. Conservative on purpose so it only fires on
  /// genuinely under-lit shots (avoids false positives on deeper skin tones
  /// or moody-but-fine light). Tune on device.
  static const double darkThreshold = 60.0;

  /// True if the captured image is likely under-lit. Best-effort: returns
  /// false on any decode error (never nag on uncertainty). Heavy work runs
  /// on a background isolate so it can't jank the capture UI.
  static Future<bool> isTooDark(String path) async {
    try {
      final bytes = await File(path).readAsBytes();
      final mean = await compute(_meanLuminance, bytes);
      if (mean == null) return false;
      return mean < darkThreshold;
    } catch (e) {
      debugPrint('SelfieQuality.isTooDark failed: $e');
      return false;
    }
  }
}

/// Isolate entry: decode, downsample, and average Rec. 601 luma. Downsampling
/// to a 64px-wide box keeps this well under a frame even for large captures —
/// we only need an average, not detail.
double? _meanLuminance(Uint8List bytes) {
  final decoded = img.decodeImage(bytes);
  if (decoded == null) return null;
  final small = img.copyResize(decoded, width: 64);
  var sum = 0.0;
  var count = 0;
  for (var y = 0; y < small.height; y++) {
    for (var x = 0; x < small.width; x++) {
      final p = small.getPixel(x, y);
      sum += 0.299 * p.r + 0.587 * p.g + 0.114 * p.b;
      count++;
    }
  }
  return count == 0 ? null : sum / count;
}
