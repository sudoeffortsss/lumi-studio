import 'dart:async';

import 'package:beauty_persona/app/data/api_client.dart';
import 'package:beauty_persona/app/state/generations_store.dart';
import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter_cache_manager/flutter_cache_manager.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Has some looks, and answers a change only when the test says so.
class _Server extends ApiClient {
  _Server(this.looks) : super(baseUrl: '');

  List<String> looks;
  final liked = <String>{};
  final change = Completer<Map<String, dynamic>>();

  /// Holds the next list back. It says how things were when it was asked for.
  Completer<void>? delay;

  @override
  Future<Map<String, dynamic>> getJson(String path) async {
    final list = [
      for (final id in looks)
        {
          'id': id,
          'image_url': 'https://signed.test/$id',
          'created_at': '2026-07-01T00:00:00Z',
          'is_favorite': liked.contains(id),
        },
    ];
    final held = delay;
    delay = null;
    await held?.future;
    return {'_list': list};
  }

  @override
  Future<Map<String, dynamic>> postJson(String path, {Object? body}) =>
      change.future;

  @override
  Future<Map<String, dynamic>> deleteJson(String path) => change.future;
}

/// The photos on the phone. Keeps count of the ones it had to remove.
class _Phone extends Fake implements BaseCacheManager {
  final removed = <String>[];

  @override
  Future<FileInfo?> getFileFromCache(
    String key, {
    bool ignoreMemCache = false,
  }) async =>
      null;

  @override
  Future<void> removeFile(String key) async => removed.add(key);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late _Phone phone;

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    CachedNetworkImageProvider.defaultCacheManager = phone = _Phone();
  });

  /// A new look arrives at the top of the list while [change] waits.
  Future<GenerationsStore> during(
    _Server server,
    Future<void> Function(GenerationsStore) change,
    void Function() answer,
  ) async {
    final store = GenerationsStore(api: server);
    await store.loadHistory();
    final changing = change(store);
    server.looks = ['new', ...server.looks];
    await store.loadHistory();
    answer();
    await changing.catchError((_) {});
    return store;
  }

  test('a heart that could not be saved leaves the other looks alone',
      () async {
    final server = _Server(['a', 'b']);
    final store = await during(
      server,
      (store) => store.toggleHistoryFavorite('a'),
      () => server.change.completeError(ApiException(500, '')),
    );
    expect([for (final look in store.history) look.id], ['new', 'a', 'b']);
  });

  test('a look that could not be deleted is in the list once', () async {
    final server = _Server(['a', 'b']);
    final store = await during(
      server,
      (store) => store.deleteGeneration('a'),
      () => server.change.completeError(ApiException(500, '')),
    );
    expect([for (final look in store.history) look.id], ['new', 'a', 'b']);
  });

  test('a list that was on its way does not undo a heart', () async {
    final server = _Server(['a', 'b']);
    final store = await during(
      server,
      (store) => store.toggleHistoryFavorite('a'),
      () => server.change.complete({'is_favorite': true}),
    );
    expect(
      [for (final look in store.history) look.isFavorite],
      [false, true, false],
    );
  });

  test('a list from before a heart that comes after it does not undo it',
      () async {
    final server = _Server(['a', 'b']);
    final store = GenerationsStore(api: server);
    await store.loadHistory();
    final late = server.delay = Completer();
    final loading = store.loadHistory();
    server.change.complete({'is_favorite': true});
    await store.toggleHistoryFavorite('a');
    server.liked.add('a');
    late.complete();
    await loading;
    expect([for (final look in store.history) look.isFavorite], [true, false]);
  });

  test('a list that was on its way does not bring a deleted look back',
      () async {
    final server = _Server(['a', 'b']);
    final store = await during(
      server,
      (store) => store.deleteGeneration('a'),
      () => server.change.complete(const {}),
    );
    expect([for (final look in store.history) look.id], ['new', 'b']);
  });

  test('a look that was deleted takes its photo off the phone', () async {
    final server = _Server(['a', 'b'])..change.complete(const {});
    final store = GenerationsStore(api: server);
    await store.loadHistory();
    await store.deleteGeneration('a');
    await pumpEventQueue();
    expect(phone.removed, ['https://signed.test/a']);
  });
}
