import 'dart:io';

import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';

import '../services/selfie_picker.dart';
import '../services/selfie_uploader.dart';
import '../state/profile_store.dart';
import '../ui/bracket_frame.dart';
import '../ui/dev_only.dart';
import '../ui/frosted_icon_button.dart';
import '../ui/glass_chip.dart';
import '../ui/glow_backdrop.dart';
import '../ui/lumi.dart';
import '../ui/pill_button.dart';
import '../ui/tokens.dart';
import 'onboarding_name_screen.dart';
import 'quiz_screen.dart';

/// Second onboarding screen — asks for a selfie.
///
/// Composition (F2 APRICOT GLOW language, understated):
///   • Greeting + one-line subcopy, top-left in Urbanist w300.
///   • A small FrostedMascot nested into the top-right corner, not
///     claiming hero space — this screen's focus is the viewfinder.
///   • White-bracket BracketFrame centered, kept truly empty so the
///     cream backdrop reads as "ready, waiting."
///   • A thin composition hint line directly beneath the frame — no
///     in-frame outline graphics, which would fight the minimalism.
///   • Bottom action row is state-dependent:
///       – Empty: single glass camera chip (tap to capture).
///       – Picked: ghost "Retake" + OrangeArrowButton. Two affordances
///         so the user always has the exit door in view (morphing one
///         chip between camera/arrow icons hid the retake option).
class OnboardingSelfieScreen extends StatefulWidget {
  const OnboardingSelfieScreen({super.key});

  @override
  State<OnboardingSelfieScreen> createState() =>
      _OnboardingSelfieScreenState();
}

class _OnboardingSelfieScreenState extends State<OnboardingSelfieScreen> {
  File? _picked;
  bool _uploading = false;
  String? _errorMessage;

  Future<void> _pick() async {
    if (_uploading) return;
    final file = await SelfiePicker.captureFromCamera();
    if (file == null) return;
    setState(() {
      _picked = file;
      _errorMessage = null;
    });
  }

  void _retake() {
    if (_uploading) return;
    setState(() {
      _picked = null;
      _errorMessage = null;
    });
    _pick();
  }

  /// TEMP dev-only — bypass capture + upload + Gemini entirely. Marks
  /// the profile onboarded with a sentinel path so splash routing still
  /// treats this user as done, and jumps straight to the quiz. Remove
  /// (button + method) once the capture flow is stable.
  Future<void> _skip() async {
    if (_uploading) return;
    try {
      await ProfileScope.of(context)
          .save(onboardingSelfiePath: 'dev/skipped.jpg');
    } catch (_) {
      // Swallow — dev shortcut, not user-facing.
    }
    if (!mounted) return;
    Navigator.of(context).pushReplacement(
      MaterialPageRoute(builder: (_) => const QuizScreen()),
    );
  }

  Future<void> _continue() async {
    if (_picked == null || _uploading) return;
    setState(() {
      _uploading = true;
      _errorMessage = null;
    });

    String path;
    try {
      path = await uploadSelfieToSupabase(_picked!, prefix: 'onboarding');
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _uploading = false;
        _errorMessage = 'Upload failed — please try again.';
      });
      debugPrint('onboarding selfie upload failed: $e');
      return;
    }

    if (!mounted) return;
    try {
      await ProfileScope.of(context).save(onboardingSelfiePath: path);
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _uploading = false;
        _errorMessage = 'Saved upload but profile update failed — try again.';
      });
      return;
    }

    if (!mounted) return;
    Navigator.of(context).pushReplacement(
      MaterialPageRoute(builder: (_) => const QuizScreen()),
    );
  }

  @override
  Widget build(BuildContext context) {
    final hasImage = _picked != null;
    final canContinue = hasImage && !_uploading;

    return Scaffold(
      body: Stack(
        fit: StackFit.expand,
        children: [
          // Glow disabled — the radial apricot bloom landed exactly
          // behind the viewfinder and haloed the bracket frame.
          const GlowBackdrop(glow: false),

          // Mascot tucked into the top-right corner as decoration, not
          // hero — this screen's focus is the viewfinder.
          const Positioned(
            top: 40,
            right: -20,
            child: Lumi(),
          ),

          // Dev-only back. Name → selfie is a pushReplacement so a
          // real pop won't work — manually route back to the name
          // screen. DevOnly tree-shakes this in release.
          DevOnly(
            child: SafeArea(
              child: Padding(
                padding: const EdgeInsets.all(AppSpace.md),
                child: Align(
                  alignment: Alignment.topLeft,
                  child: FrostedIconButton(
                    icon: Icons.arrow_back_ios_new_rounded,
                    iconColor: brand.ink,
                    iconSize: 16,
                    onTap: () => Navigator.of(context).pushReplacement(
                      MaterialPageRoute(
                          builder: (_) => const OnboardingNameScreen()),
                    ),
                  ),
                ),
              ),
            ),
          ),

          SafeArea(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(
                  AppSpace.xl, AppSpace.lg, AppSpace.xl, AppSpace.lg),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.center,
                children: [
                  const SizedBox(height: 96),
                  // Title constrained to the same max-width box as the
                  // bracket frame below, left-aligned inside that box —
                  // so title's left edge sits directly above the
                  // frame's left edge on any screen width.
                  ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 280),
                    child: Align(
                      alignment: Alignment.centerLeft,
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(
                            'How do you',
                            style: GoogleFonts.urbanist(
                              fontSize: 30,
                              fontWeight: FontWeight.w300,
                              color: brand.ink,
                              height: 1.1,
                              letterSpacing: -0.4,
                            ),
                          ),
                          Text(
                            'look today?',
                            style: GoogleFonts.urbanist(
                              fontSize: 30,
                              fontWeight: FontWeight.w300,
                              color: brand.ink,
                              height: 1.15,
                              letterSpacing: -0.4,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                  const SizedBox(height: AppSpace.xl),
                  Expanded(
                    child: Center(
                      child: ConstrainedBox(
                        constraints: const BoxConstraints(maxWidth: 280),
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            BracketFrame(
                              color: Colors.white,
                              child: _SelfiePreview(
                                file: _picked,
                                uploading: _uploading,
                                onTap: _pick,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                  if (_errorMessage != null) ...[
                    const SizedBox(height: AppSpace.sm),
                    Center(
                      child: Text(
                        _errorMessage!,
                        textAlign: TextAlign.center,
                        style: AppText.label().copyWith(color: brand.error),
                      ),
                    ),
                  ],
                  const SizedBox(height: AppSpace.xl),
                  // State-dependent action row, both chips use the
                  // shared GlassChip — single visual language for any
                  // primary glass-pebble action button in the product.
                  // empty → centered camera chip (capture)
                  // picked → "Retake" ghost + arrow chip (continue)
                  Center(
                    child: hasImage
                        ? Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              GhostButton(
                                label: 'Retake',
                                onPressed: _uploading ? null : _retake,
                              ),
                              const SizedBox(width: AppSpace.lg),
                              GlassChip(
                                icon: Icons.arrow_forward_rounded,
                                enabled: canContinue,
                                onTap: _continue,
                              ),
                            ],
                          )
                        : GlassChip(
                            icon: Icons.photo_camera_rounded,
                            enabled: !_uploading,
                            onTap: _pick,
                          ),
                  ),
                  // Dev-only skip — bypass capture/upload/Gemini and
                  // jump to the quiz. DevOnly tree-shakes both the
                  // spacer and the button in release builds, so the
                  // bottom of the column collapses cleanly.
                  DevOnly(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const SizedBox(height: AppSpace.sm),
                        Center(
                          child: TextButton(
                            onPressed: _uploading ? null : _skip,
                            style: TextButton.styleFrom(
                              foregroundColor: brand.inkSoft,
                              padding: const EdgeInsets.symmetric(
                                  horizontal: 16, vertical: 8),
                            ),
                            child: Text(
                              'Skip (dev)',
                              style: GoogleFonts.urbanist(
                                fontSize: 12,
                                fontWeight: FontWeight.w500,
                                color:
                                    brand.inkSoft.withValues(alpha: 0.7),
                                letterSpacing: 0.3,
                              ),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// Frame contents. Empty: truly empty — brackets alone define the
/// region; the cream backdrop shows through. Populated: picked image.
/// Uploading: apricot spinner over a 45% white veil.
class _SelfiePreview extends StatelessWidget {
  final File? file;
  final bool uploading;
  final VoidCallback onTap;
  const _SelfiePreview({
    required this.file,
    required this.uploading,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      behavior: HitTestBehavior.opaque,
      child: ClipRRect(
        borderRadius: BorderRadius.circular(AppRadius.md),
        child: Stack(
          fit: StackFit.expand,
          children: [
            const SizedBox.expand(),
            if (file != null) Image.file(file!, fit: BoxFit.cover),
            if (uploading)
              Container(
                color: Colors.white.withValues(alpha: 0.45),
                alignment: Alignment.center,
                child: SizedBox(
                  width: 34,
                  height: 34,
                  child: CircularProgressIndicator(
                    strokeWidth: 2.4,
                    valueColor: AlwaysStoppedAnimation<Color>(brand.accent),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

