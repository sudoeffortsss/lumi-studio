import 'dart:io' show Platform;
import 'dart:ui' show Size;

import 'package:camera/camera.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart' show DeviceOrientation;
import 'package:google_mlkit_face_detection/google_mlkit_face_detection.dart';

import 'selfie_quality.dart' show SelfieQuality;

/// Master switch for the LIVE pre-capture guidance (oval overlay + real-time
/// status line + optional auto-capture). Flip to `false` to bypass the entire
/// live path — the camera falls back to a plain mirrored preview with manual
/// capture only. Kept as a compile-time const so a bad on-device interaction
/// (a device where the stream/rotation misbehaves) can be killed with a
/// one-line rebuild, with zero risk to the working manual-capture flow.
const bool kLiveSelfieGuidance = true;

// Auto-capture is a RUNTIME, user-controlled setting (CaptureSettings + the
// on-screen toggle chip), not a compile-time const — it defaults OFF and is
// passed into [SelfieGuidanceController.autoCapture]. When off, all the live
// detection still runs (oval + status line + apricot "ready"); only the
// auto-shutter is disabled, and the user taps to capture whenever they like.

/// The single highest-priority coaching state derived from a live camera
/// frame. Ordered by the priority in which they're surfaced (a lower item
/// only shows once every item above it passes). Messages are intentionally
/// NON-DIRECTIONAL ("center your face", not "move left") so the front-camera
/// mirror/rotation never inverts the instruction.
enum SelfieGuidance {
  searching, // no face detected / stream warming up
  moveCloser,
  moveBack,
  center,
  lookStraight,
  tooDark,
  holdStill, // all checks pass — ready / auto-capture imminent
}

/// Drives live capture coaching off a running [CameraController] image stream.
///
/// Feeds throttled frames to ML Kit Face Detection (geometry only — bbox +
/// head Euler angles, no landmarks/contours/classification) plus a
/// self-computed frame brightness, and boils the result down to ONE
/// [SelfieGuidance] state per frame. Purely advisory: it never blocks or owns
/// capture — the screen keeps full manual control, and this just (a) updates a
/// status line + oval tint and (b) optionally nudges an auto-capture once
/// everything is good.
///
/// SAFETY: every failure mode (stream won't start, unsupported frame format,
/// rotation null, detector throws) degrades to "no guidance" — the plain
/// preview + manual capture keep working. Nothing here can strand the user.
class SelfieGuidanceController extends ChangeNotifier {
  SelfieGuidanceController({
    required this.controller,
    required this.description,
    this.onReadyToCapture,
    this.autoCapture = false,
  });

  final CameraController controller;
  final CameraDescription description;

  /// When true, fire [onReadyToCapture] once framing + lighting all pass for
  /// [_readyFramesToFire] consecutive frames. User-controlled (CaptureSettings);
  /// mutable so the screen can flip it live when the on-screen toggle changes.
  bool autoCapture;

  /// Fired ONCE per framing session when auto-capture conditions hold. The
  /// screen wires this to its capture path (which stops this stream first).
  final VoidCallback? onReadyToCapture;

  final FaceDetector _detector = FaceDetector(
    options: FaceDetectorOptions(
      performanceMode: FaceDetectorMode.fast,
      enableClassification: false,
      enableLandmarks: false,
      enableContours: false,
      // Tracking smooths detection across frames (stable bbox) and is allowed
      // with `fast` mode (unlike `accurate`).
      enableTracking: true,
    ),
  );

  // --- Tunables (tune on a real device; see class doc) ----------------------
  /// Flip to true to log per-frame geometry (area / offset / yaw / roll /
  /// luma + the raw buffer & box dims) — the fastest way to tune the constants
  /// below on a physical device. Temporarily ON for distance-threshold tuning
  /// (2026-07); flip back to false before shipping the IPA.
  static const bool _debugGuidance = false;

  /// Face-box AREA as a fraction of the whole frame. Below → too far (move
  /// closer); above [_maxFaceArea] → too close (move back). AREA (not height)
  /// is used deliberately: it is rotation-INVARIANT, so it is correct on both
  /// Android (ML Kit returns an upright box) and iOS (ML Kit IGNORES the
  /// rotation metadata and returns the box in the raw delivered-buffer frame),
  /// with no need to guess which buffer axis is "vertical". These two values
  /// are starting guesses — TUNE on-device with [_debugGuidance]. (2026-07:
  /// min 0.06 -> 0.12 -> 0.20 so "move closer" keeps pushing until the face
  /// fills more of the frame — a bigger face makes the Gemini makeup result
  /// easier/better; max 0.42 -> 0.50 loosened "too close". Refine from the
  /// debug log.)
  static const double _minFaceArea = 0.20;
  static const double _maxFaceArea = 0.50;

  /// Max normalized distance of the face-box center from frame center before
  /// we ask the user to center (compared squared, so this is the radius).
  static const double _centerTol = 0.20;

  /// Max absolute head yaw/roll (degrees) before we ask for a straight look.
  static const double _angleTol = 14.0;

  /// Consecutive all-pass frames required before auto-capture fires.
  static const int _readyFramesToFire = 4;

  /// Min wall-clock gap between processed frames — caps ML Kit + luma work at
  /// ~4-5 fps to protect preview FPS + thermals. Combined with [_busy].
  static const Duration _minInterval = Duration(milliseconds: 220);

  static const Map<DeviceOrientation, int> _deviceOrientationDegrees = {
    DeviceOrientation.portraitUp: 0,
    DeviceOrientation.landscapeLeft: 90,
    DeviceOrientation.portraitDown: 180,
    DeviceOrientation.landscapeRight: 270,
  };

  SelfieGuidance _state = SelfieGuidance.searching;
  SelfieGuidance get state => _state;

  /// Whether the image stream is currently delivering frames. False before
  /// [start] succeeds, after [stop], or if the stream failed to open. The
  /// screen gates the live oval + status line on this so a device where the
  /// stream won't open cleanly just falls back to plain static hints.
  bool get isStreaming => _streaming;

  // Capture is NEVER gated on live face detection — the viewfinder buttons stay
  // tappable in every state. Live guidance (oval tint, coaching, optional
  // auto-capture) is purely additive; bad framing is handled by the
  // post-capture face check, not by disabling the shutter. (An earlier
  // `captureUnlocked` gate + frame-count/watchdog fallbacks were removed
  // 2026-07 for this reason — do not reintroduce a shutter gate here.)

  bool _streaming = false;
  bool _busy = false;
  bool _disposed = false;
  bool _captureFired = false;

  // One-time diagnostic latches (log survives profile/release builds, unlike
  // asserts) so a single `flutter run --profile` reveals exactly where the live
  // pipeline dies: stream start, first frame delivered, first detector result.
  bool _loggedFirstFrame = false;
  bool _loggedFirstResult = false;

  /// Auto-capture only arms after we've seen at least one non-ready frame,
  /// so a fresh session (or a Retake on an already-well-framed face) doesn't
  /// snap the instant the stream opens.
  bool _armed = false;
  int _readyCount = 0;
  DateTime _lastProcessed = DateTime.fromMillisecondsSinceEpoch(0);

  /// Begin streaming frames. Safe to call when already streaming (no-op). On
  /// any platform failure, guidance simply stays off — never throws upward.
  Future<void> start() async {
    if (_streaming || _disposed) return;
    try {
      await controller.startImageStream(_onFrame);
      _streaming = true;
      debugPrint('[SelfieGuidance] stream started — awaiting frames');
    } catch (e) {
      debugPrint('[SelfieGuidance] startImageStream failed — guidance off: $e');
      _streaming = false;
    }
    if (!_disposed) notifyListeners();
  }

  /// Stop streaming. MUST be awaited before the screen calls takePicture() —
  /// iOS cannot reliably capture a still while an image stream is live.
  Future<void> stop() async {
    _captureFired = false;
    _readyCount = 0;
    _loggedFirstFrame = false;
    _loggedFirstResult = false;
    if (!_streaming) return;
    _streaming = false;
    try {
      await controller.stopImageStream();
    } catch (e) {
      debugPrint('[SelfieGuidance] stopImageStream failed: $e');
    }
    if (!_disposed) notifyListeners();
  }

  void _onFrame(CameraImage image) {
    if (_disposed || _busy || !_streaming) return;
    if (!_loggedFirstFrame) {
      _loggedFirstFrame = true;
      debugPrint(
        '[SelfieGuidance] first frame ${image.width}x${image.height} '
        'format=${image.format.raw} planes=${image.planes.length}',
      );
    }
    final now = DateTime.now();
    if (now.difference(_lastProcessed) < _minInterval) return;
    _busy = true;
    _process(image).whenComplete(() {
      _busy = false;
      _lastProcessed = DateTime.now();
    });
  }

  Future<void> _process(CameraImage image) async {
    // _meanLuma self-catches (returns 255 on any error) so it never throws.
    final luma = _meanLuma(image);
    Face? face;
    try {
      final input = _toInputImage(image);
      // Re-check _disposed right before the native call so dispose()->close()
      // can't tear the detector down mid-processImage.
      if (input != null && !_disposed) {
        final faces = await _detector.processImage(input);
        if (!_loggedFirstResult) {
          _loggedFirstResult = true;
          debugPrint(
            '[SelfieGuidance] detector first result: ${faces.length} face(s)',
          );
        }
        if (faces.isNotEmpty) {
          // Coach toward the largest (nearest) face if several are in frame.
          faces.sort((a, b) => (b.boundingBox.width * b.boundingBox.height)
              .compareTo(a.boundingBox.width * a.boundingBox.height));
          face = faces.first;
        }
      } else if (input == null && !_loggedFirstResult) {
        _loggedFirstResult = true;
        debugPrint(
          '[SelfieGuidance] _toInputImage returned null '
          '(format=${image.format.raw}, planes=${image.planes.length}) — '
          'no ML face detection this session',
        );
      }
    } catch (e) {
      if (!_loggedFirstResult) {
        _loggedFirstResult = true;
        debugPrint('[SelfieGuidance] detector threw (first frame): $e');
      }
      // Fall through with face == null. We still call _evaluate below (treat
      // as "no face this frame") so the oval + coaching keep updating even
      // when the detector throws every frame — guidance degrades gracefully
      // and never freezes.
    }
    if (!_disposed) _evaluate(face, image, luma);
  }

  void _evaluate(Face? face, CameraImage image, double luma) {
    late SelfieGuidance next;
    if (face == null) {
      // No face. In a genuinely dim room ML Kit often can't find a face at
      // all, so a dark faceless frame is almost always a lighting problem —
      // surface that instead of a bare "searching" (the static "Good light"
      // hint is dropped in live mode, so this is the only lighting cue left).
      next = luma < SelfieQuality.darkThreshold
          ? SelfieGuidance.tooDark
          : SelfieGuidance.searching;
    } else {
      // A real face is in frame — derive framing/lighting guidance from it.
      final box = face.boundingBox;
      final rawW = image.width.toDouble();
      final rawH = image.height.toDouble();
      final frameArea = rawW * rawH;
      // Distance via face-box AREA fraction — rotation-INVARIANT (see
      // [_minFaceArea]), so it's correct whether the box came back upright
      // (Android) or in the raw buffer frame (iOS), with no axis guess.
      final areaRatio =
          frameArea == 0 ? 0.0 : (box.width * box.height) / frameArea;
      // Centering: normalize the box center against the dims of the SPACE the
      // box actually lives in. Android honors rotation (upright → swap dims
      // for 90/270); iOS ignores it (raw buffer → no swap).
      final deg = _rotationDegrees() ?? 0;
      final swap = Platform.isAndroid && (deg == 90 || deg == 270);
      final nw = swap ? rawH : rawW;
      final nh = swap ? rawW : rawH;
      final cx = nw == 0 ? 0.0 : box.center.dx / nw - 0.5;
      final cy = nh == 0 ? 0.0 : box.center.dy / nh - 0.5;
      final offsetSq = cx * cx + cy * cy;
      final yaw = (face.headEulerAngleY ?? 0).abs();
      final roll = (face.headEulerAngleZ ?? 0).abs();

      if (_debugGuidance) {
        debugPrint(
          '[SelfieGuidance] area=${areaRatio.toStringAsFixed(3)} '
          'off=${offsetSq.toStringAsFixed(3)} yaw=${yaw.toStringAsFixed(0)} '
          'roll=${roll.toStringAsFixed(0)} luma=${luma.toStringAsFixed(0)} '
          'buf=${image.width}x${image.height} '
          'box=${box.width.toInt()}x${box.height.toInt()}',
        );
      }

      if (areaRatio < _minFaceArea) {
        next = SelfieGuidance.moveCloser;
      } else if (areaRatio > _maxFaceArea) {
        next = SelfieGuidance.moveBack;
      } else if (offsetSq > _centerTol * _centerTol) {
        next = SelfieGuidance.center;
      } else if (yaw > _angleTol || roll > _angleTol) {
        next = SelfieGuidance.lookStraight;
      } else if (luma < SelfieQuality.darkThreshold) {
        next = SelfieGuidance.tooDark;
      } else {
        next = SelfieGuidance.holdStill;
      }
    }

    // Arm on the first non-ready frame — prevents an instant snap on stream
    // open and an immediate re-snap after Retake on a still-perfect face.
    if (next != SelfieGuidance.holdStill) _armed = true;

    _setState(next);

    if (next == SelfieGuidance.holdStill) {
      _readyCount++;
      if (autoCapture &&
          _armed &&
          !_captureFired &&
          _readyCount >= _readyFramesToFire) {
        _captureFired = true;
        onReadyToCapture?.call();
      }
    } else {
      _readyCount = 0;
    }
  }

  void _setState(SelfieGuidance s) {
    if (_state == s || _disposed) return;
    _state = s;
    notifyListeners();
  }

  /// Rotation to feed ML Kit, in degrees. iOS uses the raw sensor orientation
  /// directly; Android compensates by device orientation + lens direction.
  /// Also drives the upright-dims swap in [_evaluate]. Returns null when the
  /// device orientation isn't mappable (Android only).
  int? _rotationDegrees() {
    final sensor = description.sensorOrientation;
    if (Platform.isIOS) return sensor;
    final comp = _deviceOrientationDegrees[controller.value.deviceOrientation];
    if (comp == null) return null;
    if (description.lensDirection == CameraLensDirection.front) {
      return (sensor + comp) % 360;
    }
    return (sensor - comp + 360) % 360;
  }

  /// CameraImage → ML Kit InputImage, per the canonical google_mlkit_commons
  /// recipe (single-plane bgra8888 on iOS / nv21 on Android). Returns null on
  /// any unsupported shape so the caller degrades to "no face this frame".
  InputImage? _toInputImage(CameraImage image) {
    final deg = _rotationDegrees();
    if (deg == null) return null;
    final rotation = InputImageRotationValue.fromRawValue(deg);
    if (rotation == null) return null;

    final format = InputImageFormatValue.fromRawValue(image.format.raw);
    if (format == null ||
        (Platform.isAndroid && format != InputImageFormat.nv21) ||
        (Platform.isIOS && format != InputImageFormat.bgra8888)) {
      return null;
    }

    if (image.planes.length != 1) return null;
    final plane = image.planes.first;

    return InputImage.fromBytes(
      bytes: plane.bytes,
      metadata: InputImageMetadata(
        size: Size(image.width.toDouble(), image.height.toDouble()),
        rotation: rotation,
        format: format,
        bytesPerRow: plane.bytesPerRow,
      ),
    );
  }

  /// Mean luma (0-255) of a coarse subsample of the frame. iOS bgra8888:
  /// weighted BGR. Android nv21: the first plane IS the Y (luma) plane, read
  /// directly. Subsampled 1-in-64 so it's well under a millisecond. Returns
  /// 255 (bright) on any error so a luma bug can never false-fire "too dark".
  double _meanLuma(CameraImage image) {
    try {
      final plane = image.planes.first;
      final bytes = plane.bytes;
      final bpr = plane.bytesPerRow;
      final w = image.width;
      final h = image.height;
      var sum = 0.0;
      var n = 0;
      if (Platform.isAndroid) {
        for (var y = 0; y < h; y += 8) {
          final row = y * bpr;
          for (var x = 0; x < w; x += 8) {
            final i = row + x;
            if (i < bytes.length) {
              sum += bytes[i];
              n++;
            }
          }
        }
      } else {
        for (var y = 0; y < h; y += 8) {
          final row = y * bpr;
          for (var x = 0; x < w; x += 8) {
            final i = row + x * 4;
            if (i + 2 < bytes.length) {
              sum += 0.114 * bytes[i] + 0.587 * bytes[i + 1] + 0.299 * bytes[i + 2];
              n++;
            }
          }
        }
      }
      return n == 0 ? 255 : sum / n;
    } catch (_) {
      return 255;
    }
  }

  @override
  void dispose() {
    _disposed = true;
    // Fire-and-forget: stop the stream + release the detector. We can't await
    // in dispose(); both are safe to leave in flight.
    stop();
    _detector.close();
    super.dispose();
  }
}
