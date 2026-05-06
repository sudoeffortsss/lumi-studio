/// Compile-time configuration. Override at build/run time with
/// `flutter run --dart-define=SUPABASE_URL=... --dart-define=API_BASE_URL=...`
/// otherwise the dev defaults (pointing at the beauty_persona Supabase
/// project + localhost backend) kick in.
library;

class Env {
  static const supabaseUrl = String.fromEnvironment(
    'SUPABASE_URL',
    defaultValue: 'https://YOUR_PROJECT.supabase.co',
  );

  /// Supabase anon key is designed for client embedding — safe to ship.
  static const supabaseAnonKey = String.fromEnvironment(
    'SUPABASE_ANON_KEY',
    defaultValue:
        'YOUR_SUPABASE_ANON_KEY',
  );

  /// iOS simulator can reach the Mac host via localhost directly.
  /// Android emulator needs 10.0.2.2 — pass via --dart-define if running there.
  /// Cloud Run: set at build time.
  static const apiBaseUrl = String.fromEnvironment(
    'API_BASE_URL',
    defaultValue: 'https://YOUR_SERVICE.a.run.app',
  );

  /// RevenueCat public API key. Apple/iOS: starts with `appl_`.
  /// Android: starts with `goog_`. Web: `rcb_`.
  ///
  /// **REQUIRED before launch** — pass via:
  ///   --dart-define=REVENUECAT_IOS_KEY=appl_xxx
  ///   --dart-define=REVENUECAT_ANDROID_KEY=goog_xxx
  ///
  /// Find the key in RevenueCat dashboard → Project Settings → API Keys
  /// (the **Public** SDK keys, NOT the secret keys — those go to the
  /// backend in api/.env as REVENUECAT_SECRET_KEY).
  ///
  /// Empty default so the app boots gracefully without RevenueCat
  /// configured (paywall is non-functional in that state — useful for
  /// dev / other contributors). SubscriptionManager.configure()
  /// no-ops when the key for the current platform is empty.
  static const revenueCatIosKey = String.fromEnvironment(
    'REVENUECAT_IOS_KEY',
    defaultValue: '',
  );

  static const revenueCatAndroidKey = String.fromEnvironment(
    'REVENUECAT_ANDROID_KEY',
    defaultValue: '',
  );
}
