import 'dart:convert';

import 'package:flutter/foundation.dart' show debugPrint;
import 'package:http/http.dart' as http;
import 'package:supabase_flutter/supabase_flutter.dart';

/// The HTTP client for Supabase, which keeps the library from losing a user.
///
/// Users are anonymous. There is no password to come back with, so a session
/// that is thrown away takes the looks and the credits with it. The library
/// throws it away after nearly every answer to a refresh that is not a new
/// session, unless the status is 500 or more, and it refreshes by itself: at
/// launch, before a token runs out, when the app comes back. "Too many
/// requests" is such an answer, and so is the way to the sign-in page of a
/// hotel's Wi-Fi. Only the codes below say that the session or the user is
/// gone. After anything else the library hears "try again later", and keeps
/// the session.
class KeepsSession extends http.BaseClient {
  KeepsSession([http.Client? inner]) : _inner = inner ?? http.Client();

  final http.Client _inner;

  /// https://supabase.com/docs/guides/auth/debugging/error-codes
  static const _gone = {
    'refresh_token_not_found',
    'refresh_token_already_used',
    'session_not_found',
    'session_expired',
    'user_not_found',
    'user_banned',
  };

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    final answer = await _inner.send(request);
    final isRefresh =
        request.url.queryParameters['grant_type'] == 'refresh_token';
    if (!isRefresh || answer.statusCode >= 500) return answer;
    final body = await answer.stream.toBytes();
    return http.StreamedResponse(
      Stream.value(body),
      _isClear(answer.statusCode, body) ? answer.statusCode : 503,
      headers: answer.headers,
      request: request,
    );
  }

  /// A new session, or one of the codes. Newer servers call that `code`. Older
  /// ones call it `error_code`, and `code` is the status.
  static bool _isClear(int status, List<int> body) {
    try {
      final json = jsonDecode(utf8.decode(body)) as Map<String, dynamic>;
      return status == 200
          ? json['access_token'] is String
          : _gone.contains(json['error_code'] ?? json['code']);
    } catch (_) {
      return false;
    }
  }

  @override
  void close() => _inner.close();
}

/// Starts Supabase with that client. main() and the tests both come through
/// here, so a start without it cannot go unnoticed.
Future<void> startSupabase({
  required String url,
  required String anonKey,
  http.Client? network,
  FlutterAuthClientOptions authOptions = const FlutterAuthClientOptions(),
}) =>
    Supabase.initialize(
      url: url,
      anonKey: anonKey,
      httpClient: KeepsSession(network),
      authOptions: authOptions,
    );

/// Makes sure somebody is signed in, and never swaps one user for another by
/// accident. A new user is only made when there is no session, or when the
/// server refuses the one there is. After anything else the session stays and
/// the error goes to the caller, who can try again later.
///
/// Set [refresh] when the backend refused a token that does not look expired.
Future<void> ensureSignedIn(GoTrueClient auth, {bool refresh = false}) async {
  final session = auth.currentSession;
  if (session != null && (refresh || session.isExpired)) {
    try {
      await auth.refreshSession();
    } catch (_) {
      // Only a refusal ends the session, see [KeepsSession].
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
