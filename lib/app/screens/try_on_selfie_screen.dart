import 'dart:async';
import 'dart:io';

import 'package:camera/camera.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show PlatformException;
import 'package:google_fonts/google_fonts.dart';
import 'package:image_picker/image_picker.dart';

import '../../l10n/app_localizations.dart';
import '../data/look_bundle_repository.dart';
import '../services/face_detection_service.dart';
import '../state/entitlement_store.dart';
import '../state/generations_store.dart';
import '../state/profile_store.dart';
import '../ui/ai_consent_dialog.dart';
import '../ui/cap_hit_snackbar.dart';
import '../ui/edge_fade_mask.dart';
import '../ui/glass_chip.dart';
import '../ui/glow_backdrop.dart';
import '../ui/lumi.dart';
import '../ui/tokens.dart';
import 'full_look_screen.dart';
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
        await entitlement
            .refresh()
            .timeout(const Duration(milliseconds: 800));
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

    if (reason == EntitlementReason.dailyCapHit) {
      showCapHitSnackBar(
        context,
        AppLocalizations.of(context)!.capDailyHit,
      );
      return;
    }

    if (reason == EntitlementReason.periodCapHit &&
        period == SubscriptionPeriod.yearly) {
      showCapHitSnackBar(
        context,
        AppLocalizations.of(context)!.capPeriodHit,
        duration: const Duration(seconds: 4),
      );
      return;
    }

    // confirmShouldShowPaywall is the divergence-aware variant of
    // `shouldShowPaywall` — if RC SDK reports the user as pro but our
    // cached gate says paywall (which happens when a RENEWAL webhook
    // to backend was dropped), it forces a backend sync first and
    // re-checks. Returns false when sync closes the gap → caller
    // proceeds straight to the viewfinder, same as a pro user would.
    if (await entitlement.confirmShouldShowPaywall()) {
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
  bool _initializing = true;
  File? _picked;
  bool _busy = false;
  bool _capturing = false;
  String? _errorMessage;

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
  Future<bool> _bailIfBlocked() async {
    final entitlement = EntitlementScope.of(context);
    final navigator = Navigator.of(context);
    await entitlement.refresh();
    if (!mounted) return false;

    final reason = entitlement.reason;
    final period = entitlement.subscriptionPeriod;

    // Daily cap (subscribed user blew today's quota) — friendly
    // snackbar, no paywall (they already pay). Pop self so they
    // land back on Gallery/Home where the snackbar surfaces.
    if (reason == EntitlementReason.dailyCapHit) {
      navigator.pop();
      showCapHitSnackBar(
        context,
        AppLocalizations.of(context)!.capDailyHit,
      );
      return true;
    }

    // Yearly subscriber hit period cap — no upgrade tier in V1, so
    // friendly snackbar instead of paywall.
    if (reason == EntitlementReason.periodCapHit &&
        period == SubscriptionPeriod.yearly) {
      navigator.pop();
      showCapHitSnackBar(
        context,
        AppLocalizations.of(context)!.capPeriodHit,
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
      navigator.pushReplacement(
        MaterialPageRoute(
          fullscreenDialog: true,
          builder: (_) => PaywallScreen(
            restrictToTiers: entitlement.upgradeLadderTargets,
          ),
        ),
      );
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
        setState(() {
          _initializing = false;
          _errorMessage = AppLocalizations.of(context)!.selfieErrorNoCamera;
        });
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
        imageFormatGroup: ImageFormatGroup.jpeg,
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
        _initializing = false;
      });
    } catch (e) {
      debugPrint('try-on camera init failed: $e');
      if (!mounted) return;
      setState(() {
        _initializing = false;
        _errorMessage = AppLocalizations.of(
          context,
        )!.selfieErrorCameraUnavailable;
      });
    }
  }

  /// Only tear down on real backgrounding (`paused`) — `inactive`
  /// fires for transient overlays like the iOS permission dialog and
  /// disposing through that gap leaves the controller dead with no
  /// `resumed` event to repair it.
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.paused) {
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
        _busy ||
        _capturing) {
      return;
    }
    _capturing = true;
    try {
      final shot = await c.takePicture();
      if (!mounted) return;
      setState(() {
        _picked = File(shot.path);
        _errorMessage = null;
      });
    } catch (e) {
      debugPrint('try-on takePicture failed: $e');
      if (!mounted) return;
      setState(
        () => _errorMessage =
            AppLocalizations.of(context)!.selfieErrorCaptureFailed,
      );
    } finally {
      if (mounted) _capturing = false;
    }
  }

  Future<void> _pickFromGallery() async {
    if (_busy) return;
    try {
      final picked = await _galleryPicker.pickImage(
        source: ImageSource.gallery,
        maxWidth: 1600,
        maxHeight: 1600,
        imageQuality: 85,
      );
      if (picked == null) return;
      if (!mounted) return;
      setState(() {
        _picked = File(picked.path);
        _errorMessage = null;
      });
    } on PlatformException catch (e) {
      debugPrint('try-on gallery pick failed: ${e.code} ${e.message}');
      if (!mounted) return;
      setState(
        () => _errorMessage =
            AppLocalizations.of(context)!.selfieErrorPhotoAccessDenied,
      );
    } catch (e) {
      debugPrint('try-on gallery pick failed: $e');
      if (!mounted) return;
      setState(
        () => _errorMessage =
            AppLocalizations.of(context)!.selfieErrorGalleryOpen,
      );
    }
  }

  void _retake() {
    if (_busy) return;
    setState(() {
      _picked = null;
      _errorMessage = null;
    });
    if (_camera == null) _initCamera();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _camera?.dispose();
    super.dispose();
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
        _errorMessage = AppLocalizations.of(
          context,
        )!.selfieErrorNoFaceDetected;
      });
      return;
    }

    // Apple Guideline 5.1.2(i): obtain explicit consent before the
    // first time a photo leaves the device for AI processing this
    // session. Gated BEFORE the entitlement refresh so a declining
    // user never burns a network round-trip. ProfileStore tracks
    // consent for the rest of the session so the dialog doesn't
    // re-appear on every retry.
    final profileStore = ProfileScope.of(context);
    if (!profileStore.aiConsentGivenInSession) {
      final agreed = await AIConsentDialog.show(context);
      if (!mounted) return;
      if (!agreed) {
        // User declined. Stay on the capture screen with the photo
        // still picked so they can retake or change their mind.
        setState(() => _busy = false);
        return;
      }
      profileStore.recordAIConsentForSession();
    }

    final entitlement = EntitlementScope.of(context);
    await entitlement.refresh();
    if (!mounted) return;

    // Daily cap — friendly snackbar, NOT a paywall (user already pays).
    if (entitlement.reason == EntitlementReason.dailyCapHit) {
      setState(() => _busy = false);
      showCapHitSnackBar(
        context,
        AppLocalizations.of(context)!.capDailyHit,
      );
      return;
    }

    // Period cap on a yearly subscriber — no upgrade tier left in V1,
    // friendly snackbar (V1.1 will swap to Credit Pack offer).
    if (entitlement.reason == EntitlementReason.periodCapHit &&
        entitlement.subscriptionPeriod == SubscriptionPeriod.yearly) {
      setState(() => _busy = false);
      showCapHitSnackBar(
        context,
        AppLocalizations.of(context)!.capPeriodHit,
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
      // Only override the headline for upgrade-ladder cases (weekly
      // / monthly cap-hit) where context-specific copy is genuinely
      // useful. trial_exhausted uses the default "Become your most
      // radiant" headline — same as the Profile preview paywall.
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

    final look = LookBundleScope.of(context).bundle(widget.templateId);
    final archetypeId = look?.archetypeId;

    GenerationsScope.of(context).startGeneration(
      templateId: widget.templateId,
      archetypeId: archetypeId,
      selfie: _picked!,
    );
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

    final look = LookBundleScope.of(context).bundle(widget.templateId);
    final lookTitle = look?.title ?? '';

    // PopScope blocks pop while `_busy` + [_continue] defers
    // `pushReplacement` by one frame after the Next tap. Together
    // they address MOCK_AI-fast paths where an iOS edge-swipe on TryOn
    // races the route swap — the navigator can otherwise land in a
    // half-state: FullLook visible and interactive but `canPop` false
    // (dead back chip / edge swipe on FullLook).
    return PopScope(
      canPop: !_busy,
      child: Scaffold(
      body: EdgeFadeMask(
        child: Stack(
          fit: StackFit.expand,
          children: [
            const GlowBackdrop(glow: false),

            const Positioned(top: 40, right: -20, child: Lumi()),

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
                    // from the top chrome + mascot and reads less cramped.
                    const SizedBox(height: 78),
                    ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 280),
                      child: Align(
                        alignment: Alignment.centerLeft,
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Text(
                              AppLocalizations.of(context)!.tryOnEyebrow,
                              style: GoogleFonts.urbanist(
                                fontSize: 36,
                                fontWeight: FontWeight.w300,
                                color: brand.inkSoft.withValues(alpha: 0.78),
                                height: 1.1,
                                letterSpacing: -0.4,
                              ),
                            ),
                            const SizedBox(height: 10),
                            if (lookTitle.isNotEmpty)
                              Text(
                                lookTitle,
                                style: GoogleFonts.playfairDisplay(
                                  color: Colors.black.withValues(alpha: 0.9),
                                  fontSize: 30,
                                  fontWeight: FontWeight.w900,
                                  fontStyle: FontStyle.italic,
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
                          child: AspectRatio(
                            aspectRatio: 3 / 4,
                            child: _SelfiePreview(
                              camera: _camera,
                              initializing: _initializing,
                              captured: _picked,
                              uploading: _busy,
                              onTapWhenIdle: _capture,
                            ),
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
                                  icon: Icons.photo_library_rounded,
                                  enabled: !_busy,
                                  onTap: _pickFromGallery,
                                ),
                                const SizedBox(width: AppSpace.lg),
                                GlassChip(
                                  icon: Icons.photo_camera_rounded,
                                  enabled:
                                      _camera != null &&
                                      !_initializing &&
                                      !_busy,
                                  onTap: _capture,
                                ),
                              ],
                            ),
                    ),
                  ],
                ),
              ),
            ),

            // Top-of-screen trial-credit banner. Mirrors GenerationBanner's
            // placement (status-bar inset + 8pt) and visual language so the
            // user reads it as a system-level notification, not part of the
            // try-on flow chrome. Renders nothing when remaining > 2 — see
            // _TrialCreditBanner for the state machine.
            Positioned(
              top: MediaQuery.of(context).padding.top + 8,
              left: 12,
              right: 12,
              child: const SafeArea(bottom: false, child: _TrialCreditBanner()),
            ),
          ],
        ),
      ),
      ),
    );
  }
}

/// Frame contents — four states:
///   • initializing → faint apricot spinner
///   • live preview → mirrored front-camera feed, cover-cropped
///   • captured     → still image of the shot, mirrored to match
///   • uploading    → captured image dimmed under a 45% white veil
class _SelfiePreview extends StatelessWidget {
  final CameraController? camera;
  final bool initializing;
  final File? captured;
  final bool uploading;
  final VoidCallback onTapWhenIdle;

  const _SelfiePreview({
    required this.camera,
    required this.initializing,
    required this.captured,
    required this.uploading,
    required this.onTapWhenIdle,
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

/// Top-of-screen trial-credit banner. Renders when the user is about
/// to consume the 9th or 10th gen of their 10-gen trial
/// (`trialGensRemaining` ∈ {1, 2}). Pro users and exhausted users see
/// nothing. After the 10th gen completes the user enters
/// `trialExhausted` and the paywall takes over on the next attempt
/// (the 11th).
///
/// Visual language is intentionally identical to [GenerationBanner]'s
/// _JobChip (solid `brand.accentHi` + white text + soft drop shadow)
/// so the user reads this as a system-level notification rather than
/// part of the try-on chrome. Positioning is mirrored too: status-bar
/// inset + 8pt, edge-to-edge minus 12pt gutters. The Positioned
/// wrapper lives on the parent Stack in build(); this widget is just
/// the pill itself.
///
/// Surfaced on TryOnSelfieScreen because that is the user's last
/// commit point before /api/generate fires. Warning earlier (gallery
/// tile, onboarding) would either nag or break the "no paywall talk
/// during onboarding" rule. Non-blocking by design. The user has
/// already pressed Try this look; an extra modal here would feel
/// paternalistic. Banner observes EntitlementScope and rebuilds
/// automatically when the count changes (e.g. between two retries
/// in the same session).
class _TrialCreditBanner extends StatelessWidget {
  const _TrialCreditBanner();

  @override
  Widget build(BuildContext context) {
    final entitlement = EntitlementScope.of(context);
    if (entitlement.isPro) return const SizedBox.shrink();
    if (entitlement.reason != EntitlementReason.trial) {
      return const SizedBox.shrink();
    }
    final remaining = entitlement.trialGensRemaining;
    // Show only on the 9th and 10th attempts of the 10-gen trial
    // (remaining ∈ {1, 2}). After the 10th gen completes the user
    // hits trialExhausted and is routed to paywall on the 11th
    // attempt.
    if (remaining == null || remaining > 2 || remaining <= 0) {
      return const SizedBox.shrink();
    }

    // Singular vs. plural + the "make it count" tail only on the very
    // last free try. ICU plural in ARB handles both forms (see
    // tryOnFreeTriesLeft in app_en.arb).
    final label = AppLocalizations.of(context)!.tryOnFreeTriesLeft(remaining);

    return Container(
      padding: const EdgeInsets.symmetric(
        horizontal: AppSpace.md,
        vertical: AppSpace.sm,
      ),
      decoration: BoxDecoration(
        color: brand.accentHi,
        borderRadius: BorderRadius.circular(AppRadius.pill),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.18),
            blurRadius: 18,
            offset: const Offset(0, 6),
          ),
        ],
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          const Icon(Icons.auto_awesome_rounded, color: Colors.white, size: 18),
          const SizedBox(width: AppSpace.sm),
          Flexible(
            child: Text(
              label,
              style: AppText.labelStrong().copyWith(
                color: Colors.white,
                fontSize: 13,
              ),
              overflow: TextOverflow.ellipsis,
            ),
          ),
        ],
      ),
    );
  }
}
