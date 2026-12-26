import 'package:flutter/material.dart';
import 'tokens.dart';

class PillButton extends StatelessWidget {
  final String label;
  final VoidCallback? onPressed;
  final bool expand;
  final IconData? trailingIcon;

  /// Shows a spinner in place of the label, and takes no taps.
  final bool busy;
  const PillButton({
    super.key,
    required this.label,
    required this.onPressed,
    this.expand = true,
    this.trailingIcon,
    this.busy = false,
  });

  @override
  Widget build(BuildContext context) {
    final disabled = onPressed == null || busy;
    final child = Container(
      height: 56,
      padding: const EdgeInsets.symmetric(horizontal: 32),
      decoration: BoxDecoration(
        gradient: disabled
            ? null
            : LinearGradient(
                begin: Alignment.centerLeft,
                end: Alignment.centerRight,
                colors: [
                  brand.accentHi,
                  Color.lerp(brand.accentHi, brand.accent, 0.35)!,
                ],
              ),
        color: disabled ? brand.inkSoft.withValues(alpha: 0.25) : null,
        borderRadius: BorderRadius.circular(AppRadius.pill),
        boxShadow: disabled
            ? const []
            : [
                BoxShadow(
                  color: brand.accentHi.withValues(alpha: 0.3),
                  blurRadius: 20,
                  offset: const Offset(0, 8),
                ),
              ],
      ),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.center,
        mainAxisSize: MainAxisSize.min,
        children: [
          if (busy)
            SizedBox.square(
              dimension: 22,
              child: CircularProgressIndicator(
                strokeWidth: 2.4,
                color: brand.accent,
              ),
            )
          else
            Text(label, style: AppText.button()),
          if (trailingIcon != null) ...[
            const SizedBox(width: 8),
            Icon(trailingIcon, color: Colors.white, size: 20),
          ],
        ],
      ),
    );
    return Material(
      color: Colors.transparent,
      child: InkWell(
        borderRadius: BorderRadius.circular(AppRadius.pill),
        onTap: busy ? null : onPressed,
        child: expand ? SizedBox(width: double.infinity, child: child) : child,
      ),
    );
  }
}

class GhostButton extends StatelessWidget {
  final String label;
  final VoidCallback? onPressed;
  const GhostButton({super.key, required this.label, required this.onPressed});

  @override
  Widget build(BuildContext context) {
    return TextButton(
      onPressed: onPressed,
      style: TextButton.styleFrom(
        foregroundColor: brand.ink,
        padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 16),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(AppRadius.pill),
        ),
      ),
      child: Text(label, style: AppText.button().copyWith(color: brand.ink)),
    );
  }
}
