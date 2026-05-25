import 'dart:io';
import 'dart:isolate';

import 'package:flutter/foundation.dart';
import 'package:google_mlkit_face_detection/google_mlkit_face_detection.dart';
import 'package:image/image.dart' as img;

/// On-device face-presence check applied AFTER a user-supplied photo
/// arrives (camera capture or gallery pick) and BEFORE we burn a
/// generation credit on it.
///
/// Why post-capture instead of live during the viewfinder:
///   - Live frame processing forces an `ImageStream` from the
///     `camera` plugin and a per-frame ML Kit call, hot on the
///     main isolate. Drops the preview FPS noticeably on older
///     devices and complicates the disposal lifecycle.
///   - The user-perceptible win (gating capture button by "face
///     visible in viewfinder") is small — the user is looking at
///     their own face on the preview already. The actual abuse
///     vector is "user picks a non-selfie from gallery" or "user
///     captures with the camera obscured", both caught equally
///     well by a single post-capture check.
///   - This is the pattern that shipped in the prior lumistudio
///     project, carried over on purpose.
///
/// Why bake EXIF orientation:
///   ML Kit's `InputImage.fromFilePath` reads raw pixels and
///   ignores EXIF Orientation. An iPhone in portrait writes the
///   sensor's landscape pixels + `Orientation=6` ("rotate 90° CW
///   when displaying"). Feeding that to ML Kit as-is means ML Kit
///   sees a sideways face and frequently misses it. We decode via
///   `package:image`, call `bakeOrientation` to physically rotate
///   the pixels into upright form, re-encode JPEG to a temp file,
///   and pass THAT to ML Kit. The `image` decode + re-encode round-
///   trip is ~50-150ms on a recent iPhone — acceptable for a one-
///   shot validation.
///
/// **Failure mode:** any internal error (decode failure, ML Kit
/// crash) returns `true` (lets the photo through). The user's
/// intent is to validate, not to gatekeep; if the validator itself
/// is broken we shouldn't strand the user. The backend's
/// `/api/generate` is the last line of defense for absolute abuse
/// prevention.
class FaceDetectionService {
  static final FaceDetector _faceDetector = FaceDetector(
    options: FaceDetectorOptions(
      enableClassification: false,
      enableLandmarks: false,
      enableContours: false,
      enableTracking: false,
      // `fast` mode — matches the prior lumistudio implementation.
      // Earlier we tried `accurate` + minFaceSize/area filters to
      // suppress false positives on book covers, but those
      // tightenings also rejected legitimate selfies (small frame,
      // off-angle, partially-cropped). Letting an occasional
      // non-face through (Gemini just returns something quirky)
      // is better than rejecting a real selfie.
      performanceMode: FaceDetectorMode.fast,
    ),
  );

  /// Returns true when the image at [imagePath] contains at least
  /// one detectable face. Returns true on internal errors (fail-
  /// open — see class doc).
  static Future<bool> hasFace(String imagePath) async {
    String? tempPath;
    try {
      final file = File(imagePath);
      final bytes = await file.readAsBytes();

      // Decode + physically bake EXIF orientation + re-encode JPEG on a
      // background isolate. `package:image` is pure Dart and CPU-heavy;
      // running it on the UI isolate froze the whole app while a photo
      // was processed. `Isolate.run` moves it off the UI thread so the
      // app stays responsive. Returns null if the image can't decode.
      final orientedBytes = await Isolate.run<Uint8List?>(() {
        final decoded = img.decodeImage(bytes);
        if (decoded == null) return null;
        final oriented = img.bakeOrientation(decoded);
        return Uint8List.fromList(img.encodeJpg(oriented));
      });
      if (orientedBytes == null) {
        debugPrint('[FaceDetection] image decode failed — letting through');
        return true;
      }

      tempPath = '${imagePath}_oriented.jpg';
      await File(tempPath).writeAsBytes(orientedBytes);

      final inputImage = InputImage.fromFilePath(tempPath);
      final faces = await _faceDetector.processImage(inputImage);
      debugPrint('[FaceDetection] ${faces.length} face(s) found');
      return faces.isNotEmpty;
    } catch (e) {
      debugPrint('[FaceDetection] error — letting through: $e');
      return true;
    } finally {
      if (tempPath != null) {
        try {
          await File(tempPath).delete();
        } catch (_) {}
      }
    }
  }

  /// Release the underlying ML Kit detector. Call once at app
  /// teardown; usually safe to skip in mobile apps where process
  /// exit reclaims resources anyway.
  static Future<void> dispose() async {
    await _faceDetector.close();
  }
}
