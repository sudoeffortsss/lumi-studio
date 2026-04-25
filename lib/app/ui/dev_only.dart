import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';

/// Renders [child] only in non-release builds (debug + profile).
///
/// Wraps dev-only affordances — back arrows on screens that would
/// normally be one-way in production, "skip" shortcuts, debug menus,
/// reset buttons, etc. In a `--release` build the wrapper collapses
/// to a zero-size box so the affordance disappears entirely.
///
/// Implementation note: [kReleaseMode] is a compile-time constant, so
/// the unreachable branch is tree-shaken out of the release bundle —
/// no extra runtime cost, no risk of dev surfaces leaking through.
class DevOnly extends StatelessWidget {
  final Widget child;
  const DevOnly({super.key, required this.child});

  @override
  Widget build(BuildContext context) {
    if (kReleaseMode) return const SizedBox.shrink();
    return child;
  }
}
