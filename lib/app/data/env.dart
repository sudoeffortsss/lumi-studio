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
}
