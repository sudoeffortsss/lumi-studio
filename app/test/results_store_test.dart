import 'dart:io';

import 'package:beauty_persona/app/data/api_client.dart';
import 'package:beauty_persona/app/models/persona_result.dart';
import 'package:beauty_persona/app/state/results_store.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Keeps quiz results the way the backend does, as long as it can be reached.
class _Server extends ApiClient {
  _Server() : super(baseUrl: '');

  bool isOnline = true;
  final saved = <Map<String, dynamic>>[];

  /// Something that happens while the next answer is on its way.
  Future<void> Function()? meanwhile;

  Iterable<Object?> get personas => saved.map((row) => row['archetype_id']);

  @override
  Future<Map<String, dynamic>> getJson(String path) async => isOnline
      ? {'results': saved}
      : throw const SocketException('no connection');

  @override
  Future<Map<String, dynamic>> postJson(String path, {Object? body}) async {
    if (!isOnline) throw const SocketException('no connection');
    final now = meanwhile;
    meanwhile = null;
    await now?.call();
    saved.insert(0, {'id': 'saved', ...body! as Map<String, dynamic>});
    return saved.first;
  }
}

PersonaResult _quiz(String persona, {required int day}) => PersonaResult(
  id: 'new',
  takenAt: DateTime.utc(2026, 5, day),
  archetypeId: persona,
  presence: 1,
  softness: 1,
  refinement: 1,
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() => SharedPreferences.setMockInitialValues({}));

  test('opened offline, the app still knows the persona', () async {
    final server = _Server();
    await ResultsStore(api: server).add(_quiz('psr_hhh', day: 1));

    server.isOnline = false;
    final nextLaunch = ResultsStore(api: server);
    await nextLaunch.loadKnown();
    await nextLaunch.load();
    expect(nextLaunch.latest?.archetypeId, 'psr_hhh');
  });

  test('a quiz taken offline counts at once, and is sent one time', () async {
    final server = _Server();
    await ResultsStore(api: server).add(_quiz('psr_hhh', day: 1));
    server.isOnline = false;
    await ResultsStore(api: server).add(_quiz('psr_lll', day: 2));

    final nextLaunch = ResultsStore(api: server);
    await nextLaunch.loadKnown();
    expect(nextLaunch.latest?.archetypeId, 'psr_lll');

    server.isOnline = true;
    await Future.wait([nextLaunch.flushPending(), nextLaunch.flushPending()]);
    await nextLaunch.load();
    expect(server.personas, ['psr_lll', 'psr_hhh']);
    expect(nextLaunch.latest?.archetypeId, 'psr_lll');
  });

  test('a result says how long it has waited', () async {
    final server = _Server();
    await ResultsStore(api: server).add(
      PersonaResult(
        id: 'new',
        takenAt: DateTime.now().subtract(const Duration(hours: 1)),
        archetypeId: 'psr_hhh',
        presence: 1,
        softness: 1,
        refinement: 1,
      ),
    );
    expect(server.saved.single['taken_seconds_ago'], closeTo(3600, 5));
  });

  test(
    'a quiz finished while an older one is being sent is not lost',
    () async {
      final server = _Server()..isOnline = false;
      final store = ResultsStore(api: server);
      await store.add(_quiz('psr_hhh', day: 1));

      server.isOnline = true;
      server.meanwhile = () async {
        server.isOnline = false;
        await store.add(_quiz('psr_lll', day: 2));
        server.isOnline = true;
      };
      await store.flushPending();
      await store.flushPending();
      expect(server.personas, ['psr_lll', 'psr_hhh']);
    },
  );
}
