import 'package:flutter/material.dart';
import '../ui/edge_fade_mask.dart';
import '../ui/glass_nav_bar.dart';
import '../ui/tokens.dart';
import 'gallery_screen.dart';
import 'home_screen.dart';
import 'profile_screen.dart';
import 'wardrobe_screen.dart';

/// Top-level 4-tab shell. Tab indices:
///   0 — Today    (HomeScreen, daily ritual + Lumi greeting)
///   1 — Gallery  (browse all 10 templates)
///   2 — Wardrobe (your generations — personal portfolio)
///   3 — Profile  (persona rings + settings)
///
/// `initialTab` lets the post-onboarding "Go to home" land on Gallery
/// (instant-gratification "browse all looks" moment) while normal
/// returning users default to Today.
///
/// Tab switching: bottom-bar tap **and** horizontal swipe across the
/// page body. PageView replaces the earlier IndexedStack so the
/// gesture works; `onPageChanged` keeps the nav-bar's active dot in
/// sync with whichever page the user has settled on. PageView keeps
/// off-screen pages mounted, so screen state (Home's `_todayId`,
/// scroll positions, etc.) survives the swipe.
class MainShell extends StatefulWidget {
  final int initialTab;
  const MainShell({super.key, this.initialTab = 0});

  @override
  State<MainShell> createState() => _MainShellState();
}

class _MainShellState extends State<MainShell> {
  late int _activeIndex = widget.initialTab.clamp(0, 3);

  /// Field-initialised (no `late`) so hot reload — which reuses the
  /// State instance and skips `initState` — never sees an
  /// uninitialised controller. Initial page lands on 0; if the
  /// widget asked for a non-zero `initialTab`, we jump there in the
  /// first post-frame callback once the PageView has clients.
  final PageController _pageController = PageController();

  @override
  void initState() {
    super.initState();
    if (_activeIndex != 0) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted || !_pageController.hasClients) return;
        _pageController.jumpToPage(_activeIndex);
      });
    }
  }

  @override
  void dispose() {
    _pageController.dispose();
    super.dispose();
  }

  /// Nav-bar tap → jump straight to the requested page. We
  /// deliberately use `jumpToPage` instead of `animateToPage` here:
  /// `animateToPage` slides the PageView through every intermediate
  /// page over the animation duration, and PageView fires
  /// `onPageChanged` for each integer boundary it crosses. That
  /// caused the active spotlight to step 0→1→2→3 visibly when the
  /// user tapped from Today to Profile, which read as "the dot is
  /// chasing my finger" rather than "the tap landed where I aimed."
  /// `jumpToPage` fires `onPageChanged` exactly once for the target,
  /// so the spotlight teleports in a single frame — iOS-native tab
  /// bar feel. Swipe gestures continue to drive PageView's normal
  /// drag-based scroll (different code path), so horizontal drags
  /// across the page body still animate naturally.
  void _onTap(int i) {
    if (_activeIndex == i) return;
    _pageController.jumpToPage(i);
  }

  /// Jump to a tab index from anywhere in the descendant tree via
  /// `MainShellController.of(context).switchToTab(i)`. Same reason as
  /// [_onTap] for using `jumpToPage` over `animateToPage` — the
  /// callers (e.g. Home's "View all in Wardrobe →" hint) want the
  /// destination tab to land instantly, not visibly drag through the
  /// in-between tabs.
  void switchToTab(int i) {
    final clamped = i.clamp(0, 3);
    if (clamped == _activeIndex) return;
    _pageController.jumpToPage(clamped);
  }

  @override
  Widget build(BuildContext context) {
    return MainShellController(
      switchToTab: switchToTab,
      activeIndex: _activeIndex,
      child: Scaffold(
        backgroundColor: Colors.transparent,
        body: Stack(
          fit: StackFit.expand,
          children: [
            // Edge-to-edge: scroll content extends behind the iOS
            // status bar (top) and behind the floating GlassNavBar
            // (bottom), with a short cream-fade gradient softening
            // each edge so there's no visible "page header / footer"
            // hard line.
            EdgeFadeMask(
              child: PageView(
                controller: _pageController,
                // Clamping (not bouncing) — at the first and last tab
                // a swipe past the edge stops hard, no rubber-band
                // overshoot. Tab boundaries should feel like walls,
                // not springy bumpers.
                physics: const ClampingScrollPhysics(),
                onPageChanged: (i) {
                  if (_activeIndex == i) return;
                  setState(() => _activeIndex = i);
                },
                children: const [
                  HomeScreen(),
                  GalleryScreen(),
                  WardrobeScreen(),
                  ProfileScreen(),
                ],
              ),
            ),
            Positioned(
              left: 0,
              right: 0,
              bottom: 0,
              child: SafeArea(
                top: false,
                minimum: const EdgeInsets.only(bottom: AppSpace.xs),
                child: GlassNavBar(
                  activeIndex: _activeIndex,
                  onTap: _onTap,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Exposes [_MainShellState.switchToTab] to descendants so any
/// in-page button can deep-link to a specific tab. Used by the
/// "View all in Wardrobe →" hint on Home, and by any future
/// inter-tab routing affordance.
class MainShellController extends InheritedWidget {
  final void Function(int) switchToTab;

  /// The currently-visible tab index (0 Today / 1 Gallery / 2 Wardrobe /
  /// 3 Profile). Exposed so descendants can react to becoming visible —
  /// e.g. HomeScreen only auto-shows the re-engagement wall while Today
  /// (index 0) is the active tab, never popping it over another tab.
  final int activeIndex;

  const MainShellController({
    super.key,
    required this.switchToTab,
    required this.activeIndex,
    required super.child,
  });

  static MainShellController? maybeOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<MainShellController>();

  static MainShellController of(BuildContext context) {
    final scope = maybeOf(context);
    assert(scope != null, 'MainShellController missing above this context');
    return scope!;
  }

  @override
  bool updateShouldNotify(MainShellController old) =>
      switchToTab != old.switchToTab || activeIndex != old.activeIndex;
}
