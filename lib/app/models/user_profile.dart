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
  bool get isOnboarded => hasName && hasSelfie;

  UserProfile copyWith({String? displayName, String? onboardingSelfiePath}) =>
      UserProfile(
        displayName: displayName ?? this.displayName,
        onboardingSelfiePath: onboardingSelfiePath ?? this.onboardingSelfiePath,
      );
}
