import 'package:flutter/material.dart';
import '../app_route_observer.dart';
import '../state/entitlement_store.dart';
import '../ui/edge_fade_mask.dart';
import '../ui/glass_nav_bar.dart';
import '../ui/reengagement_wall.dart';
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

class _MainShellState extends State<MainShell> with RouteAware {
  late int _activeIndex = widget.initialTab.clamp(0, 3);

  /// Field-initialised (no `late`) so hot reload — which reuses the
  /// State instance and skips `initState` — never sees an
  /// uninitialised controller. Initial page lands on 0; if the
  /// widget asked for a non-zero `initialTab`, we jump there in the
  /// first post-frame callback once the PageView has clients.
  final PageController _pageController = PageController();

  // ── One-time re-engagement wall (first-survey nudge) ───────────────
  //
  // The +10-free-looks survey is pitched by a full-screen wall shown
  // ONCE, the moment the user lands in the shell after qualifying —
  // regardless of which tab is active. The trigger lives HERE (not on
  // any single tab) precisely because the two cohorts land on different
  // tabs: a new user drops on Gallery after their first generation
  // (fresh flow), an existing user opens on Today. A tab-gated trigger
  // silently skipped the new-user Gallery landing (the bug this fixes).
  //
  // Trigger = server signal `shouldPromptFeedback` (true once the user
  // has generated ≥1 time AND never submitted) AND the persisted
  // `firstFeedbackPromptShown` latch is still false. Three arming paths,
  // all funnelling into [_maybeShowWall]:
  //   1. a post-frame callback in [initState] — catches the case where
  //      entitlement is already refreshed when the shell mounts (the new
  //      user who just generated and landed on Gallery).
  //   2. the [_onEntitlementChanged] listener — catches the flip to true
  //      landing AFTER the shell mounted (GenerationsStore refreshes
  //      entitlement on generation success, which can notify late).
  //
  // Guards: [_wallInFlight] stops rebuilds/notifies from double-opening;
  // `markFirstFeedbackPromptShown()` is awaited BEFORE showing so a
  // kill/relaunch with the wall up can't re-prompt.
  //
  //   3. [didPopNext] via [appRouteObserver] — fires when a route pushed
  //      OVER the shell (the result page / FullLookScreen) is popped back,
  //      so "exit the result page -> wall" holds even when the shell was
  //      never remounted (an existing user backing out of a look they
  //      opened from Gallery), not just on the fresh-flow push-and-remove.

  /// The EntitlementStore we're subscribed to. Read WITHOUT registering a
  /// build dependency (via `getElementForInheritedWidgetOfExactType`) so
  /// entitlement notifies don't rebuild the whole shell — only the
  /// targeted [_onEntitlementChanged] listener runs.
  EntitlementStore? _entitlement;

  /// Per-State re-entry guard. The durable once-per-user latch is the
  /// persisted `firstFeedbackPromptShown`; this only stops a burst of
  /// rebuilds / notifies from stacking a second wall in the async gap
  /// before that latch lands.
  bool _wallInFlight = false;

  @override
  void initState() {
    super.initState();
    if (_activeIndex != 0) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted || !_pageController.hasClients) return;
        _pageController.jumpToPage(_activeIndex);
      });
    }
    // Arm the wall once the first frame settles — covers the case where
    // entitlement is already qualifying at mount (new user landing on
    // Gallery straight after their first generation).
    WidgetsBinding.instance.addPostFrameCallback((_) => _maybeShowWall());
  }

  EntitlementStore? _readEntitlement() {
    final scope = context
        .getElementForInheritedWidgetOfExactType<EntitlementScope>()
        ?.widget as EntitlementScope?;
    return scope?.notifier;
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // Attach the entitlement listener once (and re-attach only if the
    // store instance ever swaps, which it doesn't in practice).
    final e = _readEntitlement();
    if (!identical(e, _entitlement)) {
      _entitlement?.removeListener(_onEntitlementChanged);
      _entitlement = e;
      _entitlement?.addListener(_onEntitlementChanged);
    }
    // Subscribe to route changes so [didPopNext] fires when the result page
    // (pushed over the shell) is popped back. Safe to call repeatedly — the
    // observer dedupes by (subscriber, route).
    final route = ModalRoute.of(context);
    if (route is PageRoute) {
      appRouteObserver.subscribe(this, route);
    }
  }

  @override
  void dispose() {
    appRouteObserver.unsubscribe(this);
    _entitlement?.removeListener(_onEntitlementChanged);
    _pageController.dispose();
    super.dispose();
  }

  void _onEntitlementChanged() => _maybeShowWall();

  /// A route pushed over the shell (the result page / FullLookScreen) was
  /// popped and the shell is topmost again — "exit the result page -> wall".
  @override
  void didPopNext() {
    super.didPopNext();
    _maybeShowWall();
  }

  /// Arm the one-time wall if every condition holds, regardless of which
  /// tab is active — the wall is a fullscreen route over the whole shell,
  /// so the tab behind it is irrelevant. Cheap + heavily guarded, so it's
  /// safe to call from both the entitlement listener and the initState
  /// post-frame.
  void _maybeShowWall() {
    if (!mounted || _wallInFlight) return;
    // Never over another page, such as the look that was just made. [didPopNext]
    // asks again when that one is closed.
    if (ModalRoute.of(context)?.isCurrent != true) return;
    final e = _entitlement ?? _readEntitlement();
    if (e == null) return;
    if (!e.shouldPromptFeedback || e.firstFeedbackPromptShown) return;
    _wallInFlight = true;
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      if (!mounted) {
        _wallInFlight = false;
        return;
      }
      // Re-check after the frame: another surface may have shown /
      // submitted it in the gap.
      if (!e.shouldPromptFeedback || e.firstFeedbackPromptShown) {
        _wallInFlight = false;
        return;
      }
      // Latch BEFORE showing so a kill/relaunch with the wall up can't
      // re-prompt.
      await e.markFirstFeedbackPromptShown();
      if (!mounted) {
        _wallInFlight = false;
        return;
      }
      // MainShell's own context sits under EntitlementScope / LocaleScope
      // (both wrap MaterialApp.home), which the survey opened from the
      // wall's Start button needs.
      await ReengagementWall.show(context);
      _wallInFlight = false;
    });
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

  const MainShellController({
    super.key,
    required this.switchToTab,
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
      switchToTab != old.switchToTab;
}
