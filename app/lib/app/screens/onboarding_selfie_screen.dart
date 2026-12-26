import 'dart:io';

import 'package:camera/camera.dart';
import 'package:flutter/foundation.dart' show defaultTargetPlatform;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show PlatformException;
import 'package:image_picker/image_picker.dart';
import 'package:screen_brightness/screen_brightness.dart';

import '../../l10n/app_localizations.dart';
import '../data/look_bundle_repository.dart';
import '../models/persona_result.dart';
import '../services/capture_settings.dart';
import '../services/face_detection_service.dart';
import '../services/selfie_guidance_controller.dart';
import '../services/selfie_quality.dart';
import '../services/selfie_uploader.dart';
import '../state/generations_store.dart';
import '../state/profile_store.dart';
import '../ui/ai_consent_dialog.dart';
import '../ui/lumi_top_banner.dart';
import '../ui/edge_fade_mask.dart';
import '../ui/shell_route.dart';
import '../ui/glass_chip.dart';
import '../ui/glow_backdrop.dart';
import '../ui/selfie_capture_guide.dart';
import '../ui/tokens.dart';
import 'full_look_screen.dart';
import 'main_shell.dart';

/// Post-quiz selfie capture — the "Try this look on me" moment.
///
/// 2026-05-03: Repositioned in the onboarding flow. Used to be the
/// SECOND onboarding step (Name → Selfie → Quiz → Result). Now sits
/// AFTER the quiz on the fresh-onboarding path:
///
///   Name → Quiz → ResultScreen("Try this look on me" CTA) → SELFIE
///   → Generation → FullLookScreen
///
/// Rationale (locked 2026-05-03): selfie was the highest
/// drop-off point in onboarding. Moving it after the persona reveal
/// (a) lowers friction up front, (b) gives the user a payoff to
/// commit to before the camera ask, (c) matches the genre standard
/// (Glow Up, Glam AI all do quiz-first → selfie). The screen file is
/// kept under the `onboarding_selfie_` name as a routing anchor —
/// all entry points still come from a "fresh onboarding" flow.
///
/// Composition (F7 APRICOT GLOW language, understated):
///   • Greeting top-left in Urbanist w300.
///   • A persistent [SelfieSetupHints] strip under the viewfinder
///     (glasses / hair / light coaching) while framing; hidden after
///     capture.
///   • A live mirrored front-camera viewfinder (3:4 portrait, no
///     bracket overlay) — user sees themselves immediately.
///   • Bottom action row is state-dependent:
///       – Live preview: [album chip] + [camera chip]. Camera taps
///         straight to viewfinder capture; album taps to system photo
///         library picker.
///       – Captured:    [retake chip] + [continue chip].
class OnboardingSelfieScreen extends StatefulWidget {
  /// The persona result the user just completed in the quiz. When
  /// non-null, "continue" after a successful capture kicks off a
  /// generation against that persona's primary template and replaces
  /// the route stack with FullLookScreen (`fromFreshFlow: true`) so
  /// FullLook's "Go home" lands cleanly on MainShell.
  ///
  /// Always non-null in the production flow — every entry point in
  /// the app passes the latest [PersonaResult]. The nullable type is
  /// retained as a defensive default in case a future entry point
  /// (e.g. dev-only "re-capture selfie") wants to skip the
  /// generation step.
  final PersonaResult? freshResult;

  /// When true, the screen is opened from Profile to change the avatar:
  /// after the selfie is captured and saved as the profile selfie,
  /// `_continue` simply pops back instead of kicking off a generation.
  /// Default false — the onboarding flow is completely unchanged.
  final bool avatarMode;

  const OnboardingSelfieScreen({
    super.key,
    this.freshResult,
    this.avatarMode = false,
  });

  @override
  State<OnboardingSelfieScreen> createState() => _OnboardingSelfieScreenState();
}

class _OnboardingSelfieScreenState extends State<OnboardingSelfieScreen>
    with WidgetsBindingObserver {
  CameraController? _camera;
  CameraDescription? _cameraDescription;
  bool _initializing = true;
  File? _picked;
  bool _uploading = false;
  bool _capturing = false;
  bool _picking = false;
  String? _errorMessage;

  /// Soft post-capture lighting nudge ("looks a little dark"). Set after a
  /// capture/gallery pick when [SelfieQuality.isTooDark] returns true;
  /// cleared on retake. Never blocks Continue — purely advisory.
  String? _dimHint;

  /// Live pre-capture guidance (oval + real-time status line). Null when the
  /// live path is disabled or the stream isn't up; the plain preview + manual
  /// capture always work regardless of this.
  SelfieGuidanceController? _guidance;
  SelfieGuidance _guidanceState = SelfieGuidance.searching;

  /// Mirrors the persisted [CaptureSettings] (both default off). [_flashOn]
  /// drives the capture-moment full-white screen flash when fill light is on.
  bool _autoCapture = false;
  bool _fillLight = false;
  bool _flashOn = false;

  /// System gallery picker — used by the album chip as an alternative
  /// to live capture. Re-used across taps; cheap to keep around.
  final ImagePicker _galleryPicker = ImagePicker();

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _initCamera();
    // Hydrate the persisted capture toggles (auto-capture / fill light).
    CaptureSettings.instance.load().then((_) {
      if (!mounted) return;
      setState(() {
        _autoCapture = CaptureSettings.instance.autoCapture.value;
        _fillLight = CaptureSettings.instance.fillLight.value;
      });
      _guidance?.autoCapture = _autoCapture;
    });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final fresh = widget.freshResult;
      if (fresh == null) return;
      final primary = LookBundleScope.of(
        context,
      ).tryOnBundleFor(fresh.archetypeId);
      if (primary == null) return;
      GenerationsScope.of(context).prefetchProductsForTemplate(primary.id);
    });
  }

  /// One-shot front-camera bring-up. Falls back to whatever's first
  /// available if there's no front cam (rare on phones, common on
  /// some simulators). On any failure (permission denied, no cam in
  /// simulator), surfaces a friendly error so the screen doesn't sit
  /// silent — the user can retake to retry.
  Future<void> _initCamera() async {
    setState(() {
      _initializing = true;
      _errorMessage = null;
    });
    try {
      final cams = await availableCameras();
      if (cams.isEmpty) {
        if (!mounted) return;
        // No camera (common on simulators). Leave `_camera` null so
        // _SelfiePreview renders its in-frame "camera unavailable"
        // placeholder — no separate red error line needed.
        setState(() => _initializing = false);
        return;
      }
      final front = cams.firstWhere(
        (c) => c.lensDirection == CameraLensDirection.front,
        orElse: () => cams.first,
      );
      final controller = CameraController(
        front,
        ResolutionPreset.high,
        enableAudio: false,
        // Live guidance feeds ML Kit off the image stream, which needs
        // bgra8888 (iOS) / nv21 (Android); takePicture still writes a JPEG
        // file regardless. With guidance off, keep the plain jpeg group.
        imageFormatGroup: kLiveSelfieGuidance
            ? (defaultTargetPlatform == TargetPlatform.android
                  ? ImageFormatGroup.nv21
                  : ImageFormatGroup.bgra8888)
            : ImageFormatGroup.jpeg,
      );
      await controller.initialize();
      // Hard-off the flash. Default is FlashMode.auto, which on iOS
      // front-camera capture triggers a "screen flash" (full white
      // frame for fill light). We never want that — it shifts skin
      // tone and contradicts the cream-glow visual.
      try {
        await controller.setFlashMode(FlashMode.off);
        debugPrint('[selfie] flash mode set to off');
      } catch (e) {
        // Some platforms throw if the lens has no flash hardware. Log
        // so we can tell whether off-by-default-because-no-hardware vs
        // off-because-we-set-it.
        debugPrint(
          '[selfie] setFlashMode(off) threw — assuming off by default. err=$e',
        );
      }
      // Belt-and-braces: also disable exposure / focus / white-balance
      // auto-modes from changing mid-capture. Locking to auto on init,
      // then we don't fight iOS's adaptive brightening on front cam.
      try {
        await controller.setExposureMode(ExposureMode.auto);
        await controller.setFocusMode(FocusMode.auto);
      } catch (_) {}
      if (!mounted) {
        await controller.dispose();
        return;
      }
      setState(() {
        _camera = controller;
        _cameraDescription = front;
        _initializing = false;
      });
      _startGuidance();
    } catch (e) {
      debugPrint('camera init failed: $e');
      if (!mounted) return;
      // Permission denied / init threw. Leave `_camera` null so
      // _SelfiePreview renders its in-frame "camera unavailable"
      // placeholder (icon + Settings hint) instead of a blank frame.
      setState(() => _initializing = false);
    }
  }

  // --- Live pre-capture guidance (oval + real-time status) ------------------

  /// Spin up (or restart) the live guidance stream on the current camera.
  /// No-op when the feature is off, the camera isn't ready, or a shot is
  /// already taken. Fire-and-forget; any failure degrades to plain preview.
  void _startGuidance() {
    if (!kLiveSelfieGuidance) return;
    final c = _camera;
    final desc = _cameraDescription;
    if (c == null ||
        desc == null ||
        !c.value.isInitialized ||
        _picked != null) {
      return;
    }
    _disposeGuidance();
    final g = SelfieGuidanceController(
      controller: c,
      description: desc,
      onReadyToCapture: _onGuidanceReady,
      autoCapture: _autoCapture,
    );
    g.addListener(_onGuidanceChanged);
    _guidance = g;
    g.start();
  }

  void _onGuidanceChanged() {
    if (!mounted) return;
    setState(
      () => _guidanceState = _guidance?.state ?? SelfieGuidance.searching,
    );
  }

  /// Auto-capture trigger — all live checks held long enough. Reuses the
  /// manual capture path (which stops the stream before takePicture).
  void _onGuidanceReady() {
    if (!mounted || _picked != null || _uploading || _capturing) return;
    _capture();
  }

  /// Stop the stream (must complete before takePicture on iOS). Keeps the
  /// controller alive so [_startGuidance] can resume it on retake.
  Future<void> _stopGuidance() async {
    await _guidance?.stop();
  }

  void _disposeGuidance() {
    _guidance?.removeListener(_onGuidanceChanged);
    _guidance?.dispose();
    _guidance = null;
  }

  /// Camera-control toggles (persisted). Auto-capture flips the live
  /// controller in place; fill light just gates the capture-moment flash.
  void _toggleAutoCapture() {
    final v = !_autoCapture;
    CaptureSettings.instance.setAutoCapture(v);
    _guidance?.autoCapture = v;
    setState(() => _autoCapture = v);
  }

  void _toggleFillLight() {
    final v = !_fillLight;
    CaptureSettings.instance.setFillLight(v);
    setState(() => _fillLight = v);
  }

  /// Only dispose on `paused` (true background). `inactive` fires for
  /// transient overlays — including iOS's first-run camera permission
  /// dialog — and disposing through that gap leaves the controller
  /// dead by the time the dialog dismisses, with no `resumed` event
  /// to repair it. `paused` is the cleaner backgrounding signal.
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.paused) {
      _disposeGuidance();
      final c = _camera;
      if (c == null) return;
      c.dispose();
      if (mounted) setState(() => _camera = null);
    } else if (state == AppLifecycleState.resumed && _camera == null) {
      _initCamera();
    }
  }

  Future<void> _capture() async {
    final c = _camera;
    if (c == null ||
        !c.value.isInitialized ||
        _uploading ||
        _capturing) {
      return;
    }
    // NOTE: capture is intentionally NEVER gated on live face detection. The
    // four viewfinder buttons must always be tappable — live guidance (oval
    // tint, coaching, optional auto-capture) is additive only and must never
    // block the user's core action. Bad framing is caught by the post-capture
    // face check, not by disabling the shutter.
    _capturing = true;
    final flash = _fillLight;
    try {
      // iOS can't reliably capture a still while the image stream is live —
      // stop guidance first, then take the picture.
      await _stopGuidance();
      // Software front "flash": iPhone front cameras have no LED, so ramp the
      // screen to MAX brightness AND flash it full white, let it settle, then
      // capture — that lit frame is what Gemini sees. Brightness is restored in
      // the finally on every exit path.
      if (flash) {
        try {
          await ScreenBrightness.instance.setApplicationScreenBrightness(1.0);
        } catch (e) {
          debugPrint('flash setBrightness failed: $e');
        }
        if (!mounted) return;
        setState(() => _flashOn = true);
        await Future.delayed(const Duration(milliseconds: 250));
        if (!mounted) return;
      }
      final shot = await c.takePicture();
      if (!mounted) return;
      setState(() {
        _picked = File(shot.path);
        _errorMessage = null;
        _dimHint = null;
        _flashOn = false;
      });
      _runDimCheck(shot.path);
    } catch (e) {
      debugPrint('takePicture failed: $e');
      if (!mounted) return;
      setState(() {
        _flashOn = false;
        _errorMessage = AppLocalizations.of(context)!.selfieErrorCaptureFailed;
      });
    } finally {
      if (flash) {
        try {
          await ScreenBrightness.instance.resetApplicationScreenBrightness();
        } catch (e) {
          debugPrint('flash resetBrightness failed: $e');
        }
      }
      if (mounted) _capturing = false;
    }
  }

  /// Pick an existing photo from the system library. Same downstream
  /// path as a camera capture — the file lands in [_picked] and the
  /// captured-state UI takes over.
  Future<void> _pickFromGallery() async {
    if (_uploading || _picking) return;
    _picking = true;
    try {
      final picked = await _galleryPicker.pickImage(
        source: ImageSource.gallery,
        maxWidth: 1600,
        maxHeight: 1600,
        imageQuality: 85,
      );
      if (picked == null) return;
      if (!mounted) return;
      // Leaving the live view for a gallery shot — stop the stream.
      await _stopGuidance();
      setState(() {
        _picked = File(picked.path);
        _errorMessage = null;
        _dimHint = null;
      });
      _runDimCheck(picked.path);
    } on PlatformException catch (e) {
      debugPrint('gallery pick failed: ${e.code} ${e.message}');
      if (!mounted) return;
      setState(
        () => _errorMessage =
            AppLocalizations.of(context)!.selfieErrorPhotoAccessDenied,
      );
    } catch (e) {
      debugPrint('gallery pick failed: $e');
      if (!mounted) return;
      setState(
        () => _errorMessage =
            AppLocalizations.of(context)!.selfieErrorGalleryOpen,
      );
    } finally {
      _picking = false;
    }
  }

  void _retake() {
    if (_uploading) return;
    setState(() {
      _picked = null;
      _errorMessage = null;
      _dimHint = null;
      _guidanceState = SelfieGuidance.searching;
    });
    if (_camera == null) {
      _initCamera();
    } else {
      _startGuidance();
    }
  }

  /// Best-effort soft lighting check on the just-captured shot. Runs off the
  /// UI thread (file-based, isolate); on a dark result, surfaces an advisory
  /// amber nudge in the review state. Never blocks — the user can still
  /// Continue with a dim photo if they want. Guarded on the path still being
  /// the active pick so a late result from a discarded shot can't flash.
  Future<void> _runDimCheck(String path) async {
    final dark = await SelfieQuality.isTooDark(path);
    if (!mounted || _picked?.path != path) return;
    setState(
      () => _dimHint = dark ? AppLocalizations.of(context)!.selfieHintDim : null,
    );
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _disposeGuidance();
    _camera?.dispose();
    super.dispose();
  }

  Future<void> _continue() async {
    if (_picked == null || _uploading) return;

    // Face presence guard. Reject obviously non-selfie inputs
    // (screenshot, hand, blank wall) before we burn a consent
    // prompt + upload bandwidth + Gemini credit. Mirrors the
    // post-capture validation pattern from the prior lumistudio app.
    setState(() {
      _uploading = true;
      _errorMessage = null;
    });
    final hasFace = await FaceDetectionService.hasFace(_picked!.path);
    if (!mounted) return;
    if (!hasFace) {
      setState(() {
        // Discard the photo so the user MUST retake — leaving it
        // picked would let them mash Continue and re-validate the
        // same bad shot.
        _picked = null;
        _uploading = false;
        // Also drop any lighting nudge — the shot is discarded, so a
        // "too dark" advisory must not linger into the pre-capture state.
        _dimHint = null;
        _errorMessage = AppLocalizations.of(
          context,
        )!.selfieErrorNoFaceDetected;
      });
      // Back to the live view — restart the guidance so the oval + live
      // detection (+ the capture gate) come back. _capture() stopped the
      // stream before takePicture, and unlike _retake() this reject path
      // wouldn't otherwise resume it (bug: viewfinder reopened with no oval).
      _startGuidance();
      return;
    }

    // Apple Guideline 5.1.2(i): obtain explicit consent before the
    // first time a photo leaves the device for AI processing this
    // session. The dialog is non-dismissible — user must tap Cancel
    // or I Agree. ProfileStore tracks consent for the rest of the
    // session so the dialog doesn't re-appear on every selfie.
    final profileStore = ProfileScope.of(context);
    if (!profileStore.aiConsentGiven) {
      final agreed = await AIConsentDialog.show(context);
      if (!mounted) return;
      if (!agreed) {
        // User declined. Stay on the capture screen with the photo
        // still picked so they can retake or change their mind.
        setState(() => _uploading = false);
        return;
      }
      // 2026-05-18: persisted once-per-user (SharedPreferences),
      // not per-session. See ProfileStore.aiConsentGiven doc.
      await profileStore.recordAIConsent();
    }

    String path;
    try {
      path = await uploadSelfieToSupabase(_picked!, prefix: 'onboarding');
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _uploading = false;
        _errorMessage = AppLocalizations.of(context)!.selfieErrorUploadFailed;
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
        _errorMessage = AppLocalizations.of(context)!.selfieErrorProfileUpdate;
      });
      return;
    }

    if (!mounted) return;

    // Avatar-change entry point: the selfie is already saved as the
    // profile selfie above — just pop back to Profile, no generation.
    if (widget.avatarMode) {
      Navigator.of(context).pop();
      return;
    }

    // Post-quiz fresh-flow: kick off generation against the persona's
    // primary template + jump to FullLookScreen with `fromFreshFlow:
    // true` so its "Go home" CTA lands on MainShell(Gallery). We
    // pre-resolve the look bundle id here (not inside FullLookScreen)
    // because the look bundle is the canonical render unit and we want
    // to surface "library not ready" failures here rather than on the
    // hero photo screen, which is harder to recover from.
    final fresh = widget.freshResult;
    if (fresh != null) {
      final repo = LookBundleScope.of(context);
      final primary = repo.tryOnBundleFor(fresh.archetypeId);
      if (primary == null) {
        // Library wasn't seeded / refreshed in time. Surface the
        // failure here and bail to MainShell so the user isn't stuck
        // on the captured-state screen with no forward path.
        debugPrint(
          '[onboarding-selfie] no primary bundle for '
          '${fresh.archetypeId} — bundles loaded: ${repo.all.length}',
        );
        LumiNotifications.show(
          context,
          AppLocalizations.of(context)!.selfieErrorLibraryNotReady,
          icon: Icons.error_outline_rounded,
          tone: LumiCapsuleTone.error,
        );
        Navigator.of(context).pushAndRemoveUntil(
          ShellRoute(builder: (_) => const MainShell()),
          (_) => false,
        );
        return;
      }

      // Fire-and-forget generation start; FullLookScreen subscribes to
      // GenerationsStore via InheritedNotifier and renders the
      // upload→generate→done states inline.
      GenerationsScope.of(context).startGenerationFromPath(
        templateId: primary.id,
        archetypeId: fresh.archetypeId,
        userImagePath: path,
      );

      // Same one-frame defer as TryOnSelfie → FullLook: avoids a pop on
      // this screen racing pushAndRemoveUntil under MOCK_AI / fast path.
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        Navigator.of(context).pushAndRemoveUntil(
          FullLookScreen.route(primary.id, fromFreshFlow: true),
          (_) => false,
        );
      });
      return;
    }

    // Defensive default — no fresh result was passed (entry point not
    // currently used in production). Drop into MainShell so the user
    // isn't stranded.
    Navigator.of(context).pushAndRemoveUntil(
      ShellRoute(builder: (_) => const MainShell()),
      (_) => false,
    );
  }

  /// The page closes or replaces itself once the photo is up. Until then
  /// nobody leaves it, and the banner puts no other page on top.
  @override
  Widget build(BuildContext context) =>
      PopScope(canPop: !_uploading, child: _page(context));

  Widget _page(BuildContext context) {
    final hasImage = _picked != null;
    final canContinue = hasImage && !_uploading;
    // `live` only decides whether the oval overlay + live coaching render — it
    // NEVER gates the shutter (the buttons stay tappable in every state).
    final live = kLiveSelfieGuidance && (_guidance?.isStreaming ?? false);

    return Scaffold(
      body: EdgeFadeMask(
        child: Stack(
          fit: StackFit.expand,
          children: [
            // Glow disabled — the radial apricot bloom landed exactly
            // behind the viewfinder and haloed the bracket frame.
            const GlowBackdrop(glow: false),

            // Back chip — same GlassChip pebble as the bottom action
            // row, mirrored into the top-left corner. Re-added 2026-05-
            // 03 as part of the onboarding restructure: this screen now
            // sits AFTER the persona reveal (was: before the quiz with
            // no meaningful "back" target), so a back affordance is
            // genuinely useful — "let me re-read the persona before I
            // commit to the camera." Disabled while an upload is in
            // flight so a mid-network tap can't strand the session.
            //
            // SafeArea + Padding(md) + Align(topLeft) — exact same
            // positioning pattern as TryOnSelfieScreen so the back chip
            // lands at the same y-coordinate on both selfie screens.
            // Previous Positioned(top: 40) hard-coded a pixel value
            // that ignored the device's safe-area inset and landed
            // under the iPhone dynamic island.
            SafeArea(
              child: Padding(
                padding: const EdgeInsets.all(AppSpace.md),
                child: Align(
                  alignment: Alignment.topLeft,
                  child: GlassChip(
                    icon: Icons.arrow_back_rounded,
                    enabled: !_uploading,
                    onTap: () => Navigator.of(context).maybePop(),
                    // App-wide back-chip standard: 44/20.
                    size: 44,
                    iconSize: 20,
                  ),
                ),
              ),
            ),

            SafeArea(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(
                  AppSpace.xl,
                  AppSpace.lg,
                  AppSpace.xl,
                  AppSpace.lg,
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.center,
                  children: [
                    const SizedBox(height: 64),
                    // Title constrained to the same max-width box as the
                    // bracket frame below, left-aligned inside that box —
                    // so title's left edge sits directly above the
                    // frame's left edge on any screen width.
                    //
                    // Copy follows the Lumi-greeter voice from
                    // OnboardingNameScreen ("Hi, I'm Lumi"). After the
                    // persona reveal on ResultScreen, the camera moment
                    // is framed as Lumi taking over the brush — short,
                    // playful, first-person. Replaces the older "How do
                    // you / look today?" line, which was written when
                    // this screen sat BEFORE the quiz and had no persona
                    // context to lean on.
                    ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 280),
                      child: Align(
                        alignment: Alignment.centerLeft,
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            // Plain comma between the two lines — no em
                            // dash. The comma reads as
                            // natural conversational pacing instead.
                            // Text.rich, not plain Text: on iOS a plain
                            // Text with appText(*, w300) renders visibly
                            // heavier than the same spec inside a
                            // TextSpan. This matches the TryOn
                            // viewfinder title so the two screens read
                            // at the same weight.
                            Text.rich(
                              TextSpan(
                                text: AppLocalizations.of(
                                  context,
                                )!.selfieTitleLine1,
                                style: appText(
                                  30,
                                  FontWeight.w300,
                                  color: brand.ink,
                                  height: 1.1,
                                  letterSpacing: -0.4,
                                ),
                              ),
                            ),
                            Text.rich(
                              TextSpan(
                                text: AppLocalizations.of(
                                  context,
                                )!.selfieTitleLine2,
                                style: appText(
                                  30,
                                  FontWeight.w300,
                                  color: brand.ink,
                                  height: 1.15,
                                  letterSpacing: -0.4,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                    const SizedBox(height: AppSpace.xl),
                    Expanded(
                      child: Center(
                        // BracketFrame is `AspectRatio(3/4)` portrait.
                        // Wrapping it in `ConstrainedBox(maxWidth: 280)`
                        // alone gave the AspectRatio a bounded width but
                        // an unbounded-feeling height path through the
                        // intermediate `Column(mainAxisSize.min)` — on
                        // shorter screens the frame demanded the full
                        // 280 × 373 height and overflowed the Expanded.
                        // Letting AspectRatio see Center's bounded
                        // box directly (no Column wrapper) lets it fall
                        // back to height-preferred sizing when width-
                        // preferred would overflow: width=280,h=373 if
                        // it fits, otherwise h=available, w=h*3/4.
                        child: ConstrainedBox(
                          constraints: const BoxConstraints(maxWidth: 280),
                          child: AspectRatio(
                            aspectRatio: 3 / 4,
                            child: _SelfiePreview(
                              camera: _camera,
                              initializing: _initializing,
                              captured: _picked,
                              uploading: _uploading,
                              onTapWhenIdle: _capture,
                              live: live,
                              guidanceState: _guidanceState,
                            ),
                          ),
                        ),
                      ),
                    ),
                    // Pre-capture coaching. When the live stream is up, the
                    // real-time status line leads and glasses/hair sit below
                    // as static reminders (lighting is now live, so it drops
                    // from the strip). Otherwise the plain static strip
                    // carries all three. Hidden once a shot is taken.
                    if (!hasImage) ...[
                      const SizedBox(height: AppSpace.md),
                      if (live) ...[
                        SelfieGuidanceBanner(state: _guidanceState),
                        const SizedBox(height: AppSpace.xs),
                        const SelfieSetupHints(showLighting: false),
                      ] else
                        const SelfieSetupHints(),
                    ],
                    // Soft, advisory lighting nudge on a dark capture — never
                    // a block. Warm brand.accent (not red brand.error) so it
                    // reads as a suggestion, not a failure.
                    if (_dimHint != null) ...[
                      const SizedBox(height: AppSpace.sm),
                      Row(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          Icon(
                            Icons.wb_sunny_rounded,
                            size: 16,
                            color: brand.accent,
                          ),
                          const SizedBox(width: AppSpace.xs),
                          Flexible(
                            child: Text(
                              _dimHint!,
                              textAlign: TextAlign.center,
                              style: AppText.label().copyWith(
                                color: brand.accent,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ],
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
                    // One action row. Pre-capture, left to right:
                    // camera · fill-light · auto-capture · album (uniform 56px
                    // pebbles; flash + auto are toggles, apricot when on).
                    // Post-capture: retake + continue.
                    Center(
                      child: hasImage
                          ? Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                GlassChip(
                                  icon: Icons.refresh_rounded,
                                  enabled: !_uploading,
                                  onTap: _retake,
                                ),
                                const SizedBox(width: AppSpace.lg),
                                GlassChip(
                                  icon: Icons.arrow_forward_rounded,
                                  enabled: canContinue,
                                  onTap: _continue,
                                ),
                              ],
                            )
                          : Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                // Camera — instant viewfinder capture.
                                GlassChip(
                                  icon: Icons.photo_camera_rounded,
                                  size: 56,
                                  iconSize: 26,
                                  enabled:
                                      _camera != null &&
                                      !_initializing &&
                                      !_uploading,
                                  onTap: _capture,
                                ),
                                const SizedBox(width: AppSpace.md),
                                CameraToggleChip(
                                  iconOn: Icons.flash_on_rounded,
                                  iconOff: Icons.flash_off_rounded,
                                  active: _fillLight,
                                  onTap: _toggleFillLight,
                                  size: 56,
                                  iconSize: 26,
                                  semanticLabel: AppLocalizations.of(
                                    context,
                                  )!.selfieToggleFlash,
                                ),
                                const SizedBox(width: AppSpace.md),
                                CameraToggleChip(
                                  iconOn: Icons.motion_photos_auto_rounded,
                                  iconOff: Icons.motion_photos_auto_outlined,
                                  active: _autoCapture,
                                  onTap: _toggleAutoCapture,
                                  size: 56,
                                  iconSize: 26,
                                  semanticLabel: AppLocalizations.of(
                                    context,
                                  )!.selfieToggleAuto,
                                ),
                                const SizedBox(width: AppSpace.md),
                                // Album — works even when the camera can't
                                // initialise (simulator / denied permission),
                                // so it's the accessible fallback to a selfie.
                                GlassChip(
                                  icon: Icons.photo_library_rounded,
                                  size: 56,
                                  iconSize: 26,
                                  enabled: !_uploading,
                                  onTap: _pickFromGallery,
                                ),
                              ],
                            ),
                    ),
                  ],
                ),
              ),
            ),

            // Capture-moment front "flash": a full-white screen overlay that
            // emits light onto the face for the photo (iPhone front cameras
            // have no LED). Gated by the fill-light toggle; sits on top of
            // everything so the whole display goes white during capture.
            if (_flashOn)
              const Positioned.fill(child: ColoredBox(color: Colors.white)),
          ],
        ),
      ),
    );
  }
}

/// Frame contents — five states:
///   • initializing → faint apricot spinner on cream backdrop
///   • live preview (no captured) → mirrored front-camera feed,
///     cropped to fill the 3:4 bracket window
///   • captured → still image of the shot, also mirrored so the user's
///     left/right matches what they saw in the live preview
///   • uploading → captured image dimmed under a 45% white veil + spinner
///   • camera unavailable → graceful in-frame placeholder (icon + hint)
///     when the camera can't start (permission denied / no camera on a
///     simulator), instead of a blank frame that reads as broken
class _SelfiePreview extends StatelessWidget {
  final CameraController? camera;
  final bool initializing;
  final File? captured;
  final bool uploading;

  /// Tapping anywhere on the live preview also captures, so the whole
  /// frame is one big shutter (matches the chip below). No-op once a
  /// shot has been taken.
  final VoidCallback onTapWhenIdle;

  /// When true, draw the live oval guide over the preview and tint it once
  /// all live checks pass. Only meaningful while framing (no shot yet).
  final bool live;
  final SelfieGuidance guidanceState;

  const _SelfiePreview({
    required this.camera,
    required this.initializing,
    required this.captured,
    required this.uploading,
    required this.onTapWhenIdle,
    required this.live,
    required this.guidanceState,
  });

  @override
  Widget build(BuildContext context) {
    final hasShot = captured != null;
    return GestureDetector(
      onTap: hasShot ? null : onTapWhenIdle,
      behavior: HitTestBehavior.opaque,
      child: ClipRRect(
        borderRadius: BorderRadius.circular(AppRadius.md),
        child: Stack(
          fit: StackFit.expand,
          children: [
            const SizedBox.expand(),
            if (hasShot)
              // Mirror the captured shot horizontally so it matches
              // what the user just saw in the live preview. Skipping
              // this would flip text / hair part / etc on capture.
              Transform(
                alignment: Alignment.center,
                transform: Matrix4.diagonal3Values(-1, 1, 1),
                child: Image(image: FileImage(captured!), fit: BoxFit.cover),
              )
            else if (camera != null && camera!.value.isInitialized)
              _MirroredCameraPreview(controller: camera!)
            else if (initializing)
              Center(
                child: SizedBox(
                  width: 28,
                  height: 28,
                  child: CircularProgressIndicator(
                    strokeWidth: 2.0,
                    valueColor: AlwaysStoppedAnimation<Color>(brand.accent),
                  ),
                ),
              )
            else
              // Camera couldn't start — permission denied, or no camera
              // (simulator). Fill the otherwise-blank frame with a
              // graceful placeholder so the screen doesn't read as
              // broken. The album chip below is the working fallback.
              Container(
                color: brand.bg1,
                padding: const EdgeInsets.all(AppSpace.lg),
                alignment: Alignment.center,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(
                      Icons.no_photography_rounded,
                      size: 36,
                      color: brand.inkSoft,
                    ),
                    const SizedBox(height: AppSpace.sm),
                    Text(
                      AppLocalizations.of(context)!.selfieCameraOffHint,
                      textAlign: TextAlign.center,
                      style: AppText.label().copyWith(
                        color: brand.inkSoft,
                        height: 1.4,
                      ),
                    ),
                  ],
                ),
              ),
            if (live &&
                !hasShot &&
                camera != null &&
                camera!.value.isInitialized)
              SelfieOvalOverlay(
                ready: guidanceState == SelfieGuidance.holdStill,
              ),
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

/// Front-camera preview, scaled to fill the 3:4 bracket frame regardless
/// of the camera's native aspect ratio. Center-cropped rather than
/// letterboxed so the user's face fills the frame.
///
/// The camera plugin's iOS implementation already mirrors the front
/// camera live preview (videoMirrored = YES on the AVCaptureConnection),
/// so we do NOT apply an extra Matrix4 mirror here — that would double-
/// flip back to the un-mirrored "as the camera literally sees" view.
/// The captured shot from `takePicture()` IS un-mirrored (iOS saves
/// the raw frame), so the captured-state branch in [_SelfiePreview]
/// applies its own mirror to keep the visual consistent.
class _MirroredCameraPreview extends StatelessWidget {
  final CameraController controller;
  const _MirroredCameraPreview({required this.controller});

  @override
  Widget build(BuildContext context) {
    final preview = controller.value.previewSize!;
    return ClipRect(
      child: FittedBox(
        fit: BoxFit.cover,
        child: SizedBox(
          width: preview.height,
          height: preview.width,
          child: CameraPreview(controller),
        ),
      ),
    );
  }
}
