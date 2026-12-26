
import 'package:flutter/material.dart';

import '../../../l10n/app_localizations.dart';
import '../../ui/tokens.dart';

class SectionLabel extends StatelessWidget {
  final String text;
  const SectionLabel(this.text, {super.key});

  @override
  Widget build(BuildContext context) {
    return Text(
      text.toUpperCase(),
      style: appText(
        13,
        FontWeight.w600,
        color: Colors.white.withValues(alpha: 0.68),
        letterSpacing: 2.0,
      ),
    );
  }
}

/// Top-down anatomy order — drives both the Palette row and the four
/// Shop sub-sections so all visual ordering reads "forehead → mouth".
const List<String> kAnatomyOrder = ['Brows', 'Eyes', 'Cheeks', 'Lips'];

/// Render-time mapping from internal English anatomy key ('Brows' /
/// 'Eyes' / 'Cheeks' / 'Lips') to the active locale's display label.
///
/// **Why this exists:** the English strings double as code-side anchor
/// keys (`_anatomyAnchors`, `anatomyRank` in palette_dot.dart,
/// `_anatomyIcon` lookups all match against the lowercased English
/// form). Renaming them in DB or the const list would orphan those
/// lookups. The right fix is to keep the keys English everywhere
/// internal and translate only at render.
///
/// Used by `_PaletteSection`, `_FocusRow`, and `_AnatomyAlternativesGroup`.
/// Anything outside the 4-anatomy vocabulary passes through unchanged
/// (defensive — should never happen given curated JSON).
String localizedAnatomyLabel(BuildContext context, String key) {
  final l = AppLocalizations.of(context)!;
  switch (key.trim().toLowerCase()) {
    case 'brows':
      return l.anatomyBrows;
    case 'eyes':
      return l.anatomyEyes;
    case 'cheeks':
      return l.anatomyCheeks;
    case 'lips':
      return l.anatomyLips;
    default:
      return key;
  }
}
