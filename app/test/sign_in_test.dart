import 'dart:convert';
import 'dart:io';

import 'package:beauty_persona/app/data/api_client.dart';
import 'package:beauty_persona/app/services/sign_in.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

typedef _Server = Future<http.Response> Function(http.Request);

/// A session as the auth server gives it. How long it is good for is inside the
/// token, and the library reads it from there.
Map<String, dynamic> _session(String user, {bool expired = false}) {
  final end = DateTime.now().add(Duration(hours: expired ? -1 : 1));
  final claims = {'sub': user, 'exp': end.millisecondsSinceEpoch ~/ 1000};
  final token = [
    for (final part in [
      {'alg': 'HS256'},
      claims,
    ])
      base64Url.encode(utf8.encode(jsonEncode(part))).replaceAll('=', ''),
    'signature',
  ].join('.');
  return {
    'access_token': token,
    'token_type': 'bearer',
    'expires_in': 3600,
    'refresh_token': 'refresh-$user',
    'user': {
      'id': user,
      'aud': 'authenticated',
      'app_metadata': <String, dynamic>{},
      'user_metadata': <String, dynamic>{},
      'created_at': '2026-06-10T00:00:00Z',
    },
  };
}

http.Response _json(int status, Object body) =>
    http.Response(jsonEncode(body), status);

/// The auth server: a new session for whoever has a good refresh token, and a
/// new user for whoever asks for one.
_Server _authServer({http.Response? refresh}) =>
    (request) async => request.url.path.endsWith('/signup')
        ? _json(200, _session('somebody-new'))
        : refresh ?? _json(200, _session('me'));

Future<http.Response> _noConnection(http.Request _) async =>
    throw const SocketException('no connection');

/// What the phone keeps between launches. Signed in as "me", with a token that
/// ran out an hour ago.
class _Phone extends LocalStorage {
  String? stored = jsonEncode(_session('me', expired: true));

  @override
  Future<void> initialize() async {}
  @override
  Future<bool> hasAccessToken() async => stored != null;
  @override
  Future<String?> accessToken() async => stored;
  @override
  Future<void> persistSession(String session) async => stored = session;
  @override
  Future<void> removePersistedSession() async => stored = null;

  /// Opens the app the way main() does, and says who is signed in.
  Future<String?> open(_Server authServer) async {
    await Supabase.initialize(
      url: 'https://auth.test',
      anonKey: 'key',
      debug: false,
      httpClient: MockClient(authServer),
      authOptions: FlutterAuthClientOptions(
        localStorage: this,
        detectSessionInUri: false,
      ),
    );
    await signInAtLaunch(_auth);
    return _auth.currentUser?.id;
  }
}

GoTrueClient get _auth => Supabase.instance.client.auth;

Future<void> _close(WidgetTester tester) async {
  _auth.stopAutoRefresh();
  await tester.pump(const Duration(minutes: 2)); // for its last tries
  await Supabase.instance.dispose();
}

void _test(String what, Future<void> Function(WidgetTester) body) =>
    testWidgets(what, (tester) async {
      try {
        await body(tester);
      } finally {
        await _close(tester);
      }
    });

/// Asks the backend for something and gives the status. Like the real one, it
/// takes a token until it runs out.
Future<int> _call() => http.runWithClient(
      () async {
        try {
          await ApiClient(baseUrl: 'https://api.test').getJson('/api/looks');
          return 200;
        } on ApiException catch (e) {
          return e.statusCode;
        }
      },
      () => MockClient((request) async {
        final token = request.headers['Authorization']?.split('.')[1];
        if (token == null) return _json(401, {});
        final claims = utf8.decode(base64Url.decode(base64Url.normalize(token)));
        final end = (jsonDecode(claims) as Map)['exp'] as int;
        final now = DateTime.now().millisecondsSinceEpoch ~/ 1000;
        return _json(end > now ? 200 : 401, {});
      }),
    );

/// The app pauses between its tries, and so does the library. This lets the
/// pauses pass at once, and counts them.
int _paused = 0;

Future<T> _skipPauses<T>(WidgetTester tester, Future<T> work) async {
  var done = false;
  work.then((_) {}, onError: (_) {}).whenComplete(() => done = true);
  await tester.pump();
  for (_paused = 0; !done && _paused < 120; _paused++) {
    await tester.pump(const Duration(seconds: 1));
  }
  return work;
}

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  _test('opened offline and later online, it is still the same user',
      (tester) async {
    final phone = _Phone();
    expect(await _skipPauses(tester, phone.open(_noConnection)), 'me');
    expect(_paused, 0, reason: 'the app opens at once');
    await _close(tester);

    expect(await _skipPauses(tester, phone.open(_authServer())), 'me');
    expect(await _skipPauses(tester, _call()), 200);
    expect(_auth.currentUser!.id, 'me');
  });

  _test('a new user only when the server refuses the old one', (tester) async {
    final gone = _json(400, {'error_code': 'refresh_token_not_found', 'msg': ''});
    await _skipPauses(tester, _Phone().open(_authServer(refresh: gone)));
    expect(await _skipPauses(tester, _call()), 200);
    expect(_auth.currentUser!.id, 'somebody-new');
  });

  for (final (what, answer) in [
    ('an error', _json(503, {'msg': 'try later'})),
    ('too many requests', _json(429, {'msg': 'slow down'})),
    ('something nobody can read', http.Response('<html>', 400)),
  ]) {
    _test('$what from the auth server keeps the user', (tester) async {
      http.Response? refresh;
      await _skipPauses(
        tester,
        _Phone().open((request) => _authServer(refresh: refresh)(request)),
      );
      // The backend says no to a token that is still good.
      refresh = answer;
      final status = await _skipPauses(
        tester,
        http.runWithClient(
          () => ApiClient(baseUrl: 'https://api.test')
              .getJson('/api/looks')
              .then((_) => 200, onError: (e) => (e as ApiException).statusCode),
          () => MockClient((_) async => _json(401, {})),
        ),
      );
      expect(status, 401);
      expect(_auth.currentUser?.id, 'me');
    });
  }
}
