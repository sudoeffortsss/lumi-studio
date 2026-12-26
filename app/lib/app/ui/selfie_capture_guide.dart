import 'package:flutter/material.dart';
import 'package:material_symbols_icons/symbols.dart';

import '../../l10n/app_localizations.dart';
import '../services/selfie_guidance_controller.dart';
import 'glass_chip.dart';
import 'tokens.dart';

/// "All checks pass / ready to shoot" success green for the live oval + status
/// line. F7 is deliberately warm apricot; green is the one universally
/// intuitive "go" signal, so this is a single, semantic addition (iOS system
/// green) used ONLY for the ready state.
const Color kSelfieReadyGreen = Color(0xFF34C759);

/// Persistent pre-capture setup hints shown ON the camera page while the user
/// is framing (not a one-time dialog): remove glasses, sweep hair off the
/// face, find good light — the three things that most improve a selfie →
/// Gemini makeup result.
///
/// Rendered as a lightweight TRANSPARENT caption strip, NOT a card. These are
/// passive, told-once reminders, so they sit quietly on the background (the
/// F7 cream `GlowBackdrop`) rather than inside a heavy frosted slab that reads
/// as a separate pasted sheet. Glasses + hair are static on purpose: they are
/// not ML-detectable (ML Kit has no glasses/occlusion signal), so — like every
/// serious capture SDK — they stay as coaching copy. When LIVE guidance is on
/// ([SelfieGuidanceBanner] drives geometry + lighting in real time), pass
/// `showLighting: false` here so the static "Good light" hint isn't redundant
/// with the live too-dark nudge.
class SelfieSetupHints extends StatelessWidget {
  final bool showLighting;
  const SelfieSetupHints({super.key, this.showLighting = true});

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    // Wrap (not Row) so it degrades gracefully to a second line on the
    // narrowest devices / largest accessibility text instead of overflowing.
    return Wrap(
      alignment: WrapAlignment.center,
      crossAxisAlignment: WrapCrossAlignment.center,
      spacing: AppSpace.md,
      runSpacing: AppSpace.xs,
      children: [
        _Hint(icon: Symbols.eyeglasses_rounded, text: l10n.selfieGuideGlasses),
        _Hint(icon: Icons.face_6_rounded, text: l10n.selfieGuideHair),
        if (showLighting)
          _Hint(icon: Icons.wb_sunny_rounded, text: l10n.selfieGuideLighting),
      ],
    );
  }
}

class _Hint extends StatelessWidget {
  final IconData icon;
  final String text;
  const _Hint({required this.icon, required this.text});

  @override
  Widget build(BuildContext context) {
    // inkSoft for both icon + label: the design system's secondary-text tone,
    // used the same way on the cream background elsewhere (home lead line,
    // try-on eyebrow). Keeps these quiet + subordinate to the live status
    // line, and reuses an existing token (no new tone forked).
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        // Drawn small, so use the small optical size. Flutter defaults to 48.
        Icon(icon, size: 14, opticalSize: 24, color: brand.inkSoft),
        const SizedBox(width: AppSpace.xxs),
        Text(text, style: appText(12, FontWeight.w500, color: brand.inkSoft)),
      ],
    );
  }
}

/// The LIVE, one-line coaching status derived from the camera stream
/// ([SelfieGuidanceController]). Shows exactly one message at a time — the
/// single highest-priority failing check — the same pattern every serious
/// capture SDK (Onfido / FaceTec / Innovatrics) uses. Fades between states so
/// it doesn't flicker. Sits directly on the cream background (no surface), so
/// there's no frosted-on-frosted concern; it's placed ABOVE the static hints.
class SelfieGuidanceBanner extends StatelessWidget {
  final SelfieGuidance state;
  const SelfieGuidanceBanner({super.key, required this.state});

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    // Guidance states use brand.ink (clear, primary). The "too dark" nudge
    // reuses the same warm brand.accent + sun language as the post-capture
    // dim hint, and the all-pass "hold still" is brand.accent (positive,
    // on-brand) — no green forked into the palette.
    final (IconData icon, String text, Color color) = switch (state) {
      SelfieGuidance.searching => (
        Icons.face_rounded,
        l10n.selfieLiveSearching,
        brand.inkSoft,
      ),
      SelfieGuidance.moveCloser => (
        Icons.zoom_in_rounded,
        l10n.selfieLiveMoveCloser,
        brand.ink,
      ),
      SelfieGuidance.moveBack => (
        Icons.zoom_out_rounded,
        l10n.selfieLiveMoveBack,
        brand.ink,
      ),
      SelfieGuidance.center => (
        Icons.center_focus_strong_rounded,
        l10n.selfieLiveCenter,
        brand.ink,
      ),
      SelfieGuidance.lookStraight => (
        Icons.visibility_rounded,
        l10n.selfieLiveLookStraight,
        brand.ink,
      ),
      SelfieGuidance.tooDark => (
        Icons.wb_sunny_rounded,
        l10n.selfieLiveTooDark,
        brand.accent,
      ),
      SelfieGuidance.holdStill => (
        Icons.check_circle_rounded,
        l10n.selfieLiveHoldStill,
        kSelfieReadyGreen,
      ),
    };
    return AnimatedSwitcher(
      duration: const Duration(milliseconds: 200),
      child: Row(
        key: ValueKey(state),
        mainAxisSize: MainAxisSize.min,
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Icon(icon, size: 18, color: color),
          const SizedBox(width: AppSpace.xs),
          Flexible(
            child: Text(
              text,
              textAlign: TextAlign.center,
              style: appText(15, FontWeight.w600, color: color),
            ),
          ),
        ],
      ),
    );
  }
}

/// Fixed oval guide painted on top of the live viewfinder — the "fit your face
/// here" target. Screen-space + non-interactive; the user positions their face
/// into it (banking/KYC pattern), so it needs no mapping from ML Kit face
/// coordinates. Turns from a soft white stroke to an apricot glow when all
/// live checks pass. No dark scrim behind it: the stroke reads on the live
/// feed on its own.
class SelfieOvalOverlay extends StatelessWidget {
  final bool ready;
  const SelfieOvalOverlay({super.key, required this.ready});

  @override
  Widget build(BuildContext context) {
    return IgnorePointer(
      child: CustomPaint(
        size: Size.infinite,
        painter: _OvalGuidePainter(ready: ready),
      ),
    );
  }
}

/// A small camera-control toggle for the selfie screens' top-right corner
/// (auto-capture / fill-light). Reuses the app's [GlassChip] pebble verbatim —
/// same 44/20 size as the back chip — so it never forks the glass language;
/// the only state signal is the icon (on/off variant) tinting to
/// brand.accentHi when active. Sits on the cream GlowBackdrop, not on a
/// frosted surface, so there's no frosted-on-frosted concern.
class CameraToggleChip extends StatelessWidget {
  final IconData iconOn;
  final IconData iconOff;
  final bool active;
  final VoidCallback onTap;
  final String semanticLabel;
  final double size;
  final double iconSize;
  const CameraToggleChip({
    super.key,
    required this.iconOn,
    required this.iconOff,
    required this.active,
    required this.onTap,
    required this.semanticLabel,
    this.size = 44,
    this.iconSize = 20,
  });

  @override
  Widget build(BuildContext context) {
    // Semantics so VoiceOver announces the control + its on/off state (the
    // GlassChip itself is a bare gesture+icon with no a11y). The icon also
    // swaps glyph on/off (not just tint) so the state reads visually too.
    return Semantics(
      label: semanticLabel,
      button: true,
      toggled: active,
      child: GlassChip(
        icon: active ? iconOn : iconOff,
        iconColor: active ? brand.accentHi : Colors.white,
        size: size,
        iconSize: iconSize,
        onTap: onTap,
      ),
    );
  }
}

class _OvalGuidePainter extends CustomPainter {
  final bool ready;
  _OvalGuidePainter({required this.ready});

  @override
  void paint(Canvas canvas, Size size) {
    final rect = Rect.fromCenter(
      center: Offset(size.width / 2, size.height / 2),
      width: size.width * 0.68,
      height: size.height * 0.82,
    );
    if (ready) {
      final glow = Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 6
        ..color = kSelfieReadyGreen.withValues(alpha: 0.35)
        ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 6);
      canvas.drawOval(rect, glow);
    }
    final stroke = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = ready ? 2.6 : 2.0
      ..color = ready ? kSelfieReadyGreen : Colors.white.withValues(alpha: 0.72);
    canvas.drawOval(rect, stroke);
  }

  @override
  bool shouldRepaint(_OvalGuidePainter oldDelegate) =>
      oldDelegate.ready != ready;
}
