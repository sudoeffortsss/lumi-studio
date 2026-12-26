import 'dart:convert';

import 'package:cross_file/cross_file.dart';
import 'package:flutter/services.dart' show rootBundle;
import 'package:http/http.dart' as http;

/// Where the sample images live, relative to the page.
const String demoSelfie = 'demo/selfie.jpg';
String demoLook(String templateId) => 'demo/looks/$templateId.jpg';

/// The looks saved on the same face as the sample selfie. The other looks show
/// other faces, so they can be viewed but not tried on.
const _tryOnLooks = {'editorial_champagne_v1', 'luxe_noir_v1'};
const _viewOnlyNote = 'Only Champagne and Noir can be tried on in this demo';

/// Stands in for Supabase and the FastAPI service.
///
/// Holds one user's state in memory and answers the same paths, with the same
/// JSON shapes, as api/. A page reload starts over. Unknown paths return 404,
/// which the app already handles by falling back to its bundled content.
class DemoBackend extends http.BaseClient {
  DemoBackend({required bool newUser}) {
    if (newUser) return;
    _profile = {'display_name': 'Ava', 'onboarding_selfie_path': demoSelfie};
    _quizResults.add({
      'id': 'quiz-1',
      'taken_at': _daysAgo(3),
      'archetype_id': 'psr_hhh',
      'presence': 0.78,
      'softness': 0.66,
      'refinement': 0.72,
    });
    _generations
      ..add(_generation('luxe_noir_v1', _daysAgo(1)))
      ..add(_generation('editorial_champagne_v1', _daysAgo(3)));
  }

  static const _userId = '00000000-0000-4000-8000-000000000001';

  /// Long enough to see the progress state. The real model took 10 to 30 s.
  static const _generationTime = Duration(seconds: 3);

  Map<String, dynamic> _profile = {
    'display_name': null,
    'onboarding_selfie_path': null,
  };
  final List<Map<String, dynamic>> _quizResults = [];
  final List<Map<String, dynamic>> _generations = [];
  int _trialLeft = 4;
  bool _surveyRewarded = false;
  int _nextId = 1;

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    final body = await request.finalize().toBytes();
    final path = request.url.path;

    if (request.method == 'GET' && path.endsWith('.jpg')) {
      final image = await XFile(request.url.toString()).readAsBytes();
      return _reply(200, image, 'image/jpeg');
    }

    final json = _isJson(request) && body.isNotEmpty
        ? jsonDecode(utf8.decode(body)) as Map<String, dynamic>
        : const <String, dynamic>{};
    final answer = await _route(request.method, path, json);
    return answer == null
        ? _reply(404, utf8.encode('{"detail":"not in the demo"}'))
        : _reply(200, utf8.encode(jsonEncode(answer)));
  }

  /// One instance serves every request, so there is nothing to release.
  @override
  void close() {}

  Future<Object?> _route(
    String method,
    String path,
    Map<String, dynamic> body,
  ) async {
    if (path.contains('/auth/v1/')) return _session();
    if (path.contains('/storage/v1/object/sign/')) {
      // The client prefixes this with <supabase url>/storage/v1.
      return {'signedURL': '/../../../$demoSelfie'};
    }
    if (path.contains('/storage/v1/object/')) return {'Key': path};

    final route = path.substring(path.indexOf('/api/') + '/api'.length);
    final id = Uri.parse(route).pathSegments.elementAtOrNull(1);
    switch ('$method ${route.replaceFirst(id ?? '\n', ':id')}') {
      case 'GET /profile':
        return _profile;
      case 'POST /profile':
        return _profile = {..._profile, ...body};
      case 'GET /templates':
        return {'looks': await _looks()};
      case 'GET /quiz-results':
        return {'results': _quizResults};
      case 'POST /quiz-results':
        _quizResults.insert(0, {'id': 'quiz-${_nextId++}', ...body});
        return _quizResults.first;
      case 'GET /entitlement':
        return {
          'allowed': true,
          'reason': 'trial',
          'trial_gens_remaining': _trialLeft,
        };
      case 'POST /generate':
        return _generate(body['template_id'] as String);
      case 'GET /generations':
        return _generations;
      case 'POST /generations/:id/favorite':
        final row = _generations.firstWhere((g) => g['id'] == id);
        row['is_favorite'] = !(row['is_favorite'] as bool);
        return row;
      case 'DELETE /generations/:id':
        _generations.removeWhere((g) => g['id'] == id);
        return const {'success': true};
      case 'GET /products':
        return const <Object>[];
      case 'GET /creator-handles':
      case 'POST /creator-handles':
        return {
          'social_platform': body['social_platform'],
          'social_handle': body['social_handle'],
        };
      case 'POST /feedback':
        return _reward();
      case 'POST /feedback/:id':
      case 'POST /subscription/:id':
        return const {'success': true};
      case 'DELETE /account':
        _profile = {'display_name': null, 'onboarding_selfie_path': null};
        _quizResults.clear();
        _generations.clear();
        return const {'success': true};
    }
    return null;
  }

  /// The bundled catalogue, with image URLs pointed at the sample files.
  Future<List<Map<String, dynamic>>> _looks() async {
    final seed = await rootBundle.loadString('assets/look_bundles.json');
    return [
      for (final look
          in (jsonDecode(seed) as List).cast<Map<String, dynamic>>())
        {
          ...look,
          'image_asset': _absolute(demoLook(look['id'] as String)),
          if (!_tryOnLooks.contains(look['id']))
            'view_only_note': _viewOnlyNote,
        },
    ];
  }

  Future<Map<String, dynamic>> _generate(String templateId) async {
    await Future<void>.delayed(_generationTime);
    final row = _generation(templateId, _daysAgo(0));
    _generations.insert(0, row);
    // Never reaches zero, so a visitor is not stopped by the paywall.
    if (_trialLeft > 1) _trialLeft--;
    return {
      'status': 'success',
      'signed_url': row['image_url'],
      'storage_path': '$templateId.jpg',
      'generation_id': row['id'],
      'is_favorite': false,
      'recommendations': const <Object>[],
    };
  }

  /// The survey pays out once per account, as grant_feedback_bonus does.
  Map<String, dynamic> _reward() {
    final granted = _surveyRewarded ? 0 : 10;
    final reason = _surveyRewarded ? 'already_submitted' : 'granted';
    _surveyRewarded = true;
    _trialLeft += granted;
    return {
      'success': true,
      'granted_bonus_gens': granted,
      'reason': reason,
      'trial_gens_remaining': _trialLeft,
    };
  }

  Map<String, dynamic> _generation(String templateId, String createdAt) => {
    'id': 'demo-${_nextId++}',
    'image_url': _absolute(demoLook(templateId)),
    'original_image_url': _absolute(demoSelfie),
    'is_favorite': false,
    'created_at': createdAt,
    'template_id': templateId,
    'archetype_id': null,
    'thumb_preview': null,
  };

  /// An anonymous Supabase session. The token is unsigned and opens nothing.
  Map<String, dynamic> _session() {
    String part(Map<String, dynamic> claims) =>
        base64Url.encode(utf8.encode(jsonEncode(claims))).replaceAll('=', '');
    const lifetime = Duration(days: 1);
    final expires = DateTime.now().add(lifetime).millisecondsSinceEpoch ~/ 1000;
    return {
      'access_token':
          '${part({'alg': 'none', 'typ': 'JWT'})}'
          '.${part({'sub': _userId, 'role': 'authenticated', 'exp': expires})}'
          '.demo',
      'token_type': 'bearer',
      'expires_in': lifetime.inSeconds,
      'refresh_token': 'demo',
      'user': {
        'id': _userId,
        'aud': 'authenticated',
        'role': 'authenticated',
        'is_anonymous': true,
        'app_metadata': const <String, dynamic>{},
        'user_metadata': const <String, dynamic>{},
        'created_at': _daysAgo(3),
      },
    };
  }

  static String _absolute(String path) => Uri.base.resolve(path).toString();

  static String _daysAgo(int days) =>
      DateTime.now().toUtc().subtract(Duration(days: days)).toIso8601String();

  static bool _isJson(http.BaseRequest request) => request.headers.entries.any(
    (h) =>
        h.key.toLowerCase() == 'content-type' &&
        h.value.contains('application/json'),
  );

  static http.StreamedResponse _reply(
    int status,
    List<int> body, [
    String type = 'application/json; charset=utf-8',
  ]) => http.StreamedResponse(
    Stream.value(body),
    status,
    contentLength: body.length,
    headers: {'content-type': type},
  );
}
