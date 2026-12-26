import 'dart:convert';

import 'package:flutter/widgets.dart';
import 'package:flutter_cache_manager/flutter_cache_manager.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../data/api_client.dart';
import '../models/user_profile.dart';
import 'generations_store.dart';

/// The user's self-reported creator identity: the platform they create
/// on and their handle there. A non-null [handle] flags the user as a
/// potential content creator (distribution signal). See
/// [ProfileStore.loadCreatorHandle] / [ProfileStore.saveCreatorHandle].
typedef CreatorHandle = ({String? platform, String? handle});

/// Onboarding profile — fetched at boot, mutated by the name + selfie
/// screens, read by splash routing to decide onboarding vs main-flow.
/// Server is the source of truth. The phone keeps the last answer, so
/// that a user who opens the app offline is not taken for a new one.
class ProfileStore extends ChangeNotifier {
  ProfileStore({required ApiClient api}) : _api = api;

  /// SharedPreferences key for the persisted AI consent flag.
  /// Versioned (_v1) so a future migration can force re-consent by
  /// bumping the key — e.g., if we change the third-party AI service
  /// or materially expand what data is sent.
  static const String _kAIConsentKey = 'ai_consent_given_v1';

  /// SharedPreferences keys for the last-signed avatar URL + the storage
  /// path it was signed for. Persisted so the next cold start can render
  /// the avatar from `CachedNetworkImage`'s stable cacheKey lookup on
  /// the first build, instead of showing the Lumi mascot fallback for
  /// the few hundred ms it takes to re-sign. The path is kept alongside
  /// the URL so we can verify the cached value still matches the user's
  /// current profile.selfiePath — guarding against the edge case where
  /// the user changed avatars but a follow-up sign failed and left
  /// stale (URL-for-old-path) data in prefs. See [cachedAvatarUrlFor]
  /// / [setCachedAvatarUrl].
  static const String _kCachedAvatarUrlKey = 'cached_avatar_signed_url';
  static const String _kCachedAvatarPathKey = 'cached_avatar_signed_path';

  /// The last profile the server gave.
  static const String _kProfileKey = 'profile_v1';

  final ApiClient _api;
  UserProfile _profile = UserProfile.empty();
  bool _loaded = false;

  /// Persisted consent flag for sending selfies to Google's Gemini
  /// API. Required for Apple App Review Guideline 5.1.2(i) (effective
  /// 2025-11-13): apps must obtain explicit consent before sending
  /// personal data to a third-party AI service.
  ///
  /// **Persistence model (2026-05-18):** once-per-user, stored
  /// in SharedPreferences. Asking once per install is the usual
  /// pattern for photo apps.
  ///
  /// **Cross-device:** SharedPreferences is per-install, so a user
  /// installing on a new device will see the consent dialog one more
  /// time. V1.2 backlog: backend-persist via `users.ai_consent_given_at`
  /// timestamp column for true cross-device single-prompt.
  ///
  /// **Dev reset path:** [resetLocal] clears this key so dev's
  /// "force onboarding from scratch" flow correctly re-shows the
  /// dialog on next first-selfie attempt.
  bool _aiConsentGiven = false;

  /// In-memory mirror of the last avatar signed URL we successfully
  /// minted (and the storage path it was signed for), populated from
  /// SharedPreferences during [load]. Read by `_IdentityBlockState`
  /// via [cachedAvatarUrlFor] on first build so the avatar can render
  /// from the disk image cache (matched by stable cacheKey) without
  /// the mascot-flash gap while a fresh sign is in flight.
  ///
  /// The URL itself may be expired by the time we use it — that's fine.
  /// `CachedNetworkImage` checks the disk cache (keyed by `cacheKey`)
  /// before touching the network; on a cache hit the URL is never
  /// fetched. We always kick off a fresh sign in parallel to refresh
  /// the URL for this session.
  String? _cachedAvatarSignedUrl;
  String? _cachedAvatarPath;

  UserProfile get profile => _profile;
  bool get isLoaded => _loaded;
  bool get isOnboarded => _profile.isOnboarded;

  /// True if the user has previously tapped "I Agree" on the AI
  /// processing notice. Call sites for selfie upload should check
  /// this AND show [AIConsentDialog] when false, BEFORE any photo
  /// is transmitted off-device.
  bool get aiConsentGiven => _aiConsentGiven;

  /// Last avatar signed URL we minted for [forSelfiePath], persisted
  /// across cold starts via SharedPreferences. Returns null when:
  ///   - no URL was ever cached (first-ever launch, or post
  ///     `deleteAccount` / `resetLocal` wipe)
  ///   - the cached URL was signed for a different storage path than
  ///     the one being asked about — meaning the user changed their
  ///     avatar and a follow-up sign hasn't refreshed the cache yet.
  ///     Returning null here forces the call site to wait for the
  ///     fresh sign rather than render the wrong avatar.
  ///
  /// See the field doc on [_cachedAvatarSignedUrl] for why an expired
  /// URL is still useful when the path matches (disk image cache is
  /// keyed by URL path, which is stable across signs of the same
  /// storage object).
  String? cachedAvatarUrlFor(String forSelfiePath) {
    if (_cachedAvatarSignedUrl == null) return null;
    if (_cachedAvatarPath != forSelfiePath) return null;
    return _cachedAvatarSignedUrl;
  }

  /// Mark consent as granted and persist to disk. Called by the
  /// consent dialog when the user taps "I Agree, Continue". Survives
  /// cold launches and app updates (until the user uninstalls or
  /// app data is cleared).
  Future<void> recordAIConsent() async {
    _aiConsentGiven = true;
    notifyListeners();
    // Persist after notifyListeners so UI feels instant — the disk
    // write is best-effort. If it fails we'll re-prompt next cold
    // launch which is acceptable (caller already proceeded with
    // the upload this session).
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setBool(_kAIConsentKey, true);
    } catch (e) {
      debugPrint('ai_consent SharedPreferences write failed: $e');
    }
  }

  /// Persist the latest avatar signed URL (and the storage path it was
  /// signed for) so the next cold start can hydrate via [cachedAvatarUrlFor]
  /// and skip the mascot flash on the Profile tab. Called by
  /// `_IdentityBlockState` after every successful fresh sign — including
  /// post-avatar-change, so the new photo's cacheKey wins next launch and
  /// the path-match check in [cachedAvatarUrlFor] keeps a stale-URL-for-
  /// old-path from being served if a future sign ever fails.
  ///
  /// Intentionally does NOT call `notifyListeners()`: the in-memory
  /// mirror is updated only for symmetry. The current session already
  /// has the URL in `_IdentityBlockState._signedUrl`; this method's
  /// only job is to seed the *next* session. Skipping notify avoids
  /// rebuilding every `ProfileScope` dependent every time we re-sign.
  ///
  /// Best-effort: disk write failures only mean the next cold start
  /// will show the mascot flash once. Not fatal.
  Future<void> setCachedAvatarUrl(String url, {required String forPath}) async {
    _cachedAvatarSignedUrl = url;
    _cachedAvatarPath = forPath;
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_kCachedAvatarUrlKey, url);
      await prefs.setString(_kCachedAvatarPathKey, forPath);
    } catch (e) {
      debugPrint('cached_avatar_url SharedPreferences write failed: $e');
    }
  }

  Future<void> load() async {
    // Load persisted AI consent flag + the previously-signed avatar URL.
    // Both happen FIRST so callers see consistent state before any
    // /api/generate gating decision is made and before the Profile tab
    // can render with a null signedUrl (which would surface the mascot
    // flash this method is meant to prevent). The backend profile load
    // below is independent — failures there don't affect these values.
    try {
      final prefs = await SharedPreferences.getInstance();
      _aiConsentGiven = prefs.getBool(_kAIConsentKey) ?? false;
      _cachedAvatarSignedUrl = prefs.getString(_kCachedAvatarUrlKey);
      _cachedAvatarPath = prefs.getString(_kCachedAvatarPathKey);
      final known = prefs.getString(_kProfileKey);
      if (known != null) {
        _profile = UserProfile.fromJson(
          jsonDecode(known) as Map<String, dynamic>,
        );
      }
    } catch (e) {
      debugPrint('profile prefs read failed: $e — '
          'treating as not-yet-consented, no cached avatar URL');
      _aiConsentGiven = false;
      _cachedAvatarSignedUrl = null;
      _cachedAvatarPath = null;
    }

    // On a network that never answers, the three tries take half a minute. For
    // a known user the app opens after three seconds, and an answer that comes
    // later still counts.
    final news = refresh();
    await (isOnboarded
        ? news.timeout(const Duration(seconds: 3), onTimeout: () {})
        : news);
    _loaded = true;
    notifyListeners();
  }

  /// Ask the server. Without an answer, what the phone knows stays.
  Future<void> refresh() async {
    try {
      await _adopt(await _api.getJson('/api/profile'));
    } catch (e) {
      debugPrint('profile GET failed: $e — keeping the last one');
    }
  }

  Future<void> _adopt(Map<String, dynamic> body) async {
    _profile = UserProfile.fromJson(body);
    notifyListeners();
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_kProfileKey, jsonEncode(body));
    } catch (e) {
      debugPrint('profile SharedPreferences write failed: $e');
    }
  }

  /// TEMP dev-only — wipe the in-memory profile so the splash router
  /// treats this client as a fresh, un-onboarded user. Does NOT touch
  /// the server: when onboarding re-runs, save() will overwrite the
  /// row. Pair with a Navigator.pushAndRemoveUntil into
  /// OnboardingNameScreen for the full reset effect.
  Future<void> resetLocal() async {
    _profile = UserProfile.empty();
    _aiConsentGiven = false;
    notifyListeners();
    // Also clear the persisted AI consent flag — without this, a dev
    // forcing onboarding re-run wouldn't see the consent dialog
    // re-fire on the first selfie, breaking the "test the full first-
    // user experience" use case.
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.remove(_kAIConsentKey);
      await prefs.remove(_kProfileKey);
    } catch (e) {
      debugPrint('resetLocal SharedPreferences clear failed: $e');
    }
  }

  /// Apple App Store Guideline 5.1.1(v) account deletion. Calls the
  /// backend `DELETE /api/account`, which wipes the user's storage
  /// objects, generations, quiz history, and the auth identity itself.
  ///
  /// Throws [ApiException] on failure — the caller surfaces an error
  /// and leaves the user signed in to retry. On success the caller is
  /// responsible for swapping to a fresh anonymous Supabase session
  /// and rebooting the app (see `RestartWidget`); this store's
  /// in-memory copy is torn down with the rest of the widget tree on
  /// that reboot, so there is nothing to reset here.
  Future<void> deleteAccount() async {
    await _api.deleteJson('/api/account');
    // The server account is gone — wipe this device's local app state
    // too, so the re-onboarded user starts genuinely fresh. Without
    // this, device-local SharedPreferences flags leak from the deleted
    // account into the next one: the AI-consent flag (consent dialog
    // skipped), `creator_card_dismissed` (the Home "For creators" card
    // stays hidden), the rating-prompt like counter, etc. RestartWidget
    // only rebuilds the widget tree — it does NOT clear on-disk prefs.
    // Best-effort: the account is already deleted, so a failure here
    // must not throw.
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.clear();
    } catch (e) {
      debugPrint('deleteAccount: local prefs clear failed: $e');
    }
    // On-disk caches that the SharedPreferences clear above doesn't
    // reach: the generation-history / recommendations JSON files, and
    // the shared image disk cache (which holds the deleted account's
    // generated face images + avatar selfie). Both best-effort — the
    // account is already gone, cleanup failure must not throw.
    try {
      await GenerationsStore.clearLocalCacheFiles();
    } catch (e) {
      debugPrint('deleteAccount: generation cache clear failed: $e');
    }
    try {
      await DefaultCacheManager().emptyCache();
    } catch (e) {
      debugPrint('deleteAccount: image cache clear failed: $e');
    }
  }

  /// Fetch the user's self-reported creator platform + handle (for
  /// pre-filling the Settings "Are you a creator?" sheet). Either value
  /// may be null. Throws [ApiException] on failure — the sheet treats
  /// that as "nothing saved yet" and opens with defaults.
  Future<CreatorHandle> loadCreatorHandle() async {
    final body = await _api.getJson('/api/creator-handles');
    return (
      platform: body['social_platform'] as String?,
      handle: body['social_handle'] as String?,
    );
  }

  /// Persist the user's creator platform + handle. Pass a null/empty
  /// handle to clear the pair. Throws [ApiException] on failure.
  Future<void> saveCreatorHandle({String? platform, String? handle}) async {
    await _api.postJson('/api/creator-handles', body: {
      'social_platform': platform,
      'social_handle': handle,
    });
  }

  /// Partial update: pass only the fields you want to change.
  /// Backend returns the full profile; we adopt it as the new truth.
  Future<void> save({String? displayName, String? onboardingSelfiePath}) async {
    final body = <String, dynamic>{};
    if (displayName != null) body['display_name'] = displayName;
    if (onboardingSelfiePath != null) {
      body['onboarding_selfie_path'] = onboardingSelfiePath;
    }
    if (body.isEmpty) return;

    await _adopt(await _api.postJson('/api/profile', body: body));
  }
}

class ProfileScope extends InheritedNotifier<ProfileStore> {
  const ProfileScope({
    super.key,
    required ProfileStore store,
    required super.child,
  }) : super(notifier: store);

  static ProfileStore of(BuildContext context) {
    final scope =
        context.dependOnInheritedWidgetOfExactType<ProfileScope>();
    assert(scope != null, 'ProfileScope missing above this context');
    return scope!.notifier!;
  }
}
