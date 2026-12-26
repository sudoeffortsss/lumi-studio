import 'package:camera_platform_interface/camera_platform_interface.dart';
import 'package:file/file.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_web_plugins/flutter_web_plugins.dart';
import 'package:image_picker_platform_interface/image_picker_platform_interface.dart'
    hide XFile;
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';
import 'package:share_plus_platform_interface/share_plus_platform_interface.dart';

import 'demo_backend.dart' show demoSelfie;

const _documents = '/documents';
const _temp = '/tmp';

/// Replaces the phone features a browser does not have.
///
/// The camera and the photo library both return the same sample portrait, so
/// a visitor is never asked for a real photo. In-app purchases need no fake:
/// SubscriptionManager already stays unconfigured on the web.
Future<void> installDemoDevice(FileSystem files) async {
  files.directory(_documents).createSync(recursive: true);
  files.directory(_temp).createSync(recursive: true);
  final portrait = files.file('$_temp/selfie.jpg')
    ..writeAsBytesSync(await XFile(demoSelfie).readAsBytes());

  PathProviderPlatform.instance = _MemoryPaths();
  CameraPlatform.instance = _SampleCamera(portrait.path);
  ImagePickerPlatform.instance = _SamplePhotoLibrary(portrait.path);
  SharePlatform.instance = _DownloadInstead(files);

  // ML Kit has no web build. The app opens and closes a detector around the
  // camera screen, so something has to answer. FaceDetectionService lets a
  // photo through when detection is unavailable.
  MethodChannel(
    'google_mlkit_face_detector',
    const StandardMethodCodec(),
    webPluginRegistrar,
  ).setMethodCallHandler((_) async => null);
}

class _MemoryPaths extends PathProviderPlatform {
  @override
  Future<String?> getApplicationDocumentsPath() async => _documents;

  @override
  Future<String?> getTemporaryPath() async => _temp;
}

class _SamplePhotoLibrary extends ImagePickerPlatform {
  _SamplePhotoLibrary(this._path);
  final String _path;

  @override
  Future<XFile?> getImageFromSource({
    required ImageSource source,
    ImagePickerOptions options = const ImagePickerOptions(),
  }) async => XFile(_path);
}

/// One front camera whose viewfinder and shutter both give the sample portrait.
class _SampleCamera extends CameraPlatform {
  _SampleCamera(this._path);
  final String _path;

  @override
  Future<List<CameraDescription>> availableCameras() async => const [
    CameraDescription(
      name: 'Sample portrait',
      lensDirection: CameraLensDirection.front,
      sensorOrientation: 0,
    ),
  ];

  @override
  Future<int> createCameraWithSettings(
    CameraDescription cameraDescription,
    MediaSettings mediaSettings,
  ) async => 1;

  @override
  Future<void> initializeCamera(
    int cameraId, {
    ImageFormatGroup imageFormatGroup = ImageFormatGroup.unknown,
  }) async {}

  @override
  Stream<CameraInitializedEvent> onCameraInitialized(int cameraId) =>
      Stream.value(
        // Width and height as a landscape sensor reports them.
        CameraInitializedEvent(
          cameraId,
          1264,
          842,
          ExposureMode.auto,
          false,
          FocusMode.auto,
          false,
        ),
      );

  // These never fire. Stream.empty() would complete, and CameraController
  // awaits their first event.
  @override
  Stream<CameraErrorEvent> onCameraError(int cameraId) => _never();
  @override
  Stream<CameraClosingEvent> onCameraClosing(int cameraId) => _never();
  @override
  Stream<DeviceOrientationChangedEvent> onDeviceOrientationChanged() =>
      Stream.value(
        const DeviceOrientationChangedEvent(DeviceOrientation.portraitUp),
      );

  @override
  Future<void> setFlashMode(int cameraId, FlashMode mode) async {}
  @override
  Future<void> setExposureMode(int cameraId, ExposureMode mode) async {}
  @override
  Future<void> setFocusMode(int cameraId, FocusMode mode) async {}

  @override
  Future<XFile> takePicture(int cameraId) async => XFile(_path);

  /// Mirrored, as the iOS front-camera preview is.
  @override
  Widget buildPreview(int cameraId) => Transform.flip(
    flipX: true,
    child: Image.network(demoSelfie, fit: BoxFit.cover),
  );

  @override
  Future<void> dispose(int cameraId) async {}

  static Stream<T> _never<T>() => Stream<T>.fromFuture(Future.any(const []));
}

/// The share sheet becomes a file download.
class _DownloadInstead extends SharePlatform {
  _DownloadInstead(this._files);
  final FileSystem _files;

  @override
  Future<ShareResult> shareXFiles(
    List<XFile> files, {
    String? subject,
    String? text,
    Rect? sharePositionOrigin,
    List<String>? fileNameOverrides,
  }) async {
    for (final file in files) {
      final bytes = await _files.file(file.path).readAsBytes();
      final name = _files.path.basename(file.path);
      await XFile.fromData(
        bytes,
        name: name,
        mimeType: 'image/png',
      ).saveTo(name);
    }
    return const ShareResult('download', ShareResultStatus.success);
  }
}
