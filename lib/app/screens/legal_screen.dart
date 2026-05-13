import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show rootBundle;
import 'package:google_fonts/google_fonts.dart';

import '../../l10n/app_localizations.dart';
import '../ui/glass_chip.dart';
import '../ui/glow_backdrop.dart';
import '../ui/tokens.dart';

/// Generic legal-document viewer. Loads a plain-text asset from
/// `assets/legal/` and renders it on the brand cream backdrop with
/// the heading rendered in Playfair italic so the legal pages still
/// feel like they belong to Lumi Studio (not a stock WebView).
///
/// Two pages route through here today: Terms of Service and Privacy
/// Policy. The text source files are copied verbatim from V1's
/// `docs/{terms_of_service,privacy_policy}.txt` with `LumiStudio` →
/// `Lumi Studio` and the effective date refreshed for the v3 launch.
///
/// Document body is plain text — no Markdown — so we rely on the
/// source files' own line-break rhythm (numbered sections, blank
/// lines between paragraphs) for visual structure. If we later move
/// to Markdown we can swap in `flutter_markdown` without touching the
/// callers.
class LegalScreen extends StatefulWidget {
  /// Heading shown in the top bar, e.g. "Terms of Service".
  final String title;

  /// Path under `assets/` to load. e.g.
  /// `assets/legal/terms_of_service.txt`.
  final String assetPath;

  const LegalScreen({
    super.key,
    required this.title,
    required this.assetPath,
  });

  @override
  State<LegalScreen> createState() => _LegalScreenState();
}

class _LegalScreenState extends State<LegalScreen> {
  late final Future<String> _bodyFuture;

  @override
  void initState() {
    super.initState();
    _bodyFuture = rootBundle.loadString(widget.assetPath);
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: Stack(
        fit: StackFit.expand,
        children: [
          const GlowBackdrop(),
          SafeArea(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                _Header(title: widget.title),
                Expanded(
                  child: FutureBuilder<String>(
                    future: _bodyFuture,
                    builder: (context, snap) {
                      if (snap.connectionState != ConnectionState.done) {
                        return Center(
                          child: SizedBox(
                            width: 28,
                            height: 28,
                            child: CircularProgressIndicator(
                              strokeWidth: 2.4,
                              valueColor: AlwaysStoppedAnimation<Color>(
                                  brand.accent),
                            ),
                          ),
                        );
                      }
                      if (snap.hasError) {
                        return Center(
                          child: Padding(
                            padding: const EdgeInsets.all(AppSpace.xl),
                            child: Text(
                              AppLocalizations.of(context)!.legalLoadError,
                              textAlign: TextAlign.center,
                              style: AppText.bodySoft(),
                            ),
                          ),
                        );
                      }
                      return _LegalBody(text: snap.data ?? '');
                    },
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// Top bar — back button + title in Urbanist, no card chrome (legal
/// pages should feel calm, not chip-decorated).
class _Header extends StatelessWidget {
  final String title;
  const _Header({required this.title});

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(
          AppSpace.lg, AppSpace.sm, AppSpace.lg, AppSpace.md),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          GlassChip(
            icon: Icons.arrow_back_rounded,
            onTap: () => Navigator.of(context).maybePop(),
            // App-wide back-chip standard: 44/20.
            size: 44,
            iconSize: 20,
          ),
          const SizedBox(width: AppSpace.md),
          Expanded(
            child: Text(
              title,
              style: GoogleFonts.urbanist(
                fontSize: 18,
                fontWeight: FontWeight.w600,
                color: brand.ink,
                letterSpacing: -0.2,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// The scrollable text body. The source files use blank-line-separated
/// paragraphs and numbered headings (`1. ELIGIBILITY` style) so we let
/// Flutter's default text wrapping handle layout — no need to parse.
/// First two non-empty lines are the document title + effective date,
/// rendered as a hero block in Playfair italic; the rest streams as a
/// single Text widget for cheap rendering even at 100+ paragraphs.
class _LegalBody extends StatelessWidget {
  final String text;
  const _LegalBody({required this.text});

  @override
  Widget build(BuildContext context) {
    final lines = text.split('\n');
    String? heroTitle;
    String? heroDate;
    int bodyStart = 0;
    for (var i = 0; i < lines.length; i++) {
      final ln = lines[i].trim();
      if (ln.isEmpty) continue;
      if (heroTitle == null) {
        heroTitle = ln;
      } else if (heroDate == null) {
        heroDate = ln;
        bodyStart = i + 1;
        break;
      }
    }
    final body = lines.sublist(bodyStart).join('\n').trim();

    return ListView(
      physics: const BouncingScrollPhysics(),
      padding: const EdgeInsets.fromLTRB(
          AppSpace.xl, AppSpace.md, AppSpace.xl, AppSpace.xxl + 80),
      children: [
        if (heroTitle != null)
          Text(
            heroTitle,
            style: GoogleFonts.playfairDisplay(
              color: brand.ink,
              fontSize: 28,
              fontWeight: FontWeight.w900,
              fontStyle: FontStyle.italic,
              height: 1.05,
              letterSpacing: -0.4,
            ),
          ),
        if (heroDate != null) ...[
          const SizedBox(height: AppSpace.xs),
          Text(
            heroDate,
            style: GoogleFonts.urbanist(
              fontSize: 13,
              fontWeight: FontWeight.w500,
              color: brand.inkSoft,
              letterSpacing: 0.3,
            ),
          ),
        ],
        const SizedBox(height: AppSpace.xl),
        SelectableText(
          body,
          style: GoogleFonts.urbanist(
            fontSize: 14,
            fontWeight: FontWeight.w400,
            color: brand.ink.withValues(alpha: 0.86),
            height: 1.55,
            letterSpacing: 0.05,
          ),
        ),
      ],
    );
  }
}
