// Screenshot tool. NOT a test: it has no assertions.
//
// Renders SplashScreen and writes a PNG to app/preview/splash.png. Faster
// than `flutter run` + hot restart when iterating on the wordmark,
// crown or layout.
//
//   make preview
//
// Then open `app/preview/splash.png`.
//
// Why this lives in tool/ and not test/:
//   It asserts nothing, so it must not get a vote on whether the build
//   is green. It sat in test/ until 2026-09-15, and had been failing to
//   compile since 590444d (2026-05-24), when SplashScreen gained a
//   required `bootstrap` param. That single failure dragged the whole
//   suite red for 114 days while all 15 real assertions passed the
//   entire time. Nothing ever ran the suite, so nobody saw it.
//
//   It still runs through the `flutter test` runner because it needs a
//   WidgetTester to pump a frame. The runner is a test runner; this
//   file is not a test.

import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:beauty_persona/app/data/api_client.dart';
import 'package:beauty_persona/app/screens/splash_screen.dart';
import 'package:beauty_persona/app/state/profile_store.dart';

void main() {
  testWidgets('splash preview snapshot', (tester) async {
    final boundaryKey = GlobalKey();
    final store = ProfileStore(api: ApiClient(baseUrl: 'http://localhost'));

    // iPhone 17 Pro logical points (402 × 874).
    await tester.binding.setSurfaceSize(const Size(402, 874));
    addTearDown(() => tester.binding.setSurfaceSize(null));

    await tester.runAsync(() async {
      await tester.pumpWidget(
        RepaintBoundary(
          key: boundaryKey,
          child: ProfileScope(
            store: store,
            child: MaterialApp(
              home: SplashScreen(bootstrap: Future<void>.value()),
              debugShowCheckedModeBanner: false,
            ),
          ),
        ),
      );
      // Pump a few frames so async asset loads can resolve.
      // Stay below SplashScreen._minDisplay, which is 2s as of 590444d,
      // so we capture the splash and not the route it pushes next.
      // 8 x 100ms = 800ms.
      //
      // Historical note: this block used to say google_fonts fetched
      // over the network on first paint. Fonts became bundled static
      // assets in May 2026 (see pubspec.yaml). The runAsync wrapper and
      // the pump count are kept as-is; they have not been re-measured.
      for (var i = 0; i < 8; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
    });

    final RenderRepaintBoundary boundary = boundaryKey.currentContext!
        .findRenderObject()! as RenderRepaintBoundary;
    final image = await boundary.toImage(pixelRatio: 2.5);
    final byteData = await image.toByteData(format: ui.ImageByteFormat.png);
    image.dispose();
    final pngBytes = byteData!.buffer.asUint8List();

    final file = File('preview/splash.png');
    await file.create(recursive: true);
    await file.writeAsBytes(pngBytes);

    // ignore: avoid_print
    print('✓ splash preview → ${file.absolute.path} '
        '(${pngBytes.length} bytes)');
  });
}
