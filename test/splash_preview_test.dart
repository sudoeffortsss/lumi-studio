// Renders SplashScreen and writes a PNG snapshot to
// preview/splash.png. Faster than `flutter run` + hot restart for
// iterating on the wordmark / crown / layout — run after each edit:
//
//   flutter test test/splash_preview_test.dart
//
// Then open `preview/splash.png` (Finder, VS Code, etc.).
//
// Caveat: GoogleFonts fetches over network on first paint. We wrap
// the pump in `tester.runAsync(...)` and pump several frames so the
// font has a chance to resolve. If you see Roboto-fallback text in
// the PNG, run the test once more — the second invocation hits the
// google_fonts disk cache and the real font lands.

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
            child: const MaterialApp(
              home: SplashScreen(),
              debugShowCheckedModeBanner: false,
            ),
          ),
        ),
      );
      // Pump a few frames so async font loads can resolve.
      // Stay below the 1500ms splash → onboarding timer so we capture
      // the splash, not the next route.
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
