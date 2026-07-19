import 'dart:async';
import 'dart:io';

import 'package:camera/camera.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show PlatformException;
import 'package:image_picker/image_picker.dart';
import 'package:screen_brightness/screen_brightness.dart';

import '../../l10n/app_localizations.dart';
import '../data/look_bundle_repository.dart';
import '../services/capture_settings.dart';
import '../services/face_detection_service.dart';
import '../services/selfie_guidance_controller.dart';
import '../services/selfie_quality.dart';
import '../services/selfie_uploader.dart';
import '../state/entitlement_store.dart';
import '../state/generations_store.dart';
import '../state/profile_store.dart';
import '../ui/ai_consent_dialog.dart';
import '../ui/credit_pack_floating_window.dart';
import '../ui/edge_fade_mask.dart';
import '../ui/lumi_top_banner.dart';
import '../ui/glass_chip.dart';
import '../ui/glow_backdrop.dart';
import '../ui/selfie_capture_guide.dart';
import '../ui/tokens.dart';
import 'full_look_screen.dart';
import 'feedback_survey_screen.dart';
import 'paywall_screen.dart';

/// Per-template try-on capture screen. Reached from Gallery: user
/// taps a look's tile, lands here, takes a fresh selfie (camera or
/// library), the file is sent straight to `/api/generate` keyed on
/// this template, then FullLookScreen takes over.
///
/// Visually + interaction-wise identical to [OnboardingSelfieScreen]:
/// live mirrored front-camera viewfinder (3:4 portrait, no brackets),
/// album + camera chips below, retake + continue chips after capture.
/// Differs only in the after-tap routing — pushes (not replaces) so
/// the user can pop back to Gallery and try a different look.

// Module-level guard against concurrent `TryOnSelfieScreen.open` calls.
//
// The static `open()` method awaits an entitlement refresh (~200ms cold,
// up to 800ms cap) before deciding whether to push. The Gallery tile's
// `GestureDetector.onTap` does NOT debounce or disable itself during
// that async gap. So a user double-tapping the same tile within the
// window queues two `open()` invocations, both await the same coalesced
// refresh future, both reach `navigator.push(TryOnSelfieScreen)`, and
// the navigator ends up with two stacked TryOn screens.
//
// Symptom (caught 2026-05-14 in sandbox): user double-tapped a tile,
// took photo, generated. The pushReplacement to FullLookScreen replaces
// only the topmost TryOn (TryOn-2). FullLook → swipe back → pops to
// TryOn-1, which looks like a stuck viewfinder ("the frame doesn't
// even appear" because its camera was initializing in the background).
// User reads it as "back gesture didn't work".
//
// Fix: a tiny module-level flag, set at the very top of `open()` (sync,
// before any await), checked at the very top of `open()`. Concurrent
// callers within the await window see the flag and return early.
// Cleared in finally so subsequent taps after the first push completes
// can re-fire the flow.
//
// Why module-level (not class-static): the State class doesn't exist
// yet when `open()` runs (it's the entry point that creates the State).
// A static class field would work but the visibility is the same — and
// module-level keeps the guard out of the public API surface.
bool _openingTryOn = false;

class TryOnSelfieScreen extends StatefulWidget {
  /// The template the user wants to try on. id matches a row in
  /// `assets/look_bundles.json` AND `templates.id` in Supabase.
  final String templateId;
  const TryOnSelfieScreen({super.key, required this.templateId});

  /// Entitlement-gated push helper. Every tap-site that wants to open
  /// the try-on flow (Gallery tile, Home Today's Edit, Profile persona
  /// look) should call this **instead of** `Navigator.push(...)` so
  /// the user hits paywall/snackbar at tap time — they never see a
  /// flicker of the camera screen on the way to a dead end.
  ///
  /// Synchronous read of the cached entitlement state — no network
  /// round-trip, feels instant. Cached state is kept fresh by
  /// `EntitlementStore.refresh()` firing after every successful
  /// generation (wired in main.dart via
  /// `GenerationsStore.onGenerationSuccess`), so the cached
  /// `trial_generations_used` reflects backend reality the moment the
  /// user navigates away from FullLookScreen back to Gallery/Home.
  ///
  /// [_bailIfBlocked] inside the screen's initState provides
  /// defense-in-depth — it does an awaited refresh + recheck after
  /// landing, catching the rare cross-device sync window where
  /// cached state is stale.
  static Future<void> open(
    BuildContext context, {
    required String templateId,
  }) async {
    // Atomic-purchase-flow guard (2026-05-18). If a PAYG floating
    // window OR PaywallScreen is open right now, the user is mid-
    // purchase. Silently ignore the tap — see EntitlementStore.
    // isInPurchaseFlow doc for the full architecture rationale.
    // This is the FIRST gate, before even the concurrency guard,
    // because rapid taps during purchase are the exact scenario that
    // previously caused PAYG window re-spawning and (suspected)
    // accidental wrong-credit-grant.
    final entitlementForGuard = EntitlementScope.of(context);
    if (entitlementForGuard.isInPurchaseFlow) {
      debugPrint(
        'TryOnSelfieScreen.open: ignored (purchase flow active) '
        'templateId=$templateId',
      );
      return;
    }

    // Concurrency guard — see the comment on the `_openingTryOn` flag
    // declaration above. A double-tap on the Gallery tile during the
    // upcoming `await entitlement.refresh()` would otherwise queue
    // two pushes and leave the navigator with two stacked TryOn
    // screens.
    if (_openingTryOn) {
      debugPrint(
        'TryOnSelfieScreen.open: another open() is in flight, '
        'ignoring concurrent tap (templateId=$templateId)',
      );
      return;
    }
    _openingTryOn = true;
    try {
      final entitlement = EntitlementScope.of(context);

      // Force a fresh state read before deciding routing. Without this
      // await, the synchronous reads below would race against an
      // in-flight refresh kicked off by _onSubscriptionChanged (which
      // fires on RC SDK foreground auto-refresh) and silently land on
      // stale cached state. Caught 2026-05-14 in sandbox: user
      // backgrounded the app while subbed + daily-capped, sub expired
      // during background, user returned and tapped a tile — first tap
      // showed stale dailyCapHit snackbar, second tap (a few seconds
      // later, after the async sync landed) correctly showed paywall.
      //
      // refresh() coalesces — if an in-flight refresh exists (most
      // likely the one started by _onSubscriptionChanged), this await
      // joins the same future and returns once it lands. 800ms timeout
      // bounds the wait so a slow network doesn't make the tap feel
      // dead; on timeout we fall back to cached state and rely on
      // _bailIfBlocked + confirmShouldShowPaywall as defense in depth.
      try {
        await entitlement.refresh().timeout(const Duration(milliseconds: 800));
      } on TimeoutException {
        debugPrint(
          'TryOnSelfieScreen.open: entitlement.refresh() timed out after '
          '800ms, falling back to cached state',
        );
      }
      if (!context.mounted) return;

      final reason = entitlement.reason;
      final period = entitlement.subscriptionPeriod;
      final navigator = Navigator.of(context);

      // Cap-hit (V1.0.1): subscriber + daily OR period cap hit routes
      // to the PAYG floating window. The window's show() falls back to
      // the legacy snackbar / upgrade-ladder paywall flow when the
      // credit pack Offering isn't yet loaded (Apple IAP review pending),
      // so this single branch handles both PAYG-on and dormant states.
      // Any tier (weekly / monthly / yearly) — the window itself adapts
      // copy via entitlement.subscriptionPeriod.
      //
      // Race-condition guard 2026-05-18: also require
      // `creditBalance == 0`. After a successful PAYG purchase
      // `_creditBalance` is updated locally before the success returns,
      // but the server-derived `reason` stays capHit until the next
      // /api/entitlement call. Without this guard, a user who just
      // bought credits and quickly taps another template gets the
      // PAYG popup re-spawned. With creditBalance > 0 we trust the
      // credits and let them proceed — /api/generate consumes one.
      if ((reason == EntitlementReason.dailyCapHit ||
              reason == EntitlementReason.periodCapHit) &&
          entitlement.creditBalance == 0) {
        // Atomic-purchase-flow continuation (2026-05-18). show() returns
        // the outcome so we can preserve the user's original intent:
        // they tapped Template X wanting to TryOn it, hit cap, bought
        // credits — they should land in TryOn(X) viewfinder
        // automatically, NOT be dropped back on Gallery to re-tap.
        //
        // Cancel / dialog close / failure → silent return to Gallery
        // (no toast, no haptic) 2026-05-18.
        final outcome = await CreditPackFloatingWindow.show(
          context,
          reason: reason,
        );
        if (!context.mounted) return;
        if (outcome != null &&
            outcome.kind == CreditPackPurchaseOutcomeKind.success) {
          // Push the viewfinder for the originally-tapped template.
          // Bypasses the cap-check that we just resolved (user now has
          // credits, /api/generate will consume one).
          navigator.push(
            MaterialPageRoute(
              builder: (_) => TryOnSelfieScreen(templateId: templateId),
            ),
          );
        }
        return;
      }

      // confirmShouldShowPaywall is the divergence-aware variant of
      // `shouldShowPaywall` — if RC SDK reports the user as pro but our
      // cached gate says paywall (which happens when a RENEWAL webhook
      // to backend was dropped), it forces a backend sync first and
      // re-checks. Returns false when sync closes the gap → caller
      // proceeds straight to the viewfinder, same as a pro user would.
      if (await entitlement.confirmShouldShowPaywall()) {
        if (!context.mounted) return;
        // PAYG-first trial wall (2026-07-08): a trial-exhausted FREE
        // user gets the credit-pack window (Small $1.99 preselected,
        // "see plans" ghost link inside) instead of the subscription
        // paywall — mirrors the post-capture wall sites in this file
        // and FullLookScreen. This tap-time gate is the HIGHEST-
        // frequency trial-wall moment (tile tap after the 4th gen),
        // so it leads with the same $1.99 pack. Unblocked =
        // pack bought OR subscribed via the plans link → continue
        // into the viewfinder for the originally-tapped template,
        // same intent-preservation as the cap-hit branch above.
        if (entitlement.reason == EntitlementReason.trialExhausted) {
          // Feedback-bonus fallback: offer the survey as an alternative
          // to paying. Completing it grants +2, so continue straight into
          // the viewfinder for the tapped template. Once per user.
          if (!entitlement.feedbackSubmitted) {
            final granted = await FeedbackSurveyScreen.show(context);
            if (!context.mounted) return;
            if (granted != null && granted > 0) {
              navigator.push(
                MaterialPageRoute(
                  builder: (_) => TryOnSelfieScreen(templateId: templateId),
                ),
              );
              return;
            }
          }
          final unblocked =
              await CreditPackFloatingWindow.showForTrialExhausted(context);
          if (!unblocked) return;
          if (!context.mounted) return;
          navigator.push(
            MaterialPageRoute(
              builder: (_) => TryOnSelfieScreen(templateId: templateId),
            ),
          );
          return;
        }
        // Seeing a paywall === user intended to generate. After a
        // successful purchase, seamlessly continue into the try-on
        // viewfinder for the template they tapped — no need to re-tap
        // the tile. PaywallScreen.show returns true when EntitlementScope
        // reports isPro after dismissal (purchase or restore succeeded).
        final unlocked = await PaywallScreen.show(
          context,
          restrictToTiers: entitlement.upgradeLadderTargets,
        );
        if (!unlocked) return;
        navigator.push(
          MaterialPageRoute(
            builder: (_) => TryOnSelfieScreen(templateId: templateId),
          ),
        );
        return;
      }

      navigator.push(
        MaterialPageRoute(
          builder: (_) => TryOnSelfieScreen(templateId: templateId),
        ),
      );
    } finally {
      // Always reset the guard, even on early-returns above. Set in
      // `finally` so the flag is cleared once this open() has either
      // pushed a TryOnSelfieScreen OR routed to paywall/snackbar OR
      // early-returned via context.mounted=false. Subsequent tile
      // taps on Gallery (after the user returns from FullLook or
      // dismisses paywall) get a fresh chance.
      _openingTryOn = false;
    }
  }

  @override
  State<TryOnSelfieScreen> createState() => _TryOnSelfieScreenState();
}

class _TryOnSelfieScreenState extends State<TryOnSelfieScreen>
    with WidgetsBindingObserver {
  CameraController? _camera;
  CameraDescription? _cameraDescription;
  bool _initializing = true;
  File? _picked;
  bool _busy = false;

  /// True while the entry entitlement gate ([_bailIfBlocked]) is in
  /// flight. Extends the PopScope guard across the gate's async
  /// window — the gate ends in pop / pushReplacement(Paywall), and an
  /// edge-swipe racing either corrupts the navigator into the
  /// canPop=false half-state. See [_bailIfBlocked] doc (2026-06-11).
  bool _gateBusy = false;
  bool _capturing = false;
  bool _picking = false;
  String? _errorMessage;

  /// Soft post-capture lighting nudge — see OnboardingSelfieScreen._dimHint.
  /// Advisory only; never blocks Continue.
  String? _dimHint;

  /// Live pre-capture guidance — see OnboardingSelfieScreen._guidance. Null
  /// when disabled / stream down; manual capture always works regardless.
  SelfieGuidanceController? _guidance;
  SelfieGuidance _guidanceState = SelfieGuidance.searching;

  /// Mirrors the persisted [CaptureSettings] (both default off). [_flashOn]
  /// drives the capture-moment full-white screen flash when fill light is on.
  bool _autoCapture = false;
  bool _fillLight = false;
  bool _flashOn = false;

  final ImagePicker _galleryPicker = ImagePicker();

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    // Kick off camera init synchronously — don't wait for the
    // entitlement refresh. Earlier we awaited _bailIfBlocked first,
    // which serialized a 100-500ms /api/entitlement round-trip in
    // FRONT of the 150-400ms CameraController.initialize, producing a
    // visible ~half-second "loading" state on every tap. The tap-site
    // gate (TryOnSelfieScreen.open) already filters blocked users via
    // synchronous cached state; the in-screen refresh below is purely
    // defense-in-depth for the rare cross-device stale-cache window,
    // and on hitting that case the screen self-disposes (pop /
    // pushReplacement) — camera controller is released in dispose().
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
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      if (!mounted) return;
      if (await _bailIfBlocked()) return;
      if (!mounted) return;
      GenerationsScope.of(
        context,
      ).prefetchProductsForTemplate(widget.templateId);
    });
  }

  /// Pre-flight entitlement check. Returns true if the user can't
  /// generate and we already routed them (paywall push / snackbar +
  /// pop). Caller should early-return without further setup.
  ///
  /// Mirrors the in-flight check inside [_continue], lifted to screen
  /// entry so the user never reaches the selfie capture UX with a
  /// dead-end Continue button.
  ///
  /// PopScope guard (2026-06-11): this gate awaits a network refresh
  /// and then fires pop / pushReplacement(Paywall) — navigations that
  /// sat OUTSIDE the `_busy` PopScope window. An edge-swipe landing
  /// inside that async window raced the route swap and corrupted the
  /// navigator into the canPop=false half-state (dead back chip +
  /// dead swipe parallax on the whole stack) — the same race class as
  /// the TryOn→FullLook swap cured on 2026-05-18. Only NON-subscribed
  /// users ever fire these entry navigations, which is why the
  /// intermittent dead-swipe looked tied to the subscription.
  /// `_gateBusy` extends the PopScope guard
  /// across the gate window; the paywall swap below also defers one
  /// frame as belt and braces.
  Future<bool> _bailIfBlocked() async {
    if (mounted) setState(() => _gateBusy = true);
    try {
      return await _bailIfBlockedInner();
    } finally {
      if (mounted) setState(() => _gateBusy = false);
    }
  }

  Future<bool> _bailIfBlockedInner() async {
    final entitlement = EntitlementScope.of(context);
    final navigator = Navigator.of(context);
    await entitlement.refresh();
    if (!mounted) return false;

    final reason = entitlement.reason;
    final period = entitlement.subscriptionPeriod;

    // Cap-hit states: pop back to the source screen, then fire a
    // transient top capsule (4s) on that screen so the user sees why
    // they were bounced. Show notification AFTER pop so it lands on
    // the new top route's overlay (root overlay handles this — same
    // overlay regardless of route).
    if (reason == EntitlementReason.dailyCapHit) {
      navigator.pop();
      if (!mounted) return true;
      LumiNotifications.show(
        context,
        AppLocalizations.of(context)!.capDailyHit,
        icon: null,
        duration: const Duration(seconds: 4),
      );
      return true;
    }
    if (reason == EntitlementReason.periodCapHit &&
        period == SubscriptionPeriod.yearly) {
      navigator.pop();
      if (!mounted) return true;
      LumiNotifications.show(
        context,
        AppLocalizations.of(context)!.capPeriodHit,
        icon: null,
        duration: const Duration(seconds: 4),
      );
      return true;
    }

    // Trial exhausted / needs paywall / non-yearly period cap →
    // swap this route for PaywallScreen. pushReplacement so back-
    // navigating from paywall lands on Gallery/Home, not back on
    // the dead-end TryOnSelfieScreen.
    //
    // confirmShouldShowPaywall instead of shouldShowPaywall: divergence-
    // aware (force-syncs if RC SDK says pro but cached gate says paywall).
    if (await entitlement.confirmShouldShowPaywall()) {
      if (!mounted) return true;
      // fullscreenDialog dropped 2026-05-18 — keeps right-edge swipe-
      // back consistent with PaywallScreen.show paths. See paywall_screen.dart
      // for the full rationale.
      // Deferred one frame (same cure as the TryOn→FullLook swap):
      // lets an in-flight edge-swipe settle before the route swap so
      // the navigator can't land in the canPop=false half-state.
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        navigator.pushReplacement(
          MaterialPageRoute(
            builder: (_) => PaywallScreen(
              restrictToTiers: entitlement.upgradeLadderTargets,
            ),
          ),
        );
      });
      return true;
    }

    return false;
  }

  /// Front-camera bring-up. Falls back to whatever's first available.
  /// On any failure (permission denied, no camera in simulator) we
  /// surface a friendly error and leave `_camera` null — the album
  /// chip is the always-available fallback path.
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
            ? (Platform.isAndroid
                  ? ImageFormatGroup.nv21
                  : ImageFormatGroup.bgra8888)
            : ImageFormatGroup.jpeg,
      );
      await controller.initialize();
      try {
        await controller.setFlashMode(FlashMode.off);
      } catch (_) {}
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
      debugPrint('try-on camera init failed: $e');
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
    if (!mounted || _picked != null || _busy || _capturing) return;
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

  /// Only tear down on real backgrounding (`paused`) — `inactive`
  /// fires for transient overlays like the iOS permission dialog and
  /// disposing through that gap leaves the controller dead with no
  /// `resumed` event to repair it.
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
    if (c == null || !c.value.isInitialized || _busy || _capturing) {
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
      debugPrint('try-on takePicture failed: $e');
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

  Future<void> _pickFromGallery() async {
    if (_busy || _picking) return;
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
      debugPrint('try-on gallery pick failed: ${e.code} ${e.message}');
      if (!mounted) return;
      setState(
        () => _errorMessage = AppLocalizations.of(
          context,
        )!.selfieErrorPhotoAccessDenied,
      );
    } catch (e) {
      debugPrint('try-on gallery pick failed: $e');
      if (!mounted) return;
      setState(
        () => _errorMessage = AppLocalizations.of(
          context,
        )!.selfieErrorGalleryOpen,
      );
    } finally {
      _picking = false;
    }
  }

  void _retake() {
    if (_busy) return;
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

  /// Best-effort soft lighting check on the just-captured shot. See
  /// OnboardingSelfieScreen._runDimCheck. Advisory amber nudge; never blocks.
  Future<void> _runDimCheck(String path) async {
    final dark = await SelfieQuality.isTooDark(path);
    if (!mounted || _picked?.path != path) return;
    setState(
      () =>
          _dimHint = dark ? AppLocalizations.of(context)!.selfieHintDim : null,
    );
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _disposeGuidance();
    _camera?.dispose();
    super.dispose();
  }

  /// Uploads [selfie] and saves it as the user's profile selfie. Runs
  /// the first time a user who skipped the onboarding capture takes a
  /// selfie. Fire-and-forget — a failure is non-blocking (the
  /// generation still proceeds; the Profile avatar just stays the
  /// mascot until the next selfie).
  Future<void> _adoptProfileSelfie(ProfileStore store, File selfie) async {
    try {
      final path = await uploadSelfieToSupabase(selfie, prefix: 'avatar');
      await store.save(onboardingSelfiePath: path);
    } catch (e) {
      debugPrint('adopt profile selfie failed (non-blocking): $e');
    }
  }

  /// Continue with the captured/picked file. Kicks off a fresh
  /// upload + generate via `startGeneration`, then routes to
  /// FullLookScreen which observes the in-flight job. Push (not
  /// replace) so the user can pop back to Gallery.
  ///
  /// Entitlement pre-flight (post-2026-05-03): refresh the gate
  /// state and route to PaywallScreen if the user can't generate.
  /// Avoids burning a Gemini call only to surface "generation
  /// failed" in FullLook. Backend still enforces its own check on
  /// /api/generate (defense in depth) — this is purely UX.
  Future<void> _continue() async {
    if (_picked == null || _busy) return;

    // Face presence guard. Reject obviously non-selfie inputs
    // (screenshot of a UI, hand, blank wall, pet) before we burn a
    // consent prompt + entitlement round-trip + Gemini call. Runs
    // first so a no-face image fails fast and clearly. Mirrors the
    // post-capture validation pattern from the prior lumistudio app.
    setState(() {
      _busy = true;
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
        _busy = false;
        // Also drop any lighting nudge — the shot is discarded, so a
        // "too dark" advisory must not linger into the pre-capture state.
        _dimHint = null;
        _errorMessage = AppLocalizations.of(context)!.selfieErrorNoFaceDetected;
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
    // session. Gated BEFORE the entitlement refresh so a declining
    // user never burns a network round-trip. ProfileStore tracks
    // consent for the rest of the session so the dialog doesn't
    // re-appear on every retry.
    final profileStore = ProfileScope.of(context);
    if (!profileStore.aiConsentGiven) {
      final agreed = await AIConsentDialog.show(context);
      if (!mounted) return;
      if (!agreed) {
        // User declined. Stay on the capture screen with the photo
        // still picked so they can retake or change their mind.
        setState(() => _busy = false);
        return;
      }
      // 2026-05-18: persisted once-per-user (SharedPreferences),
      // not per-session. See ProfileStore.aiConsentGiven doc.
      await profileStore.recordAIConsent();
    }

    final entitlement = EntitlementScope.of(context);
    await entitlement.refresh();
    if (!mounted) return;

    // Cap-hit states: abort the generation flow and surface a
    // transient top capsule (4s) so the user sees why their Next
    // tap didn't go anywhere.
    if (entitlement.reason == EntitlementReason.dailyCapHit) {
      setState(() => _busy = false);
      LumiNotifications.show(
        context,
        AppLocalizations.of(context)!.capDailyHit,
        icon: null,
        duration: const Duration(seconds: 4),
      );
      return;
    }
    if (entitlement.reason == EntitlementReason.periodCapHit &&
        entitlement.subscriptionPeriod == SubscriptionPeriod.yearly) {
      setState(() => _busy = false);
      LumiNotifications.show(
        context,
        AppLocalizations.of(context)!.capPeriodHit,
        icon: null,
        duration: const Duration(seconds: 4),
      );
      return;
    }

    // All other blocked states → paywall, possibly filtered to the
    // upgrade ladder (weekly cap-hit → monthly+yearly only;
    // monthly cap-hit → yearly only).
    //
    // confirmShouldShowPaywall: divergence-aware. If RC SDK actually
    // says the user is pro, sync backend first; if backend then
    // agrees, fall through to startGeneration instead of paywalling
    // a paying customer.
    if (await entitlement.confirmShouldShowPaywall()) {
      if (!mounted) return;
      setState(() => _busy = false);
      final reason = entitlement.reason;
      final period = entitlement.subscriptionPeriod;
      // PAYG-first trial wall (2026-07-08): a trial-exhausted FREE
      // user gets the credit-pack window (Small preselected) instead
      // of the subscription paywall, so the first price they see is
      // $1.99 rather than $6.99 a week. Subscriptions remain one
      // tap away via the window's "see plans" ghost link. The
      // divergence guard above still ran, so a stale trial_exhausted
      // for an actually-pro user never reaches this branch.
      if (reason == EntitlementReason.trialExhausted) {
        // Feedback-bonus fallback: offer the survey first. Earning +2
        // unblocks the generation without the pay window, so we set busy
        // and fall through to startGeneration below (the server cap-check
        // now passes on the additive bonus). Once per user.
        var earned = false;
        if (!entitlement.feedbackSubmitted) {
          final granted = await FeedbackSurveyScreen.show(context);
          if (!mounted) return;
          earned = granted != null && granted > 0;
        }
        if (!earned) {
          final unblocked = await CreditPackFloatingWindow.showForTrialExhausted(
            context,
          );
          if (!unblocked) return;
          if (!mounted) return;
        }
        setState(() => _busy = true);
      } else {
        // Only override the headline for upgrade-ladder cases (weekly
        // / monthly cap-hit) where context-specific copy is genuinely
        // useful.
        String? headline;
        if (reason == EntitlementReason.periodCapHit) {
          final l10n = AppLocalizations.of(context)!;
          if (period == SubscriptionPeriod.weekly) {
            headline = l10n.capUpgradePromptWeekly;
          } else if (period == SubscriptionPeriod.monthly) {
            headline = l10n.capUpgradePromptMonthly;
          }
        }
        final unlocked = await PaywallScreen.show(
          context,
          contextHeadline: headline,
          restrictToTiers: entitlement.upgradeLadderTargets,
        );
        // User dismissed without subscribing → stay on this screen
        // with the selfie still picked so they can decide. User
        // completed purchase/restore → fall through to the generation
        // kickoff below; their tap on Continue is honored seamlessly
        // without a second tap.
        if (!unlocked) return;
        if (!mounted) return;
        setState(() => _busy = true);
      }
    }

    final look = LookBundleScope.of(context).bundle(widget.templateId);
    final archetypeId = look?.archetypeId;

    GenerationsScope.of(context).startGeneration(
      templateId: widget.templateId,
      archetypeId: archetypeId,
      selfie: _picked!,
    );
    // First selfie ever (user skipped the onboarding capture): adopt
    // it as the profile selfie so Profile shows their face and "Get
    // full look" from a past result has a selfie to use. Fire-and-
    // forget, runs once (guarded by hasSelfie); ProfileStore is
    // app-scoped so it safely outlives this screen.
    if (!profileStore.profile.hasSelfie) {
      _adoptProfileSelfie(profileStore, _picked!);
    }
    if (!mounted) return;
    // Defer one frame so a simultaneous iOS edge-swipe on TryOn can
    // finish before we replace the route. Otherwise pushReplacement
    // races the pop gesture and the navigator can end up with FullLook
    // on screen but canPop == false (dead back chip / swipe).
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      Navigator.of(context).pushReplacement(
        MaterialPageRoute(
          builder: (_) => FullLookScreen(lookBundleId: widget.templateId),
        ),
      );
    });
  }

  @override
  Widget build(BuildContext context) {
    final hasImage = _picked != null;
    final canContinue = hasImage && !_busy;
    // `live` only decides whether the oval overlay + live coaching render — it
    // NEVER gates the shutter (the buttons stay tappable in every state).
    final live = kLiveSelfieGuidance && (_guidance?.isStreaming ?? false);

    final look = LookBundleScope.of(context).bundle(widget.templateId);
    final lookTitle = look?.title ?? '';

    // PopScope blocks pop while `_busy` + [_continue] defers
    // `pushReplacement` by one frame after the Next tap. Together
    // they address MOCK_AI-fast paths where an iOS edge-swipe on TryOn
    // races the route swap — the navigator can otherwise land in a
    // half-state: FullLook visible and interactive but `canPop` false
    // (dead back chip / edge swipe on FullLook).
    return PopScope(
      canPop: !_busy && !_gateBusy,
      child: Scaffold(
        body: EdgeFadeMask(
          child: Stack(
            fit: StackFit.expand,
            children: [
              const GlowBackdrop(glow: false),

              // Back to Gallery — the only way out without continuing.
              // Uses GlassChip to match this screen's bottom action row
              // (gallery/camera/retake/continue chips) and the quiz
              // back/continue pair — one glass-pebble language across
              // every navigation surface.
              SafeArea(
                child: Padding(
                  padding: const EdgeInsets.all(AppSpace.md),
                  child: Align(
                    alignment: Alignment.topLeft,
                    child: GlassChip(
                      icon: Icons.arrow_back_rounded,
                      // 44/20 matches FullLookScreen's page-level chrome
                      // (Home / back chip) — one size across every
                      // top-corner navigation button in the app.
                      size: 44,
                      iconSize: 20,
                      onTap: () => Navigator.of(context).maybePop(),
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
                      // Drop the headline block slightly so it breathes away
                      // from the top chrome (back chip) and reads less cramped.
                      const SizedBox(height: 78),
                      ConstrainedBox(
                        constraints: const BoxConstraints(maxWidth: 280),
                        child: Align(
                          alignment: Alignment.center,
                          // One-line title: a small "Try on" lead + the makeup
                          // name as the Playfair-italic hero. FittedBox keeps
                          // it to a single line, scaling long names down rather
                          // than wrapping/ellipsizing. Text.rich (not plain
                          // Text) so the w500 lead doesn't render heavy on iOS.
                          child: FittedBox(
                            fit: BoxFit.scaleDown,
                            alignment: Alignment.center,
                            child: Text.rich(
                              TextSpan(
                                children: [
                                  TextSpan(
                                    text: AppLocalizations.of(
                                      context,
                                    )!.tryOnEyebrow,
                                    style: appText(
                                      18,
                                      FontWeight.w500,
                                      color: brand.inkSoft,
                                      letterSpacing: 0.2,
                                    ),
                                  ),
                                  if (lookTitle.isNotEmpty) ...[
                                    TextSpan(
                                      text: '  ·  ',
                                      style: appText(
                                        18,
                                        FontWeight.w400,
                                        color: brand.inkSoft.withValues(
                                          alpha: 0.55,
                                        ),
                                      ),
                                    ),
                                    TextSpan(
                                      text: lookTitle,
                                      style: appText(
                                        34,
                                        FontWeight.w900,
                                        fontFamily: fontPlayfair,
                                        color: Colors.black.withValues(
                                          alpha: 0.9,
                                        ),
                                        letterSpacing: -0.3,
                                        fontStyle: FontStyle.italic,
                                      ),
                                    ),
                                  ],
                                ],
                              ),
                              maxLines: 1,
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(height: AppSpace.xl),
                      Expanded(
                        child: Center(
                          child: ConstrainedBox(
                            constraints: const BoxConstraints(maxWidth: 280),
                            child: AspectRatio(
                              aspectRatio: 3 / 4,
                              child: _SelfiePreview(
                                camera: _camera,
                                initializing: _initializing,
                                captured: _picked,
                                uploading: _busy,
                                onTapWhenIdle: _capture,
                                live: live,
                                guidanceState: _guidanceState,
                              ),
                            ),
                          ),
                        ),
                      ),
                      // Pre-capture coaching — mirrors OnboardingSelfieScreen:
                      // live status line leads (glasses/hair static below,
                      // lighting live) when the stream is up, else plain static
                      // strip. Hidden once a shot is taken.
                      if (!hasImage) ...[
                        const SizedBox(height: AppSpace.md),
                        if (live) ...[
                          SelfieGuidanceBanner(state: _guidanceState),
                          const SizedBox(height: AppSpace.xs),
                          const SelfieSetupHints(showLighting: false),
                        ] else
                          const SelfieSetupHints(),
                      ],
                      // Soft advisory lighting nudge (warm brand.accent, not a
                      // red error) on a dark capture. Never blocks Continue.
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
                      // camera · fill-light · auto-capture · album — a single
                      // uniform 56px pebble row. Camera + album are actions;
                      // flash + auto are toggles (apricot icon when on).
                      // Post-capture: retake + continue.
                      Center(
                        child: hasImage
                            ? Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  GlassChip(
                                    icon: Icons.refresh_rounded,
                                    enabled: !_busy,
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
                                  GlassChip(
                                    icon: Icons.photo_camera_rounded,
                                    size: 56,
                                    iconSize: 26,
                                    enabled:
                                        _camera != null &&
                                        !_initializing &&
                                        !_busy,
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
                                  GlassChip(
                                    icon: Icons.photo_library_rounded,
                                    size: 56,
                                    iconSize: 26,
                                    enabled: !_busy,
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
      ),
    );
  }
}

/// Frame contents — five states:
///   • initializing → faint apricot spinner
///   • live preview → mirrored front-camera feed, cover-cropped
///   • captured     → still image of the shot, mirrored to match
///   • uploading    → captured image dimmed under a 45% white veil
///   • camera unavailable → in-frame placeholder (icon + Settings hint)
///     when the camera can't start, instead of a blank frame
class _SelfiePreview extends StatelessWidget {
  final CameraController? camera;
  final bool initializing;
  final File? captured;
  final bool uploading;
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
              Transform(
                alignment: Alignment.center,
                transform: Matrix4.identity()..scale(-1.0, 1.0, 1.0),
                child: Image.file(captured!, fit: BoxFit.cover),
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

/// Front-camera preview, scaled to fill the 3:4 frame regardless of
/// the camera's native aspect ratio. iOS's plugin already mirrors the
/// front cam preview (videoMirrored = YES), so no extra Matrix here.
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

// _TrialCreditBanner removed 2026-05-14. The trial countdown is now
// rendered globally by `GlobalAppBanner` in `lumi_top_banner.dart`
// (wired into MaterialApp.builder), so the user sees the countdown
// on every screen — Gallery, Home, Profile, here.
