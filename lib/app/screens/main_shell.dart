import 'package:flutter/material.dart';
import '../ui/glass_nav_bar.dart';
import '../ui/tokens.dart';
import 'gallery_screen.dart';
import 'home_screen.dart';
import 'profile_screen.dart';

/// Top-level 3-tab shell. Tab indices:
///   0 — Today   (HomeScreen, daily ritual + Lumi greeting)
///   1 — Gallery (full wardrobe of looks)
///   2 — Profile (persona rings, settings, retake)
///
/// `initialTab` lets the post-onboarding "Go to home" land on Gallery
/// (instant-gratification "browse all looks" moment) while normal
/// returning users default to Today.
class MainShell extends StatefulWidget {
  final int initialTab;
  const MainShell({super.key, this.initialTab = 0});

  @override
  State<MainShell> createState() => _MainShellState();
}

class _MainShellState extends State<MainShell> {
  late int _activeIndex = widget.initialTab.clamp(0, 2);

  void _onTap(int i) {
    if (_activeIndex == i) return;
    setState(() => _activeIndex = i);
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Colors.transparent,
      body: Stack(
        fit: StackFit.expand,
        children: [
          IndexedStack(
            index: _activeIndex,
            children: const [
              HomeScreen(),
              GalleryScreen(),
              ProfileScreen(),
            ],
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
    );
  }
}
