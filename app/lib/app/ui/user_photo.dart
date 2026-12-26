import 'dart:io';
import 'dart:typed_data';

import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import 'package:flutter_cache_manager/flutter_cache_manager.dart';
import 'package:path_provider/path_provider.dart';

/// One photo of the user, at one size.
///
/// The photos are private, and the server signs a new link each time it lists
/// them. The token in the link changes and the photo does not, so it is cached
/// under the link without the token. Decoded photos are also cached by the size
/// they were decoded at.
///
/// Whatever shows, pins, preloads or shares a photo takes one of these. With a
/// key or a size of its own it would work on a second copy, and the one on
/// screen could still be thrown out. See docs/findings.md F6.
@immutable
class Photo {
  /// [width] or [height] is the size to decode at, in physical pixels. Without
  /// either, it is the size of the file.
  const Photo(this.url, {this.width, this.height});

  final String url;
  final int? width;
  final int? height;

  String get key => url.split('?').first;

  /// The same provider that [CachedNetworkImage] builds for [UserPhoto].
  ImageProvider get provider => ResizeImage.resizeIfNeeded(
        width,
        height,
        CachedNetworkImageProvider(url, cacheKey: key),
      );

  /// The file, from the phone if it is there. Its age does not matter, because
  /// a photo never changes under its key. The cache alone would load it again
  /// after an hour, and by then the link has expired too.
  Future<Uint8List> read([BaseCacheManager? cache]) async {
    cache ??= DefaultCacheManager();
    final onPhone = await cache.getFileFromCache(key);
    final file = onPhone?.file ?? await cache.getSingleFile(url, key: key);
    return file.readAsBytes();
  }

  /// Takes every photo off the phone. emptyCache() only forgets them and leaves
  /// the files, because the library looks for those in the wrong folder
  /// (flutter_cache_manager 3.4.1). It makes the folder again when it needs it.
  static Future<void> forgetAll() async {
    try {
      await DefaultCacheManager().emptyCache();
    } finally {
      final caches = await getTemporaryDirectory();
      final photos = Directory('${caches.path}/${DefaultCacheManager.key}');
      if (await photos.exists()) await photos.delete(recursive: true);
    }
  }

  /// Takes this one off the phone, because it was deleted.
  Future<void> forget([BaseCacheManager? cache]) async {
    cache ??= CachedNetworkImageProvider.defaultCacheManager;
    final onPhone = await cache.getFileFromCache(key);
    await cache.removeFile(key); // leaves the file, see [forgetAll]
    if (onPhone != null && await onPhone.file.exists()) {
      await onPhone.file.delete();
    }
  }

  @override
  bool operator ==(Object other) =>
      other is Photo &&
      other.key == key &&
      other.width == width &&
      other.height == height;

  @override
  int get hashCode => Object.hash(key, width, height);
}

/// Shows a [Photo]. If it does not load, its link has probably expired, so this
/// asks for a new one and loads the photo again, twice at most.
class UserPhoto extends StatefulWidget {
  const UserPhoto(
    this.photo, {
    super.key,
    required this.newLink,
    this.alignment = Alignment.center,
    this.placeholder = const SizedBox.expand(),
    this.failed,
  });

  final Photo photo;

  /// Finished once the parent has a new link and has given it to this widget.
  final Future<void> Function() newLink;

  final Alignment alignment;
  final Widget placeholder;

  /// Shown when it does not load. Without it, that is [placeholder].
  final Widget? failed;

  @override
  State<UserPhoto> createState() => _UserPhotoState();
}

class _UserPhotoState extends State<UserPhoto> {
  static const _maxTries = 2;
  int _tries = 0;
  bool _asking = false;

  @override
  void didUpdateWidget(UserPhoto oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.photo.key != widget.photo.key) _tries = 0;
  }

  Future<void> _tryAgain() async {
    if (!mounted || _asking || _tries == _maxTries) return;
    _asking = true;
    try {
      await widget.newLink();
    } finally {
      _asking = false;
    }
    if (mounted) setState(() => _tries++);
  }

  @override
  Widget build(BuildContext context) {
    final photo = widget.photo;
    return CachedNetworkImage(
      // The new link has the same cache key, and with the same key Flutter
      // would go on showing the old error. A new widget loads again.
      key: ValueKey(_tries),
      imageUrl: photo.url,
      cacheKey: photo.key,
      memCacheWidth: photo.width,
      memCacheHeight: photo.height,
      useOldImageOnUrlChange: true,
      fit: BoxFit.cover,
      alignment: widget.alignment,
      fadeInDuration: Duration.zero,
      placeholder: (_, _) => widget.placeholder,
      errorWidget: (_, _, error) {
        debugPrint('[UserPhoto] ${photo.key} did not load: $error');
        // Not during the build that is running now.
        WidgetsBinding.instance.addPostFrameCallback((_) => _tryAgain());
        return widget.failed ?? widget.placeholder;
      },
    );
  }
}
