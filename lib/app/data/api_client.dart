import 'dart:convert';
import 'dart:async';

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

  /// Returns the current locale code ('en' / 'es' / etc) for the
  /// Accept-Language header. Wired to [LocaleNotifier.localeCode] from
  /// main.dart so the header tracks the live user preference. Optional
  /// (null = no Accept-Language sent → server defaults to 'en').
  final String Function()? localeProvider;

  static const Duration _readTimeout = Duration(seconds: 10);

  String? get _token =>
      Supabase.instance.client.auth.currentSession?.accessToken;

  Map<String, String> _headers({bool json = false}) {
    final locale = localeProvider?.call();
    return {
      if (_token != null) 'Authorization': 'Bearer $_token',
      // `charset=utf-8` is REQUIRED, not cosmetic. When a String body
      // is sent with a Content-Type that carries no charset, the http
      // package encodes it with latin1 — which only covers code points
      // 0-255. Latin accents (á, ñ) survive; any CJK glyph or emoji is
      // > 255, so the encode throws and the request never goes out
      // (e.g. an "Other" creator platform typed as 小红书). Declaring
      // the charset makes the body encode as utf-8.
      if (json) 'Content-Type': 'application/json; charset=utf-8',
      if (locale != null && locale.isNotEmpty) 'Accept-Language': locale,
    };
  }

  Uri _uri(String path) => Uri.parse('$baseUrl$path');

  Future<Map<String, dynamic>> getJson(String path) async {
    final resp = await http
        .get(_uri(path), headers: _headers())
        .timeout(_readTimeout);
    return _decode(resp);
  }

  Future<Map<String, dynamic>> postJson(String path, {Object? body}) async {
    final resp = await http.post(
      _uri(path),
      headers: _headers(json: true),
      body: body == null ? null : json.encode(body),
    );
    return _decode(resp);
  }

  Future<Map<String, dynamic>> deleteJson(String path) async {
    final resp = await http
        .delete(_uri(path), headers: _headers())
        .timeout(_readTimeout);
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
