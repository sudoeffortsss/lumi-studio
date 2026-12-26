import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../l10n/app_localizations.dart';
import '../state/profile_store.dart';
import 'frosted_card.dart';
import 'lumi_top_banner.dart';
import 'pill_button.dart';
import 'tokens.dart';

/// SharedPreferences key — set to `true` once the user has either saved
/// a creator handle or dismissed the Home "For creators" card. Either
/// way the card stops appearing. Shared between [showCreatorHandlesSheet]
/// (which sets it on a successful save) and the Home card (which reads
/// it on build and sets it on dismiss).
const String creatorCardDismissedPrefKey = 'creator_card_dismissed';

/// Opens the creator-handle capture sheet as a modal bottom sheet.
///
/// Returns `true` if the user saved a handle, or `null` if they
/// dismissed the sheet without saving. Callers that only want to open
/// the sheet (e.g. the Settings row) can ignore the result.
Future<bool?> showCreatorHandlesSheet(BuildContext context) {
  return showModalBottomSheet<bool>(
    context: context,
    backgroundColor: Colors.transparent,
    isScrollControlled: true,
    builder: (_) => const _CreatorHandlesSheet(),
  );
}

/// Bottom sheet for capturing the user's creator identity — which
/// platform they create on plus their handle. Opened from the Settings
/// "For creators" row and the Home "For creators" card. Pre-fills from
/// the server on open; the primary CTA saves the (platform, handle)
/// pair.
///
/// Platform selection is a row of animated chips (TikTok / Instagram /
/// YouTube / Other). Picking "Other" reveals a free-text field so the
/// user can name any platform. The Save CTA stays disabled until the
/// entry is valid.
///
/// Fail-soft: if the pre-fill GET fails (offline, or the backend
/// endpoint not yet deployed) the sheet still opens with defaults, so
/// the UI is fully testable independently of the backend.
class _CreatorHandlesSheet extends StatefulWidget {
  const _CreatorHandlesSheet();

  @override
  State<_CreatorHandlesSheet> createState() => _CreatorHandlesSheetState();
}

class _CreatorHandlesSheetState extends State<_CreatorHandlesSheet> {
  /// The three first-class platforms. Keys are what gets stored in
  /// users.social_platform; display names are brand names (not
  /// localized). "Other" is handled separately via [_otherKey].
  static const Map<String, String> _knownPlatforms = {
    'tiktok': 'TikTok',
    'instagram': 'Instagram',
    'youtube': 'YouTube',
  };
  static const String _otherKey = 'other';

  final _handle = TextEditingController();
  final _customPlatform = TextEditingController();

  /// The selected chip: a key from [_knownPlatforms], or [_otherKey].
  /// Defaults to TikTok — most LATAM beauty creators are TikTok-first.
  String _selected = 'tiktok';

  /// Set once the user taps any platform chip. Guards [_load]'s
  /// background pre-fill from overwriting a platform the user already
  /// picked while the fetch was still in flight.
  bool _platformTouched = false;
  bool _saving = false;
  bool _didLoad = false;

  @override
  void initState() {
    super.initState();
    // Rebuild on every keystroke so the Save CTA enables/disables live.
    _handle.addListener(_onFieldChanged);
    _customPlatform.addListener(_onFieldChanged);
  }

  void _onFieldChanged() {
    if (mounted) setState(() {});
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // ProfileScope.of() is unsafe in initState; didChangeDependencies
    // is the first place inherited widgets are reachable.
    if (!_didLoad) {
      _didLoad = true;
      _load();
    }
  }

  /// Pre-fills the sheet with any previously-saved handle. Runs in the
  /// background: the sheet's chips and fields are interactive from the
  /// first frame and are NEVER gated on this network call — a slow
  /// fetch must not lock the UI. The writes below are guarded so a
  /// late response can't clobber input the user already started.
  Future<void> _load() async {
    try {
      final saved = await ProfileScope.of(context).loadCreatorHandle();
      if (!mounted) return;
      setState(() {
        // Only fill the handle if the user hasn't typed anything yet.
        if (saved.handle != null && _handle.text.isEmpty) {
          _handle.text = saved.handle!;
        }
        // Only apply the saved platform if the user hasn't picked one.
        final p = saved.platform;
        if (!_platformTouched && p != null) {
          if (_knownPlatforms.containsKey(p)) {
            _selected = p;
          } else if (p.isNotEmpty) {
            // A custom platform from a previous save → reopen on "Other".
            _selected = _otherKey;
            if (_customPlatform.text.isEmpty) _customPlatform.text = p;
          }
        }
      });
    } catch (_) {
      // Fail-soft: the sheet stays fully usable with defaults.
    }
  }

  /// The platform string to persist: the chip key, or the typed custom
  /// platform when "Other" is selected.
  String get _resolvedPlatform =>
      _selected == _otherKey ? _customPlatform.text.trim() : _selected;

  /// Save is allowed only once the entry is complete: a handle, and —
  /// when "Other" is picked — a platform name to go with it.
  bool get _canSave {
    if (_saving) return false;
    if (_handle.text.trim().isEmpty) return false;
    if (_selected == _otherKey && _customPlatform.text.trim().isEmpty) {
      return false;
    }
    return true;
  }

  Future<void> _save() async {
    final l10n = AppLocalizations.of(context)!;
    setState(() => _saving = true);
    try {
      await ProfileScope.of(context).saveCreatorHandle(
        platform: _resolvedPlatform,
        handle: _handle.text.trim(),
      );
      // The user has given their handle — retire the Home "For creators"
      // card so it never nudges them again, regardless of which entry
      // point (Settings row or Home card) opened this sheet.
      try {
        final prefs = await SharedPreferences.getInstance();
        await prefs.setBool(creatorCardDismissedPrefKey, true);
      } catch (_) {
        // Non-fatal: worst case the card shows once more.
      }
      if (!mounted) return;
      // Show the toast before popping — it lives in the app-level
      // banner, so it survives the sheet closing.
      LumiNotifications.show(
        context,
        l10n.creatorHandlesSaved,
        icon: Icons.check_rounded,
      );
      // `true` tells the Home card the handle was saved so it can hide
      // itself immediately without waiting for the next cold start.
      Navigator.of(context).pop(true);
    } catch (_) {
      if (!mounted) return;
      setState(() => _saving = false);
      LumiNotifications.show(
        context,
        l10n.creatorHandlesSaveFailed,
        icon: Icons.error_outline_rounded,
      );
    }
  }

  @override
  void dispose() {
    _handle.removeListener(_onFieldChanged);
    _customPlatform.removeListener(_onFieldChanged);
    _handle.dispose();
    _customPlatform.dispose();
    super.dispose();
  }

  /// The sheet closes itself once the handle is saved. Until then nobody
  /// leaves it, and the banner puts no page on top.
  @override
  Widget build(BuildContext context) =>
      PopScope(canPop: !_saving, child: _sheet(context));

  Widget _sheet(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final isOther = _selected == _otherKey;
    return SafeArea(
      top: false,
      child: Padding(
        padding: EdgeInsets.fromLTRB(
          AppSpace.lg,
          AppSpace.md,
          AppSpace.lg,
          AppSpace.lg + MediaQuery.of(context).viewInsets.bottom,
        ),
        child: SolidCard(
          padding: const EdgeInsets.all(AppSpace.xl),
          // Scrollable so a tall keyboard (the Chinese IME with its
          // candidate bar runs ~26px taller than the Latin keyboard) or
          // CJK line metrics can't overflow the sheet — the content
          // scrolls instead of throwing a bottom-overflow.
          child: SingleChildScrollView(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(l10n.creatorSheetEyebrow, style: AppText.eyebrow()),
                const SizedBox(height: AppSpace.sm),
                // Body copy: black + light weight (2026-05-24).
                Text(
                  l10n.creatorSheetBody,
                  style: appText(
                    17,
                    FontWeight.w300,
                    color: brand.ink,
                    height: 1.45,
                  ),
                ),
                const SizedBox(height: AppSpace.lg),
                // Platform picker — animated chips, all options visible
                // at once. No menu, no overlay.
                Wrap(
                  spacing: AppSpace.sm,
                  runSpacing: AppSpace.sm,
                  children: [
                    for (final entry in _knownPlatforms.entries)
                      _PlatformChip(
                        label: entry.value,
                        selected: _selected == entry.key,
                        enabled: true,
                        onTap: () => setState(() {
                          _selected = entry.key;
                          _platformTouched = true;
                        }),
                      ),
                    _PlatformChip(
                      label: l10n.creatorPlatformOther,
                      selected: isOther,
                      enabled: true,
                      onTap: () => setState(() {
                        _selected = _otherKey;
                        _platformTouched = true;
                      }),
                    ),
                  ],
                ),
                const SizedBox(height: AppSpace.md),
                // "Other" reveals a free-text platform field.
                // AnimatedSize makes the reveal smooth, not a hard pop.
                AnimatedSize(
                  duration: const Duration(milliseconds: 200),
                  curve: Curves.easeOut,
                  alignment: Alignment.topCenter,
                  child: isOther
                      ? Padding(
                          padding:
                              const EdgeInsets.only(bottom: AppSpace.md),
                          child: _SheetTextField(
                            controller: _customPlatform,
                            hint: l10n.creatorPlatformHint,
                            enabled: true,
                            maxLength: 30,
                          ),
                        )
                      : const SizedBox(width: double.infinity),
                ),
                _SheetTextField(
                  controller: _handle,
                  hint: l10n.creatorSheetHandleHint,
                  enabled: true,
                  prefixText: '@',
                ),
                const SizedBox(height: AppSpace.lg),
                PillButton(
                  label: l10n.commonSave,
                  onPressed: _canSave ? _save : null,
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// A single platform option in [_CreatorHandlesSheet]'s picker — a pill
/// that animates its fill + text colour on selection, so switching
/// platforms feels immediate instead of opening a menu.
class _PlatformChip extends StatelessWidget {
  final String label;
  final bool selected;
  final bool enabled;
  final VoidCallback onTap;

  const _PlatformChip({
    required this.label,
    required this.selected,
    required this.enabled,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: enabled ? onTap : null,
      behavior: HitTestBehavior.opaque,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 160),
        curve: Curves.easeOut,
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 9),
        decoration: BoxDecoration(
          color: selected
              ? brand.accentHi
              : brand.ink.withValues(alpha: 0.05),
          borderRadius: BorderRadius.circular(AppRadius.pill),
          // Border is always present; only its colour animates, so the
          // chip never changes size between states.
          border: Border.all(
            color: selected
                ? Colors.transparent
                : brand.ink.withValues(alpha: 0.08),
          ),
        ),
        child: AnimatedDefaultTextStyle(
          duration: const Duration(milliseconds: 160),
          style: appText(
            13,
            FontWeight.w600,
            color: selected ? Colors.white : brand.inkSoft,
          ),
          child: Text(label),
        ),
      ),
    );
  }
}

/// A filled, rounded text field for [_CreatorHandlesSheet]. Used for
/// both the handle (with an "@" prefix) and the "Other" platform name
/// (no prefix).
class _SheetTextField extends StatelessWidget {
  final TextEditingController controller;
  final String hint;
  final bool enabled;
  final String? prefixText;
  final int maxLength;

  const _SheetTextField({
    required this.controller,
    required this.hint,
    required this.enabled,
    this.prefixText,
    this.maxLength = 50,
  });

  @override
  Widget build(BuildContext context) {
    OutlineInputBorder borderless() => OutlineInputBorder(
          borderRadius: BorderRadius.circular(AppRadius.md),
          borderSide: BorderSide.none,
        );
    return TextField(
      controller: controller,
      enabled: enabled,
      autocorrect: false,
      enableSuggestions: false,
      maxLength: maxLength,
      cursorColor: brand.accentHi,
      style: appText(15, FontWeight.w600, color: brand.ink),
      decoration: InputDecoration(
        counterText: '',
        isDense: true,
        prefixText: prefixText,
        prefixStyle: appText(15, FontWeight.w600, color: brand.inkSoft),
        hintText: hint,
        hintStyle: appText(
          15,
          FontWeight.w400,
          color: brand.inkSoft.withValues(alpha: 0.6),
        ),
        contentPadding: const EdgeInsets.symmetric(
          horizontal: AppSpace.md,
          vertical: 14,
        ),
        filled: true,
        fillColor: brand.ink.withValues(alpha: 0.04),
        border: borderless(),
        enabledBorder: borderless(),
        // Match enabled so the brief pre-fill loading state is
        // visually identical to the idle field (no border flash).
        disabledBorder: borderless(),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(AppRadius.md),
          borderSide: BorderSide(
            color: brand.accentHi.withValues(alpha: 0.55),
            width: 1.5,
          ),
        ),
      ),
    );
  }
}
