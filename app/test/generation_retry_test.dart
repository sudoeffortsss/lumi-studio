import 'dart:async';
import 'dart:io';

import 'package:beauty_persona/app/data/api_client.dart';
import 'package:beauty_persona/app/state/generations_store.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support.dart';

/// Keeps every request for a look. The first [timeouts] of them time out on the
/// phone, which says nothing about what the server did with them.
class _Server extends ApiClient {
  _Server({this.timeouts = 0}) : super(baseUrl: '');

  final int timeouts;
  final requests = <Map<String, dynamic>>[];

  @override
  Future<Map<String, dynamic>> postJson(String path, {Object? body}) async {
    requests.add(body! as Map<String, dynamic>);
    if (requests.length <= timeouts) {
      throw TimeoutException('no answer in time');
    }
    return {'signed_url': 'https://signed.test/look', 'generation_id': 'look-1'};
  }

  @override
  Future<Map<String, dynamic>> getJson(String path) async => {'_list': []};
}

void main() {
  setUpAll(signInToDemo);

  test('a second try is the same request, a new try-on is not', () async {
    final server = _Server(timeouts: 1);
    final store = GenerationsStore(api: server);
    Future<void> tryOn() => store.startGenerationFromPath(
          templateId: 'champagne',
          userImagePath: 'me/selfie.jpg',
        );

    await tryOn();
    expect(store.current!.isFailed, isTrue);
    await store.retry(store.current!);
    expect(store.current!.generationId, 'look-1');
    expect(server.requests[1], server.requests[0]);

    await tryOn();
    expect(
      server.requests[2]['client_request_id'],
      isNot(server.requests[0]['client_request_id']),
    );
  });

  test('a photo that could not be uploaded can be tried again', () async {
    final folder = Directory.systemTemp.createTempSync('lumi');
    addTearDown(() => folder.deleteSync(recursive: true));
    final photo = File('${folder.path}/selfie.jpg');
    final server = _Server();
    final store = GenerationsStore(api: server);

    // The file is not there yet, so the upload fails.
    await store.startGeneration(templateId: 'champagne', selfie: photo);
    expect(store.current!.isFailed, isTrue);
    expect(server.requests, isEmpty);

    photo.writeAsBytesSync([0]);
    await store.retry(store.current!);
    expect(store.current!.isComplete, isTrue);
    expect(server.requests.single['user_image_path'], endsWith('.jpg'));
  });

  test('a double tap makes one look, another photo makes another', () async {
    final server = _Server();
    final store = GenerationsStore(api: server);
    await Future.wait([
      for (final photo in ['me/one.jpg', 'me/one.jpg', 'me/two.jpg'])
        store.startGenerationFromPath(
          templateId: 'champagne',
          userImagePath: photo,
        ),
    ]);
    expect(
      [for (final request in server.requests) request['user_image_path']],
      ['me/one.jpg', 'me/two.jpg'],
    );
  });
}
