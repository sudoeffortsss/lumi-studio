import 'dart:async';

import 'package:flutter/material.dart';

import '../../l10n/app_localizations.dart';
import '../state/entitlement_store.dart';
import 'tokens.dart';

/// B-line quick-feedback capsule shown on [FullLookScreen] after a
/// generation result.
///
/// This is **pure product-feedback collection** — it NEVER grants a bonus and
/// NEVER touches `feedback_submitted_at` (that is the rewarded full survey,
/// A-line). The thumbs are a sentiment signal recorded via
/// [EntitlementStore.submitQuickFeedback]; they are NOT the save-to-portfolio
/// favorite (that stays on the Save chip). A 👍 MAY additionally favorite the
/// look for convenience via [onLike], but the sentiment is always the record.
///
/// Visual: reuses the [LumiCapsule] material exactly — solid `brand.accentHi`
/// pill, `AppRadius.pill`, the same drop shadow, white content. No blur, no new
/// opacity tone, so it never forks the notification language or stacks one
/// frosted layer on another when it floats over the photo.
///
/// Lifecycle: the parent decides whether to mount this at all. It auto-shows on
/// each result the user can act on, suppressed by TWO persisted latches:
///   - a per-result one — once the user acts on a result (👍/👎/note, via
///     [onActed]), THAT result never re-shows its capsule;
///   - a global one — tapping ✕ ([onDismissPersistent]) stops the capsule on
///     ALL future results (the Home entry stays the manual path).
/// Within its own lifetime the capsule owns three phases — prompt → thanks →
/// gone — so once the user answers it collapses itself for the current view.
class ResultFeedbackCapsule extends StatefulWidget {
  const ResultFeedbackCapsule({
    super.key,
    required this.templateId,
    this.generationId,
    required this.onDismissPersistent,
    this.onActed,
    this.onLike,
  });

  /// The rendered look's id — 1:1 with `templates.id`, sent as `template_id`.
  final String templateId;

  /// The `generations` row id when a completed generation backs this result
  /// (live job or historical item). Null while browsing.
  final String? generationId;

  /// Called when the user taps ✕ to dismiss. The parent persists
  /// [EntitlementStore.markResultFeedbackCapsuleDismissed] so the capsule stops
  /// auto-showing on future results (the Home entry stays the manual path).
  final VoidCallback? onDismissPersistent;

  /// Called when the user takes ANY action (thumb up/down or a note) on THIS
  /// result. The parent persists it per-result so this exact result never
  /// re-shows the capsule, while other results still can.
  final VoidCallback? onActed;

  /// Optional convenience: called on 👍 to also favorite the look. Wired by the
  /// parent to favorite only when the look is not already saved, so the thumb
  /// never un-favorites. Null when favoriting isn't applicable (nothing to save
  /// yet, or already saved).
  final VoidCallback? onLike;

  @override
  State<ResultFeedbackCapsule> createState() => _ResultFeedbackCapsuleState();
}

enum _Phase { prompt, thanks, gone }

class _ResultFeedbackCapsuleState extends State<ResultFeedbackCapsule> {
  _Phase _phase = _Phase.prompt;
  String? _sentiment;
  Timer? _thanksTimer;

  @override
  void dispose() {
    _thanksTimer?.cancel();
    super.dispose();
  }

  void _record({String? sentiment, String? message}) {
    if (sentiment != null) _sentiment = sentiment;
    // Fire-and-forget, fail-soft — a dropped note must never interrupt the
    // user looking at their result.
    EntitlementScope.of(context).submitQuickFeedback(
      templateId: widget.templateId,
      generationId: widget.generationId,
      sentiment: _sentiment,
      message: message,
    );
    // Persist that this result has been acted on so it never re-prompts.
    widget.onActed?.call();
    _toThanks();
  }

  void _toThanks() {
    setState(() => _phase = _Phase.thanks);
    _thanksTimer?.cancel();
    _thanksTimer = Timer(const Duration(milliseconds: 1800), () {
      if (!mounted) return;
      setState(() => _phase = _Phase.gone);
    });
  }

  void _onThumbUp() {
    widget.onLike?.call();
    _record(sentiment: 'up');
  }

  void _onThumbDown() => _record(sentiment: 'down');

  Future<void> _openNoteSheet() async {
    final message = await showModalBottomSheet<String>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (_) => _QuickNoteSheet(sentiment: _sentiment),
    );
    if (!mounted) return;
    if (message == null || message.trim().isEmpty) return;
    _record(message: message.trim());
  }

  void _dismiss() {
    widget.onDismissPersistent?.call();
    setState(() => _phase = _Phase.gone);
  }

  @override
  Widget build(BuildContext context) {
    if (_phase == _Phase.gone) return const SizedBox.shrink();
    final l10n = AppLocalizations.of(context)!;

    final Widget content = _phase == _Phase.thanks
        ? Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(Icons.check_rounded, color: Colors.white, size: 18),
              const SizedBox(width: AppSpace.sm),
              Flexible(
                child: Text(
                  l10n.resultFeedbackThanks,
                  softWrap: true,
                  style: appText(13, FontWeight.w600, color: Colors.white),
                ),
              ),
            ],
          )
        : Row(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.center,
            children: [
              Flexible(
                child: Text(
                  l10n.resultFeedbackPrompt,
                  softWrap: true,
                  style: appText(13, FontWeight.w600, color: Colors.white),
                ),
              ),
              const SizedBox(width: AppSpace.sm),
              _IconBtn(
                icon: Icons.thumb_up_alt_outlined,
                semantic: l10n.resultFeedbackThumbsUp,
                onTap: _onThumbUp,
              ),
              const SizedBox(width: 2),
              _IconBtn(
                icon: Icons.thumb_down_alt_outlined,
                semantic: l10n.resultFeedbackThumbsDown,
                onTap: _onThumbDown,
              ),
              const SizedBox(width: AppSpace.sm),
              GestureDetector(
                onTap: _openNoteSheet,
                behavior: HitTestBehavior.opaque,
                child: Text(
                  l10n.resultFeedbackTellMore,
                  style: appText(
                    12,
                    FontWeight.w700,
                    color: Colors.white,
                  ).copyWith(decoration: TextDecoration.underline),
                ),
              ),
              const SizedBox(width: AppSpace.sm),
              GestureDetector(
                onTap: _dismiss,
                behavior: HitTestBehavior.opaque,
                child: const Icon(Icons.close, color: Colors.white, size: 16),
              ),
            ],
          );

    return Material(
      color: Colors.transparent,
      child: Container(
        padding: const EdgeInsets.symmetric(
          horizontal: AppSpace.md,
          vertical: AppSpace.sm,
        ),
        decoration: BoxDecoration(
          // Same tone/shadow as LumiCapsule (primary) so the two read as one
          // notification material — no new opacity value introduced.
          color: brand.accentHi,
          borderRadius: BorderRadius.circular(AppRadius.pill),
          boxShadow: [
            BoxShadow(
              color: Colors.black.withValues(alpha: 0.18),
              blurRadius: 18,
              offset: const Offset(0, 6),
            ),
          ],
        ),
        child: content,
      ),
    );
  }
}

class _IconBtn extends StatelessWidget {
  const _IconBtn({
    required this.icon,
    required this.semantic,
    required this.onTap,
  });

  final IconData icon;
  final String semantic;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      label: semantic,
      child: GestureDetector(
        onTap: onTap,
        behavior: HitTestBehavior.opaque,
        child: Padding(
          padding: const EdgeInsets.all(4),
          child: Icon(icon, color: Colors.white, size: 18),
        ),
      ),
    );
  }
}

/// Compact free-text sheet for the "tell us more" affordance. Returns the typed
/// note via `Navigator.pop`, or null when closed without sending. Solid surface
/// (not frosted): it is a full modal over the screen, not a band stacked on
/// the frosted bottom panel.
class _QuickNoteSheet extends StatefulWidget {
  const _QuickNoteSheet({this.sentiment});
  final String? sentiment;

  @override
  State<_QuickNoteSheet> createState() => _QuickNoteSheetState();
}

class _QuickNoteSheetState extends State<_QuickNoteSheet> {
  final TextEditingController _controller = TextEditingController();

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final viewInsets = MediaQuery.of(context).viewInsets.bottom;
    return Padding(
      padding: EdgeInsets.only(bottom: viewInsets),
      child: Container(
        decoration: BoxDecoration(
          color: brand.card,
          borderRadius: const BorderRadius.vertical(top: Radius.circular(24)),
        ),
        padding: const EdgeInsets.fromLTRB(
          AppSpace.lg,
          AppSpace.lg,
          AppSpace.lg,
          AppSpace.lg,
        ),
        child: SafeArea(
          top: false,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                l10n.resultFeedbackPrompt,
                style: appText(16, FontWeight.w600, color: brand.ink),
              ),
              const SizedBox(height: AppSpace.md),
              TextField(
                controller: _controller,
                autofocus: true,
                minLines: 2,
                maxLines: 5,
                maxLength: 4000,
                style: appText(15, FontWeight.w500, color: brand.ink),
                decoration: InputDecoration(
                  hintText: l10n.resultFeedbackTellMore,
                  hintStyle: appText(
                    15,
                    FontWeight.w400,
                    color: brand.inkSoft.withValues(alpha: 0.6),
                  ),
                  filled: true,
                  fillColor: Colors.white.withValues(alpha: 0.6),
                  contentPadding: const EdgeInsets.all(14),
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(AppRadius.md),
                    borderSide: BorderSide(color: brand.accent),
                  ),
                  enabledBorder: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(AppRadius.md),
                    borderSide: BorderSide(
                      color: brand.inkSoft.withValues(alpha: 0.3),
                    ),
                  ),
                ),
              ),
              const SizedBox(height: AppSpace.sm),
              Align(
                alignment: Alignment.centerRight,
                child: TextButton(
                  onPressed: () =>
                      Navigator.of(context).pop(_controller.text.trim()),
                  child: Text(
                    l10n.commonDone,
                    style: appText(15, FontWeight.w700, color: brand.accent),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
