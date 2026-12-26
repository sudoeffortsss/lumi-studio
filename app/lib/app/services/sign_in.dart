import 'dart:convert';

import 'package:flutter/foundation.dart' show debugPrint;
import 'package:supabase_flutter/supabase_flutter.dart';

/// Makes sure somebody is signed in, and never swaps one user for another by
/// accident.
///
/// Users are anonymous. There is no password to come back with, so a session
/// that is thrown away takes the looks and the credits with it. A new user is
/// only made when there is no session, or when the server refuses the one
/// there is. After anything else the session stays and the error goes to the
/// caller, who can try again later.
///
/// The library does the same after a lost connection and an error of the
/// server. But it also drops the session when there were too many requests,
/// and after an answer it cannot read. Then it is put back here.
///
/// Set [refresh] when the backend refused a token that does not look expired.
Future<void> ensureSignedIn(GoTrueClient auth, {bool refresh = false}) async {
  final session = auth.currentSession;
  if (session != null && (refresh || session.isExpired)) {
    try {
      await auth.refreshSession();
    } catch (error) {
      final refused = error is AuthApiException && error.statusCode != '429';
      if (!refused && auth.currentSession == null) {
        await auth.setInitialSession(jsonEncode(session.toJson()));
      }
      if (auth.currentSession != null) rethrow;
    }
  }
  if (auth.currentSession == null) await auth.signInAnonymously();
}

/// Signs in before the first screen, so the first API calls carry a live JWT.
///
/// A cold launch can be offline for a moment, and one silent failure here left
/// every call unauthenticated until the next launch (2026-06-17), so a first
/// sign-in gets three tries.
///
/// A known user is not kept waiting, also when the token has run out. Offline,
/// the library would try for 12 seconds, and [ApiClient] gets a new token with
/// the first call that needs one.
Future<void> signInAtLaunch(GoTrueClient auth) async {
  for (var attempt = 1; auth.currentSession == null; attempt++) {
    try {
      return await ensureSignedIn(auth);
    } catch (e) {
      debugPrint('sign-in at launch, attempt $attempt of 3: $e');
    }
    if (attempt == 3) return;
    await Future<void>.delayed(Duration(milliseconds: 400 * attempt));
  }
}
