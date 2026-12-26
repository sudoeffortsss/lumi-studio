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
    await startSupabase(
      url: 'https://auth.test',
      anonKey: 'key',
      network: MockClient(authServer),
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

/// Asks the backend for several things at once and gives the statuses. Like the
/// real one, it takes a token until it runs out.
Future<List<int>> _calls(int count) => http.runWithClient(
      () {
        final api = ApiClient(baseUrl: 'https://api.test');
        return Future.wait([
          for (var i = 0; i < count; i++)
            api.getJson('/api/looks').then(
                  (_) => 200,
                  onError: (Object e) => (e as ApiException).statusCode,
                ),
        ]);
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

Future<int> _call() async => (await _calls(1)).single;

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
  expect(done, isTrue, reason: 'two minutes, and it still goes on');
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

  for (final (what, answer) in [
    ('refresh_token_not_found', {'code': 'refresh_token_not_found'}),
    ('refresh_token_already_used', {'code': 'refresh_token_already_used'}),
    ('session_not_found', {'code': 'session_not_found'}),
    ('session_expired', {'code': 'session_expired'}),
    ('user_not_found', {'code': 'user_not_found'}),
    ('user_banned', {'code': 'user_banned'}),
    ('it the old way', {'code': 400, 'error_code': 'session_not_found'}),
  ]) {
    _test('a new user when the server says $what', (tester) async {
      final gone = _json(400, answer);
      await _skipPauses(tester, _Phone().open(_authServer(refresh: gone)));
      expect(await _skipPauses(tester, _call()), 200);
      expect(_auth.currentUser!.id, 'somebody-new');
    });
  }

  _test('first opened offline, it opens, and later makes one user', (tester) async {
    var isOnline = false, made = 0;
    Future<http.Response> server(http.Request request) async {
      if (!isOnline) return _noConnection(request);
      if (request.url.path.endsWith('/signup')) made++;
      return _authServer()(request);
    }

    final phone = _Phone()..stored = null;
    expect(await _skipPauses(tester, phone.open(server)), isNull);
    expect(_paused, lessThan(5), reason: 'nobody waits long in front of a splash');

    isOnline = true;
    expect(await _skipPauses(tester, _calls(6)), List.filled(6, 200));
    expect(made, 1);
  });

  _test('whoever asked hears that it did not work', (tester) async {
    await _skipPauses(tester, _Phone().open(_noConnection));
    Object? heard;
    final asked = ensureSignedIn(_auth, refresh: true)
        .then<void>((_) {}, onError: (Object e) => heard = e);
    await _skipPauses(tester, asked);
    expect(heard, isA<AuthException>());
  });

  for (final (what, answer) in [
    ('an error', _json(503, {'msg': 'try later'})),
    ('too many requests', _json(429, {'msg': 'slow down'})),
    ('something nobody can read', http.Response('<html>', 400)),
    ('no to the request', _json(400, {'error_code': 'validation_failed'})),
    ('no to the key of the app', _json(401, {'message': 'Invalid API key'})),
    ('no for another reason', _json(403, {'error_code': 'no_authorization'})),
    ('the way to another page', http.Response('', 302)),
    ('an answer without a session', _json(200, {})),
  ]) {
    _test('$what from the auth server keeps the user', (tester) async {
      final phone = _Phone();
      // The library asks for a new token as soon as the app opens, and the app
      // asks when the backend refuses the old one.
      await _skipPauses(tester, phone.open(_authServer(refresh: answer)));
      expect(await _skipPauses(tester, _call()), 401);
      expect(_auth.currentUser?.id, 'me');
      expect(phone.stored, contains('refresh-me'));
    });
  }
}
