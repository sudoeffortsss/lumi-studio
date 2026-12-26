/// Compile-time configuration. The defaults are placeholders, so give your own
/// values at build or run time:
/// `flutter run --dart-define=SUPABASE_URL=... --dart-define=API_BASE_URL=...`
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

  /// For a backend on this machine, the iOS simulator uses localhost and an
  /// Android emulator 10.0.2.2.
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
