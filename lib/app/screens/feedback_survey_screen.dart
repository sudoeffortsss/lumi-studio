import 'package:flutter/material.dart';

import '../models/feedback_survey.dart';
import '../state/entitlement_store.dart';
import '../state/locale_notifier.dart';
import '../ui/glow_backdrop.dart';
import '../ui/pill_button.dart';
import '../ui/tokens.dart';

/// In-trial dissatisfaction survey. Completing it grants a one-time +2
/// trial generations (server-enforced). Content is loaded from
/// `assets/feedback_survey.json` via [FeedbackSurvey]; branching, gating,
/// and submit live here.
///
/// Pushed as a plain [MaterialPageRoute] (never a ShellRoute — see
/// shell_route.dart invariants) from the surfacing sites (low-trial beat
/// primary, trial-exhausted wall fallback).
class FeedbackSurveyScreen extends StatefulWidget {
  const FeedbackSurveyScreen({super.key});

  /// Returns the bonus granted (2 first time, 0 if already submitted, or
  /// null if the user closed without submitting).
  static Future<int?> show(BuildContext context) {
    return Navigator.of(context).push<int>(
      MaterialPageRoute<int>(
        fullscreenDialog: true,
        builder: (_) => const FeedbackSurveyScreen(),
      ),
    );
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
  int _grantedBonus = 0;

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

  List<SurveyQuestion> _visibleQuestions(FeedbackSurvey s) =>
      s.questions.where((q) => q.isVisible(_selected)).toList(growable: false);

  bool _canSubmit(FeedbackSurvey s) {
    if (_submitting) return false;
    // Every VISIBLE question (triage + any opened deep-dive + feature)
    // needs at least one answer. Triage and feature are always visible, so
    // this also enforces "answered the triage and the wishlist".
    return _visibleQuestions(s)
        .every((q) => (_selected[q.id]?.isNotEmpty ?? false));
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
      _pruneHidden(q);
    });
  }

  void _pruneHidden(SurveyQuestion changed) {
    final s = _survey;
    if (s == null) return;
    for (final q in s.questions) {
      if (!q.alwaysShown && !q.isVisible(_selected)) {
        _selected.remove(q.id);
      }
    }
  }

  Future<void> _submit(FeedbackSurvey s) async {
    setState(() => _submitting = true);
    final answers = <String, dynamic>{'locale': LocaleScope.of(context).localeCode};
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
      final granted = await EntitlementScope.of(context)
          .submitFeedback(answers, _message);
      if (!mounted) return;
      setState(() {
        _submitting = false;
        _submitted = true;
        _grantedBonus = granted;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() => _submitting = false);
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Could not send. Check your connection and try again.'),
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
                    grantedBonus: _grantedBonus,
                    onDone: () => Navigator.of(context).pop(_grantedBonus),
                  )
                : _loadFailed
                    ? _CloseOnly(
                        onClose: () => Navigator.of(context).pop(),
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
    final visible = _visibleQuestions(s);
    return Column(
      children: [
        _TopBar(onClose: () => Navigator.of(context).pop()),
        Expanded(
          child: ListView(
            padding: EdgeInsets.fromLTRB(
                AppSpace.lg, AppSpace.sm, AppSpace.lg, AppSpace.xl),
            children: [
              Text(s.intro.text(locale), style: AppText.bodySoft()),
              const SizedBox(height: AppSpace.lg),
              for (final q in visible) ...[
                _QuestionBlock(
                  question: q,
                  locale: locale,
                  selected: _selected[q.id] ?? const {},
                  otherText: _otherText,
                  onToggle: (o) => _toggle(q, o),
                  onOtherText: (o, t) =>
                      _otherText['${q.id}:${o.id}'] = t,
                ),
                const SizedBox(height: AppSpace.lg),
              ],
              _FinalBox(
                prompt: s.finalPrompt.text(locale),
                placeholder: s.finalPlaceholder.text(locale),
                onChanged: (t) => _message = t,
              ),
            ],
          ),
        ),
        Padding(
          padding: EdgeInsets.fromLTRB(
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
      padding: const EdgeInsets.fromLTRB(AppSpace.sm, AppSpace.sm, AppSpace.sm, 0),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Text('Quick feedback', style: AppText.title()),
          IconButton(
            icon: Icon(Icons.close_rounded, color: brand.inkSoft),
            onPressed: onClose,
          ),
        ],
      ),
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
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(question.prompt.text(locale),
            style: AppText.subtitle().copyWith(color: brand.ink).vf),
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
                style: AppText.body(),
                onChanged: (t) => onOtherText(o, t),
                decoration: InputDecoration(
                  hintText: 'Please specify',
                  hintStyle: AppText.bodySoft(),
                  filled: true,
                  fillColor: Colors.white.withValues(alpha: 0.6),
                  contentPadding: const EdgeInsets.symmetric(
                      horizontal: 14, vertical: 10),
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(AppRadius.md),
                    borderSide: BorderSide(color: brand.accent),
                  ),
                  enabledBorder: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(AppRadius.md),
                    borderSide:
                        BorderSide(color: brand.inkSoft.withValues(alpha: 0.3)),
                  ),
                ),
              ),
            ),
          const SizedBox(height: 8),
        ],
      ],
    );
  }
}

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
            color: selected
                ? brand.accent
                : brand.inkSoft.withValues(alpha: 0.22),
            width: selected ? 1.5 : 1,
          ),
        ),
        child: Row(
          children: [
            Icon(
              selected
                  ? Icons.check_circle_rounded
                  : Icons.circle_outlined,
              size: 20,
              color: selected ? brand.accent : brand.inkSoft.withValues(alpha: 0.5),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Text(
                label,
                style: AppText.body().copyWith(
                  color: brand.ink,
                  fontWeight: selected ? FontWeight.w600 : FontWeight.w400,
                ).vf,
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
        Text(prompt, style: AppText.subtitle().copyWith(color: brand.ink).vf),
        const SizedBox(height: AppSpace.sm),
        TextField(
          minLines: 3,
          maxLines: 6,
          maxLength: 4000,
          style: AppText.body(),
          onChanged: onChanged,
          decoration: InputDecoration(
            hintText: placeholder,
            hintStyle: AppText.bodySoft(),
            filled: true,
            fillColor: Colors.white.withValues(alpha: 0.6),
            contentPadding: const EdgeInsets.all(14),
            border: OutlineInputBorder(
              borderRadius: BorderRadius.circular(AppRadius.md),
              borderSide: BorderSide(color: brand.accent),
            ),
            enabledBorder: OutlineInputBorder(
              borderRadius: BorderRadius.circular(AppRadius.md),
              borderSide: BorderSide(color: brand.inkSoft.withValues(alpha: 0.3)),
            ),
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
    required this.grantedBonus,
    required this.onDone,
  });

  final FeedbackSurvey survey;
  final String locale;
  final int grantedBonus;
  final VoidCallback onDone;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.all(AppSpace.xl),
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Icon(Icons.check_circle_rounded, size: 64, color: brand.accent),
          const SizedBox(height: AppSpace.lg),
          Text(
            grantedBonus > 0
                ? survey.thanks.text(locale)
                : survey.alreadyDoneNote.text(locale),
            textAlign: TextAlign.center,
            style: AppText.subtitle().copyWith(color: brand.ink).vf,
          ),
          const SizedBox(height: AppSpace.xl),
          PillButton(label: 'Done', onPressed: onDone),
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
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(AppSpace.xl),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Text('Feedback is unavailable right now.',
                textAlign: TextAlign.center, style: AppText.bodySoft()),
            const SizedBox(height: AppSpace.lg),
            PillButton(label: 'Close', onPressed: onClose),
          ],
        ),
      ),
    );
  }
}
