import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show PlatformException;
import 'package:image_picker/image_picker.dart';

import '../../l10n/app_localizations.dart';
import '../ui/frosted_card.dart';
import '../ui/tokens.dart';

/// Ask the user for a selfie — shows a bottom sheet with "Take photo"
/// and "Choose from library", returns the picked [File] or null if
/// they cancelled / denied permission. Downscales to a sensible max
/// dimension so large HEIC captures don't blow past Gemini's 10MB
/// size cap.
class SelfiePicker {
  static const int _maxDim = 1600;
  static const int _quality = 85;

  static Future<File?> pick(BuildContext context) async {
    final source = await showModalBottomSheet<ImageSource>(
      context: context,
      backgroundColor: Colors.transparent,
      builder: (ctx) => const _SourceSheet(),
    );
    if (source == null) return null;
    return _capture(source);
  }

  /// Skip the bottom sheet and launch the front camera directly.
  /// Used by onboarding where we don't want a "Camera / Library"
  /// choice — tapping the camera chip should feel like opening the
  /// phone's real camera app.
  static Future<File?> captureFromCamera() => _capture(ImageSource.camera);

  static Future<File?> _capture(ImageSource source) async {
    final picker = ImagePicker();
    try {
      final XFile? picked = await picker.pickImage(
        source: source,
        maxWidth: _maxDim.toDouble(),
        maxHeight: _maxDim.toDouble(),
        imageQuality: _quality,
        preferredCameraDevice: CameraDevice.front,
      );
      if (picked == null) return null;
      return File(picked.path);
    } on PlatformException catch (e) {
      // iOS throws PlatformException with code 'camera_access_denied'
      // / 'photo_access_denied' when the user has denied permission.
      // Android: similar codes. Treat as "user said no" — bubble null
      // so callers can show a friendly retry / explainer instead of
      // crashing. Other platform errors (e.g. unavailable camera in
      // simulator) also fall through here.
      debugPrint('SelfiePicker: PlatformException ${e.code} — ${e.message}');
      return null;
    } catch (e) {
      // Unknown failure — log and return null. Same defensive principle
      // as above: better an empty viewfinder than a crash.
      debugPrint('SelfiePicker: unexpected error — $e');
      return null;
    }
  }
}

class _SourceSheet extends StatelessWidget {
  const _SourceSheet();

  @override
  Widget build(BuildContext context) {
    return SafeArea(
      top: false,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(
            AppSpace.lg, AppSpace.md, AppSpace.lg, AppSpace.lg),
        child: SolidCard(
          padding: const EdgeInsets.all(AppSpace.sm),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              _SheetRow(
                icon: Icons.camera_alt_rounded,
                label: AppLocalizations.of(context)!.selfiePickerCamera,
                onTap: () => Navigator.of(context).pop(ImageSource.camera),
              ),
              Divider(color: brand.ink.withValues(alpha: 0.08), height: 1),
              _SheetRow(
                icon: Icons.photo_library_rounded,
                label: AppLocalizations.of(context)!.selfiePickerLibrary,
                onTap: () => Navigator.of(context).pop(ImageSource.gallery),
              ),
              Divider(color: brand.ink.withValues(alpha: 0.08), height: 1),
              _SheetRow(
                icon: Icons.close_rounded,
                label: AppLocalizations.of(context)!.commonCancel,
                muted: true,
                onTap: () => Navigator.of(context).pop(),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _SheetRow extends StatelessWidget {
  final IconData icon;
  final String label;
  final VoidCallback onTap;
  final bool muted;

  const _SheetRow({
    required this.icon,
    required this.label,
    required this.onTap,
    this.muted = false,
  });

  @override
  Widget build(BuildContext context) {
    final color = muted ? brand.inkSoft : brand.ink;
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(AppRadius.md),
      child: Padding(
        padding: const EdgeInsets.symmetric(
            horizontal: AppSpace.md, vertical: AppSpace.md),
        child: Row(
          children: [
            Icon(icon, color: color, size: 22),
            const SizedBox(width: AppSpace.md),
            Text(label, style: AppText.labelStrong().copyWith(color: color)),
          ],
        ),
      ),
    );
  }
}
