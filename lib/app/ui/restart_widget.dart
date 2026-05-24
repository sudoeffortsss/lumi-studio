import 'package:flutter/widgets.dart';

/// Wraps the whole app so a caller can force a full in-process reboot.
///
/// [restart] swaps the key on a [KeyedSubtree] above [BeautyPersonaApp].
/// Because the key changes, Flutter cannot update the subtree in place:
/// it tears the old element tree down (running every `dispose()`) and
/// inflates a fresh one. That recreates `_BeautyPersonaAppState`, so
/// `initState` and `_boot()` run again from scratch — every store is a
/// brand-new instance with no carried-over state.
///
/// Used by the Settings "Delete account" flow: after the server wipes
/// the account and the client signs into a fresh anonymous identity, a
/// restart guarantees zero data from the deleted account survives into
/// the new session (stale ResultsStore / GenerationsStore / Entitlement
/// caches would otherwise leak the old user's looks and history). The
/// rebuilt app boots straight into SplashScreen → onboarding, exactly
/// like a fresh install.
///
/// `main()` itself does NOT re-run on a restart (the process stays
/// alive), so anything `main()` owns — Supabase init, the anonymous
/// sign-in — must already be in the desired state before [restart] is
/// called.
class RestartWidget extends StatefulWidget {
  const RestartWidget({super.key, required this.child});

  final Widget child;

  /// Reboots the app subtree. Pass any context below the [RestartWidget]
  /// (every screen qualifies — it sits above `MaterialApp`).
  static void restart(BuildContext context) {
    context.findAncestorStateOfType<_RestartWidgetState>()?._restart();
  }

  @override
  State<RestartWidget> createState() => _RestartWidgetState();
}

class _RestartWidgetState extends State<RestartWidget> {
  Key _key = UniqueKey();

  void _restart() => setState(() => _key = UniqueKey());

  @override
  Widget build(BuildContext context) =>
      KeyedSubtree(key: _key, child: widget.child);
}
