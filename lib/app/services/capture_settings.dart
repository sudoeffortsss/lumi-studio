import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// User-controlled camera capture preferences, surfaced as two toggle chips on
/// the selfie screens. Both persist across launches and default OFF.
///
/// - [autoCapture]: when on, the live guidance auto-snaps once framing/lighting
///   all pass; when off (default), the user taps to capture.
/// - [fillLight]: when on, the screen flashes full white at the moment of
///   capture to light the face — iPhone front cameras have no LED, so a
///   software screen-flash is the only "front flash" available.
///
/// A process-wide singleton so both selfie screens share the same value and a
/// change on one is remembered everywhere. Backed by SharedPreferences; all
/// reads/writes are best-effort and never throw upward.
class CaptureSettings {
  CaptureSettings._();
  static final CaptureSettings instance = CaptureSettings._();

  static const _kAutoCapture = 'capture_auto_v1';
  static const _kFillLight = 'capture_fill_light_v1';

  final ValueNotifier<bool> autoCapture = ValueNotifier<bool>(false);
  final ValueNotifier<bool> fillLight = ValueNotifier<bool>(false);

  bool _loaded = false;
  bool _touched = false;

  /// Hydrate the persisted values. Cheap + idempotent — safe to call from every
  /// screen's initState; the first call reads prefs, later calls no-op.
  Future<void> load() async {
    if (_loaded) return;
    try {
      final prefs = await SharedPreferences.getInstance();
      // Don't clobber a value the user already flipped inside this async read
      // window (near-zero, but correct): their in-session choice wins, and the
      // persisted value re-applies on the next launch.
      if (!_touched) {
        autoCapture.value = prefs.getBool(_kAutoCapture) ?? false;
        fillLight.value = prefs.getBool(_kFillLight) ?? false;
      }
    } catch (e) {
      debugPrint('CaptureSettings.load failed: $e');
    }
    _loaded = true;
  }

  Future<void> setAutoCapture(bool value) async {
    _touched = true;
    autoCapture.value = value;
    await _persist(_kAutoCapture, value);
  }

  Future<void> setFillLight(bool value) async {
    _touched = true;
    fillLight.value = value;
    await _persist(_kFillLight, value);
  }

  Future<void> _persist(String key, bool value) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setBool(key, value);
    } catch (e) {
      debugPrint('CaptureSettings persist($key) failed: $e');
    }
  }
}
