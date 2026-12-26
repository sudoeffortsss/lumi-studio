import 'pinned_image.dart';
import 'user_photo.dart';

/// App-wide LRU pool that holds bitmap references across screen pops.
///
/// **Why this exists** (the bug it solves):
///
/// `PaintingBinding.imageCache` is a global LRU on decoded bitmaps with
/// no ref-counting — once a bitmap has zero `ImageStream` listeners and
/// the LRU spills, it's evicted regardless of how "recently used" it
/// feels to the user. The per-screen `PinnedImage` holds a listener
/// only while its `State` is mounted, so the moment the user pops out
/// of FullLookScreen the pin is released and any subsequent grid scroll
/// can evict the bitmap. Reopen → cream-placeholder flash → re-decode.
///
/// This pool keeps the last [capacity] opened image bitmaps alive
/// across navigation by attaching a long-lived `ImageStreamListener`
/// inside a singleton. When the pool exceeds [capacity], the
/// least-recently-pinned entry is detached and falls back to normal
/// LRU eviction.
///
/// **Sizing rationale**: 15 entries covers a typical session's worth
/// of "recently opened" full-screen generations (~6 MB each → ~90 MB
/// pinned), comfortably under the 256 MB `imageCache` budget set in
/// `main.dart` and leaving room for the active rendering set.
///
/// Give it the [Photo] that is on screen, for the reason in its own comment.
class ImagePinPool {
  // ignore: unused_element_parameter
  ImagePinPool._({this.capacity = 15});

  static final ImagePinPool instance = ImagePinPool._();

  final int capacity;

  /// In the order they were pinned, so the first one is the oldest.
  final _pins = <Photo, PinnedImage>{};

  /// Pin [photo], or make it the most recent one if it is here already.
  void pin(Photo photo) {
    if (photo.url.isEmpty) return;
    _pins[photo] = (_pins.remove(photo) ?? PinnedImage())..pin(photo);
    while (_pins.length > capacity) {
      _pins.remove(_pins.keys.first)!.unpin();
    }
  }
}
