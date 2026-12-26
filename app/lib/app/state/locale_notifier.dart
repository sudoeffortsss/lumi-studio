import 'dart:ui' show Locale, PlatformDispatcher;

import 'package:flutter/widgets.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Holds the user's language preference and exposes it to both
/// MaterialApp (for ARB localization) and ApiClient (for the
/// `Accept-Language` request header on server-driven content).
///
/// State model:
///   - `_override == null` → follow the system locale (resolving to
///     the nearest [_supported] code, with [_fallback] as ultimate
///     default). MaterialApp.locale = null, system locale flows
///     through Flutter's standard resolution.
///   - `_override == 'en' | 'es'` → user explicitly picked a language
///     in Settings. MaterialApp.locale = Locale(override). Persisted
///     to SharedPreferences so the choice survives cold launches.
///
/// When the override changes, listeners (including the InheritedNotifier
/// wrapper [LocaleScope]) rebuild. Repositories that hold server-driven
/// content (ArchetypeRepository, LookBundleRepository) should refresh
/// themselves so cached EN data doesn't linger after the switch — the
/// language switcher action site does this explicitly.
class LocaleNotifier extends ChangeNotifier {
  /// Storage key for the user's locale override. Keep stable — changing
  /// this would orphan everyone's existing preference.
  static const String _prefsKey = 'app_locale_override';

  /// Supported locale codes. Must match the languages we ship ARB files
  /// for (lib/l10n/app_*.arb) AND the languages the backend has *_es
  /// columns for.
  static const Set<String> _supported = {'en', 'es'};

  static const String _fallback = 'en';

  String? _override;
  bool _loaded = false;

  /// User-chosen language code, or null when following the system.
  String? get override => _override;

  /// True once load() has completed (success or failure). Bootstrap can
  /// gate first paint on this to avoid a flash of the wrong language.
  bool get isLoaded => _loaded;

  /// Locale to feed into MaterialApp.locale. Returns null when no
  /// override is set so MaterialApp resolves via the system locale.
  Locale? get materialLocale =>
      _override == null ? null : Locale(_override!);

  /// Locale code used for the Accept-Language HTTP header. Always
  /// returns one of [_supported] — never null — so the server's
  /// Accept-Language parser has something deterministic to work with.
  ///
  /// Resolution priority:
  ///   1. User override (if set)
  ///   2. First [_supported] match from the platform's locale list
  ///   3. [_fallback]
  String get localeCode {
    if (_override != null) return _override!;
    final platformLocales = PlatformDispatcher.instance.locales;
    for (final loc in platformLocales) {
      final lang = loc.languageCode.toLowerCase();
      if (_supported.contains(lang)) return lang;
    }
    return _fallback;
  }

  /// Value for the Accept-Language HTTP header: [localeCode] plus the
  /// device region when one is known ("es-SV", "en-US"). The backend
  /// derives `users.country` from the region suffix (api/deps.py
  /// `_locale_country`); content-language resolution is unaffected
  /// because the server matches on the primary tag only ("es-SV" → es).
  ///
  /// The region comes from the platform's first preferred locale — on
  /// iOS that reflects the device Region setting — NOT from the
  /// resolved UI language, so a Spanish-UI user whose device list
  /// resolves elsewhere still reports her real region. Region-generic
  /// tags pass through (es-419 → "es-419"): the server keeps the raw
  /// tag and derives no country, by design.
  ///
  /// Do NOT use this for UI-language decisions — compare [localeCode]
  /// instead (e.g. legal_urls.dart does `== 'es'`, which "es-SV" would
  /// silently fail).
  String get acceptLanguage {
    final region = PlatformDispatcher.instance.locale.countryCode;
    if (region == null || region.isEmpty) return localeCode;
    return '$localeCode-${region.toUpperCase()}';
  }

  /// Read the persisted override from SharedPreferences. Failure is
  /// silent (fall back to "follow system"); the user can re-pick in
  /// Settings if their preference was lost.
  Future<void> load() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final stored = prefs.getString(_prefsKey);
      _override = (stored != null && _supported.contains(stored))
          ? stored
          : null;
    } catch (e) {
      debugPrint('LocaleNotifier.load failed: $e');
      _override = null;
    } finally {
      _loaded = true;
      notifyListeners();
    }
  }

  /// Update the override. Pass `null` to clear (follow system again).
  /// Persists asynchronously; UI updates synchronously via
  /// notifyListeners so the language switch feels instant.
  Future<void> setOverride(String? code) async {
    if (code != null && !_supported.contains(code)) {
      debugPrint('LocaleNotifier: unsupported locale "$code" — ignored');
      return;
    }
    if (_override == code) return;
    _override = code;
    notifyListeners();
    try {
      final prefs = await SharedPreferences.getInstance();
      if (code == null) {
        await prefs.remove(_prefsKey);
      } else {
        await prefs.setString(_prefsKey, code);
      }
    } catch (e) {
      debugPrint('LocaleNotifier.setOverride persist failed: $e');
    }
  }
}

/// InheritedNotifier wrapper following the same pattern as
/// ArchetypeScope / LookBundleScope / ProfileScope. Access via
/// `LocaleScope.of(context)`.
class LocaleScope extends InheritedNotifier<LocaleNotifier> {
  const LocaleScope({
    super.key,
    required LocaleNotifier notifier,
    required super.child,
  }) : super(notifier: notifier);

  static LocaleNotifier of(BuildContext context) {
    final scope = context
        .dependOnInheritedWidgetOfExactType<LocaleScope>();
    assert(scope != null, 'LocaleScope missing above this context');
    return scope!.notifier!;
  }
}
