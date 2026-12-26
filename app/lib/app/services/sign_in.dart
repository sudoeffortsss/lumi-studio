import 'package:flutter/foundation.dart' show debugPrint;
import 'package:supabase_flutter/supabase_flutter.dart';

/// Makes sure somebody is signed in, and never swaps one user for another by
/// accident.
///
/// Users are anonymous. There is no password to come back with, so a session
/// that is thrown away takes the looks and the credits with it. The library
/// knows when that is right. After a refresh it removes the session if the
/// server refused it, and keeps it if there was no connection or the server
/// had an error. So a new user is only made when no session is left. Otherwise
/// the error goes to the caller, who can try again later.
///
/// Set [refresh] when the backend refused a token that does not look expired.
Future<void> ensureSignedIn(GoTrueClient auth, {bool refresh = false}) async {
  final session = auth.currentSession;
  if (session != null && (refresh || session.isExpired)) {
    try {
      await auth.refreshSession();
    } catch (_) {
      if (auth.currentSession != null) rethrow;
    }
  }
  if (auth.currentSession == null) await auth.signInAnonymously();
}

/// Signs in before the first screen, so the first API calls carry a live JWT.
///
/// A cold launch can be offline for a moment, and one silent failure here left
/// every call unauthenticated until the next launch (2026-06-17), so a first
/// sign-in gets three tries. A known user does not need them: they stay signed
/// in, and [ApiClient] refreshes the token once there is a connection.
Future<void> signInAtLaunch(GoTrueClient auth) async {
  for (var attempt = 1; attempt <= 3; attempt++) {
    try {
      return await ensureSignedIn(auth);
    } catch (e) {
      debugPrint('sign-in at launch, attempt $attempt of 3: $e');
    }
    if (auth.currentSession != null) return;
    if (attempt < 3) {
      await Future<void>.delayed(Duration(milliseconds: 400 * attempt));
    }
  }
}
