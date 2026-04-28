import 'dart:io';
import 'dart:ui';
import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:http/http.dart' as http;
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import '../data/look_bundle_repository.dart';
import '../models/generation_job.dart';
import '../models/look_bundle.dart';
import '../state/generations_store.dart';
import '../state/profile_store.dart';
import '../ui/frosted_icon_button.dart';
import '../ui/glass_chip.dart';
import '../ui/lumi.dart';
import '../ui/tokens.dart';
import 'main_shell.dart';

/// Payoff screen after Result — large after-makeup selfie + amber
/// frosted bottom panel with the look's identity and shoppable
/// products. Hero image binds to the active [GenerationJob]:
///   uploading / generating → shimmering placeholder + progress copy
///   complete                → signed_url from /api/generate
///   failed                  → retry affordance
/// Nothing in this screen owns the job — it's observed from the
/// app-level [GenerationsScope], so the user can pop back to Home
/// while Gemini is still baking and return later to the same state.
///
/// Wires to [LookBundleRepository] via [lookBundleId] — the screen is
/// look-keyed, not archetype-keyed, so γ doubles (one archetype that
/// owns 2 looks) render distinct bottom-panel content depending on
/// which look the user clicked through to. Generation-job pairing
/// still goes by archetype (one job per archetype is the MVP cap),
/// resolved via `look.archetypeId`.
class FullLookScreen extends StatelessWidget {
  /// Which `LookBundle.id` to render. Caller looks this up from the
  /// LookBundleRepository — Home passes the Today's-Edit bundle id;
  /// Result passes `primaryBundleFor(archetypeId).id`; the
  /// generation banner does the same primary lookup.
  final String lookBundleId;

  /// True when this screen is the last beat of the fresh onboarding
  /// flow (splash → name → selfie → quiz → result → full_look). The
  /// "Go to home" CTA then routes to MainShell with the Gallery tab
  /// preselected — the post-quiz "now browse all looks" moment, à la
  /// Intelligentsia. False when reached from history; "Go to home"
  /// just pops back to the existing MainShell.
  final bool fromFreshFlow;
  const FullLookScreen({
    super.key,
    required this.lookBundleId,
    this.fromFreshFlow = false,
  });

  @override
  Widget build(BuildContext context) {
    final look = LookBundleScope.of(context).bundle(lookBundleId);
    if (look == null) {
      // Repository hasn't finished `loadSeed()` yet (very brief boot
      // race) or the id is unknown — return a neutral scaffold rather
      // than crashing. In practice main.dart holds on a boot splash
      // until the seed resolves, so this branch is essentially the
      // "unknown id" case (e.g. a stale deep link).
      return const Scaffold(body: SizedBox.expand());
    }
    return Scaffold(
      body: _FullLookLayout(
        look: look,
        fromFreshFlow: fromFreshFlow,
      ),
    );
  }
}

class _FullLookLayout extends StatefulWidget {
  final LookBundle look;
  final bool fromFreshFlow;
  const _FullLookLayout({
    required this.look,
    required this.fromFreshFlow,
  });

  @override
  State<_FullLookLayout> createState() => _FullLookLayoutState();
}

class _FullLookLayoutState extends State<_FullLookLayout> {
  // Two-snap panel:
  //   - Lower (rest) = palette names visible.
  //   - Upper (expanded) = panel top lands just below Lumi's
  //     stardust orbit (Lumi outer box is 200pt at top: 32, so its
  //     bottom is y≈232; panel top ≈ y=248 leaves a small breathing
  //     gap before Lumi). On iPhone 17 Pro that's ~604/852 ≈ 0.71.
  // No intermediate stops — release always snaps to one end so the
  // panel never parks mid-air. min == init so the lower snap *is*
  // the resting position.
  static const double _minSize = 0.26;
  static const double _initSize = 0.26;
  static const double _maxSize = 0.77;

  /// True while the user is comparing — swaps the AI-generated photo
  /// for the original selfie so the user can see the difference.
  bool _peeking = false;

  /// Cached signed URL for the user's original selfie, fetched once
  /// per session from `user_uploads/<storage_path>`. Null while the
  /// path is unknown or the fetch is in flight; on failure we leave
  /// it null and `_BeforePhoto` shows a neutral fallback rather than
  /// the wrong photo.
  String? _beforeUrl;

  /// The storage path we last kicked off a sign for, so didChange-
  /// Dependencies can dedupe — without this every InheritedNotifier
  /// rebuild would re-sign even when nothing changed.
  String? _signedForPath;

  final DraggableScrollableController _dragController =
      DraggableScrollableController();

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // Resolve the user's selfie path: prefer the in-flight job's
    // storagePath (most recent upload), fall back to the persistent
    // onboarding selfie path on the profile (history / no live job).
    final job = GenerationsScope.of(context).current;
    final lookArchetypeId = widget.look.archetypeId;
    final isThisArchetype = job != null &&
        lookArchetypeId != null &&
        job.archetypeId == lookArchetypeId;
    final selfiePath = (isThisArchetype ? job.storagePath : null) ??
        ProfileScope.of(context).profile.onboardingSelfiePath;

    if (selfiePath == null || selfiePath.isEmpty) return;
    if (selfiePath == _signedForPath) return;
    _signedForPath = selfiePath;
    _fetchBeforeUrl(selfiePath);
  }

  Future<void> _fetchBeforeUrl(String path) async {
    try {
      final url = await Supabase.instance.client.storage
          .from('user_uploads')
          .createSignedUrl(path, 3600);
      if (!mounted || _signedForPath != path) return;
      setState(() => _beforeUrl = url);
    } catch (e) {
      debugPrint('Before signed-url failed for $path: $e');
      // Leave _beforeUrl null; _BeforePhoto renders a neutral placeholder.
    }
  }

  @override
  void dispose() {
    _dragController.dispose();
    super.dispose();
  }

  void _togglePeeking() {
    setState(() => _peeking = !_peeking);
  }

  Future<void> _toggleFavorite() async {
    final store = GenerationsScope.of(context);
    try {
      await store.toggleFavorite();
    } catch (_) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Save failed — try again.')),
      );
    }
  }

  /// Download the after-makeup signed URL to a temp file and hand it
  /// to the iOS / Android system share sheet. The user picks Messages
  /// / Photos / IG / Air-drop / etc. — we don't reinvent that UI.
  /// Files in the OS temp dir are auto-cleaned by the system; no need
  /// to delete them ourselves.
  Future<void> _share(String url, String lookTitle) async {
    final messenger = ScaffoldMessenger.of(context);
    try {
      final response = await http.get(Uri.parse(url));
      if (response.statusCode != 200) {
        throw Exception('http ${response.statusCode}');
      }
      final dir = await getTemporaryDirectory();
      final file = File(
        '${dir.path}/lumi_${DateTime.now().millisecondsSinceEpoch}.jpg',
      );
      await file.writeAsBytes(response.bodyBytes);
      await Share.shareXFiles(
        [XFile(file.path)],
        text: 'My Lumi Studio look · $lookTitle',
      );
    } catch (e) {
      debugPrint('share failed: $e');
      if (!mounted) return;
      messenger.showSnackBar(
        const SnackBar(content: Text('Share failed — try again.')),
      );
    }
  }

  /// "Go to home" routing diverges by flow:
  ///   - Fresh onboarding (quiz just finished) → MainShell isn't yet
  ///     in the nav stack. pushAndRemoveUntil into MainShell with
  ///     Gallery preselected — first impression after the wow moment.
  ///   - History flow → MainShell is already at the bottom of the
  ///     stack. popUntil-first lands cleanly back on Today.
  void _goHome() {
    if (widget.fromFreshFlow) {
      Navigator.of(context).pushAndRemoveUntil(
        MaterialPageRoute(
          builder: (_) => const MainShell(initialTab: 1),
        ),
        (_) => false,
      );
    } else {
      Navigator.of(context).popUntil((r) => r.isFirst);
    }
  }

  @override
  Widget build(BuildContext context) {
    // Subscribe through ArchetypeScope-style InheritedNotifier so this
    // rebuilds whenever GenerationsStore.notifyListeners fires.
    final store = GenerationsScope.of(context);
    final job = store.current;
    // Generation jobs are still archetype-keyed (one in-flight job
    // per archetype). The look may be unbound (`archetypeId == null`
    // for future floating wildcard looks), in which case the live
    // job never matches and the static asset fallback kicks in.
    final lookArchetypeId = widget.look.archetypeId;
    final isThisArchetype = job != null &&
        lookArchetypeId != null &&
        job.archetypeId == lookArchetypeId;

    return Stack(
      fit: StackFit.expand,
      children: [
        // Full-bleed photo. Instant swap on peek — cross-fade reads
        // as a hesitant comparison and a momentary darkening; users
        // want the click-comparison feel of "BEFORE / AFTER" tabs.
        Positioned.fill(
          child: _peeking
              ? _BeforePhoto(signedUrl: _beforeUrl)
              : _HeroPhoto(
                  job: isThisArchetype ? job : null,
                  fallbackAsset: widget.look.imageAsset,
                ),
        ),

        // BEFORE label badge — always present in the Stack tree
        // (Opacity flips with the peek toggle). Keeping it always
        // present means the Stack's children list keeps a constant
        // length, so element reconciliation matches Lumi by index
        // and her StatefulWidget's animation controllers don't get
        // disposed/recreated on every Compare press.
        Positioned(
          top: 80,
          left: 0,
          right: 0,
          child: IgnorePointer(
            child: Opacity(
              opacity: _peeking ? 1.0 : 0.0,
              child: const Center(child: _BeforeBadge()),
            ),
          ),
        ),

        // Warm-to-dark vignette so the panel's rounded corners blend
        // into the photo without a hard seam.
        const Positioned.fill(
          child: IgnorePointer(
            child: DecoratedBox(
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  stops: [0.0, 0.55, 1.0],
                  colors: [
                    Color(0x00000000),
                    Color(0x14000000),
                    Color(0x33000000),
                  ],
                ),
              ),
            ),
          ),
        ),

        // Lumi as the hero co-observer. Body cropped past the right
        // edge so she leans into the screen rather than just
        // decorating a corner. Eyes bias down-left toward the
        // user's face. No reactive gesture for now — peek is silent
        // on Lumi's end.
        const Positioned(
          top: 32,
          right: -60,
          child: IgnorePointer(
            child: Lumi(
              size: 200,
              mascotSize: 162,
              gazeBias: Alignment(-0.7, 0.35),
            ),
          ),
        ),

        // Bottom sheet — slides up over the lower portion of the
        // photo. Save / Share / Compare live inside its top handle
        // row.
        _BottomPanel(
          look: widget.look,
          controller: _dragController,
          minSize: _minSize,
          initSize: _initSize,
          maxSize: _maxSize,
          onTogglePeek: _togglePeeking,
          onGoHome: _goHome,
          // Save / Share need a complete generation job that matches
          // this look's archetype. If we're showing the bundled
          // template fallback (no live job), nothing personalised
          // exists to save or share — chips render disabled.
          activeJob: (isThisArchetype && job.isComplete) ? job : null,
          onToggleFavorite: _toggleFavorite,
          onShare: () {
            final j = (isThisArchetype && job.isComplete) ? job : null;
            final url = j?.signedUrl;
            if (url == null) return;
            _share(url, widget.look.title);
          },
        ),

        // Floating back button — top-left, always above the sheet.
        SafeArea(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(
                AppSpace.lg, AppSpace.sm, AppSpace.lg, 0),
            child: Align(
              alignment: Alignment.topLeft,
              child: FrostedIconButton(
                icon: Icons.arrow_back_rounded,
                onTap: () => Navigator.of(context).maybePop(),
              ),
            ),
          ),
        ),
      ],
    );
  }
}

/// "Before" photo — the user's actual selfie. The signed URL is
/// resolved by [_FullLookLayoutState.didChangeDependencies] and passed
/// in. If the URL hasn't resolved yet (fetch in flight, or no path on
/// the profile), we render a neutral cream backdrop rather than the
/// old hero_selfie.jpg mock — better an empty placeholder than the
/// wrong face when the user taps Compare.
class _BeforePhoto extends StatelessWidget {
  final String? signedUrl;
  const _BeforePhoto({this.signedUrl});

  @override
  Widget build(BuildContext context) {
    final url = signedUrl;
    if (url == null) {
      return const SizedBox.expand(
        child: ColoredBox(color: Color(0xFFEFE9E0)),
      );
    }
    return SizedBox.expand(
      child: Image.network(
        url,
        fit: BoxFit.cover,
        alignment: const Alignment(0, -0.4),
        loadingBuilder: (_, child, progress) => progress == null
            ? child
            : const ColoredBox(color: Color(0xFFEFE9E0)),
        errorBuilder: (_, _, _) =>
            const ColoredBox(color: Color(0xFFEFE9E0)),
      ),
    );
  }
}

/// Floating "BEFORE" pill shown over the photo while peeking.
/// Cream pill with brand.accent text — quiet, editorial, doesn't
/// compete with the photo.
class _BeforeBadge extends StatelessWidget {
  const _BeforeBadge();

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(
          horizontal: AppSpace.md, vertical: AppSpace.xs),
      decoration: BoxDecoration(
        color: Colors.white.withValues(alpha: 0.92),
        borderRadius: BorderRadius.circular(AppRadius.pill),
        boxShadow: const [AppShadow.soft],
      ),
      child: Text(
        'BEFORE',
        style: AppText.eyebrow().copyWith(letterSpacing: 3.0),
      ),
    );
  }
}

class _HeroPhoto extends StatelessWidget {
  final GenerationJob? job;

  /// Path to the V1 pre-rendered template image bundled in the IPA
  /// (`assets/looks/<id>.png`). Used:
  ///   - When there's no live job (history view, Today's-Edit
  ///     tap-through with no generation in flight).
  ///   - When the live job has failed — better to show the canonical
  ///     model render than an error scrim.
  ///   - As the loading-builder fallback for the network image so the
  ///     viewer sees the look immediately while the personalised
  ///     signed_url version downloads.
  final String fallbackAsset;
  const _HeroPhoto({this.job, required this.fallbackAsset});

  Widget _assetImage() => Image.asset(
        fallbackAsset,
        fit: BoxFit.cover,
        alignment: const Alignment(0, -0.75),
      );

  @override
  Widget build(BuildContext context) {
    // SizedBox.expand wraps every variant — AnimatedSwitcher's
    // internal loose-fit Stack would otherwise let the Image / shimmer
    // shrink to intrinsic size and letterbox the screen.
    final Widget content;
    if (job == null) {
      // No job → V1 pre-rendered template image. Same render the
      // user saw on Home / Today's Edit, so they don't lose context
      // jumping into FullLook from history or non-personalised flows.
      content = _assetImage();
    } else if (job!.isComplete && job!.signedUrl != null) {
      content = Image.network(
        job!.signedUrl!,
        fit: BoxFit.cover,
        alignment: const Alignment(0, -0.75),
        // While the personalised image streams in, show the static
        // template render rather than a shimmer. Visually-consistent
        // hand-off — the photo stays present, just gets sharper /
        // becomes the user's own face.
        loadingBuilder: (context, child, progress) =>
            progress == null ? child : _assetImage(),
        // Network failure — fall back to the bundled asset rather
        // than a broken-image icon.
        errorBuilder: (_, _, _) => _assetImage(),
      );
    } else if (job!.isFailed) {
      // Generation failed (Gemini error, network drop). MVP behaviour
      // per docs/TODO.md item 4a: show the V1 template image instead
      // of a hard error scrim — user still gets a visible look. P1
      // will layer a quiet retry affordance on top.
      content = _assetImage();
    } else {
      // uploading / generating — actively in progress, the only state
      // where the shimmer earns its keep (signals work-in-flight).
      final msg = job!.status == GenerationStatus.uploading
          ? 'Uploading your selfie…'
          : 'Looking like this on you takes a sec…';
      content = _ShimmerPlaceholder(message: msg);
    }
    return SizedBox.expand(child: content);
  }
}

/// Soft amber shimmer while Gemini is baking. Matches the Apricot Glow
/// brand; avoids the hard edges a plain CircularProgressIndicator would
/// introduce on this otherwise photographic screen.
class _ShimmerPlaceholder extends StatelessWidget {
  final String message;
  final _PlaceholderTone tone;
  const _ShimmerPlaceholder({
    required this.message,
    this.tone = _PlaceholderTone.neutral,
  });

  @override
  Widget build(BuildContext context) {
    final isError = tone == _PlaceholderTone.error;
    return DecoratedBox(
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [
            brand.bg1,
            brand.bg2,
          ],
        ),
      ),
      child: Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (!isError)
              SizedBox(
                width: 44,
                height: 44,
                child: CircularProgressIndicator(
                  strokeWidth: 2.5,
                  valueColor: AlwaysStoppedAnimation<Color>(brand.accent),
                ),
              )
            else
              Icon(Icons.error_outline_rounded,
                  color: brand.accent, size: 44),
            const SizedBox(height: AppSpace.md),
            Text(
              message,
              style: AppText.bodySoft().copyWith(
                color: brand.ink,
                fontSize: 15,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

enum _PlaceholderTone { neutral, error }

/// Light catching the panel's top arc, built as three physically-
/// stacked passes so the highlight melts into the frosted body instead
/// of reading as a hairline painted on top:
///   1. Subsurface scatter — wide, heavily blurred, faint. The ambient
///      bleed a few pixels below the edge.
///   2. Refraction glow — medium-width, softly blurred. Carries the
///      visible brightness, so the layer above doesn't have to shout.
///   3. Specular core — thin and half-pixel blurred, peak ~0.55 alpha.
///      A hint of edge sharpness, never a solid white line.
/// All three trace the same path at y=0 so the upper half clips away
/// with the panel's rounded corners — light reads as spilling *into*
/// the material rather than drawn *onto* it. Peak sits near the top-
/// left corner where the surface normal aligns most directly with an
/// upper-left key light; endpoints fade to 0 so the highlight
/// dissolves into the panel body.
class _PanelTopEdgePainter extends CustomPainter {
  final double radius;
  const _PanelTopEdgePainter({required this.radius});

  @override
  void paint(Canvas canvas, Size size) {
    final path = Path()
      ..moveTo(0, radius)
      ..arcToPoint(
        Offset(radius, 0),
        radius: Radius.circular(radius),
        clockwise: true,
      )
      ..lineTo(size.width - radius, 0)
      ..arcToPoint(
        Offset(size.width, radius),
        radius: Radius.circular(radius),
        clockwise: true,
      );

    final gradientRect = Rect.fromLTWH(0, 0, size.width, radius);

    final scatter = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 9
      ..strokeCap = StrokeCap.butt
      ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 6)
      ..shader = LinearGradient(
        begin: Alignment.topLeft,
        end: Alignment.topRight,
        stops: const [0.0, 0.10, 0.50, 0.90, 1.0],
        colors: [
          Colors.white.withValues(alpha: 0.00),
          Colors.white.withValues(alpha: 0.22),
          Colors.white.withValues(alpha: 0.22),
          Colors.white.withValues(alpha: 0.22),
          Colors.white.withValues(alpha: 0.00),
        ],
      ).createShader(gradientRect);
    canvas.drawPath(path, scatter);

    final glow = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 3
      ..strokeCap = StrokeCap.butt
      ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 1.8)
      ..shader = LinearGradient(
        begin: Alignment.topLeft,
        end: Alignment.topRight,
        stops: const [0.0, 0.08, 0.50, 0.92, 1.0],
        colors: [
          Colors.white.withValues(alpha: 0.00),
          Colors.white.withValues(alpha: 0.55),
          Colors.white.withValues(alpha: 0.55),
          Colors.white.withValues(alpha: 0.55),
          Colors.white.withValues(alpha: 0.00),
        ],
      ).createShader(gradientRect);
    canvas.drawPath(path, glow);

    final specular = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1
      ..strokeCap = StrokeCap.butt
      ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 0.4)
      ..shader = LinearGradient(
        begin: Alignment.topLeft,
        end: Alignment.topRight,
        stops: const [0.0, 0.06, 0.50, 0.94, 1.0],
        colors: [
          Colors.white.withValues(alpha: 0.00),
          Colors.white.withValues(alpha: 0.98),
          Colors.white.withValues(alpha: 0.98),
          Colors.white.withValues(alpha: 0.98),
          Colors.white.withValues(alpha: 0.00),
        ],
      ).createShader(gradientRect);
    canvas.drawPath(path, specular);
  }

  @override
  bool shouldRepaint(_PanelTopEdgePainter oldDelegate) =>
      oldDelegate.radius != radius;
}

/// White-outline pill — "Go to home →" — quiet on the dark panel
/// without the amber heft of [PillButton] (which would over-compete
/// with the photo above) or the action-on-look semantics of
/// [GlassChip] (which would mis-read as a third Save/Share twin).
class _GoHomePill extends StatelessWidget {
  final VoidCallback onTap;
  const _GoHomePill({required this.onTap});

  static const double _height = 40;

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      behavior: HitTestBehavior.opaque,
      child: Container(
        height: _height,
        padding: const EdgeInsets.symmetric(horizontal: AppSpace.xl),
        decoration: BoxDecoration(
          color: Colors.white.withValues(alpha: 0.06),
          borderRadius: BorderRadius.circular(AppRadius.pill),
          border: Border.all(
            color: Colors.white.withValues(alpha: 0.55),
            width: 0.8,
          ),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              'Go to home',
              style: GoogleFonts.urbanist(
                fontSize: 14,
                fontWeight: FontWeight.w600,
                letterSpacing: 0.6,
                color: Colors.white.withValues(alpha: 0.92),
              ),
            ),
            const SizedBox(width: AppSpace.xs),
            Icon(
              Icons.arrow_forward_rounded,
              color: Colors.white.withValues(alpha: 0.92),
              size: 16,
            ),
          ],
        ),
      ),
    );
  }
}

/// Frosted bottom sheet. Free drag (no snap), clamped to a tight range
/// so the photo above is never fully covered and the palette row is
/// always at least partially visible. Save / Share / Compare live in
/// the top handle row — pinning them to panel-bottom ate vertical
/// real estate and read as "stuck" UI; sliding up with the panel
/// keeps them accessible without dominating the layout.
class _BottomPanel extends StatelessWidget {
  final LookBundle look;
  final DraggableScrollableController controller;
  final double minSize;
  final double initSize;
  final double maxSize;
  final VoidCallback onTogglePeek;
  final VoidCallback onGoHome;
  /// Non-null only when there is a personalised, completed generation
  /// matching this look's archetype. Drives Save chip's filled/outline
  /// state and enables Share. Null → chips visually disabled.
  final GenerationJob? activeJob;
  final VoidCallback onToggleFavorite;
  final VoidCallback onShare;
  const _BottomPanel({
    required this.look,
    required this.controller,
    required this.minSize,
    required this.initSize,
    required this.maxSize,
    required this.onTogglePeek,
    required this.onGoHome,
    required this.activeJob,
    required this.onToggleFavorite,
    required this.onShare,
  });

  @override
  Widget build(BuildContext context) {
    return DraggableScrollableSheet(
      controller: controller,
      initialChildSize: initSize,
      // Hard clamp at the visual range — no slack. Earlier we kept a
      // 5% overshoot zone for a rubber-band feel, but the spring-back
      // animateTo dispatched a ScrollEndNotification that the
      // listener caught synchronously and re-fired animateTo from,
      // an infinite recursion that crashed the app with a stack
      // overflow after a few drags. Stability > bounce.
      minChildSize: minSize,
      maxChildSize: maxSize,
      // Two-snap behaviour: release always lands on minSize or
      // maxSize. With no intermediate snapSizes the user can't park
      // the panel mid-air. snapAnimationDuration controls the
      // glide; matches the 280ms feel of the rest of the app.
      snap: true,
      snapAnimationDuration: const Duration(milliseconds: 280),
      builder: (context, scrollController) {
        final safeBottom = MediaQuery.of(context).padding.bottom;
        return ClipRRect(
          borderRadius: const BorderRadius.vertical(top: Radius.circular(28)),
          child: BackdropFilter(
            filter: ImageFilter.blur(sigmaX: 10, sigmaY: 10),
            child: CustomPaint(
              foregroundPainter: const _PanelTopEdgePainter(radius: 28),
              child: DecoratedBox(
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.topCenter,
                    end: Alignment.bottomCenter,
                    colors: [
                      Colors.black.withValues(alpha: 0.18),
                      Colors.black.withValues(alpha: 0.32),
                    ],
                  ),
                ),
                child: Column(
                  children: [
                    _PanelHeader(
                      controller: controller,
                      minSize: minSize,
                      maxSize: maxSize,
                      onTogglePeek: onTogglePeek,
                      activeJob: activeJob,
                      onToggleFavorite: onToggleFavorite,
                      onShare: onShare,
                    ),
                    Expanded(
                      // ClampingScrollPhysics: no bounce on the inner
                      // list. Panel itself snaps between two ends —
                      // never parks in between, never overshoots.
                      child: ListView(
                        controller: scrollController,
                        physics: const ClampingScrollPhysics(),
                        padding: EdgeInsets.fromLTRB(
                          AppSpace.lg,
                          AppSpace.xs,
                          AppSpace.lg,
                          safeBottom + AppSpace.xl,
                        ),
                        children: [
                          _PaletteSection(palette: look.palette),
                          const SizedBox(height: AppSpace.xl),
                          _FocusSection(focus: look.focus),
                          const SizedBox(height: AppSpace.xl),
                          _ShopSection(picks: look.picks),
                          const SizedBox(height: AppSpace.xxl),
                          // "Go to home" closing CTA — narrative end
                          // of the panel (palette → focus → products
                          // → home). Inline at the bottom of the
                          // scroll content per the brief: not a
                          // sticky footer (would visually fork the
                          // panel material), but a quiet capstone the
                          // user reaches by expanding + scrolling.
                          Center(
                            child: _GoHomePill(onTap: onGoHome),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}

/// Top row of the panel. Layout:
///
///   [phantom-balanced spacer] [drag pill grip] [Compare] [Save] [Share]
///
/// The phantom matches the action-chips group width so the grip stays
/// truly screen-centered instead of drifting left. Vertical drag on
/// the whole row resizes the panel.
class _PanelHeader extends StatelessWidget {
  final DraggableScrollableController controller;
  final double minSize;
  final double maxSize;
  final VoidCallback onTogglePeek;
  final GenerationJob? activeJob;
  final VoidCallback onToggleFavorite;
  final VoidCallback onShare;
  const _PanelHeader({
    required this.controller,
    required this.minSize,
    required this.maxSize,
    required this.onTogglePeek,
    required this.activeJob,
    required this.onToggleFavorite,
    required this.onShare,
  });

  // Right group: 3 chips × 36 + 2 gaps × xs(8) = 124pt. The phantom
  // on the left matches so the grip lands at true center.
  static const double _chipSize = 36;
  static const double _rightGroupWidth = _chipSize * 3 + AppSpace.xs * 2;

  void _onDragUpdate(BuildContext context, double dy) {
    if (!controller.isAttached) return;
    final screenH = MediaQuery.of(context).size.height;
    if (screenH <= 0) return;
    final next = (controller.size - dy / screenH).clamp(minSize, maxSize);
    controller.jumpTo(next);
  }

  /// Drag-end snap: pick the closer of [minSize] or [maxSize] and
  /// animate there. Velocity wins over midpoint when the user
  /// flings — flick up always opens, flick down always closes,
  /// regardless of where the panel currently sits.
  void _onDragEnd(double velocityY) {
    if (!controller.isAttached) return;
    const flingThreshold = 320.0;
    final current = controller.size;
    final mid = (minSize + maxSize) / 2;
    final double target;
    if (velocityY < -flingThreshold) {
      target = maxSize;
    } else if (velocityY > flingThreshold) {
      target = minSize;
    } else {
      target = current >= mid ? maxSize : minSize;
    }
    if ((current - target).abs() < 0.001) return;
    controller.animateTo(
      target,
      duration: const Duration(milliseconds: 280),
      curve: Curves.easeOutCubic,
    );
  }

  /// Tap on the handle row toggles between the two snap positions.
  void _onTap() {
    if (!controller.isAttached) return;
    final current = controller.size;
    final mid = (minSize + maxSize) / 2;
    final target = current < mid ? maxSize : minSize;
    controller.animateTo(
      target,
      duration: const Duration(milliseconds: 280),
      curve: Curves.easeOutCubic,
    );
  }

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: _onTap,
      onVerticalDragUpdate: (details) =>
          _onDragUpdate(context, details.delta.dy),
      onVerticalDragEnd: (details) =>
          _onDragEnd(details.velocity.pixelsPerSecond.dy),
      onVerticalDragCancel: () => _onDragEnd(0),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: AppSpace.md),
        child: SizedBox(
          height: 56,
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.center,
            children: [
              // Phantom — keeps the grip centered against the right
              // chip group's intrinsic width.
              const SizedBox(width: _rightGroupWidth),
              Expanded(
                child: Center(
                  child: Container(
                    width: 44,
                    height: 4,
                    decoration: BoxDecoration(
                      color: Colors.white.withValues(alpha: 0.55),
                      borderRadius: BorderRadius.circular(99),
                    ),
                  ),
                ),
              ),
              // Right action group.
              SizedBox(
                width: _rightGroupWidth,
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.end,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    GlassChip(
                      icon: Icons.compare_rounded,
                      size: _chipSize,
                      iconSize: 18,
                      onTap: onTogglePeek,
                    ),
                    const SizedBox(width: AppSpace.xs),
                    GlassChip(
                      icon: (activeJob?.isFavorite ?? false)
                          ? Icons.bookmark_rounded
                          : Icons.bookmark_border_rounded,
                      size: _chipSize,
                      iconSize: 18,
                      enabled: activeJob != null,
                      onTap: onToggleFavorite,
                    ),
                    const SizedBox(width: AppSpace.xs),
                    GlassChip(
                      icon: Icons.ios_share_rounded,
                      size: _chipSize,
                      iconSize: 18,
                      enabled: activeJob != null,
                      onTap: onShare,
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}



class _SectionLabel extends StatelessWidget {
  final String text;
  const _SectionLabel(this.text);

  @override
  Widget build(BuildContext context) {
    return Text(
      text.toUpperCase(),
      style: GoogleFonts.urbanist(
        fontSize: 11,
        fontWeight: FontWeight.w600,
        letterSpacing: 2.0,
        color: Colors.white.withValues(alpha: 0.68),
      ),
    );
  }
}

/// §1 — Signature Palette: a row of color circles distilled from the
/// generated look. The "configuration formula" that carries value even
/// without buying any product. Sourced from `LookBundle.palette` —
/// any number of swatches; layout uses `spaceBetween` so 3 / 4 / 5
/// swatches all distribute cleanly.
class _PaletteSection extends StatelessWidget {
  final List<PaletteSwatch> palette;
  const _PaletteSection({required this.palette});

  @override
  Widget build(BuildContext context) {
    if (palette.isEmpty) return const SizedBox.shrink();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const _SectionLabel('Signature Palette'),
        const SizedBox(height: AppSpace.md),
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            for (final s in palette) _Swatch(color: s.color, name: s.name),
          ],
        ),
      ],
    );
  }
}

class _Swatch extends StatelessWidget {
  final Color color;
  final String name;
  const _Swatch({required this.color, required this.name});

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: 72,
      child: Column(
        children: [
          Container(
            width: 64,
            height: 64,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              color: color,
              border: Border.all(
                color: Colors.white.withValues(alpha: 0.55),
                width: 1,
              ),
              boxShadow: [
                BoxShadow(
                  color: Colors.black.withValues(alpha: 0.22),
                  blurRadius: 10,
                  offset: const Offset(0, 4),
                ),
              ],
            ),
          ),
          const SizedBox(height: AppSpace.xs),
          Text(
            name,
            textAlign: TextAlign.center,
            style: GoogleFonts.urbanist(
              fontSize: 10.5,
              fontWeight: FontWeight.w500,
              height: 1.2,
              color: Colors.white.withValues(alpha: 0.88),
            ),
          ),
        ],
      ),
    );
  }
}

/// §2 — Makeup Focus: the decisions that define this look. Icon +
/// keyword pair, no sentences. Sourced from `LookBundle.focus` —
/// canonically 4 rows (Lips / Eyes / Cheeks / Brows) but tolerant of
/// any count.
class _FocusSection extends StatelessWidget {
  final List<FocusRow> focus;
  const _FocusSection({required this.focus});

  @override
  Widget build(BuildContext context) {
    if (focus.isEmpty) return const SizedBox.shrink();
    final rows = <Widget>[];
    for (var i = 0; i < focus.length; i++) {
      final row = focus[i];
      if (i > 0) rows.add(const SizedBox(height: AppSpace.sm));
      rows.add(_FocusRow(
        icon: row.icon,
        label: row.label,
        detail: row.detail,
      ));
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const _SectionLabel('Makeup Focus'),
        const SizedBox(height: AppSpace.md),
        ...rows,
      ],
    );
  }
}

class _FocusRow extends StatelessWidget {
  final IconData icon;
  final String label;
  final String detail;
  const _FocusRow({
    required this.icon,
    required this.label,
    required this.detail,
  });

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        Container(
          width: 36,
          height: 36,
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            color: Colors.white.withValues(alpha: 0.16),
            border: Border.all(
              color: Colors.white.withValues(alpha: 0.32),
              width: 0.6,
            ),
          ),
          alignment: Alignment.center,
          child: Icon(icon, color: Colors.white, size: 18),
        ),
        const SizedBox(width: AppSpace.md),
        Expanded(
          child: RichText(
            text: TextSpan(
              style: GoogleFonts.urbanist(
                fontSize: 15,
                color: Colors.white,
                height: 1.3,
              ),
              children: [
                TextSpan(
                  text: '$label  ',
                  style: GoogleFonts.urbanist(
                    fontSize: 13,
                    fontWeight: FontWeight.w500,
                    letterSpacing: 1.4,
                    color: Colors.white.withValues(alpha: 0.62),
                  ),
                ),
                TextSpan(
                  text: detail,
                  style: GoogleFonts.urbanist(
                    fontSize: 15,
                    fontWeight: FontWeight.w600,
                    color: Colors.white,
                  ),
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }
}

/// §3 — Shop the Vibe: product picks from `LookBundle.picks`. Cards
/// are equal-width and laid out left-to-right with [AppSpace.sm]
/// gaps; for 4 picks (the canonical case — one per focus slot) the
/// row will be tight at narrow widths but the AspectRatio keeps each
/// card square so the layout stays consistent across screen sizes.
class _ShopSection extends StatelessWidget {
  final List<ProductPick> picks;
  const _ShopSection({required this.picks});

  @override
  Widget build(BuildContext context) {
    if (picks.isEmpty) return const SizedBox.shrink();
    final cards = <Widget>[];
    for (var i = 0; i < picks.length; i++) {
      final p = picks[i];
      if (i > 0) cards.add(const SizedBox(width: AppSpace.sm));
      cards.add(Expanded(
        child: _ProductCard(
          brand: p.brand,
          name: p.name,
          accent: p.accent,
        ),
      ));
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const _SectionLabel('Shop the Vibe'),
        const SizedBox(height: AppSpace.md),
        Row(children: cards),
      ],
    );
  }
}

class _ProductCard extends StatelessWidget {
  final String brand;
  final String name;
  final Color accent;
  const _ProductCard({
    required this.brand,
    required this.name,
    required this.accent,
  });

  @override
  Widget build(BuildContext context) {
    return AspectRatio(
      aspectRatio: 1,
      child: Container(
        padding: const EdgeInsets.all(AppSpace.sm),
        decoration: BoxDecoration(
          color: Colors.white.withValues(alpha: 0.14),
          borderRadius: BorderRadius.circular(AppRadius.sm),
          border: Border.all(
            color: Colors.white.withValues(alpha: 0.22),
            width: 0.5,
          ),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Align(
              alignment: Alignment.topRight,
              child: Container(
                width: 30,
                height: 30,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: accent,
                  border: Border.all(
                    color: Colors.white.withValues(alpha: 0.50),
                    width: 0.8,
                  ),
                ),
              ),
            ),
            Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  brand,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: GoogleFonts.urbanist(
                    fontSize: 9.5,
                    fontWeight: FontWeight.w600,
                    letterSpacing: 1.4,
                    color: Colors.white.withValues(alpha: 0.68),
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  name,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: GoogleFonts.urbanist(
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
                    height: 1.15,
                    color: Colors.white,
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

