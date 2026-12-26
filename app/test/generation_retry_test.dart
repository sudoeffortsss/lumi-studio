import 'dart:async';

import 'package:beauty_persona/app/data/api_client.dart';
import 'package:beauty_persona/app/state/generations_store.dart';
import 'package:flutter_test/flutter_test.dart';

/// Records the id of every request for a look. The first one times out on the
/// phone, which says nothing about what the server did with it.
class _Server extends ApiClient {
  _Server() : super(baseUrl: '');

  final ids = <String>[];

  @override
  Future<Map<String, dynamic>> postJson(String path, {Object? body}) async {
    ids.add((body! as Map)['client_request_id'] as String);
    if (ids.length == 1) throw TimeoutException('no answer in time');
    return {'signed_url': 'https://signed.test/look', 'generation_id': 'look-1'};
  }

  @override
  Future<Map<String, dynamic>> getJson(String path) async => {'_list': []};
}

void main() {
  testWidgets('a second try sends the same id, a new try-on its own',
      (tester) async {
    final server = _Server();
    final store = GenerationsStore(api: server);
    Future<void> tryOn() => store.startGenerationFromPath(
          templateId: 'champagne',
          userImagePath: 'me/selfie.jpg',
        );

    await tryOn();
    expect(store.current!.isFailed, isTrue);
    await store.retry(store.current!);
    expect(store.current!.generationId, 'look-1');
    expect(server.ids[1], server.ids[0]);

    await tester.pump(const Duration(seconds: 4));
    await tryOn();
    expect(server.ids[2], isNot(server.ids[0]));
    await tester.pump(const Duration(seconds: 4));
  });
}
