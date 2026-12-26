import 'package:flutter/painting.dart';

import 'user_photo.dart';

/// Keeps one decoded photo in `PaintingBinding.imageCache` for as long as a
/// listener is attached to it. Use this where a photo that is missing for a
/// moment, while it is decoded again, would look like a bug:
///   - FullLookScreen's Compare: the hidden side can be evicted under cache
///     pressure, and switching back would flash.
///   - The Profile avatar: the Wardrobe's thumbnails push it out, and going
///     back to Profile would show the mascot for a beat.
///
/// The listener does nothing, and errors are left to the widget that shows the
/// photo. Call [unpin] from `State.dispose`.
class PinnedImage {
  Photo? _photo;
  ImageStream? _stream;
  final _listener = ImageStreamListener((_, _) {}, onError: (_, _) {});

  /// Pin [photo] in place of the one before. Give it the [Photo] that
  /// [UserPhoto] shows. With a new link it is pinned anew, because with the
  /// old one it may have failed to load.
  void pin(Photo? photo) {
    if (photo == _photo && photo?.url == _photo?.url) return;
    final before = _stream;
    _photo = photo;
    _stream = photo == null || photo.url.isEmpty
        ? null
        : (photo.provider.resolve(ImageConfiguration.empty)
          ..addListener(_listener));
    // Last, so that a photo pinned anew is never without a listener.
    before?.removeListener(_listener);
  }

  void unpin() => pin(null);
}
