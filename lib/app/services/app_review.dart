import 'package:flutter/foundation.dart' show debugPrint;
import 'package:in_app_review/in_app_review.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// App Store rating prompts.
///
/// Strategy: a "like" (favoriting a generated look) is an explicit
/// moment of delight — the right cue to ask for a review. [onFavorite]
/// fires the native StoreKit prompt on the user's 1st and 4th like,
/// then every 25th like after that. Apple's own 3-per-365-day cap is
/// the real frequency limiter; these are just candidate moments.
///
/// `requestReview()` is a *request*, not a command: StoreKit decides
/// whether and when to show the dialog, and caps it at 3 displays per
/// 365 days per app. It is a no-op in TestFlight builds (Apple disables
/// it there); in a debug build it shows every time, which is how to
/// verify the trigger is wired. [openStoreListing] is the always-works
/// manual path used by the Settings "Rate Lumi" row.
class AppReview {
  AppReview._();

  /// App Store Connect numeric Apple ID for Lumi Studio — needed by
  /// [openStoreListing] to deep-link straight to the App Store page.
  static const String _appStoreId = '6758225277';

  /// SharedPreferences key: lifetime count of likes (favorites flipped
  /// to true). Drives which likes fire a review request.
  static const String _likeCountKey = 'review_like_count';

  /// Whether the [count]-th lifetime like should fire a review request.
  /// The 1st and 4th like catch new users early; every 25th like after
  /// that keeps a long-time fan reachable instead of being asked only
  /// twice ever. StoreKit's own 3-per-365-day cap stops this from ever
  /// nagging — these are just candidate moments.
  static bool _shouldRequestOnLike(int count) =>
      count == 1 || count == 4 || (count > 4 && count % 25 == 0);

  static final InAppReview _inAppReview = InAppReview.instance;

  /// Call when the user favorites a generated look. MUST be called only
  /// on a false → true transition (un-favoriting must not call this).
  /// Increments the lifetime like count and, on the 1st and 4th like,
  /// asks StoreKit for a review.
  static Future<void> onFavorite() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final count = (prefs.getInt(_likeCountKey) ?? 0) + 1;
      await prefs.setInt(_likeCountKey, count);
      if (!_shouldRequestOnLike(count)) return;
      if (await _inAppReview.isAvailable()) {
        debugPrint('[app_review] like #$count → requestReview()');
        await _inAppReview.requestReview();
      } else {
        debugPrint('[app_review] like #$count — review API unavailable');
      }
    } catch (e) {
      // A rating prompt must never break the favorite action.
      debugPrint('[app_review] onFavorite failed: $e');
    }
  }

  /// Opens the Lumi Studio App Store page on its review tab. Backs the
  /// Settings "Rate Lumi" row — the always-available manual path that,
  /// unlike [onFavorite], is guaranteed to take the user somewhere.
  static Future<void> openStoreListing() async {
    try {
      await _inAppReview.openStoreListing(appStoreId: _appStoreId);
    } catch (e) {
      debugPrint('[app_review] openStoreListing failed: $e');
    }
  }
}
