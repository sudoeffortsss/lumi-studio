import 'package:flutter/material.dart';

/// The app's colors, "Apricot Glow".
///
/// The apricot is warm, so the grey that the background ends in is slightly
/// cool. More saturation than this and it stops reading as grey.
class Brand {
  const Brand();

  Color get bg1 => const Color(0xFFEFE9E0);
  Color get bg2 => const Color(0xFFB8BCBF);
  Color get card => const Color(0xFFFFFFFF);
  Color get accent => const Color(0xFFB8571A);
  Color get accentHi => const Color(0xFFFC822C);
  Color get ink => const Color(0xFF010101);
  Color get inkSoft => const Color(0xFF999999);

  /// A muted red, for errors inside a page.
  Color get error => const Color(0xFFC65858);
}

const brand = Brand();
