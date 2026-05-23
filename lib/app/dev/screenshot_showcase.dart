import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:path_provider/path_provider.dart';

import '../ui/tokens.dart';

/// **Screenshot Showcase — DevOnly App Store screenshot generator.**
///
/// Wraps real-app screenshots (captured on the iPhone 16 Pro Max
/// simulator at the native 1320×2868) into App Store Connect
/// marketing frames: a flat light background, a caption on top, and
/// the screenshot seated in a titanium device bezel. Each slot is
/// composed at the iPhone 16 Pro Max native 1320×2868 and exported
/// in-app to a PNG that uploads straight to ASC — no external
/// compositing step.
///
/// **Bilingual.** Lumi ships an English and a Spanish (es-MX) App
/// Store listing. Each is a separate ASC localization with its own
/// screenshot set. This tool holds both: an EN / ES toggle picks the
/// language, which selects the bundled screenshot folder
/// (`assets/dev_screenshots/<lang>/`) and the caption set in `_kSlots`.
///
/// **Workflow:**
///   1. Run on the iPhone 16 Pro Max simulator.
///   2. App → Profile → Settings (gear) → "Screenshot Showcase".
///   3. Pick the language with the EN / ES toggle (top-right).
///   4. Tap a slot → tap "Export PNG". The composition is rasterised
///      via `RepaintBoundary.toImage` at 1320×2868 and written to the
///      app's `Documents/showcase_exports/` folder — the filename
///      carries the language code (e.g. `showcase_es_1_before_after`).
///   5. A ready `open "…"` command is copied to the clipboard — paste
///      it in Terminal to reveal the folder, then drag the PNGs out.
///   6. Upload the `en` set to the ASC English localization, the `es`
///      set to the es-MX localization.
///
/// **Why an in-app button, not `Cmd+S`:** a simulator screenshot
/// always burns in the OS-composited Dynamic Island pill, right over
/// the marketing caption. `RepaintBoundary.toImage` rasterises only
/// the Flutter layer tree, so the export is free of it. (The Dynamic
/// Island *inside* each bundled screenshot is kept on purpose — it
/// reads as a real phone seen through the device frame.)
///
/// **Source screenshots** live in `assets/dev_screenshots/en/` and
/// `assets/dev_screenshots/es/`. To swap one, drop a new 1320×2868 PNG
/// over the existing file and full-rebuild.
///
/// **Pre-launch:** wired through `DevOnly` in Profile, so release
/// builds tree-shake the entry, this file, and the bundled
/// screenshots entirely.
class ScreenshotShowcaseEntry extends StatelessWidget {
  final VoidCallback onBeforeNavigate;
  const ScreenshotShowcaseEntry({super.key, required this.onBeforeNavigate});

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: () {
        onBeforeNavigate();
        Navigator.of(context).push(
          MaterialPageRoute(builder: (_) => const _ShowcaseListScreen()),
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
              Icons.photo_library_outlined,
              color: brand.ink.withValues(alpha: 0.8),
              size: 22,
            ),
            const SizedBox(width: AppSpace.md),
            Expanded(
              child: Text(
                'Screenshot Showcase (dev — for ASC)',
                style: AppText.body().copyWith(color: brand.ink),
              ),
            ),
            Icon(Icons.chevron_right_rounded, color: brand.inkSoft, size: 22),
          ],
        ),
      ),
    );
  }
}

/// The two App Store localizations Lumi ships. [code] is both the
/// `assets/dev_screenshots/<code>/` folder name and the export-filename
/// tag; [label] is the toggle button text.
enum _Lang {
  en('en', 'EN'),
  es('es', 'ES');

  const _Lang(this.code, this.label);
  final String code;
  final String label;
}

/// One marketing slot: a screenshot basename + bilingual captions.
/// List order = list order in the app = the order to upload to ASC.
///
/// The screenshot file is resolved per language by [assetFor] —
/// `assets/dev_screenshots/<lang>/<asset>`. When [secondAsset] is
/// non-null the slot is a BEFORE/AFTER page — two staggered phones,
/// [asset] (bareface) lower-left and [secondAsset] (made-up)
/// higher-right.
class _Slot {
  /// Bare filename, e.g. `before.png` — resolved under the active
  /// language folder by [assetFor] / [secondAssetFor].
  final String asset;
  final String? secondAsset;

  final String captionEn;
  final String captionEs;

  /// One word inside the matching caption, rendered in brand apricot
  /// ([brand.accentHi]). Must appear verbatim in that caption.
  final String highlightEn;
  final String highlightEs;

  const _Slot({
    required this.asset,
    this.secondAsset,
    required this.captionEn,
    required this.captionEs,
    required this.highlightEn,
    required this.highlightEs,
  });

  bool get isBeforeAfter => secondAsset != null;

  String assetFor(_Lang l) => 'assets/dev_screenshots/${l.code}/$asset';

  String? secondAssetFor(_Lang l) => secondAsset == null
      ? null
      : 'assets/dev_screenshots/${l.code}/$secondAsset';

  String captionFor(_Lang l) => l == _Lang.en ? captionEn : captionEs;

  String highlightFor(_Lang l) => l == _Lang.en ? highlightEn : highlightEs;
}

const List<_Slot> _kSlots = [
  _Slot(
    asset: 'before.png',
    secondAsset: 'after.png',
    captionEn: 'Meet your most stunning self',
    highlightEn: 'stunning',
    captionEs: 'Conoce tu versión más deslumbrante',
    highlightEs: 'deslumbrante',
  ),
  _Slot(
    asset: 'result.png',
    captionEn: 'Master every look with a step-by-step guide',
    highlightEn: 'guide',
    captionEs: 'Domina cada look con una guía paso a paso',
    highlightEs: 'guía',
  ),
  _Slot(
    asset: 'gallery.png',
    captionEn: 'Find the look that feels unmistakably you',
    highlightEn: 'you',
    captionEs: 'Encuentra el look que solo tú tienes',
    highlightEs: 'tú',
  ),
  _Slot(
    asset: 'profile.png',
    captionEn: "Discover the beauty persona that's all yours",
    highlightEn: 'persona',
    captionEs: 'Descubre tu personalidad de belleza única',
    highlightEs: 'personalidad',
  ),
  _Slot(
    asset: 'home.png',
    captionEn: 'A fresh look to fall for, every single day',
    highlightEn: 'fresh',
    captionEs: 'Un look nuevo para amar, cada día',
    highlightEs: 'nuevo',
  ),
  _Slot(
    asset: 'shop.png',
    captionEn: 'Wear it for real, every shade a tap away',
    highlightEn: 'real',
    captionEs: 'Llévalo a la vida real, a un toque',
    highlightEs: 'real',
  ),
  _Slot(
    asset: 'splash.png',
    captionEn: 'Your AI beauty studio, always in your pocket',
    highlightEn: 'studio',
    captionEs: 'Tu estudio de belleza con IA, siempre contigo',
    highlightEs: 'estudio',
  ),
];

/// Builds a slot's caption as rich text — the line in Urbanist Light
/// `brand.ink`, with the single highlight keyword swapped to brand
/// apricot ([brand.accentHi]). Mirrors the onboarding name page's
/// "Lumi" highlight: a child `TextSpan` overriding only the colour.
/// Falls back to a plain line if the highlight word is not found.
Widget _captionText(_Slot slot, _Lang lang) {
  // 30 pt — matches the onboarding name page headline exactly.
  // `TextScaler.noScaling` pins the size: the app's responsive scaler
  // (main.dart) would otherwise amplify it ~1.2× — that amplification,
  // not the base size, was the earlier bottom overflow.
  final base = appText(
    30,
    FontWeight.w300,
    color: brand.ink,
    height: 1.15,
    letterSpacing: -0.4,
  );
  final caption = slot.captionFor(lang);
  final word = slot.highlightFor(lang);
  final idx = caption.indexOf(word);
  if (idx < 0) {
    return Text(
      caption,
      textAlign: TextAlign.center,
      textScaler: TextScaler.noScaling,
      style: base,
    );
  }
  return Text.rich(
    TextSpan(
      style: base,
      children: [
        TextSpan(text: caption.substring(0, idx)),
        TextSpan(text: word, style: TextStyle(color: brand.accentHi)),
        TextSpan(text: caption.substring(idx + word.length)),
      ],
    ),
    textAlign: TextAlign.center,
    textScaler: TextScaler.noScaling,
  );
}

/// Segmented EN / ES pill — picks which language the showcase composes.
class _LangToggle extends StatelessWidget {
  final _Lang lang;
  final ValueChanged<_Lang> onChanged;
  const _LangToggle({required this.lang, required this.onChanged});

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(3),
      decoration: BoxDecoration(
        color: brand.ink.withValues(alpha: 0.06),
        borderRadius: BorderRadius.circular(999),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: _Lang.values.map((l) {
          final active = l == lang;
          return GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: () => onChanged(l),
            child: AnimatedContainer(
              duration: const Duration(milliseconds: 150),
              padding: const EdgeInsets.symmetric(horizontal: 15, vertical: 6),
              decoration: BoxDecoration(
                color: active ? brand.accent : Colors.transparent,
                borderRadius: BorderRadius.circular(999),
              ),
              child: Text(
                l.label,
                style: appText(
                  13,
                  FontWeight.w700,
                  color: active
                      ? Colors.white
                      : brand.ink.withValues(alpha: 0.55),
                ),
              ),
            ),
          );
        }).toList(),
      ),
    );
  }
}

class _ShowcaseListScreen extends StatefulWidget {
  const _ShowcaseListScreen();

  @override
  State<_ShowcaseListScreen> createState() => _ShowcaseListScreenState();
}

class _ShowcaseListScreenState extends State<_ShowcaseListScreen> {
  _Lang _lang = _Lang.en;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: const Color(0xFFF8F5EE),
      appBar: AppBar(
        backgroundColor: const Color(0xFFF8F5EE),
        elevation: 0,
        iconTheme: IconThemeData(color: brand.ink),
        title: Text(
          'Screenshot Showcase',
          style: AppText.title().copyWith(fontSize: 18),
        ),
        actions: [
          Padding(
            padding: const EdgeInsets.only(right: AppSpace.md),
            child: Center(
              child: _LangToggle(
                lang: _lang,
                onChanged: (l) => setState(() => _lang = l),
              ),
            ),
          ),
        ],
      ),
      body: ListView.separated(
        padding: const EdgeInsets.all(AppSpace.md),
        itemCount: _kSlots.length,
        separatorBuilder: (_, _) => const SizedBox(height: AppSpace.sm),
        itemBuilder: (context, i) {
          final slot = _kSlots[i];
          return Material(
            color: Colors.white,
            borderRadius: BorderRadius.circular(AppRadius.md),
            child: InkWell(
              borderRadius: BorderRadius.circular(AppRadius.md),
              onTap: () => Navigator.of(context).push(
                MaterialPageRoute(
                  builder: (_) => slot.isBeforeAfter
                      ? _BeforeAfterScreen(slot: slot, index: i + 1, lang: _lang)
                      : _MarketingScreen(slot: slot, index: i + 1, lang: _lang),
                ),
              ),
              child: Padding(
                padding: const EdgeInsets.all(AppSpace.md),
                child: Row(
                  children: [
                    Container(
                      width: 40,
                      height: 40,
                      alignment: Alignment.center,
                      decoration: BoxDecoration(
                        color: brand.accentHi.withValues(alpha: 0.14),
                        shape: BoxShape.circle,
                      ),
                      child: Text(
                        '${i + 1}',
                        style: AppText.labelStrong()
                            .copyWith(color: brand.accent, fontSize: 16),
                      ),
                    ),
                    const SizedBox(width: AppSpace.md),
                    Expanded(
                      child: Text(
                        slot.captionFor(_lang),
                        style: AppText.body().copyWith(color: brand.ink),
                      ),
                    ),
                    Icon(Icons.chevron_right_rounded, color: brand.inkSoft),
                  ],
                ),
              ),
            ),
          );
        },
      ),
    );
  }
}

/// The full-screen marketing composition for one slot: light
/// background + caption + the screenshot in a device mockup. Sized to
/// the iPhone 16 Pro Max screen and exported via the "Export PNG"
/// button at 1320×2868.
class _MarketingScreen extends StatefulWidget {
  final _Slot slot;

  /// 1-based list position — used only to prefix the export filename
  /// so the saved PNGs sort in ASC upload order.
  final int index;

  /// Selected language — picks the screenshot folder + caption.
  final _Lang lang;

  const _MarketingScreen({
    required this.slot,
    required this.index,
    required this.lang,
  });

  @override
  State<_MarketingScreen> createState() => _MarketingScreenState();
}

class _MarketingScreenState extends State<_MarketingScreen> {
  /// Wraps the marketing composition; `_exportShowcasePng` rasterises
  /// the render object behind this key.
  final GlobalKey _boundaryKey = GlobalKey();

  @override
  void initState() {
    super.initState();
    // Hide the OS status bar so the on-screen preview is a clean
    // marketing composition. The export itself goes through
    // RepaintBoundary, which never sees OS chrome anyway.
    SystemChrome.setEnabledSystemUIMode(SystemUiMode.manual, overlays: []);
  }

  @override
  void dispose() {
    SystemChrome.setEnabledSystemUIMode(
      SystemUiMode.edgeToEdge,
      overlays: SystemUiOverlay.values,
    );
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final size = MediaQuery.of(context).size;
    const bg = Color(0xFFF1F1F0); // neutral light grey, ASC-app-like

    // iPhone 16 Pro Max display aspect = 2868 / 1320.
    const aspect = 2868 / 1320;

    // All 7 slots share TWO fixed anchor lines so the exported set
    // reads as one consistent series (2026-05-22): the caption's
    // top edge sits `capTop` from the top, the phone frame's bottom
    // edge sits `deviceBottom` from the bottom. A `Spacer` between
    // caption and device absorbs every difference (single-vs-pair
    // device height) so those two lines never move slot to slot.
    final capTop = size.height * 0.06;
    final deviceBottom = size.height * 0.06;

    // Device body height (≈ 0.766·H), sized to MATCH the before/after
    // staggered pair's bounding box so the phone fills the same
    // vertical band on every slot. The old 0.92×0.84 (≈ 739) left too
    // thin a Spacer and the bottom overflowed once the text scaler
    // stretched the caption.
    final maxBodyHeight = size.height * 0.766;

    // Solve so the SCREEN (not the body) is exactly the 2.173 aspect,
    // i.e. the screenshot drops in with zero crop or stretch. The
    // uniform bezel is `screenWidth * 0.03`, so:
    //   bodyHeight = screenHeight + 2*bezel
    //              = screenHeight * (1 + 0.06 / aspect)
    final screenHeight = maxBodyHeight / (1 + 0.06 / aspect);
    final screenWidth = screenHeight / aspect;
    final bezel = screenWidth * 0.03;

    return Scaffold(
      backgroundColor: bg,
      body: Stack(
        children: [
          // The composition lives inside a RepaintBoundary so "Export
          // PNG" can rasterise EXACTLY these pixels — and only these —
          // into the 1320×2868 file. The ColoredBox paints the page
          // background INSIDE the boundary, so the export is opaque —
          // a bare boundary would capture the device on transparency.
          Positioned.fill(
            child: RepaintBoundary(
              key: _boundaryKey,
              child: ColoredBox(
                color: bg,
                child: Column(
                  children: [
                    // Fixed top anchor — caption top edge.
                    SizedBox(height: capTop),

                    // ── Caption ──
                    Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 44),
                      // Caption type matches the onboarding name page
                      // headline — Urbanist Light (w300), -0.4 tracking
                      // — with one keyword in brand apricot.
                      child: _captionText(widget.slot, widget.lang),
                    ),

                    // Flexes so the device bottom lands on its fixed
                    // anchor regardless of caption length.
                    const Spacer(),

                    // ── Device mockup ──
                    _DeviceMockup(
                      screenWidth: screenWidth,
                      screenHeight: screenHeight,
                      bezel: bezel,
                      assetPath: widget.slot.assetFor(widget.lang),
                    ),

                    // Fixed bottom anchor — phone frame bottom edge.
                    SizedBox(height: deviceBottom),
                  ],
                ),
              ),
            ),
          ),

          // Export button — OUTSIDE the boundary, so it is never
          // captured into the exported PNG.
          Positioned(
            right: 20,
            bottom: 44,
            child: _ExportButton(
              onTap: () => _exportShowcasePng(
                _boundaryKey,
                _exportFilename(widget.index, widget.slot, widget.lang),
                context,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// Before/after marketing page — an "出血式" (bleed) composition: two
/// LARGE phones, each running off its own outer canvas edge. The
/// bareface selfie sits lower-left and bleeds off the LEFT edge; the
/// made-up result sits higher-right and bleeds off the RIGHT edge.
/// Each phone keeps ~65 % of its screen on-canvas — enough to preserve
/// the baked-in "BEFORE" pill (measured at screen-x 0.39–0.61) and
/// well over half the model's face. Same light background + caption as
/// [_MarketingScreen]; exported via the "Export PNG" button at
/// 1320×2868.
class _BeforeAfterScreen extends StatefulWidget {
  final _Slot slot;

  /// 1-based list position — used only to prefix the export filename
  /// so the saved PNGs sort in ASC upload order.
  final int index;

  /// Selected language — picks the screenshot folder + caption.
  final _Lang lang;

  const _BeforeAfterScreen({
    required this.slot,
    required this.index,
    required this.lang,
  });

  @override
  State<_BeforeAfterScreen> createState() => _BeforeAfterScreenState();
}

class _BeforeAfterScreenState extends State<_BeforeAfterScreen> {
  /// Wraps the before/after composition; `_exportShowcasePng`
  /// rasterises the render object behind this key.
  final GlobalKey _boundaryKey = GlobalKey();

  @override
  void initState() {
    super.initState();
    SystemChrome.setEnabledSystemUIMode(SystemUiMode.manual, overlays: []);
  }

  @override
  void dispose() {
    SystemChrome.setEnabledSystemUIMode(
      SystemUiMode.edgeToEdge,
      overlays: SystemUiOverlay.values,
    );
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final size = MediaQuery.of(context).size;
    const bg = Color(0xFFF1F1F0);
    const aspect = 2868 / 1320;

    // Shared anchor lines — identical to [_MarketingScreen] — so all 7
    // exported slots line up (2026-05-22): caption top edge at
    // `capTop`, phone frame bottom edge at `deviceBottom`. The `Spacer`
    // between absorbs the height difference between this staggered
    // pair and the single-device slots.
    final capTop = size.height * 0.06;
    final deviceBottom = size.height * 0.06;

    // ── "出血式" bleed composition ─────────────────────────────────
    // Two LARGE phones, each running off its own outer canvas edge:
    // the bareface phone (lower-left) bleeds off the LEFT edge, the
    // made-up phone (higher-right) bleeds off the RIGHT edge. Each
    // keeps `1 - bleedFrac` of its screen on-canvas. `bleedFrac` is
    // capped by the baked-in "BEFORE" pill — measured at screen-x
    // 0.39–0.61, so a 0.35 cut leaves a ~0.04 safety margin before the
    // pill's left edge. Pushing past ~0.38 would start clipping it.
    const bleedFrac = 0.35;
    const centerGap = 36.0; // clear air between the two visible halves
    const staggerFrac = 0.12; // left phone drops 12 % of body height

    // `_DeviceMockup` footprint: bodyWidth = screenW + 2·bezel, plus a
    // slim side-button nub on each side. bezel = 0.03·screenW and
    // nub = 0.32·bezel, so 2·bezel + 2·nub = 0.0792·screenW. Solve so
    // the two on-canvas halves + the centre gap exactly span the width:
    //   2·(1-bleedFrac)·screenW + 0.0792·screenW + centerGap = width
    final screenW =
        (size.width - centerGap) / (2 * (1 - bleedFrac) + 0.0792);
    final screenH = screenW * aspect;
    final bezel = screenW * 0.03;
    final nub = bezel * 0.32; // must track `_DeviceMockup`'s nub ratio
    final bodyHeight = screenH + bezel * 2;
    final stagger = bodyHeight * staggerFrac;

    // Off-canvas offset: the mockup's SizedBox edge sits this far past
    // the canvas edge so exactly `bleedFrac` of the screen is clipped.
    final bleedOffset = nub + bezel + bleedFrac * screenW;

    Widget phone(String asset) => _DeviceMockup(
          screenWidth: screenW,
          screenHeight: screenH,
          bezel: bezel,
          assetPath: asset,
        );

    return Scaffold(
      backgroundColor: bg,
      body: Stack(
        children: [
          // The composition lives inside a RepaintBoundary so "Export
          // PNG" can rasterise EXACTLY these pixels — and only these —
          // into the 1320×2868 file. The ColoredBox paints the page
          // background INSIDE the boundary, so the export is opaque —
          // a bare boundary would capture the phones on transparency.
          Positioned.fill(
            child: RepaintBoundary(
              key: _boundaryKey,
              child: ColoredBox(
                color: bg,
                child: Column(
                  children: [
                    // Fixed top anchor — caption top edge.
                    SizedBox(height: capTop),

                    // ── Caption ──
                    Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 44),
                      // Caption type matches the onboarding name page
                      // headline — Urbanist Light (w300), -0.4 tracking
                      // — with one keyword in brand apricot.
                      child: _captionText(widget.slot, widget.lang),
                    ),

                    // Flexes so the pair's bottom lands on its fixed
                    // anchor regardless of caption length.
                    const Spacer(),

                    // ── Two bleeding phones ──
                    // The staggered pair's bounding box is exactly
                    // `bodyHeight + stagger` tall (right phone at y=0,
                    // left phone dropped by `stagger`). Its BOTTOM edge
                    // is the lower (left) phone's bottom — the edge
                    // pinned to the shared `deviceBottom` anchor.
                    SizedBox(
                      width: size.width,
                      height: bodyHeight + stagger,
                      // Clip.none: this box is exactly the pair's
                      // bounding box, so the lower (left) phone's
                      // bottom edge sits flush with it. A clipping
                      // Stack slices that phone's drop shadow off flat
                      // — a hard dark line that reads as an occluding
                      // strip. Painting free lets the shadow fade out
                      // naturally; the horizontal bleed is still
                      // clipped by the canvas / export bounds.
                      child: Stack(
                        clipBehavior: Clip.none,
                        children: [
                          // Bareface — lower, bleeds off the LEFT edge.
                          Positioned(
                            left: -bleedOffset,
                            top: stagger,
                            child: phone(widget.slot.assetFor(widget.lang)),
                          ),
                          // Made-up — higher, bleeds off the RIGHT edge.
                          Positioned(
                            right: -bleedOffset,
                            top: 0,
                            child: phone(
                              widget.slot.secondAssetFor(widget.lang)!,
                            ),
                          ),
                        ],
                      ),
                    ),

                    // Fixed bottom anchor — phone frame bottom edge.
                    SizedBox(height: deviceBottom),
                  ],
                ),
              ),
            ),
          ),

          // Export button — OUTSIDE the boundary, so it is never
          // captured into the exported PNG.
          Positioned(
            right: 20,
            bottom: 44,
            child: _ExportButton(
              onTap: () => _exportShowcasePng(
                _boundaryKey,
                _exportFilename(widget.index, widget.slot, widget.lang),
                context,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// iPhone 16 Pro Max hardware mockup — a faithful titanium frame
/// around a bundled screenshot.
///
/// The screenshot is a full 1320×2868 device capture: it already
/// carries the real status bar (9:41) and the Dynamic Island, so the
/// frame draws NEITHER — it is purely the phone *body*: brushed
/// titanium bezel, concentric rounded corners, and the side buttons
/// (Action + Volume Up + Volume Down on the left, Side button on the
/// right) that make it read as a real iPhone at a glance. Tuned
/// 2026-05-21 against the iOS simulator's own device chrome,
/// which is the baseline reference for every phone frame in the app.
///
/// The screen area is sized to the screenshot's exact 2.173 aspect,
/// so the image seats with no crop and no stretch.
class _DeviceMockup extends StatelessWidget {
  final double screenWidth;
  final double screenHeight;
  final double bezel;
  final String assetPath;

  const _DeviceMockup({
    required this.screenWidth,
    required this.screenHeight,
    required this.bezel,
    required this.assetPath,
  });

  @override
  Widget build(BuildContext context) {
    final bodyWidth = screenWidth + bezel * 2;
    final bodyHeight = screenHeight + bezel * 2;
    // iPhone 16 Pro Max display corner ≈ 14 % of screen width
    // (2026-05-21: 8.5 % read too sharp). Body corner is that plus the
    // bezel thickness so the two arcs stay concentric.
    final screenRadius = screenWidth * 0.14;
    final bodyRadius = screenRadius + bezel;

    // Side buttons: a slim nub protrudes past the titanium edge — real
    // iPhone keys sit nearly flush — the rest tucks behind the body.
    final nub = bezel * 0.32;
    final buttonWidth = nub + bezel;
    final buttonRadius = nub * 0.7;
    const buttonColor = Color(0xFF26262A);

    // Vertical button metrics as fractions of body height — Action +
    // Volume Up + Volume Down on the left, Side button on the right.
    final actionTop = bodyHeight * 0.150;
    final actionH = bodyHeight * 0.052;
    final volUpTop = bodyHeight * 0.225;
    final volH = bodyHeight * 0.085;
    final volDownTop = bodyHeight * 0.330;
    final sideTop = bodyHeight * 0.235;
    final sideH = bodyHeight * 0.120;

    Widget edgeButton({
      required double top,
      required double height,
      required bool onLeft,
    }) {
      return Positioned(
        top: top,
        left: onLeft ? 0 : null,
        right: onLeft ? null : 0,
        child: Container(
          width: buttonWidth,
          height: height,
          decoration: BoxDecoration(
            color: buttonColor,
            borderRadius: BorderRadius.horizontal(
              left: Radius.circular(onLeft ? buttonRadius : 0),
              right: Radius.circular(onLeft ? 0 : buttonRadius),
            ),
          ),
        ),
      );
    }

    final body = Container(
      width: bodyWidth,
      height: bodyHeight,
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(bodyRadius),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.28),
            blurRadius: 44,
            spreadRadius: 1,
            offset: const Offset(0, 24),
          ),
        ],
        // Brushed-titanium frame: a diagonal gradient plus a hairline
        // lighter rim that catches light like the chamfered edge.
        gradient: const LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [Color(0xFF3C3C3E), Color(0xFF161618), Color(0xFF0C0C0E)],
          stops: [0.0, 0.55, 1.0],
        ),
        border: Border.all(
          color: Colors.white.withValues(alpha: 0.10),
          width: 0.8,
        ),
      ),
      child: Center(
        child: ClipRRect(
          borderRadius: BorderRadius.circular(screenRadius),
          child: SizedBox(
            width: screenWidth,
            height: screenHeight,
            child: Image.asset(
              assetPath,
              fit: BoxFit.cover,
              filterQuality: FilterQuality.high,
            ),
          ),
        ),
      ),
    );

    return SizedBox(
      width: bodyWidth + nub * 2,
      height: bodyHeight,
      child: Stack(
        clipBehavior: Clip.none,
        alignment: Alignment.center,
        children: [
          // Buttons first → they render BEHIND the body, so only the
          // protruding nub shows past the titanium edge.
          edgeButton(top: actionTop, height: actionH, onLeft: true),
          edgeButton(top: volUpTop, height: volH, onLeft: true),
          edgeButton(top: volDownTop, height: volH, onLeft: true),
          edgeButton(top: sideTop, height: sideH, onLeft: false),
          body,
        ],
      ),
    );
  }
}

/// Builds the export filename for a slot —
/// `showcase_<lang>_<n>_<base>.png`. `<lang>` groups the two language
/// sets; `<n>` is the 1-based list index so the exported files sort in
/// ASC upload order.
String _exportFilename(int index, _Slot slot, _Lang lang) {
  final base = slot.isBeforeAfter
      ? 'before_after'
      : slot.asset.replaceAll('.png', '');
  return 'showcase_${lang.code}_${index}_$base.png';
}

/// Rasterises the composition wrapped by [boundaryKey] into a
/// 1320×2868 PNG (the ASC 6.9" iPhone slot size) and writes it to the
/// app's `Documents/showcase_exports/` folder.
///
/// `RepaintBoundary.toImage` re-rasterises only the Flutter layer
/// tree, so the OS-composited Dynamic Island — which a simulator
/// `Cmd+S` would burn into the top of the shot — is absent by
/// construction. The Dynamic Island already baked into each bundled
/// screenshot is untouched: it sits inside the device frame and reads
/// as a real phone.
///
/// **Getting the PNG onto the Mac.** A simulator's Documents directory
/// is a real folder under `~/Library/Developer/CoreSimulator/…`, so it
/// opens straight in Finder. The export copies a ready `open "<dir>"`
/// command to the clipboard (and logs it) — paste it in Terminal and
/// the folder pops open. No drag-out-of-Photos, no `simctl`.
Future<void> _exportShowcasePng(
  GlobalKey boundaryKey,
  String filename,
  BuildContext context,
) async {
  // Resolve the messenger BEFORE any await so we never touch a
  // possibly-stale BuildContext across an async gap.
  final messenger = ScaffoldMessenger.of(context);
  messenger.clearSnackBars();

  void toast(String msg) => messenger.showSnackBar(
        SnackBar(content: Text(msg), duration: const Duration(seconds: 6)),
      );

  try {
    final boundary = boundaryKey.currentContext?.findRenderObject()
        as RenderRepaintBoundary?;
    if (boundary == null) {
      toast('Export failed — composition not ready, try again.');
      return;
    }

    // pixelRatio 3.0: the 440×956 logical canvas becomes the exact
    // 1320×2868 the ASC 6.9" iPhone slot expects.
    final image = await boundary.toImage(pixelRatio: 3.0);
    final width = image.width;
    final height = image.height;
    final byteData =
        await image.toByteData(format: ui.ImageByteFormat.png);
    image.dispose();
    if (byteData == null) {
      toast('Export failed — PNG encoding returned no data.');
      return;
    }
    final bytes = byteData.buffer.asUint8List();

    final docs = await getApplicationDocumentsDirectory();
    final outDir = Directory('${docs.path}/showcase_exports');
    await outDir.create(recursive: true);
    final file = File('${outDir.path}/$filename');
    await file.writeAsBytes(bytes);

    // The simulator's Documents folder is a real path on the Mac, so a
    // plain `open` reveals it in Finder. Copy that command to the
    // clipboard and log it — same folder every time, so one paste
    // after exporting all slots reveals the whole set.
    final openCmd = 'open "${outDir.path}"';
    await Clipboard.setData(ClipboardData(text: openCmd));
    debugPrint('[ScreenshotShowcase] exported $filename '
        '($width×$height) → ${file.path}');
    debugPrint('[ScreenshotShowcase] reveal → $openCmd');

    toast('Exported $filename ($width×$height). Reveal command copied '
        'to clipboard — paste it in Terminal, then drag the PNGs out.');
  } catch (e) {
    toast('Export failed — $e');
  }
}

/// Floating "Export PNG" pill for the showcase screens. Lives OUTSIDE
/// the captured `RepaintBoundary`, so it never appears in the export.
class _ExportButton extends StatelessWidget {
  final VoidCallback onTap;
  const _ExportButton({required this.onTap});

  @override
  Widget build(BuildContext context) {
    return Material(
      color: brand.accent,
      borderRadius: BorderRadius.circular(999),
      elevation: 6,
      shadowColor: Colors.black.withValues(alpha: 0.4),
      child: InkWell(
        borderRadius: BorderRadius.circular(999),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 22, vertical: 14),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(
                Icons.ios_share_rounded,
                color: Colors.white,
                size: 20,
              ),
              const SizedBox(width: 8),
              Text(
                'Export PNG',
                style: appText(15, FontWeight.w700, color: Colors.white),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
