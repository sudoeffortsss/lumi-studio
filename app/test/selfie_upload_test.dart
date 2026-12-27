import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:lumi_studio/app/services/selfie_uploader.dart';

import 'support.dart';

/// Takes a photo and never answers.
Future<http.Response> _silentStorage(http.Request request) =>
    request.url.path.contains('/storage/')
        ? Completer<http.Response>().future
        : supabase(request);

void main() {
  setUpAll(() => signIn(server: _silentStorage));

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
