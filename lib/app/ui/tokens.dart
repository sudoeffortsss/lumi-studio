import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';
import '../../styles/style_spec.dart';
import '../../styles/specs.dart';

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

TextStyle _u(double size, FontWeight w, {Color? color, double? height}) =>
    GoogleFonts.urbanist(
      fontSize: size,
      fontWeight: w,
      color: color ?? brand.ink,
      height: height,
      letterSpacing: 0,
    );

class AppText {
  static TextStyle display() =>
      _u(40, FontWeight.w300, height: 1.1);
  static TextStyle title() =>
      _u(28, FontWeight.w500, height: 1.2);
  static TextStyle subtitle() =>
      _u(22, FontWeight.w500, height: 1.3);
  static TextStyle body() =>
      _u(17, FontWeight.w400, color: brand.ink, height: 1.45);
  static TextStyle bodySoft() =>
      _u(17, FontWeight.w400, color: brand.inkSoft, height: 1.45);
  static TextStyle label() =>
      _u(13, FontWeight.w500, color: brand.inkSoft, height: 1.3);
  static TextStyle labelStrong() =>
      _u(13, FontWeight.w600, color: brand.ink, height: 1.3);
  static TextStyle button() =>
      _u(16, FontWeight.w600, color: Colors.white);
  static TextStyle eyebrow() => GoogleFonts.urbanist(
        fontSize: 12,
        fontWeight: FontWeight.w600,
        color: brand.accent,
        letterSpacing: 2.4,
      );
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
  );
  return base.copyWith(
    textTheme: GoogleFonts.urbanistTextTheme(base.textTheme).apply(
      bodyColor: brand.ink,
      displayColor: brand.ink,
    ),
    splashFactory: NoSplash.splashFactory,
    highlightColor: Colors.transparent,
  );
}
