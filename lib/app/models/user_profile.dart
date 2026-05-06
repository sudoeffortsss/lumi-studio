/// Onboarding identity: what the user told us up front so every later
/// screen can skip repeating the ask. Stored server-side in the
/// `users` table; rehydrated on every launch via `/api/profile`.
class UserProfile {
  final String? displayName;
  final String? onboardingSelfiePath;

  const UserProfile({
    this.displayName,
    this.onboardingSelfiePath,
  });

  factory UserProfile.empty() => const UserProfile();

  factory UserProfile.fromJson(Map<String, dynamic> json) => UserProfile(
        displayName: json['display_name'] as String?,
        onboardingSelfiePath: json['onboarding_selfie_path'] as String?,
      );

  bool get hasName =>
      displayName != null && displayName!.trim().isNotEmpty;
  bool get hasSelfie =>
      onboardingSelfiePath != null && onboardingSelfiePath!.isNotEmpty;

  /// 2026-05-03: Onboarding restructured — quiz now precedes selfie
  /// capture, and the selfie itself moved to a post-result "Try this
  /// look on me" CTA. The splash gate therefore can't require a selfie
  /// anymore — a user who gave a name and skipped the selfie has still
  /// crossed the commitment threshold and should land in MainShell on
  /// next launch (not the name screen). Selfie remains required to
  /// actually generate a look, but that ask now lives on ResultScreen
  /// / TryOnSelfieScreen, not in the boot router.
  bool get isOnboarded => hasName;

  UserProfile copyWith({String? displayName, String? onboardingSelfiePath}) =>
      UserProfile(
        displayName: displayName ?? this.displayName,
        onboardingSelfiePath: onboardingSelfiePath ?? this.onboardingSelfiePath,
      );
}
