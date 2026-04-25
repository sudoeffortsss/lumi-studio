import 'package:flutter/widgets.dart';

import '../data/api_client.dart';
import '../models/user_profile.dart';

/// Onboarding profile — fetched once at boot, mutated by the name +
/// selfie screens, read by splash routing to decide onboarding vs
/// main-flow. Server is the source of truth; the in-memory copy just
/// mirrors it so UI reads are sync.
class ProfileStore extends ChangeNotifier {
  ProfileStore({required ApiClient api}) : _api = api;

  final ApiClient _api;
  UserProfile _profile = UserProfile.empty();
  bool _loaded = false;

  UserProfile get profile => _profile;
  bool get isLoaded => _loaded;
  bool get isOnboarded => _profile.isOnboarded;

  Future<void> load() async {
    try {
      final body = await _api.getJson('/api/profile');
      _profile = UserProfile.fromJson(body);
      _loaded = true;
      notifyListeners();
    } catch (e) {
      debugPrint('profile GET failed: $e — treating as fresh user');
      _profile = UserProfile.empty();
      _loaded = true;
      notifyListeners();
    }
  }

  /// TEMP dev-only — wipe the in-memory profile so the splash router
  /// treats this client as a fresh, un-onboarded user. Does NOT touch
  /// the server: when onboarding re-runs, save() will overwrite the
  /// row. Pair with a Navigator.pushAndRemoveUntil into
  /// OnboardingNameScreen for the full reset effect.
  void resetLocal() {
    _profile = UserProfile.empty();
    notifyListeners();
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

    final resp = await _api.postJson('/api/profile', body: body);
    _profile = UserProfile.fromJson(resp);
    notifyListeners();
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
