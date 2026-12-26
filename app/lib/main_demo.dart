// Browser demo: the real app running on sample data.
//
// It replaces what the app talks to, then calls the same main() the iOS build uses:
//
//   network  every HTTP request is answered in memory by DemoBackend
//   files    dart:io files live in a MemoryFileSystem, since a browser has no disk
//   phone    one sample portrait stands in for the camera and the photo library,
//            sharing becomes a download, and face detection is skipped
//   screen   the page's phone frame reports an iPhone's safe areas
//
// The app has two small hooks for it: a look can carry a note that makes it
// view-only (LookBundle.viewOnlyNote), and the paywall can say purchases are off.
//
// Build it with `make demo`. Add ?onboarding to the URL to start as a new user.
import 'dart:io';

import 'package:file/memory.dart';
import 'package:http/http.dart' as http;

import 'demo/demo_backend.dart';
import 'demo/demo_binding.dart';
import 'demo/demo_device.dart';
import 'main.dart' as app;

Future<void> main() async {
  final files = MemoryFileSystem();
  final backend = DemoBackend(
    newUser: Uri.base.queryParameters.containsKey('onboarding'),
  );

  await IOOverrides.runZoned(
    () => http.runWithClient(() async {
      DemoBinding.ensureInitialized();
      await installDemoDevice(files);
      await app.main();
    }, () => backend),
    createFile: files.file,
  );
}
