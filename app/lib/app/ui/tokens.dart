import 'package:flutter/material.dart';
import '../../styles/style_spec.dart';
import '../../styles/specs.dart';
import 'snapshot_page_transitions.dart';

/// The single active visual spec. Everything in lib/app/ resolves tokens
/// through this — swap here if a new APRICOT GLOW variant supersedes F2.
const StyleSpec brand = styleF7;

class AppRadius {
  static const double sm = 12;
  static const double md = 20;
  static const double lg = 28;
  static const double pill = 999;
}

class AppSpace {
  static const double xxs = 4;
  static const double xs = 8;
  static const double sm = 12;
  static const double md = 16;
  static const double lg = 20;
  static const double xl = 24;
  static const double xxl = 32;
  static const double xxxl = 48;
}

class AppShadow {
  static const BoxShadow soft = BoxShadow(
    color: Color(0x0F000000),
    blurRadius: 24,
    offset: Offset(0, 6),
  );
}

/// Width-aware responsive layer. The product was designed against an
/// iPhone 13 canvas (390pt logical width); on a Pro Max (430pt) the
/// same literal pt values read as small text marooned in oversized
/// margins. `Responsive` resolves a width ratio and exposes two knobs:
///
/// - [textScale]: a multiplier the root MediaQuery applies on top of
///   every Text. iPhone 13 is the locked 1.0 baseline; larger phones
///   ramp up FASTER than strict proportion (Pro Max ≈ +23 %) so the
///   type feels comfortable on the bigger canvas rather than just
///   "the same layout, slightly larger". Backed by [size]'s shared
///   scale factor so text and fixed dimensions grow together.
///
/// - [gutter]: outer-edge horizontal padding, picked from breakpoints
///   rather than scaled linearly. Mechanically scaling 24pt by 1.10
///   on a Pro Max gives 26pt and the content area still feels
///   marooned; bumping by breakpoint to 28pt is the visual delta
///   that actually closes the gap without over-tightening on compact.
class Responsive {
  /// Reference device width (iPhone 13 / 14 / 15 / 16 standard).
  static const double baseWidth = 390.0;

  /// Raw screen-width ratio. ~1.0 on iPhone 13 (390), ~1.10 on Pro Max
  /// (430), ~0.96 on iPhone SE / mini (375). Use [textScale] /
  /// [gutter] in product code; this is exposed for ad-hoc tweaks
  /// (e.g. a hero whose internal padding deserves a one-off scale).
  static double widthRatio(BuildContext context) =>
      MediaQuery.of(context).size.width / baseWidth;

  /// Amplification applied to the ABOVE-baseline portion of the width
  /// ratio. 2026-05-21: strict proportional scaling (K = 1.0)
  /// only gave iPhone 16 Pro Max +13 % over the iPhone-13 baseline and
  /// the type still read as undersized on the larger canvas. K = 1.8
  /// lands Pro Max at ~+23 %, which feels right on a 440-pt screen.
  /// Buyers of a Max device expect "bigger and more comfortable", not
  /// just "the same layout, 13 % larger".
  static const double _bigScreenAmplify = 1.8;

  /// The single width-driven scale factor — used by BOTH [textScale]
  /// and [size] so type and fixed-pixel dimensions breathe together.
  ///
  ///   - iPhone 13 (390 pt) → exactly 1.000  (the locked baseline)
  ///   - WIDER than baseline → ramps up faster than strict proportion
  ///     via [_bigScreenAmplify], clamped at 1.30 so an iPad-width
  ///     canvas can't explode the type.
  ///   - NARROWER than baseline → plain proportional descent, floored
  ///     at 0.94 so SE / mini just shrink gently.
  ///
  /// Reference points:
  ///   iPhone SE / mini   (375 pt) → 0.962
  ///   iPhone 13/14/15/16 (390 pt) → 1.000  (baseline)
  ///   iPhone 16 Pro      (402 pt) → 1.055
  ///   iPhone 15/16 Plus  (428 pt) → 1.175
  ///   iPhone 15 Pro Max  (430 pt) → 1.185
  ///   iPhone 16 Pro Max  (440 pt) → 1.231  (≈ +23 %)
  static double _scaleFactor(BuildContext context) {
    final r = widthRatio(context);
    if (r >= 1.0) {
      return (1.0 + (r - 1.0) * _bigScreenAmplify).clamp(1.0, 1.30);
    }
    return r.clamp(0.94, 1.0);
  }

  /// Multiplier applied at the MaterialApp root via MediaQuery's
  /// textScaler — scales every Text in the app. Backed by
  /// [_scaleFactor]: iPhone 13 is exactly 1.0, larger phones ramp up
  /// faster than strict proportion. OS accessibility scaling stacks
  /// multiplicatively on top of this.
  static double textScale(BuildContext context) => _scaleFactor(context);

  /// Width-proportional scale for arbitrary fixed-pixel dimensions
  /// (icon sizes, fixed-height containers, palette dots, hero artwork
  /// padding). Shares [_scaleFactor] with [textScale] so the whole
  /// visual system breathes uniformly. Use sparingly — Flex /
  /// Expanded / fractional sizing remains the preferred way to fill
  /// the wider canvas; this helper is for the few cases where a fixed
  /// pixel target is load-bearing for the design (e.g. a mascot's
  /// exact 80 px size, a hero card's 320 px height).
  ///
  /// Example:
  ///   SizedBox(height: Responsive.size(context, 320))
  ///   Icon(Icons.home, size: Responsive.size(context, 24))
  static double size(BuildContext context, double base) =>
      base * _scaleFactor(context);

  /// Outer-edge horizontal padding for full-bleed screen content.
  /// Breakpoint-stepped, not linear: compact phones get 20, the
  /// design baseline (iPhone 13/14/15/16) keeps 24, and Plus / Pro
  /// Max gets 32 (2026-05-19, was 28) so the wider canvas
  /// reads as "more comfortable" rather than a stretched-out version
  /// of the baseline. The 4-pt bump from 28 → 32 visibly closes the
  /// "content marooned in a sea of margin" feel on 430-pt screens.
  static double gutter(BuildContext context) {
    final w = MediaQuery.of(context).size.width;
    if (w < 380) return 20; // SE / mini
    if (w < 420) return AppSpace.xl; // 24 — iPhone 13/14/15/16 standard
    return 32; // Plus / Pro Max
  }
}

/// Bundled font family names. These match the `family:` entries in
/// pubspec.yaml — string-typed because Flutter's font registry is
/// keyed by string. Centralised here so renaming the bundled family
/// (or swapping to a different typeface) is a one-line change.
const String fontUrbanist = 'Urbanist';
const String fontPlayfair = 'PlayfairDisplay';
const String fontLora = 'Lora';

/// Build a TextStyle that explicitly drives the `wght` axis via
/// [fontVariations].
///
/// **Written for variable fonts, which this repository no longer ships.**
/// It exists because iOS CoreText on a real device ignored the requested
/// [fontWeight] for a variable-font declaration and rendered the file's
/// intrinsic default (often Bold/SemiBold), so thin text looked heavy.
/// Simulators run macOS CoreText, which handles the axis correctly, so it
/// only ever showed on real iPhones. In May 2026 the variable files were
/// replaced by nine instanced static `.ttf` faces, one per weight
/// (FINDINGS F5); not one of them carries an `fvar` table, so the
/// variation set below has no axis left to select. It was kept rather than
/// unwound across every call site. Use this helper for uniform call sites,
/// not for the axis.
///
/// **`inherit: false` is load-bearing (2026-05-21).** The `Text`
/// widget, when given an `inherit: true` style, merges it with the
/// ambient `DefaultTextStyle` via the Dart-side `TextStyle.merge`.
/// That merge path does NOT carry `fontVariations` through reliably —
/// the wght axis silently reverts to the inherited value, so the
/// glyphs render at the wrong (heavier) weight on a real device.
/// (`Text.rich` dodges this because span styles are composited in the
/// engine, which DOES honor `fontVariations`.) Marking the style
/// `inherit: false` makes `Text` use it verbatim — no merge — so the
/// axis we set here is exactly what reaches the engine. appText
/// already specifies every field that matters (family / size / weight
/// / variations / color / height / spacing), so nothing is lost by
/// opting out of inheritance.
TextStyle appText(
  double size,
  FontWeight weight, {
  String fontFamily = fontUrbanist,
  Color? color,
  double? height,
  double letterSpacing = 0,
  FontStyle? fontStyle,
}) => TextStyle(
      inherit: false,
      fontFamily: fontFamily,
      fontSize: size,
      fontWeight: weight,
      fontVariations: [FontVariation('wght', weight.value.toDouble())],
      color: color ?? brand.ink,
      height: height,
      letterSpacing: letterSpacing,
      fontStyle: fontStyle,
      // Required companion to `inherit: false`: `TextField` /
      // `EditableText` assert that an non-inheriting style supplies
      // BOTH fontSize AND textBaseline. `alphabetic` is correct for
      // Latin script (English / Spanish) and is a no-op for normal
      // text layout — it only matters for baseline-aligned Rows.
      textBaseline: TextBaseline.alphabetic,
    );

/// Re-syncs a `wght` variation to the style's own `fontWeight`.
///
/// **Why this was needed.** Our three families (Urbanist / Playfair /
/// Lora) used to ship as single `[wght].ttf` variable fonts. iOS CoreText
/// on a real device does NOT infer the `wght` axis from `fontWeight` — it
/// renders the file's default instance unless an explicit
/// `FontVariation('wght', …)` is supplied. (The simulator runs macOS
/// CoreText, which does infer it, so the bug was invisible there.)
///
/// **Since May 2026 the bundled faces are nine static instances with no
/// `fvar` table**, so the variation no longer selects anything. The
/// extension is kept so that call sites stay uniform.
///
/// `appText()` already sets the variation, but any `.copyWith(
/// fontWeight: …)` that lands a *different* weight leaves the
/// variation pointing at the old value — so the weight silently
/// reverts on device. Append `.vf` after such a copyWith, e.g.:
///
///   AppText.display().copyWith(fontWeight: FontWeight.w700).vf
extension VariableFontWeight on TextStyle {
  TextStyle get vf => copyWith(
        fontVariations: [
          FontVariation(
            'wght',
            (fontWeight ?? FontWeight.w400).value.toDouble(),
          ),
        ],
      );
}

class AppText {
  static TextStyle display() =>
      appText(40, FontWeight.w300, height: 1.1);
  static TextStyle title() =>
      appText(28, FontWeight.w500, height: 1.2);
  static TextStyle subtitle() =>
      appText(22, FontWeight.w500, height: 1.3);
  static TextStyle body() =>
      appText(17, FontWeight.w400, color: brand.ink, height: 1.45);
  static TextStyle bodySoft() =>
      appText(17, FontWeight.w400, color: brand.inkSoft, height: 1.45);
  static TextStyle label() =>
      appText(13, FontWeight.w500, color: brand.inkSoft, height: 1.3);
  static TextStyle labelStrong() =>
      appText(13, FontWeight.w600, color: brand.ink, height: 1.3);
  static TextStyle button() =>
      appText(16, FontWeight.w600, color: Colors.white);
  static TextStyle eyebrow() =>
      appText(12, FontWeight.w600, color: brand.accent, letterSpacing: 2.4);
}

ThemeData buildBrandTheme() {
  final base = ThemeData(
    brightness: brand.brightness,
    scaffoldBackgroundColor: Colors.transparent,
    colorScheme: ColorScheme.fromSeed(
      seedColor: brand.accent,
      brightness: brand.brightness,
      primary: brand.accent,
      surface: brand.card,
    ),
    useMaterial3: true,
    fontFamily: fontUrbanist,
  );

  // Every Material text-theme slot must carry an explicit `wght`
  // FontVariation — otherwise text that relies on the theme (bare
  // `Text()`, AppBar titles, dialogs, snackbars, any Material widget
  // chrome) renders our variable fonts at their default instance on
  // real iPhones. `base.textTheme.apply(fontFamily: …)` only swaps
  // the family string; it does NOT add the axis. Mapping each slot
  // through `.vf` re-derives the axis from that slot's own weight.
  TextTheme vfTextTheme(TextTheme t) => TextTheme(
        displayLarge: t.displayLarge?.vf,
        displayMedium: t.displayMedium?.vf,
        displaySmall: t.displaySmall?.vf,
        headlineLarge: t.headlineLarge?.vf,
        headlineMedium: t.headlineMedium?.vf,
        headlineSmall: t.headlineSmall?.vf,
        titleLarge: t.titleLarge?.vf,
        titleMedium: t.titleMedium?.vf,
        titleSmall: t.titleSmall?.vf,
        bodyLarge: t.bodyLarge?.vf,
        bodyMedium: t.bodyMedium?.vf,
        bodySmall: t.bodySmall?.vf,
        labelLarge: t.labelLarge?.vf,
        labelMedium: t.labelMedium?.vf,
        labelSmall: t.labelSmall?.vf,
      );

  return base.copyWith(
    textTheme: vfTextTheme(base.textTheme.apply(
      fontFamily: fontUrbanist,
      bodyColor: brand.ink,
      displayColor: brand.ink,
    )),
    primaryTextTheme: vfTextTheme(base.primaryTextTheme.apply(
      fontFamily: fontUrbanist,
    )),
    splashFactory: NoSplash.splashFactory,
    highlightColor: Colors.transparent,
    // Snapshot every page during its slide so the per-frame blur/gradient cost
    // collapses to a bitmap blit — app-wide swipe-back jank fix. See
    // [SnapshotPageTransitionsBuilder]. iPhone-only target, so iOS is the live
    // path; the others keep the same builder for parity in tooling/tests.
    pageTransitionsTheme: const PageTransitionsTheme(
      builders: {
        TargetPlatform.iOS: SnapshotPageTransitionsBuilder(),
        TargetPlatform.macOS: SnapshotPageTransitionsBuilder(),
        TargetPlatform.android: SnapshotPageTransitionsBuilder(),
      },
    ),
  );
}
