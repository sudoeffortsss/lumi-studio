// **DEPRECATED 2026-05-14.** Re-exports from `lumi_top_banner.dart`
// for any lingering callers. The old `GenerationBanner` widget was
// merged into the unified `GlobalAppBanner` system that handles all
// state-driven persistent banners (generation, cap-hit, trial
// countdown) plus a transient overlay API (`LumiNotifications`).
//
// New code should import `lumi_top_banner.dart` directly. This
// shim exists only so the import in `main.dart` doesn't break if
// any rebase rolls back the rename. Safe to delete once verified
// no other file imports this path.

export 'lumi_top_banner.dart' show GlobalAppBanner;
