import 'dart:async';
import 'dart:io';

import 'package:beauty_persona/app/services/selfie_uploader.dart';
import 'package:beauty_persona/demo/demo_backend.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

/// Takes a photo and never answers.
class _SilentStorage extends DemoBackend {
  _SilentStorage() : super(newUser: false);

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) =>
      request.url.path.contains('/storage/')
          ? Completer<http.StreamedResponse>().future
          : super.send(request);
}

void main() {
  setUpAll(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    SharedPreferences.setMockInitialValues({});
    await Supabase.initialize(
      url: 'demo',
      anonKey: 'demo',
      debug: false,
      httpClient: _SilentStorage(),
    );
    await Supabase.instance.client.auth.signInAnonymously();
  });

  testWidgets('an upload that nobody answers is given up after a minute',
      (tester) async {
    final folder = Directory.systemTemp.createTempSync('phone');
    addTearDown(() => folder.deleteSync(recursive: true));
    final selfie = File('${folder.path}/selfie.jpg')..writeAsBytesSync([1]);
    Object? ended;
    uploadSelfieToSupabase(selfie).then<void>(
      (_) => ended = 'sent',
      onError: (Object error) => ended = error,
    );
    await tester.pump(const Duration(seconds: 30));
    await tester.pump(const Duration(seconds: 29));
    expect(ended, isNull);
    await tester.pump(const Duration(seconds: 2));
    expect(ended, isA<TimeoutException>());
  });
}
