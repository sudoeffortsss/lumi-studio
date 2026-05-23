import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';

import '../data/look_bundle_repository.dart';
import '../models/look_bundle.dart';
import '../screens/full_look_screen.dart';
import '../ui/tokens.dart';

/// **Panel Showcase — DevOnly asset generator.**
///
/// Renders the bottom panel of all five App Preview Lumi templates,
/// each wrapped in its own `RepaintBoundary`. The Export action
/// iterates the boundaries, rasterizes each as a separate PNG, writes
/// them to the application documents directory, then pops a single
/// share sheet with all 5 files attached so they can be AirDropped to
/// a Mac.
///
/// **Why one boundary per panel** (replaced the single-image +
/// magenta-marker + slicer.py architecture on 2026-05-19):
///   1. Skia's single-texture cap is 8192 logical px. 5 stacked panels
///      at pixelRatio 3.0 produced ~13 500 px tall output, which the
///      OS truncated mid-second-panel — only the first panel survived
///      the export.
///   2. Forcing the off-screen capture column to a logical 892 px
///      width via `Positioned(left:0, top:10000) > SizedBox(width:892)`
///      collided with Stack/Positioned constraint resolution; the
///      boundary laid out at ~184 logical px instead, producing a
///      554 px wide PNG instead of the intended 2676 px.
///
///   Per-panel boundaries dodge both: each PNG is naturally bounded
///   to one panel's intrinsic height (~1000 logical = 3000 px at 3x,
///   well under the 8192 cap) and renders at the device's natural
///   width × 3 (iPhone 15 Pro Max → 430 × 3 = 1290 px, which matches
///   the iPhone 6.5" App Preview slot at 1284 px almost
///   exactly).
///
/// **Five templates rendered (in fixed order):**
///   1. effortless_flush_v1  ← dimension `lazy_glam`
///   2. luxe_bare_v1         ← dimension `gatekeeping`
///   3. luxe_noir_v1         ← dimension `revenge`
///   4. effortless_petal_v1  ← dimension `anxiety_relief`
///   5. luxe_rouge_v1        ← dimension `high_potential`
///
/// **Pre-launch removal:** wired through `DevOnly` in Profile so
/// release builds tree-shake the entire entry.
class PanelShowcaseEntry extends StatelessWidget {
  final VoidCallback onBeforeNavigate;
  const PanelShowcaseEntry({super.key, required this.onBeforeNavigate});

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: () {
        onBeforeNavigate();
        Navigator.of(context).push(
          MaterialPageRoute(
            builder: (_) => const _PanelShowcaseScreen(),
          ),
        );
      },
      child: Padding(
        padding: const EdgeInsets.symmetric(
          horizontal: AppSpace.md,
          vertical: AppSpace.md,
        ),
        child: Row(
          children: [
            Icon(
              Icons.palette_outlined,
              color: brand.ink.withValues(alpha: 0.8),
              size: 22,
            ),
            const SizedBox(width: AppSpace.md),
            Expanded(
              child: Text(
                'Panel Showcase (dev)',
                style: appText(
                  16,
                  FontWeight.w500,
                  color: brand.ink,
                ),
              ),
            ),
            Icon(
              Icons.chevron_right,
              color: brand.ink.withValues(alpha: 0.5),
              size: 22,
            ),
          ],
        ),
      ),
    );
  }
}

/// The five template IDs the App Preview reel uses. Order is fixed so
/// the visible list matches the order used when verifying.
const List<String> _kPanelTemplateIds = [
  'effortless_flush_v1', // lazy_glam
  'luxe_bare_v1',        // gatekeeping
  'luxe_noir_v1',        // revenge
  'effortless_petal_v1', // anxiety_relief
  'luxe_rouge_v1',       // high_potential
];

/// 3.0 matches iPhone 6.5" device pixel ratio. Each panel at iPhone 15
/// Pro Max width (430 logical) × 3 → 1290 px PNG, ~4 px wider than the
/// 1284 px App Preview slot. Downscale in the video builder is then a
/// trivial single-pixel LANCZOS step, no aliasing concerns.
const double _kCapturePixelRatio = 3.0;

class _PanelShowcaseScreen extends StatefulWidget {
  const _PanelShowcaseScreen();

  @override
  State<_PanelShowcaseScreen> createState() => _PanelShowcaseScreenState();
}

class _PanelShowcaseScreenState extends State<_PanelShowcaseScreen> {
  /// One GlobalKey per template — keyed by template_id so the export
  /// loop knows which file name to write and ordering follows
  /// `_kPanelTemplateIds`.
  late final Map<String, GlobalKey> _boundaryKeys = {
    for (final id in _kPanelTemplateIds) id: GlobalKey(),
  };

  /// The color painted INSIDE each RepaintBoundary, behind the panel.
  /// Mutated mid-export so each panel is captured twice — once over
  /// black, once over white. The pair is used in the video builder to
  /// solve for the panel's true per-pixel alpha:
  ///
  ///   α       = 1 − (white − black) / 255
  ///   Pc·α    = black            (premultiplied panel color)
  ///
  /// We then composite the panel onto each scene's makeup photo with
  /// real transparency, gaussian-blurring the photo region under the
  /// panel (σ=10) to reproduce the BackdropFilter look. Without this
  /// two-pass capture the panel rasterizes as opaque dark — the
  /// BackdropFilter sees only the boundary's empty back-buffer and
  /// the 0.18→0.32 black gradient on top reads as solid black.
  Color _captureBg = Colors.black;

  bool _exporting = false;

  /// Phase the user can see in the AppBar progress indicator. Helpful
  /// because the export takes a few seconds and otherwise looks frozen.
  String? _exportPhase;

  List<String> _lastExportPaths = const [];

  /// Capture all five panels at the current `_captureBg` and write
  /// `{id}_{suffix}.png` files into `outDir`. Returns the paths written.
  Future<List<String>> _captureAll(Directory outDir, String suffix) async {
    final written = <String>[];
    for (final id in _kPanelTemplateIds) {
      final boundary = _boundaryKeys[id]?.currentContext?.findRenderObject()
          as RenderRepaintBoundary?;
      if (boundary == null) {
        // ignore: avoid_print
        print('[PanelShowcase] skip $id ($suffix) — boundary not attached');
        continue;
      }
      final ui.Image img = await boundary.toImage(
        pixelRatio: _kCapturePixelRatio,
      );
      final byteData = await img.toByteData(format: ui.ImageByteFormat.png);
      if (byteData == null) {
        // ignore: avoid_print
        print('[PanelShowcase] skip $id ($suffix) — toByteData returned null');
        continue;
      }
      final Uint8List bytes = byteData.buffer.asUint8List();
      final file = File('${outDir.path}/${id}_$suffix.png');
      await file.writeAsBytes(bytes, flush: true);
      // ignore: avoid_print
      print(
        '[PanelShowcase] $id ($suffix) → ${file.path} '
        '(${bytes.length} bytes, ${img.width}×${img.height})',
      );
      written.add(file.path);
    }
    return written;
  }

  Future<void> _exportAll() async {
    if (_exporting) return;
    setState(() {
      _exporting = true;
      _exportPhase = 'preparing';
    });
    try {
      // One frame for any deferred layout to settle. This assumes the
      // visible preview was scrolled through first so that
      // cached_network_image has decoded every product chip — a
      // single endOfFrame is not enough to force network fetches.
      await WidgetsBinding.instance.endOfFrame;

      final dir = await getApplicationDocumentsDirectory();
      final ts = DateTime.now()
          .toIso8601String()
          .replaceAll(':', '-')
          .replaceAll('.', '-');
      // Per-export subdir so a re-run doesn't overwrite the last one —
      // useful when iterating on visual tweaks.
      final outDir = Directory('${dir.path}/lumi_panels_$ts');
      await outDir.create(recursive: true);

      // ── Pass 1: capture against BLACK background ──
      setState(() {
        _captureBg = Colors.black;
        _exportPhase = 'black 1/2';
      });
      // Two endOfFrame waits: first flushes the setState rebuild that
      // changes the bg color; second lets the BackdropFilter
      // re-sample with the new bg in place.
      await WidgetsBinding.instance.endOfFrame;
      await WidgetsBinding.instance.endOfFrame;
      final blackPaths = await _captureAll(outDir, 'black');

      // ── Pass 2: capture against WHITE background ──
      setState(() {
        _captureBg = Colors.white;
        _exportPhase = 'white 2/2';
      });
      await WidgetsBinding.instance.endOfFrame;
      await WidgetsBinding.instance.endOfFrame;
      final whitePaths = await _captureAll(outDir, 'white');

      // Restore black for normal preview after export completes.
      setState(() {
        _captureBg = Colors.black;
        _exportPhase = null;
      });

      final exported = [...blackPaths, ...whitePaths];
      setState(() => _lastExportPaths = exported);

      if (!mounted || exported.isEmpty) return;
      // Single share sheet with all 10 files attached. iOS hands the
      // whole batch to AirDrop in one transfer; the video builder's
      // slicer reads pairs by name.
      await Share.shareXFiles(
        exported.map((p) => XFile(p)).toList(),
        subject: 'Lumi Panels (${exported.length} files: '
            'black + white pairs)',
      );
    } catch (e, st) {
      // ignore: avoid_print
      print('[PanelShowcase] export FAILED: $e\n$st');
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Export failed: $e')),
        );
      }
    } finally {
      if (mounted) {
        setState(() {
          _exporting = false;
          _exportPhase = null;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final repo = LookBundleScope.of(context);
    final bundles = <LookBundle>[];
    final missing = <String>[];
    for (final id in _kPanelTemplateIds) {
      final b = repo.bundle(id);
      if (b == null) {
        missing.add(id);
      } else {
        bundles.add(b);
      }
    }

    return Scaffold(
      backgroundColor: Colors.black,
      appBar: AppBar(
        backgroundColor: Colors.black,
        foregroundColor: Colors.white,
        title: Text(
          _exportPhase == null
              ? 'Panel Showcase'
              : 'Capturing $_exportPhase…',
        ),
        actions: [
          IconButton(
            tooltip: 'Export 10 PNGs (black + white pairs)',
            onPressed: missing.isNotEmpty || _exporting ? null : _exportAll,
            icon: _exporting
                ? const SizedBox(
                    width: 20,
                    height: 20,
                    child: CircularProgressIndicator(
                      strokeWidth: 2,
                      color: Colors.white,
                    ),
                  )
                : const Icon(Icons.ios_share),
          ),
        ],
      ),
      body: missing.isNotEmpty
          ? _MissingBundlesBanner(missing: missing)
          : _ShowcaseBody(
              boundaryKeys: _boundaryKeys,
              bundles: bundles,
              lastExportPaths: _lastExportPaths,
              captureBg: _captureBg,
            ),
    );
  }
}

/// Visible scroll. Each panel sits in its own RepaintBoundary so the
/// Export action can rasterize them individually — see the comment on
/// `PanelShowcaseEntry` for why we moved away from the single-image
/// approach.
///
/// The `_PanelLabel` row above each boundary lives OUTSIDE the
/// boundary, so the rasterized PNG contains only the panel chrome
/// itself (no dev-screen scaffolding bleeding into the asset).
///
/// We deliberately use `SingleChildScrollView + Column` (NOT
/// `ListView.builder`) so all 5 panels are mounted simultaneously the
/// moment the screen opens. That kicks off image decoding for every
/// product chip at once, which is what we need for a single one-pass
/// export to capture them all loaded.
class _ShowcaseBody extends StatelessWidget {
  final Map<String, GlobalKey> boundaryKeys;
  final List<LookBundle> bundles;
  final List<String> lastExportPaths;

  /// The color painted INSIDE each RepaintBoundary, immediately under
  /// `FullLookPanelContent`. Drives the BackdropFilter's blur input
  /// (since the boundary creates an isolated compositing layer, the
  /// filter samples from the boundary's own back-buffer — putting a
  /// `ColoredBox` first in the stack gives us deterministic control
  /// over what that buffer contains).
  ///
  /// Two-pass export toggles this between Colors.black and
  /// Colors.white so the video-side compositor can solve for the
  /// panel's true alpha. See `_PanelShowcaseScreenState._exportAll`.
  final Color captureBg;

  const _ShowcaseBody({
    required this.boundaryKeys,
    required this.bundles,
    required this.lastExportPaths,
    required this.captureBg,
  });

  @override
  Widget build(BuildContext context) {
    return SingleChildScrollView(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (lastExportPaths.isNotEmpty)
            _ExportStatusBanner(paths: lastExportPaths),
          const _InstructionsBanner(),
          for (final b in bundles) ...[
            _PanelLabel(id: b.id),
            // Boundary contains: (1) ColoredBox painting `captureBg`
            // as the layer's first paint op, then (2)
            // FullLookPanelContent on top. The BackdropFilter inside
            // (1+2) samples (1) for its blur. Label above lives
            // OUTSIDE the boundary so it doesn't bleed into the PNG.
            RepaintBoundary(
              key: boundaryKeys[b.id],
              child: ColoredBox(
                color: captureBg,
                child: FullLookPanelContent(look: b),
              ),
            ),
            const SizedBox(height: 24),
          ],
          const SizedBox(height: 80),
        ],
      ),
    );
  }
}

class _InstructionsBanner extends StatelessWidget {
  const _InstructionsBanner();

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(AppSpace.md),
      color: const Color(0xFF1A1A1A),
      child: Text(
        '1. Scroll through all 5 panels so every product chip image '
        'finishes loading.\n'
        '2. Tap the ⤴ icon top-right — captures each panel TWICE '
        '(once over black, once over white) and pops a share sheet '
        'with 10 PNGs.\n'
        '3. AirDrop / Save to Files. The video builder will solve for '
        'true panel transparency from the pair.',
        style: appText(
          11,
          FontWeight.w400,
          color: Colors.white70,
          height: 1.55,
        ),
      ),
    );
  }
}

class _PanelLabel extends StatelessWidget {
  final String id;
  const _PanelLabel({required this.id});

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(
        AppSpace.md,
        AppSpace.xl,
        AppSpace.md,
        AppSpace.sm,
      ),
      child: Text(
        id.toUpperCase(),
        style: appText(
          11,
          FontWeight.w700,
          color: Colors.white60,
          letterSpacing: 1.6,
        ),
      ),
    );
  }
}

class _ExportStatusBanner extends StatelessWidget {
  final List<String> paths;
  const _ExportStatusBanner({required this.paths});

  @override
  Widget build(BuildContext context) {
    final dir = paths.isEmpty
        ? ''
        : File(paths.first).parent.path;
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(AppSpace.md),
      color: const Color(0xFF1B2A1B),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            '✓ Exported ${paths.length} files to:',
            style: appText(
              12,
              FontWeight.w700,
              color: Colors.white,
              height: 1.4,
            ),
          ),
          const SizedBox(height: 4),
          Text(
            dir,
            style: appText(
              10,
              FontWeight.w400,
              color: Colors.white70,
              height: 1.4,
            ),
          ),
        ],
      ),
    );
  }
}

class _MissingBundlesBanner extends StatelessWidget {
  final List<String> missing;
  const _MissingBundlesBanner({required this.missing});

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.all(AppSpace.lg),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'Missing bundles:',
            style: appText(
              16,
              FontWeight.w700,
              color: Colors.white,
            ),
          ),
          const SizedBox(height: AppSpace.sm),
          for (final id in missing)
            Text(
              '  • $id',
              style: appText(
                14,
                FontWeight.w400,
                color: Colors.white70,
              ),
            ),
          const SizedBox(height: AppSpace.md),
          Text(
            'Check assets/look_bundles.json — the template IDs in '
            '_kPanelTemplateIds must match exactly.',
            style: appText(
              13,
              FontWeight.w400,
              color: Colors.white60,
              height: 1.4,
            ),
          ),
        ],
      ),
    );
  }
}
