import 'dart:convert';
import 'dart:async';
import 'dart:io' show SocketException;

import 'package:flutter/foundation.dart' show debugPrint;
import 'package:http/http.dart' as http;
import 'package:supabase_flutter/supabase_flutter.dart';

/// Thin HTTP wrapper for the beauty_persona backend. Injects the current
/// Supabase session JWT into every call so the backend can verify_token.
/// Also injects Accept-Language so the backend's Channel B endpoints
/// (/api/archetype-bundles, /api/templates) return localized content.
///
/// All methods return a parsed JSON body. Network / 4xx / 5xx failures
/// throw [ApiException] — callers decide whether to swallow (e.g. seed
/// fallback) or surface (e.g. quiz save error).
class ApiClient {
  ApiClient({required this.baseUrl, this.localeProvider});

  final String baseUrl;

  /// Returns the current locale tag ('en', 'es-SV', …) for the
  /// Accept-Language header. Wired to [LocaleNotifier.acceptLanguage]
  /// from main.dart so the header tracks the live user preference AND
  /// carries the device region the backend persists as users.country.
  /// Optional (null = no Accept-Language sent → server defaults 'en').
  final String Function()? localeProvider;

  static const Duration _readTimeout = Duration(seconds: 10);
  // Writes — especially POST /api/generate, a synchronous Gemini
  // round-trip — need a far higher ceiling than reads.
  static const Duration _writeTimeout = Duration(seconds: 90);
  static const int _maxTries = 3;

  String? get _token =>
      Supabase.instance.client.auth.currentSession?.accessToken;

  // Coalesced anonymous sign-in. Concurrent first-launch requests share
  // ONE in-flight sign-in instead of each minting a separate anonymous
  // user — that race is how the 2026-06-17 incident produced two
  // users in the same session.
  Future<void>? _signInInFlight;

  Future<void> _ensureSignedIn() {
    final auth = Supabase.instance.client.auth;
    if (auth.currentSession != null) return Future<void>.value();
    return _signInInFlight ??= () async {
      try {
        if (auth.currentSession == null) {
          await auth.signInAnonymously();
        }
      } finally {
        _signInInFlight = null;
      }
    }();
  }

  // Recover from a 401: refresh an expired/rotated token, or sign in if
  // there's no session at all. Bounded internal retry so a network blip on
  // the recovery call itself doesn't strand the user. Returns true if a
  // live session now exists.
  Future<bool> _recoverAuth() async {
    final auth = Supabase.instance.client.auth;
    for (var attempt = 1; attempt <= 2; attempt++) {
      try {
        if (auth.currentSession == null) {
          await _ensureSignedIn();
        } else {
          try {
            await auth.refreshSession();
          } catch (_) {
            await auth.signInAnonymously();
          }
        }
        if (auth.currentSession != null) return true;
      } catch (e) {
        debugPrint('[ApiClient] auth recovery attempt $attempt failed: $e');
        if (attempt < 2) {
          await Future<void>.delayed(const Duration(milliseconds: 400));
        }
      }
    }
    return auth.currentSession != null;
  }

  // Sends a request with auth-readiness, one-shot 401 recovery, AND a
  // bounded retry for transient network failures:
  //   1. Ensure a session before the first attempt — a cold/offline launch
  //      can leave currentSession == null, so every call would otherwise go
  //      out tokenless and the backend returns 401 "Not authenticated".
  //   2. On 401, refresh/re-signin once and retry (auth was rejected before
  //      the handler ran — no server-side effect, so retrying is safe).
  //   3. On a transient network failure, retry with short backoff —
  //      connection-class errors (SocketException / ClientException) for ANY
  //      method, but timeouts / 5xx only for `idempotent` calls. A POST
  //      timeout is ambiguous (the request may have already taken effect
  //      server-side, e.g. /api/generate consumed a credit), so it is never
  //      resent. A dropped connection is usually a request that never
  //      arrived. When it did arrive, the resend carries the same
  //      client_request_id.
  // `send` rebuilds its headers each call, so a retry carries a fresh token.
  Future<http.Response> _sendWithAuth(
    Future<http.Response> Function() send, {
    bool idempotent = false,
  }) async {
    if (_token == null) {
      try {
        await _ensureSignedIn();
      } catch (e) {
        debugPrint('[ApiClient] pre-flight sign-in failed: $e');
      }
    }
    var recovered = false;
    for (var attempt = 1; ; attempt++) {
      http.Response resp;
      try {
        resp = await send();
      } on Exception catch (e) {
        final connectionError =
            e is SocketException || e is http.ClientException;
        final timeout = e is TimeoutException;
        final retryable = connectionError || (timeout && idempotent);
        if (retryable && attempt < _maxTries) {
          debugPrint('[ApiClient] transient ${e.runtimeType} — retry $attempt');
          await Future<void>.delayed(Duration(milliseconds: 300 * attempt));
          continue;
        }
        rethrow;
      }
      if (resp.statusCode == 401 && !recovered) {
        recovered = true;
        debugPrint('[ApiClient] 401 — recovering auth and retrying once');
        if (await _recoverAuth()) continue;
        return resp;
      }
      if (resp.statusCode >= 500 && idempotent && attempt < _maxTries) {
        debugPrint('[ApiClient] HTTP ${resp.statusCode} — retry $attempt');
        await Future<void>.delayed(Duration(milliseconds: 300 * attempt));
        continue;
      }
      return resp;
    }
  }

  Map<String, String> _headers({bool json = false}) {
    final locale = localeProvider?.call();
    return {
      if (_token != null) 'Authorization': 'Bearer $_token',
      // `charset=utf-8` is REQUIRED, not cosmetic. When a String body
      // is sent with a Content-Type that carries no charset, the http
      // package encodes it with latin1 — which only covers code points
      // 0-255. Latin accents (á, ñ) survive; any CJK glyph or emoji is
      // > 255, so the encode throws and the request never goes out
      // (e.g. an "Other" creator platform typed as Xiaohongshu). Declaring
      // the charset makes the body encode as utf-8.
      if (json) 'Content-Type': 'application/json; charset=utf-8',
      if (locale != null && locale.isNotEmpty) 'Accept-Language': locale,
    };
  }

  Uri _uri(String path) => Uri.parse('$baseUrl$path');

  Future<Map<String, dynamic>> getJson(String path) async {
    final resp = await _sendWithAuth(
      () => http.get(_uri(path), headers: _headers()).timeout(_readTimeout),
      idempotent: true,
    );
    return _decode(resp);
  }

  Future<Map<String, dynamic>> postJson(String path, {Object? body}) async {
    final encoded = body == null ? null : json.encode(body);
    final resp = await _sendWithAuth(
      () => http
          .post(_uri(path), headers: _headers(json: true), body: encoded)
          .timeout(_writeTimeout),
    );
    return _decode(resp);
  }

  Future<Map<String, dynamic>> deleteJson(String path) async {
    final resp = await _sendWithAuth(
      () => http.delete(_uri(path), headers: _headers()).timeout(_readTimeout),
      idempotent: true,
    );
    return _decode(resp);
  }

  /// Fetch real Sephora-synced products for a template (browse mode —
  /// FullLookScreen entered without a generation job, e.g. Today's Edit
  /// "See in full" or Gallery preview). Returns the same shape as the
  /// `recommendations[]` field on `/api/generate`.
  Future<List<Map<String, dynamic>>> getProductsForTemplate(
    String templateId,
  ) async {
    final body = await getJson('/api/products?template_id=$templateId');
    return (body['_list'] as List?)?.cast<Map<String, dynamic>>() ??
        const <Map<String, dynamic>>[];
  }

  /// Final-tier fallback for the Home "RECENT PRODUCTS" strip: pull
  /// any rows from the `products` table, regardless of template. Used
  /// when both the local cache AND template-specific fetches return
  /// empty (e.g. fresh-install user on a new sim sandbox with no
  /// generation history yet). Backend caps server-side at 50 rows.
  Future<List<Map<String, dynamic>>> getAnyProducts() async {
    final body = await getJson('/api/products');
    return (body['_list'] as List?)?.cast<Map<String, dynamic>>() ??
        const <Map<String, dynamic>>[];
  }

  Map<String, dynamic> _decode(http.Response resp) {
    if (resp.statusCode < 200 || resp.statusCode >= 300) {
      throw ApiException(resp.statusCode, resp.body);
    }
    if (resp.body.isEmpty) return const {};
    final decoded = json.decode(resp.body);
    if (decoded is Map<String, dynamic>) return decoded;
    // Endpoint returned a top-level list — wrap it so callers get a map
    // they can pull through a known key.
    return {'_list': decoded};
  }
}

class ApiException implements Exception {
  final int statusCode;
  final String body;
  ApiException(this.statusCode, this.body);
  @override
  String toString() => 'ApiException($statusCode): $body';
}
