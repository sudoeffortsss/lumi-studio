import 'package:flutter/painting.dart';

/// Holds an [ImageStreamListener] on a single network URL so its
/// decoded bitmap stays pinned in `PaintingBinding.imageCache` for as
/// long as we keep the listener attached. Use this whenever a network
/// image's transient disappearance — re-decode flash, "loading"
/// fallback, blink to placeholder — would read as a bug to the user.
///
/// Two motivating cases in this app:
///   - FullLookScreen Compare toggle: the obscured-side bitmap can be
///     evicted under cache pressure, so toggling back triggers a
///     re-decode and a loadingBuilder fallback flash.
///   - ProfileScreen avatar: the Wardrobe tab's grid pushes many
///     thumbnails into the LRU; swiping back to Profile finds the
///     avatar evicted and shows the Lumi fallback for a beat.
///
/// Lifecycle:
///   - [pin] is idempotent; calling with the same URL is a no-op.
///   - Calling [pin] with a different URL detaches the previous
///     listener before attaching a new one, releasing the old entry
///     for normal LRU eviction.
///   - [unpin] (call from `State.dispose`) detaches without re-pinning.
///
/// The listener itself is a no-op — we don't need image data, only
/// the reference count that holding a listener provides. Errors are
/// swallowed silently; the consuming `Image.network` widget surfaces
/// its own error via `errorBuilder` where it actually paints.
class PinnedImage {
  String? _url;
  ImageStream? _stream;
  ImageStreamListener? _listener;

  void pin(String? url) {
    if (url == _url) return;
    _detach();
    if (url == null || url.isEmpty) return;
    final provider = NetworkImage(url);
    final stream = provider.resolve(ImageConfiguration.empty);
    final listener = ImageStreamListener(
      (_, _) {},
      onError: (_, _) {},
    );
    stream.addListener(listener);
    _url = url;
    _stream = stream;
    _listener = listener;
  }

  void unpin() => _detach();

  void _detach() {
    final stream = _stream;
    final listener = _listener;
    if (stream != null && listener != null) {
      stream.removeListener(listener);
    }
    _stream = null;
    _listener = null;
    _url = null;
  }
}
