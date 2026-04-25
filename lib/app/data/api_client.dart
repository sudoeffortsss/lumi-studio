import 'dart:convert';

import 'package:http/http.dart' as http;
import 'package:supabase_flutter/supabase_flutter.dart';

/// Thin HTTP wrapper for the beauty_persona backend. Injects the current
/// Supabase session JWT into every call so the backend can verify_token.
///
/// All methods return a parsed JSON body. Network / 4xx / 5xx failures
/// throw [ApiException] — callers decide whether to swallow (e.g. seed
/// fallback) or surface (e.g. quiz save error).
class ApiClient {
  ApiClient({required this.baseUrl});

  final String baseUrl;

  String? get _token => Supabase.instance.client.auth.currentSession?.accessToken;

  Map<String, String> _headers({bool json = false}) => {
        if (_token != null) 'Authorization': 'Bearer $_token',
        if (json) 'Content-Type': 'application/json',
      };

  Uri _uri(String path) => Uri.parse('$baseUrl$path');

  Future<Map<String, dynamic>> getJson(String path) async {
    final resp = await http.get(_uri(path), headers: _headers());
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
