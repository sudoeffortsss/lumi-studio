import 'package:flutter/material.dart';

import '../../l10n/app_localizations.dart';
import '../models/feedback_survey.dart';
import '../state/entitlement_store.dart';
import '../state/locale_notifier.dart';
import '../ui/glow_backdrop.dart';
import '../ui/pill_button.dart';
import '../ui/tokens.dart';

/// The feedback survey. Completing the FULL survey once grants +10 free
/// looks, server-side into the additive trial bonus; every later submission is
/// stored but grants nothing. The one-time rule lives entirely on the backend
/// — this screen only renders the verdict it is handed.
///
/// Content is loaded from `assets/feedback_survey.json` via [FeedbackSurvey]
/// (remote-overlaid when available); branching, gating, and submit live here.
///
/// Two entry points:
///   - full audit (default) — every category, diagnostic + suggestion
///   - `suggestionOnly: true` — the "leave a suggestion" entry from Home,
///     which opens straight into the suggestion box
///
/// Pushed as a plain [MaterialPageRoute] (never a ShellRoute — see
/// shell_route.dart invariants).
class FeedbackSurveyScreen extends StatefulWidget {
  const FeedbackSurveyScreen({super.key, this.suggestionOnly = false});

  /// Render only the `suggestion` category (plus the free-text box) instead
  /// of the full diagnostic audit.
  final bool suggestionOnly;

  /// Opens the survey. Returns true when the user submitted, false when
  /// they closed without submitting.
  ///
  /// Deliberately NOT "how many looks were earned": the reward is a
  /// server-side decision with several no-grant outcomes that are not
  /// failures, and the screen already explains each one in place. Callers
  /// that need fresh entitlement should read [EntitlementStore], which
  /// submit() has already updated by the time this resolves.
  static Future<bool> show(
    BuildContext context, {
    bool suggestionOnly = false,
  }) async {
    final submitted = await Navigator.of(context).push<bool>(
      MaterialPageRoute<bool>(
        fullscreenDialog: true,
        builder: (_) => FeedbackSurveyScreen(suggestionOnly: suggestionOnly),
      ),
    );
    return submitted ?? false;
  }

  @override
  State<FeedbackSurveyScreen> createState() => _FeedbackSurveyScreenState();
}

class _FeedbackSurveyScreenState extends State<FeedbackSurveyScreen> {
  FeedbackSurvey? _survey;
  bool _loadFailed = false;

  // questionId -> selected optionIds
  final Map<String, Set<String>> _selected = {};
  // "questionId:optionId" -> free text for an "Other" option
  final Map<String, String> _otherText = {};
  String _message = '';

  bool _submitting = false;
  bool _submitted = false;
  String _outcomeReason = FeedbackSubmitResult.granted;

  bool _loadStarted = false;

  // Loaded here (not initState) because the remote fetch needs
  // EntitlementScope, and InheritedWidget lookups aren't legal in
  // initState. Once-guarded so dependency changes don't refetch.
  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_loadStarted) return;
    _loadStarted = true;
    _load(EntitlementScope.of(context).fetchFeedbackSurvey);
  }

  Future<void> _load(
    Future<Map<String, dynamic>?> Function() fetchRemote,
  ) async {
    try {
      // Remote wins when available so survey copy can be edited without
      // an app release; falls back to the bundled asset offline.
      final s = await FeedbackSurvey.load(fetchRemote: fetchRemote);
      if (mounted) setState(() => _survey = s);
    } catch (_) {
      if (mounted) setState(() => _loadFailed = true);
    }
  }

  /// Visibility and submit operate on the FLAT question list, so categories
  /// stay a pure presentation layer — `showIf` still resolves across
  /// category boundaries and branching behaviour is unchanged.
  List<SurveyQuestion> _visibleQuestions(FeedbackSurvey s) => s.allQuestions
      .where((q) => q.isVisible(_selected))
      .toList(growable: false);

  bool _canSubmit(FeedbackSurvey s) {
    if (_submitting) return false;
    // Deliberately permissive: the survey is repeatable and its main entry
    // point is "open any time and leave one suggestion". Requiring every
    // visible question — which the one-shot V1 did — would make that entry
    // point unusable, since the suggestion box alone is a complete answer.
    if (_message.trim().isNotEmpty) return true;
    return _selected.values.any((set) => set.isNotEmpty);
  }

  void _toggle(SurveyQuestion q, SurveyOption o) {
    setState(() {
      final set = _selected.putIfAbsent(q.id, () => <String>{});
      if (q.multi) {
        if (!set.remove(o.id)) set.add(o.id);
      } else {
        set
          ..clear()
          ..add(o.id);
      }
      // Collapsing a deep-dive's trigger clears its now-hidden answers so a
      // stale selection can't be submitted for a question the user no
      // longer sees.
      _pruneHidden();
    });
  }

  void _pruneHidden() {
    final s = _survey;
    if (s == null) return;
    for (final q in s.allQuestions) {
      if (!q.alwaysShown && !q.isVisible(_selected)) {
        _selected.remove(q.id);
      }
    }
  }

  Future<void> _submit(FeedbackSurvey s) async {
    setState(() => _submitting = true);
    final answers = <String, dynamic>{
      'locale': LocaleScope.of(context).localeCode,
    };
    for (final q in _visibleQuestions(s)) {
      final sel = _selected[q.id];
      if (sel == null || sel.isEmpty) continue;
      answers[q.id] = sel.toList();
      for (final o in q.options) {
        if (o.hasText && sel.contains(o.id)) {
          final t = _otherText['${q.id}:${o.id}']?.trim();
          if (t != null && t.isNotEmpty) answers['${q.id}__${o.id}_text'] = t;
        }
      }
    }
    try {
      final result = await EntitlementScope.of(context)
          .submitFeedbackDetailed(answers, _message);
      if (!mounted) return;
      setState(() {
        _submitting = false;
        _submitted = true;
        _outcomeReason = result.reason;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() => _submitting = false);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(AppLocalizations.of(context)!.surveySendFailed),
        ),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final locale = LocaleScope.of(context).localeCode;
    return Scaffold(
      backgroundColor: Colors.transparent,
      body: Stack(
        children: [
          const Positioned.fill(child: GlowBackdrop()),
          SafeArea(
            child: _submitted
                ? _ThanksView(
                    survey: _survey!,
                    locale: locale,
                    reason: _outcomeReason,
                    onDone: () => Navigator.of(context).pop(true),
                  )
                : _loadFailed
                    ? _CloseOnly(
                        onClose: () => Navigator.of(context).pop(false),
                      )
                    : _survey == null
                        ? const Center(child: CircularProgressIndicator())
                        : _buildForm(_survey!, locale),
          ),
        ],
      ),
    );
  }

  Widget _buildForm(FeedbackSurvey s, String locale) {
    final categories = s.categoriesFor(suggestionOnly: widget.suggestionOnly);
    return Column(
      children: [
        _TopBar(onClose: () => Navigator.of(context).pop(false)),
        Expanded(
          child: ListView(
            padding: const EdgeInsets.fromLTRB(
                AppSpace.lg, AppSpace.sm, AppSpace.lg, AppSpace.xl),
            children: [
              Text(s.intro.text(locale), style: AppText.bodySoft()),
              const SizedBox(height: AppSpace.lg),
              for (final cat in categories) ...[
                _CategoryHeader(category: cat, locale: locale),
                for (final q in cat.questions)
                  if (q.isVisible(_selected)) ...[
                    _QuestionBlock(
                      question: q,
                      locale: locale,
                      selected: _selected[q.id] ?? const {},
                      otherText: _otherText,
                      onToggle: (o) => _toggle(q, o),
                      onOtherText: (o, t) => _otherText['${q.id}:${o.id}'] = t,
                    ),
                    const SizedBox(height: AppSpace.lg),
                  ],
              ],
              _FinalBox(
                prompt: s.finalPrompt.text(locale),
                placeholder: s.finalPlaceholder.text(locale),
                onChanged: (t) => setState(() => _message = t),
              ),
            ],
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(
              AppSpace.lg, AppSpace.sm, AppSpace.lg, AppSpace.lg),
          child: PillButton(
            label: _submitting ? '…' : s.submitCta.text(locale),
            onPressed: _canSubmit(s) ? () => _submit(s) : null,
          ),
        ),
      ],
    );
  }
}

class _TopBar extends StatelessWidget {
  const _TopBar({required this.onClose});
  final VoidCallback onClose;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding:
          const EdgeInsets.fromLTRB(AppSpace.sm, AppSpace.sm, AppSpace.sm, 0),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Padding(
            padding: const EdgeInsets.only(left: AppSpace.sm),
            child: Text(
              AppLocalizations.of(context)!.surveyTitle,
              style: appText(20, FontWeight.w600, color: brand.ink),
            ),
          ),
          IconButton(
            icon: Icon(Icons.close_rounded, color: brand.inkSoft),
            onPressed: onClose,
          ),
        ],
      ),
    );
  }
}

/// Section break above each category: the same 0.5px `brand.ink @ 0.08`
/// hairline the Settings sheet uses, then the category name as an eyebrow
/// and its optional blurb. Reuses the existing rule weight/tone rather than
/// introducing a second divider treatment.
class _CategoryHeader extends StatelessWidget {
  const _CategoryHeader({required this.category, required this.locale});

  final SurveyCategory category;
  final String locale;

  @override
  Widget build(BuildContext context) {
    final title = category.title?.text(locale);
    final blurb = category.blurb?.text(locale);
    // A legacy v1 document lifts into one untitled category — nothing to
    // announce, so the whole header collapses rather than drawing a bare rule.
    if (title == null && blurb == null) return const SizedBox.shrink();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Container(height: 0.5, color: brand.ink.withValues(alpha: 0.08)),
        const SizedBox(height: AppSpace.lg),
        if (title != null) Text(title, style: AppText.eyebrow()),
        if (blurb != null) ...[
          const SizedBox(height: 6),
          Text(blurb, style: AppText.label()),
        ],
        const SizedBox(height: AppSpace.md),
      ],
    );
  }
}

class _QuestionBlock extends StatelessWidget {
  const _QuestionBlock({
    required this.question,
    required this.locale,
    required this.selected,
    required this.otherText,
    required this.onToggle,
    required this.onOtherText,
  });

  final SurveyQuestion question;
  final String locale;
  final Set<String> selected;
  final Map<String, String> otherText;
  final void Function(SurveyOption) onToggle;
  final void Function(SurveyOption, String) onOtherText;

  @override
  Widget build(BuildContext context) {
    // A showIf-gated question is a follow-up to the lead question above it.
    // Indenting it and softening the prompt colour makes that parent/child
    // relationship legible without a second card surface.
    final isSub = !question.alwaysShown;
    return Padding(
      padding: EdgeInsets.only(left: isSub ? AppSpace.lg : 0),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            question.prompt.text(locale),
            style: appText(15, FontWeight.w600,
                color: isSub ? brand.inkSoft : brand.ink),
          ),
          if (question.subtitle != null) ...[
            const SizedBox(height: 4),
            Text(question.subtitle!.text(locale), style: AppText.label()),
          ],
          const SizedBox(height: AppSpace.sm),
          for (final o in question.options) ...[
            _OptionPill(
              label: o.label.text(locale),
              selected: selected.contains(o.id),
              onTap: () => onToggle(o),
            ),
            if (o.hasText && selected.contains(o.id))
              Padding(
                padding: const EdgeInsets.only(top: 6, bottom: 2),
                child: TextField(
                  minLines: 1,
                  maxLines: 3,
                  style: appText(15, FontWeight.w600, color: brand.ink),
                  onChanged: (t) => onOtherText(o, t),
                  decoration: _fieldDecoration(
                    AppLocalizations.of(context)!.surveyOtherHint,
                    contentPadding: const EdgeInsets.symmetric(
                        horizontal: 14, vertical: 10),
                  ),
                ),
              ),
            const SizedBox(height: 8),
          ],
        ],
      ),
    );
  }
}

/// Shared input chrome for both text fields on this screen, so the hint
/// tone / fill / border weights can't drift apart between them.
InputDecoration _fieldDecoration(
  String hint, {
  required EdgeInsets contentPadding,
}) =>
    InputDecoration(
      hintText: hint,
      hintStyle: appText(15, FontWeight.w400,
          color: brand.inkSoft.withValues(alpha: 0.6)),
      filled: true,
      fillColor: Colors.white.withValues(alpha: 0.6),
      contentPadding: contentPadding,
      border: OutlineInputBorder(
        borderRadius: BorderRadius.circular(AppRadius.md),
        borderSide: BorderSide(color: brand.accent),
      ),
      enabledBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(AppRadius.md),
        borderSide: BorderSide(color: brand.inkSoft.withValues(alpha: 0.3)),
      ),
    );

class _OptionPill extends StatelessWidget {
  const _OptionPill({
    required this.label,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final base = appText(14, FontWeight.w500, color: brand.ink);
    return GestureDetector(
      onTap: onTap,
      behavior: HitTestBehavior.opaque,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 120),
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
        decoration: BoxDecoration(
          color: selected
              ? brand.accent.withValues(alpha: 0.16)
              : Colors.white.withValues(alpha: 0.55),
          borderRadius: BorderRadius.circular(AppRadius.md),
          border: Border.all(
            color:
                selected ? brand.accent : brand.inkSoft.withValues(alpha: 0.22),
            width: selected ? 1.5 : 1,
          ),
        ),
        child: Row(
          children: [
            Icon(
              selected ? Icons.check_circle_rounded : Icons.circle_outlined,
              size: 20,
              color:
                  selected ? brand.accent : brand.inkSoft.withValues(alpha: 0.5),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Text(
                label,
                style: selected
                    ? base.copyWith(fontWeight: FontWeight.w600).vf
                    : base,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _FinalBox extends StatelessWidget {
  const _FinalBox({
    required this.prompt,
    required this.placeholder,
    required this.onChanged,
  });

  final String prompt;
  final String placeholder;
  final ValueChanged<String> onChanged;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(prompt, style: appText(15, FontWeight.w600, color: brand.ink)),
        const SizedBox(height: AppSpace.sm),
        TextField(
          minLines: 3,
          maxLines: 6,
          maxLength: 4000,
          style: appText(15, FontWeight.w600, color: brand.ink),
          onChanged: onChanged,
          decoration: _fieldDecoration(
            placeholder,
            contentPadding: const EdgeInsets.all(14),
          ),
        ),
      ],
    );
  }
}

class _ThanksView extends StatelessWidget {
  const _ThanksView({
    required this.survey,
    required this.locale,
    required this.reason,
    required this.onDone,
  });

  final FeedbackSurvey survey;
  final String locale;
  final String reason;
  final VoidCallback onDone;

  /// Outcome copy for the server's verdict.
  ///
  ///   - granted        → the +10 success copy, authored in the survey doc
  ///   - already_submitted → a brief "you already did this, thank you" note
  ///   - unknown_user / anything else that stored nothing → send-failed copy
  String _note(AppLocalizations l10n) {
    switch (reason) {
      case FeedbackSubmitResult.alreadySubmitted:
        return l10n.surveyAlreadyDone;
      case FeedbackSubmitResult.unknownUser:
        return l10n.surveySendFailed;
      default:
        return survey.thanks.text(locale);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    // An unknown_user (internal error) stored nothing useful, so showing a
    // green tick there would read as success — use a neutral marker instead.
    // Both granted and already_submitted are genuine landings.
    final positive = reason != FeedbackSubmitResult.unknownUser;
    return Padding(
      padding: const EdgeInsets.all(AppSpace.xl),
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Icon(
            positive
                ? Icons.check_circle_rounded
                : Icons.error_outline_rounded,
            size: 64,
            color: positive ? brand.accent : brand.inkSoft,
          ),
          const SizedBox(height: AppSpace.lg),
          Text(
            _note(l10n),
            textAlign: TextAlign.center,
            style: appText(20, FontWeight.w600, color: brand.ink),
          ),
          const SizedBox(height: AppSpace.xl),
          PillButton(
            label: AppLocalizations.of(context)!.commonDone,
            onPressed: onDone,
          ),
        ],
      ),
    );
  }
}

class _CloseOnly extends StatelessWidget {
  const _CloseOnly({required this.onClose});
  final VoidCallback onClose;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(AppSpace.xl),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Text(l10n.surveyUnavailable,
                textAlign: TextAlign.center, style: AppText.bodySoft()),
            const SizedBox(height: AppSpace.lg),
            PillButton(label: l10n.commonClose, onPressed: onClose),
          ],
        ),
      ),
    );
  }
}
