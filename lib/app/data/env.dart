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
  /// **Public SDK keys are safe to ship in the client** — same threat
  /// model as `supabaseAnonKey` above. The secret RC key (`sk_...`)
  /// lives only in the backend `api/.env` for webhook signing.
  ///
  /// Defaults match the project's Apple/Google products on RevenueCat
  /// so plain `flutter run` Just Works for dev; override at build time
  /// only when wiring an alternate RC project:
  ///   --dart-define=REVENUECAT_IOS_KEY=appl_xxx
  ///   --dart-define=REVENUECAT_ANDROID_KEY=goog_xxx
  ///
  /// Find the keys in RevenueCat dashboard → Project Settings → API Keys
  /// (the **Public** SDK keys row).
  static const revenueCatIosKey = String.fromEnvironment(
    'REVENUECAT_IOS_KEY',
    defaultValue: 'YOUR_REVENUECAT_IOS_KEY',
  );

  static const revenueCatAndroidKey = String.fromEnvironment(
    'REVENUECAT_ANDROID_KEY',
    defaultValue: '',
  );
}
