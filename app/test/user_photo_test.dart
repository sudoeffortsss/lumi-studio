import 'dart:convert';
import 'dart:io' as io;

import 'package:beauty_persona/app/ui/pinned_image.dart';
import 'package:beauty_persona/app/ui/user_photo.dart';
import 'package:cached_network_image/cached_network_image.dart';
import 'package:file/file.dart';
import 'package:file/memory.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_cache_manager/flutter_cache_manager.dart';
import 'package:flutter_test/flutter_test.dart';

/// One orange pixel.
final _png = base64Decode(
  'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAIAAACQd1PeAAAADElEQVR4nGP40OAAAA'
  'QUAbGYhFLMAAAAAElFTkSuQmCC',
);

/// Stands in for the network and the disk. A link that has expired gives an
/// error, as storage does.
class _Photos extends Fake implements BaseCacheManager {
  final asked = <(String, String?)>[];

  @override
  Stream<FileResponse> getFileStream(
    String url, {
    String? key,
    Map<String, String>? headers,
    bool withProgress = false,
  }) async* {
    asked.add((url, key));
    if (url.endsWith('expired')) throw Exception('400: the link has expired');
    final file = MemoryFileSystem().file('photo.png')..writeAsBytesSync(_png);
    yield FileInfo(file, FileSource.Online, DateTime(2099), url);
  }

  @override
  Future<File> getSingleFile(
    String url, {
    String? key,
    Map<String, String>? headers,
  }) async =>
      (await getFileStream(url, key: key).first as FileInfo).file;

  /// Photos that were loaded a long time ago.
  final onPhone = <String, File>{};

  @override
  Future<FileInfo?> getFileFromCache(
    String key, {
    bool ignoreMemCache = false,
  }) async {
    final file = onPhone[key];
    if (file == null) return null;
    return FileInfo(file, FileSource.Cache, DateTime(2020), key);
  }

  @override
  Future<void> removeFile(String key) async => onPhone.remove(key);
}

const _path = 'https://photos.test/me/look.png';

void main() {
  late _Photos photos;

  setUp(() {
    photos = _Photos();
    CachedNetworkImageProvider.defaultCacheManager = photos;
    PaintingBinding.instance.imageCache.clear();
    PaintingBinding.instance.imageCache.clearLiveImages();
  });

  /// Loading and decoding take real time, which a widget test does not have.
  Future<void> load(WidgetTester tester) async {
    for (var i = 0; i < 5; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 20)),
      );
      await tester.pump();
    }
  }

  bool shows(WidgetTester tester) => tester
      .widgetList<RawImage>(find.byType(RawImage))
      .any((image) => image.image != null);

  testWidgets('an expired link is replaced, and the photo appears',
      (tester) async {
    var url = '$_path?token=expired';
    await tester.pumpWidget(
      StatefulBuilder(
        builder: (_, setState) => UserPhoto(
          Photo(url),
          newLink: () async => setState(() => url = '$_path?token=new'),
        ),
      ),
    );
    await load(tester);
    expect(shows(tester), isTrue);
    expect(photos.asked, [
      ('$_path?token=expired', _path),
      ('$_path?token=new', _path),
    ]);
  });

  testWidgets('a photo that is gone is asked for three times, not for ever',
      (tester) async {
    await tester.pumpWidget(
      UserPhoto(
        const Photo('$_path?token=expired'),
        newLink: () async {},
        failed: const Icon(
          Icons.face,
          textDirection: TextDirection.ltr,
        ),
      ),
    );
    await load(tester);
    await load(tester);
    expect(photos.asked, hasLength(3));
    expect(find.byIcon(Icons.face), findsOneWidget);
  });

  testWidgets('what is pinned is what is shown, also under a new link',
      (tester) async {
    final pin = PinnedImage()..pin(const Photo('$_path?token=1', width: 300));
    addTearDown(pin.unpin);
    await load(tester);
    await tester.pumpWidget(
      UserPhoto(
        const Photo('$_path?token=2', width: 300),
        newLink: () async {},
      ),
    );
    expect(shows(tester), isTrue, reason: 'at once, without loading it again');
    expect(photos.asked, hasLength(1));
  });

  test('a photo on the phone is read from there, however old it is', () async {
    photos.onPhone[_path] = MemoryFileSystem().file('old.png')
      ..writeAsBytesSync(_png);
    expect(await const Photo('$_path?token=expired').read(photos), _png);
    expect(photos.asked, isEmpty);

    photos.onPhone.clear();
    expect(await const Photo('$_path?token=new').read(photos), _png);
    expect(photos.asked, hasLength(1));
  });

  test('a photo that was deleted is off the phone, with its file', () async {
    final file = photos.onPhone[_path] = MemoryFileSystem().file('look.png')
      ..writeAsBytesSync(_png);
    await const Photo('$_path?token=1').forget(photos);
    expect(photos.onPhone, isEmpty);
    expect(file.existsSync(), isFalse);
  });

  test('forgetting all photos takes the files off the phone', () async {
    final phone = io.Directory.systemTemp.createTempSync('phone');
    addTearDown(() => phone.deleteSync(recursive: true));
    final photo = io.File('${phone.path}/libCachedImageData/look.png')
      ..createSync(recursive: true);
    TestWidgetsFlutterBinding.ensureInitialized()
        .defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel('plugins.flutter.io/path_provider'),
          (_) async => phone.path,
        );
    // The library's own list of them is in a database, which a test has not.
    await Photo.forgetAll().catchError((_) {});
    expect(photo.existsSync(), isFalse);
  });
}
