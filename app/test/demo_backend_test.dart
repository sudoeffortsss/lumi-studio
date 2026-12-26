import 'dart:convert';
import 'dart:io';

import 'package:beauty_persona/app/data/api_client.dart';
import 'package:beauty_persona/app/data/look_bundle_repository.dart';
import 'package:beauty_persona/app/data/sources/remote_look_bundle_source.dart';
import 'package:beauty_persona/demo/demo_backend.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Runs the app's own request code against the demo backend, so a change to
/// either side that breaks the browser demo fails here first.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late ApiClient api;
  late LookBundleRepository looks;

  Future<void> inDemo(Future<void> Function() body) {
    final backend = DemoBackend(newUser: false);
    return http.runWithClient(body, () => backend);
  }

  setUpAll(() async {
    SharedPreferences.setMockInitialValues({});
    final backend = DemoBackend(newUser: false);
    await http.runWithClient(
      () => Supabase.initialize(url: 'demo', anonKey: 'demo'),
      () => backend,
    );
  });

  setUp(() async {
    api = ApiClient(baseUrl: 'demo');
    looks = LookBundleRepository(remote: RemoteLookBundleSource(api: api));
    await looks.loadSeed();
  });

  test('every look has a sample image, and two can be tried on', () async {
    await inDemo(looks.refresh);
    for (final look in looks.all) {
      expect(
        File('web/${demoLook(look.id)}').existsSync(),
        isTrue,
        reason: look.id,
      );
    }
    expect(
      [
        for (final l in looks.all)
          if (l.viewOnlyNote == null) l.title,
      ],
      ['Champagne', 'Noir'],
    );
  });

  test('a persona whose own look is view-only gets one that is not', () async {
    await inDemo(looks.refresh);
    expect(looks.primaryBundleFor('psr_lll')?.title, 'Pure');
    expect(looks.tryOnBundleFor('psr_lll')?.title, 'Champagne');
    expect(looks.tryOnBundleFor('psr_hll')?.title, 'Noir');
    expect(looks.bundleForToday()?.viewOnlyNote, isNull);
  });

  test('without a view-only look, a persona gets its own look', () {
    expect(looks.tryOnBundleFor('psr_lll')?.title, 'Pure');
  });

  test(
    'a generated look shows up first in the history',
    () => inDemo(() async {
      final made = await api.postJson(
        '/api/generate',
        body: {'template_id': 'editorial_champagne_v1', 'user_image_path': 'x'},
      );
      final history = (await api.getJson('/api/generations'))['_list'] as List;
      expect((history.first as Map)['id'], made['generation_id']);
      expect(history, hasLength(3));
    }),
  );

  test(
    'the survey pays out once',
    () => inDemo(() async {
      final first = await api.postJson('/api/feedback', body: {'answers': {}});
      final second = await api.postJson('/api/feedback', body: {'answers': {}});
      expect(first['granted_bonus_gens'], 10);
      expect(second['granted_bonus_gens'], 0);
      expect(jsonEncode(second), contains('already_submitted'));
    }),
  );
}
