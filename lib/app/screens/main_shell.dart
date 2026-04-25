import 'package:flutter/material.dart';
import '../ui/glass_nav_bar.dart';
import '../ui/tokens.dart';
import 'home_screen.dart';
import 'journal_screen.dart';
import 'profile_screen.dart';
import 'quiz_screen.dart';

/// Top-level tab shell. Hosts Home / Journal / Profile behind an
/// IndexedStack so tab state survives switching. Scan (tab 1) is an
/// action — tapping it pushes Quiz on top of the shell's navigator
/// without changing the active tab.
class MainShell extends StatefulWidget {
  const MainShell({super.key});

  @override
  State<MainShell> createState() => _MainShellState();
}

class _MainShellState extends State<MainShell> {
  int _activeIndex = 0;

  // Maps nav-bar index → IndexedStack child index. Scan (1) is absent.
  static const Map<int, int> _stackIndexFor = {0: 0, 2: 1, 3: 2};

  void _onTap(int i) {
    if (i == 1) {
      Navigator.of(context).push(
        MaterialPageRoute(builder: (_) => const QuizScreen()),
      );
      return;
    }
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
            index: _stackIndexFor[_activeIndex] ?? 0,
            children: const [
              HomeScreen(),
              JournalScreen(),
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
